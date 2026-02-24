# Phase 08: Monitoring & Guardrails

## Required Context
- `context/schema.sql` — error_log, audit_log, health_checks, spending_limits tables
- `context/patterns.md` — Error handling, idempotency patterns
- `context/env-vars.md` — Owner phone

## Goal
Harden the system with comprehensive error monitoring, audit logging, health checks, owner SMS control, and idempotency across all handlers.

## Requirements

### 1. Health Check Cron
Create route handler: `app/api/cron/health-check/route.ts`
- **Method**: GET (Vercel cron)
- **Schedule**: `*/15 * * * *` (every 15 minutes)
- **Steps**:
  1. **verifyCronSecret**
  2. **Check all 5 services**: Supabase, Twilio, Stripe, Google Ads, Claude
  3. **Track status transitions**: healthy → degraded → down
  4. **Log results** to `health_checks` table
  5. **Alert logic**:
     - Single service degraded → log only
     - Single service down → SMS alert
     - 2+ services down → urgent SMS with list
     - Service recovered after being down → recovery SMS
  6. **Dashboard query**:
     ```sql
     SELECT DISTINCT ON (service)
       service, status, response_time_ms, error_message, checked_at
     FROM health_checks
     ORDER BY service, checked_at DESC;
     ```

### 2. Error Monitoring
Implement in `lib/errors.ts` (extend existing module):
- **logError()**: Insert into error_log table with source, error type, message, stack trace, input data
- **classifySeverity**:
  - **Critical** (immediate SMS): Payment failures, wallet DEAD transitions, all health checks failing, Twilio number issues
  - **Warning** (hourly digest): API rate limits, low confidence classifications, retry exhaustion
  - **Info** (log only): Idempotent duplicate handling, expected validation failures
- **alertIfCritical**: Send SMS to OWNER_PHONE for critical errors via `lib/sms.ts`
- **checkErrorRate**: If >5 errors in 15 minutes → alert owner regardless of severity

### 3. Audit Log Enhancement
Ensure every route handler logs to audit_log via `lib/audit.ts`. Standardize the format:
```typescript
await logAudit({
  marketId,
  actor: 'webhook/twilio/voice',
  action: 'lead_created',
  entityType: 'lead',
  entityId: leadId,
  details: { caller_phone, source: 'google_ads' },
});
```

Standard actions:
- `lead_created`, `lead_routed`, `lead_accepted`, `lead_declined`, `lead_expired`
- `job_created`, `job_confirmed`, `job_invoiced`, `job_paid`, `job_cancelled`
- `sms_sent`, `sms_received`, `sms_classified`
- `payment_collected`, `payment_failed`, `payment_retried`
- `wallet_funded`, `wallet_spent`, `mode_changed`
- `campaign_created`, `campaign_paused`, `campaign_resumed`, `budget_changed`
- `circuit_breaker_tripped`, `circuit_breaker_reset`
- `health_check_failed`, `health_check_recovered`
- `weekly_report_sent`

### 4. Owner SMS Command Enhancement
Extend the SMS handler (`app/api/webhook/twilio/sms/route.ts`) to support full owner command set:

| Command           | Action                                           |
|-------------------|--------------------------------------------------|
| `status`          | Wallet balance, mode, today's leads/jobs/revenue |
| `balance`         | Current wallet balance only                      |
| `pause`           | `set_forced_mode($market_id, 'dead', 'owner_override')`, pause all campaigns |
| `resume`          | `clear_forced_mode($market_id)`, adjust campaigns to recomputed mode |
| `fund [amount]`   | Add seed funding (e.g., "fund 500" = $500)       |
| `errors`          | Count of unresolved errors                       |
| `health`          | Current health status of all services            |
| `plumbers`        | Count of available/total plumbers                |
| `limits`          | Current spending limits                          |
| `set daily [amt]` | Update daily spending limit                      |
| `freeze`          | System freeze — see Section 7                    |
| `unfreeze`        | System unfreeze — see Section 7                  |

### 5. Idempotency Audit
Verify all webhook handlers are idempotent:
- [ ] Twilio call webhook: checks `twilio_call_sid` before creating lead
- [ ] Twilio SMS webhook: checks `twilio_message_sid` before processing
- [ ] Stripe payment webhook: checks `stripe_charge_id` before processing
- [ ] Stripe account webhook: checks current `stripe_onboarded` status
- [ ] Daily ad sync: checks `UNIQUE(campaign_id, report_date)` before inserting

### 6. Data Cleanup Cron
Create route handler: `app/api/cron/data-cleanup/route.ts`
- **Method**: GET (Vercel cron)
- **Schedule**: `0 4 * * 0` (weekly, Sunday at 04:00 UTC)
- **Steps**:
  1. **verifyCronSecret**
  2. Delete health_checks older than 30 days
  3. Delete resolved error_log entries older than 90 days
  4. Archive audit_log entries older than 1 year (move to separate table or export)
  5. Keep wallet_daily_snapshots indefinitely (small rows, valuable for trending)

### 7. System Freeze Capability
Implement in owner SMS command handler and as manual endpoint: `app/api/system/freeze/route.ts`
- **Steps**:
  1. `set_forced_mode($market_id, 'dead', 'safety_lockout')` — locks wallet in DEAD mode with safety_lockout reason
  2. Pause all campaigns via Google Ads API
  3. SMS owner: "System frozen. All operations paused. Reply UNFREEZE to resume."

**UNFREEZE**: Owner SMS "unfreeze" → `clear_forced_mode()` → recompute mode from balance → adjust campaigns to new mode.

## Files to Create
- `app/api/cron/health-check/route.ts`
- `app/api/cron/data-cleanup/route.ts`
- `app/api/system/freeze/route.ts`
- Extend `lib/errors.ts` with severity classification and error rate checking
- Extend `lib/audit.ts` with standardized action types

## Vercel Cron Config (add to `vercel.json`)
```json
{ "path": "/api/cron/health-check", "schedule": "*/15 * * * *" },
{ "path": "/api/cron/data-cleanup", "schedule": "0 4 * * 0" }
```

## Database Tables Used
- `error_log` (write errors, query for monitoring)
- `audit_log` (write all actions)
- `health_checks` (write check results)
- `spending_limits` (read/update via owner commands)
- `wallet` (read for status commands)
- `plumbers` (read for status commands)

## API Integrations
- Twilio (owner SMS commands and alerts)
- Supabase (read/write)
- Google Ads API (pause/resume for freeze)

## Success Criteria
- [ ] All route handlers use try/catch + logError() pattern
- [ ] Errors classified by severity (critical/warning/info)
- [ ] Critical errors trigger immediate owner SMS
- [ ] Error rate spike (>5 in 15 min) triggers alert
- [ ] All handlers log to audit_log with standard format
- [ ] Health checks run every 15 minutes for all 5 services
- [ ] Service down → SMS alert, recovered → recovery SMS
- [ ] All owner SMS commands work (status, pause, resume, fund, etc.)
- [ ] All webhook handlers are idempotent
- [ ] Data retention cleanup runs weekly
- [ ] System freeze stops all operations except monitoring
- [ ] System unfreeze resumes normal operations

## Dependencies
- All prior phases (this hardens the entire system)
