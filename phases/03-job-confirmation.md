# Phase 03: Completion + Invoice Collection

## Required Context
- `context/schema.sql` — jobs, sms_messages tables
- `context/patterns.md` — Claude API calls, SMS patterns, cron handler pattern
- `context/claude-prompts.md` — CLASSIFY_SMS, REQUEST_INVOICE prompts
- `context/env-vars.md` — INVOICE_CHECK_HOURS_FIRST, INVOICE_CHECK_HOURS_SECOND

## Goal
After a plumber confirms booking via SMS (Phase 02), collect the invoice amount when the job is complete. The plumber replies with "DONE" and the total amount. Calculate commission and trigger payment (Phase 04).

## Requirements

### 1. Completion Check Cron
Create route handler: `app/api/cron/completion-check/route.ts`
- **Method**: GET (Vercel cron)
- **Schedule**: `0 */4 * * *` (every 4 hours)
- **Steps**:
  1. **verifyCronSecret**: Check `Authorization: Bearer {CRON_SECRET}` header
  2. **findConfirmedJobs**: Query jobs with status 'confirmed' that are past `INVOICE_CHECK_HOURS_FIRST` and haven't had a completion check sent yet
  3. For each job:
     a. **sendCompletionCheck**: Call Claude with REQUEST_INVOICE prompt via `lib/claude.ts`, send SMS via `lib/sms.ts`:
        "Is job #{{jobId}} complete? Reply DONE and the invoice total (e.g. DONE 450)"
     b. **logOutboundSMS**: Insert into `sms_messages` (direction: outbound)

### 2. Completion + Invoice Handling
The `sms-response-handler` from Phase 02 routes `completion_invoice` and `invoice_amount` classifications here:
- When CLASSIFY_SMS returns `completion_invoice` with `extracted_data.amount_cents`:
  1. Find the plumber's job by matching the most recent 'confirmed' job
  2. Calculate commission:
     ```sql
     -- commission_amount = invoice × 0.20
     -- wallet_amount = commission × 0.75 (to Drip wallet for ad reinvestment)
     -- owner_amount = commission × 0.25 (to owner as platform fee)
     -- plumber_payout = invoice - commission
     UPDATE jobs SET
       status = 'invoiced',
       invoice_amount = $amount_cents,
       commission_amount = ROUND($amount_cents * $commission_rate),
       plumber_payout = $amount_cents - ROUND($amount_cents * $commission_rate),
       completed_at = now(),
       invoiced_at = now()
     WHERE id = $job_id;
     ```
     Note: `wallet_amount` and `owner_amount` are computed at payment time (Phase 04) from net commission (after Stripe processing fees) using `WALLET_SHARE_RATE`, not stored on the job.
  3. Update lead status to 'invoiced'
  4. Send confirmation SMS: "Got it! Job #{{jobId}} complete — invoice ${{amount}}. Processing payment now."
  5. Trigger payment collection (Phase 04) — call payment logic directly from the SMS handler

- When CLASSIFY_SMS returns `invoice_amount` (standalone amount without DONE):
  - Same processing as `completion_invoice` — treat as implicit completion

### 3. Follow-up Logic
Handled by the completion-check cron:
- **First check (24h)**: Send completion check SMS
- **Second check (48h)**: If no reply, send follow-up:
  "Reminder: Is job #{{jobId}} complete? Reply DONE and the total (e.g. DONE 450)"
- **Alert (72h)**: If still no reply, alert owner via SMS:
  "Job #{{jobId}} has no invoice after 72h. Plumber: {{name}}, Phone: {{phone}}"
- Max 2 completion check SMS attempts before owner alert

### 4. Job Status Tracking
- `pending` → Call forwarded to plumber, not yet answered
- `answered` → Plumber answered the call, awaiting booking check (30 min)
- `confirmed` → Plumber confirmed booking via SMS (YES reply)
- `invoiced` → DONE + amount received, commission calculated
- `paid` → Stripe charge complete, revenue split done
- `cancelled` → Missed call OR plumber said NO to booking (job_lost)
- `disputed` → Payment or service dispute

## Files to Create
- `app/api/cron/completion-check/route.ts`
- Completion handling logic in `lib/jobs.ts` (called from SMS handler in Phase 02)

## Vercel Cron Config (add to `vercel.json`)
```json
{ "path": "/api/cron/completion-check", "schedule": "0 */4 * * *" }
```

## Database Tables Used
- `jobs` (update status, store amounts)
- `leads` (update status)
- `sms_messages` (log invoice-related SMS)
- `audit_log` (log job state changes)
- `error_log` (log errors)

## API Integrations
- Claude API (CLASSIFY_SMS for completion/invoice parsing, REQUEST_INVOICE for follow-ups)
- Twilio (send SMS)
- Supabase (read/write)

## Success Criteria
- [ ] Completion check SMS sent ~24h after job confirmed (via cron polling)
- [ ] "DONE 450" correctly parsed → completion_invoice classification, amount_cents = 45000
- [ ] Commission calculated as invoice_amount × COMMISSION_RATE
- [ ] Plumber payout calculated as invoice_amount − commission
- [ ] Job status transitions: confirmed → invoiced → paid
- [ ] Second SMS sent at ~48h if no reply
- [ ] Owner alerted at ~72h if still no reply
- [ ] Job status transitions logged in audit_log
- [ ] Payment collection triggered after invoice received (hand-off to Phase 04)

## Dependencies
- Phase 00 (database)
- Phase 01 (call tracking + call forwarding — jobs created on call forward)
- Phase 02 (booking check — jobs confirmed via SMS YES reply)
