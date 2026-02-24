# Phase 01: Call Tracking + Call Forwarding

## Required Context
- `context/schema.sql` — leads, call_logs, jobs, job_events tables
- `context/patterns.md` — Webhook security (Twilio signature validation), Call Forwarding Pattern
- `context/env-vars.md` — Twilio variables, DIAL_TIMEOUT_SECONDS

## Goal
Buy a Twilio phone number with a Kansas City area code and build the pipeline that logs inbound calls as leads, creates jobs, and forwards calls directly to the best available plumber via Twilio `<Dial>`. If unanswered, try the next plumber (up to 3 attempts).

## Requirements

### 1. Twilio Number Setup
- Purchase a Twilio number with 816 or 913 area code
- Configure voice webhook URL: `https://{VERCEL_URL}/api/webhook/twilio/voice`
- Configure status callback URL: `https://{VERCEL_URL}/api/webhook/twilio/status`
- Update the Kansas City market row with the Twilio number:
  ```sql
  UPDATE markets SET twilio_number = '+18165551234' WHERE slug = 'kansas-city';
  ```

### 2. Inbound Call Webhook
Create route handler: `app/api/webhook/twilio/voice/route.ts`
- **Method**: POST
- **Steps**:
  1. **validateTwilioSignature**: Verify `X-Twilio-Signature` header (see `lib/twilio.ts`)
  2. **lookupMarket**: Find market by `To` number (`SELECT * FROM markets WHERE twilio_number = $1`)
  3. **checkIdempotency**: Check if `twilio_call_sid` already exists in call_logs. If yes, return existing record.
  4. **createLead**: Insert into `leads` table (status: 'new', source: 'google_ads', market_id from lookup)
  5. **logCall**: Insert into `call_logs` table (lead_id, twilio_call_sid, from/to numbers, direction, status)
  6. **selectPlumber**: Call `select_next_plumber` RPC (finds best available plumber by acceptance rate, excluding already-tried)
  7. **createJob**: Insert into `jobs` table (status: 'pending')
  8. **logCallForwarded**: Insert `call_forwarded` event into `job_events`
  9. **updateLead**: Set status = 'contacted', routed_to = plumber_id, increment route_attempts
  10. **returnTwiML**: Return `<Dial>` TwiML with action callback via `lib/twiml.ts`:
      ```xml
      <?xml version="1.0" encoding="UTF-8"?>
      <Response>
        <Dial action="https://{VERCEL_URL}/api/webhook/twilio/dial-status"
              timeout="30">
          +1XXXXXXXXXX
        </Dial>
      </Response>
      ```
  11. **logAudit**: Log to audit_log

- If **no plumber is available** (selectPlumber returns null):
  - Return `<Record>` voicemail TwiML (see patterns.md — voicemail template)
  - Update lead status to 'no_response'
  - Alert owner via SMS

### 3. Dial Status Handler
Create route handler: `app/api/webhook/twilio/dial-status/route.ts`
- **Method**: POST
- **Steps**:
  1. **validateTwilioSignature**
  2. **parseDialStatus**: Extract `DialCallStatus` from Twilio POST body
  3. **findJob**: Look up the active job by `twilio_call_sid` via `find_job_by_call_sid` RPC
  4. **Route by DialCallStatus**:

     **If `completed` (plumber answered):**
     - Log `call_answered` event to `job_events` (include duration)
     - Update job status → 'answered' (NOT 'confirmed' — booking check in Phase 02 determines that)
     - Update lead status → 'contacted' (NOT 'accepted' — awaiting booking confirmation)
     - Return empty TwiML (call continues naturally)
     - Log audit entry

     **If not completed (`no-answer`, `busy`, `failed`, `canceled`):**
     - Log `call_missed` event to `job_events`
     - Update job status → 'cancelled'
     - Check `route_attempts` on the lead:
       - **If `route_attempts < 3`**: Call `select_next_plumber` RPC (excludes already-tried plumbers)
         - Create new job for new plumber (status: 'pending')
         - Log `call_forwarded` event
         - Increment `route_attempts` on lead, update `routed_to`
         - Return new `<Dial>` TwiML targeting the next plumber
       - **If `route_attempts >= 3`**: All attempts exhausted
         - Return `<Record>` voicemail TwiML
         - Update lead status → 'no_response'
         - Alert owner via SMS

### 4. Voicemail Handler
Create route handler: `app/api/webhook/twilio/voicemail/route.ts`
- **Method**: POST
- **Steps**:
  1. **validateTwilioSignature**
  2. **storeRecording**: Update `call_logs.recording_url` with `RecordingUrl` from Twilio POST body
  3. **logVoicemailEvent**: Insert `voicemail_left` event into `job_events`
  4. **alertOwner**: Send SMS to `OWNER_PHONE` with voicemail link

### 5. Call Status Webhook
Create route handler: `app/api/webhook/twilio/status/route.ts`
- **Method**: POST
- **Steps**:
  1. **validateTwilioSignature**
  2. **updateCallLog**: Update call_logs with duration, final status
  3. **logCallCompleted**: If call has ended, log `call_completed` event to `job_events` with final duration

### 6. Error Handling
- All handlers use try/catch + `logError()` pattern
- Invalid Twilio signatures → log and reject (return 403)
- Errors logged to `error_log` table

## Files to Create
- `app/api/webhook/twilio/voice/route.ts`
- `app/api/webhook/twilio/dial-status/route.ts`
- `app/api/webhook/twilio/voicemail/route.ts`
- `app/api/webhook/twilio/status/route.ts`

## Database Tables Used
- `markets` (lookup by twilio_number)
- `leads` (create new lead, update status/routing)
- `call_logs` (log raw call data)
- `jobs` (create job on call forward, update status on answer)
- `job_events` (log every forwarding attempt and outcome)
- `audit_log` (log operations)
- `error_log` (log errors)

## API Integrations
- Twilio (voice webhooks, TwiML `<Dial>` response with action callback)
- Supabase (read/write)

## Success Criteria
- [ ] Twilio number purchased with KC area code (816 or 913)
- [ ] Market row updated with Twilio number
- [ ] Inbound call creates a lead with status 'new'
- [ ] Call data logged to call_logs with twilio_call_sid
- [ ] Best available plumber selected (highest acceptance_rate)
- [ ] Job created with status 'pending' before forwarding
- [ ] Call forwarded to plumber via `<Dial>` TwiML with action callback
- [ ] Plumber answers → job status 'answered', lead status 'contacted'
- [ ] Plumber doesn't answer → next plumber tried (up to 3 attempts)
- [ ] All attempts exhausted → `<Record>` voicemail, lead status 'no_response', owner alerted
- [ ] Voicemail recording stored in call_logs.recording_url
- [ ] Voicemail triggers `voicemail_left` event and owner SMS alert
- [ ] Every forwarding attempt/outcome logged in `job_events`
- [ ] Twilio signature validated on every webhook
- [ ] Duplicate calls (same sid) handled idempotently
- [ ] Call status updates logged (duration, final status)
- [ ] Errors logged to error_log table

## Dependencies
- Phase 00 (database + Vercel setup must be complete)
