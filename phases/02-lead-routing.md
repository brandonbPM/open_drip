# Phase 02: Booking Check + Availability Management

## Required Context
- `context/schema.sql` — plumbers, leads, sms_messages, job_events tables
- `context/patterns.md` — Claude API calls, Twilio SMS, cron handler pattern
- `context/claude-prompts.md` — CLASSIFY_SMS (booking/availability), CONFIRM_BOOKING, CLARIFY_SMS
- `context/env-vars.md` — Claude, Twilio variables, BOOKING_CHECK_DELAY_MINUTES

## Goal
After a plumber answers a forwarded call (Phase 01), verify they actually booked the job via SMS. Manage plumber availability via SMS. Track call forwarding outcome metrics.

## Requirements

### 1. Plumber Seed Data
- Insert 2-3 test plumbers for Kansas City market:
  ```sql
  INSERT INTO plumbers (market_id, name, phone, is_available, specialties)
  VALUES
    ($market_id, 'Test Plumber A', '+18165550001', true, ARRAY['emergency', 'drain']),
    ($market_id, 'Test Plumber B', '+18165550002', true, ARRAY['emergency', 'water_heater']),
    ($market_id, 'Test Plumber C', '+18165550003', true, ARRAY['drain', 'sewer']);
  ```

### 2. Booking Check Cron
Create route handler: `app/api/cron/booking-check/route.ts`
- **Method**: GET (Vercel cron)
- **Schedule**: `*/5 * * * *` (every 5 minutes — checks for jobs needing booking checks)
- **Steps**:
  1. **verifyCronSecret**: Check `Authorization: Bearer {CRON_SECRET}` header
  2. **findAnsweredJobs**: Call `find_job_for_booking_check` RPC to find jobs with status 'answered' that are past `BOOKING_CHECK_DELAY_MINUTES` and haven't had a booking check sent yet
  3. For each job:
     a. **sendBookingCheck**: Call Claude with CONFIRM_BOOKING prompt via `lib/claude.ts`, send SMS via `lib/sms.ts`:
        "Did you book job #{{jobId}} from the call at {{time}}? Reply YES or NO"
     b. **logBookingCheckSent**: Insert `booking_check_sent` event into `job_events`
     c. **logOutboundSMS**: Insert into `sms_messages` (direction: outbound)

### 3. Stale Booking Check Cron
Create route handler: `app/api/cron/stale-booking-check/route.ts`
- **Method**: GET (Vercel cron)
- **Schedule**: `0 * * * *` (every hour)
- **Steps**:
  1. **verifyCronSecret**
  2. **findStaleBookings**: Call `find_stale_booking_checks` RPC — jobs with booking_check_sent but no reply after 2 hours
  3. For jobs with 1 check sent: send follow-up SMS
  4. For jobs with 2+ checks sent and still no reply: log `booking_lost` event, update job status → 'cancelled' (reason: no_response)

### 4. SMS Response Handler
Create route handler: `app/api/webhook/twilio/sms/route.ts`
- **Method**: POST
- **Steps**:
  1. **validateTwilioSignature**
  2. **checkIdempotency**: Check twilio_message_sid
  3. **identifyPlumber**: Look up plumber by `From` number
  4. **classifyWithClaude**: Call Claude API with CLASSIFY_SMS prompt via `lib/claude.ts` (full classification set: booking_yes, booking_no, completion_invoice, invoice_amount, availability_on/off, unclear, other)
  5. **logSMS**: Insert into sms_messages with classification
  6. **Route by Classification**:

     **`booking_yes`** → Plumber confirmed the booking:
     - Update job status 'answered' → 'confirmed'
     - Update lead status → 'accepted'
     - Log `booking_confirmed` event to `job_events`
     - Reply SMS: "Got it! Job #{{jobId}} confirmed. When it's done, reply DONE and the total."

     **`booking_no`** → Plumber did not book:
     - Update job status → 'cancelled' (reason: job_lost)
     - Log `booking_lost` event to `job_events`
     - Lead status stays 'contacted' (no re-routing — original call is over)
     - Reply SMS: "Got it, job #{{jobId}} marked as not booked."

     **`completion_invoice`** → Hand off to Phase 03 completion processing
     **`invoice_amount`** → Hand off to Phase 03 invoice processing

     **`availability_on`** → Update plumber `is_available = true`, reply with confirmation
     **`availability_off`** → Update plumber `is_available = false`, reply with confirmation
     **`unclear`** (confidence < 0.7) → Call Claude with CLARIFY_SMS prompt, send follow-up
     **`other`** → Reply with help text: "Reply YES/NO for booking, DONE + amount for invoices, or ON/OFF for availability."

  7. **logAudit**: Log classification result

### 5. Forwarding Outcome Metrics
- Query `job_events` to track call forwarding performance:
  ```sql
  -- Plumber answer rate
  SELECT
    p.name,
    COUNT(*) FILTER (WHERE je.event_type = 'call_answered') AS answered,
    COUNT(*) FILTER (WHERE je.event_type = 'call_missed') AS missed
  FROM job_events je
  JOIN plumbers p ON je.plumber_id = p.id
  WHERE je.event_type IN ('call_answered', 'call_missed')
  GROUP BY p.name;
  ```
- Update `acceptance_rate` on plumbers based on call forwarding outcomes (answered vs total forwarded)

## Files to Create
- `app/api/cron/booking-check/route.ts`
- `app/api/cron/stale-booking-check/route.ts`
- `app/api/webhook/twilio/sms/route.ts`

## Vercel Cron Config (add to `vercel.json`)
```json
{
  "crons": [
    { "path": "/api/cron/booking-check", "schedule": "*/5 * * * *" },
    { "path": "/api/cron/stale-booking-check", "schedule": "0 * * * *" }
  ]
}
```

## Database Tables Used
- `plumbers` (query available, update availability, update acceptance_rate)
- `leads` (update status)
- `jobs` (update status on booking confirmation)
- `sms_messages` (log all SMS in/out)
- `job_events` (log booking check events, read forwarding outcomes for metrics)
- `audit_log` (log classification decisions)
- `error_log` (log errors)

## API Integrations
- Claude API (CLASSIFY_SMS for booking/invoice/availability, CONFIRM_BOOKING for check SMS, CLARIFY_SMS for ambiguous messages)
- Twilio (receive SMS, send reply SMS)
- Supabase (read/write)

## Success Criteria
- [ ] Booking check SMS sent ~30 min after plumber answers call (via cron polling)
- [ ] `booking_yes` reply → job 'confirmed', lead 'accepted'
- [ ] `booking_no` reply → job 'cancelled' (job_lost), no re-routing
- [ ] No reply after 2h → follow-up sent; still no reply → job_lost
- [ ] `booking_check_sent`, `booking_confirmed`, `booking_lost` events logged to job_events
- [ ] SMS correctly classified (booking_yes/no, completion_invoice, invoice_amount, availability_on/off, unclear, other)
- [ ] Availability toggles work via SMS ("on"/"off")
- [ ] Unclear messages trigger clarification SMS
- [ ] Unrecognized messages get help text reply
- [ ] All SMS logged to sms_messages table with classification
- [ ] Plumber acceptance_rate updated from call forwarding outcomes

## Dependencies
- Phase 00 (database)
- Phase 01 (call tracking + call forwarding — jobs and answered status must exist)
