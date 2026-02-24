# Phase 05: Agent Wallet

## Required Context
- `context/schema.sql` — wallet, wallet_events, wallet_daily_snapshots tables
- `context/env-vars.md` — Wallet threshold variables, daily spend variables

## Goal
Implement the full wallet management system with four modes, daily snapshots, and owner visibility.

## Requirements

### 1. Wallet Mode Behaviors

| Mode     | Balance Range   | Ad Spend/Day | Infra        | Compute             | Self-Investment                          |
|----------|----------------|--------------|--------------|---------------------|------------------------------------------|
| DEAD     | < $100         | $0           | Covered      | $0 (no AI calls)    | None                                     |
| SURVIVAL | $100 – $500    | $10          | Covered      | Sonnet only (weekly) | None                                     |
| GROWTH   | $500 – $1,500  | $30          | Covered      | Sonnet daily, Opus weekly | Up to $1/day compute cap            |
| THRIVING | $1,500+        | $50+         | Covered      | Opus 2x/day + weekly deep | Up to $5/day compute cap            |

Infrastructure costs are always covered first (non-negotiable). Ad spend is the growth engine (second priority). Compute self-investment is discretionary (last funded, first cut).

### 2. Mode Transition Handling
Mode transitions are computed atomically by `update_wallet_balance()` — there is no separate mode check workflow. The function handles hysteresis, forced_mode, and logging.

Add mode transition logic to `lib/wallet.ts`:
- After calling `update_wallet_balance()`, check the `mode_changed` return value
- If mode changed:
  - If new mode = DEAD → send urgent SMS to owner via `lib/sms.ts`
  - If new mode = THRIVING → send congratulatory SMS to owner
  - Adjust Google Ads campaign budgets declaratively (absolute values, not relative):
    - DEAD → Set all campaign `daily_budget = 0` (pause), compute budget = 0
    - SURVIVAL → Set campaign `daily_budget = DAILY_SPEND_SURVIVAL`, compute = Sonnet only
    - GROWTH → Set campaign `daily_budget = DAILY_SPEND_GROWTH`, compute cap = COMPUTE_CAP_GROWTH_CENTS
    - THRIVING → Set campaign `daily_budget = DAILY_SPEND_THRIVING`, compute cap = COMPUTE_CAP_THRIVING_CENTS
  - Log mode change to audit_log

**Important**: Campaign budgets are set to absolute values, not relative changes. This makes the operation idempotent — running it twice produces the same result.

### 3. Daily Snapshot Cron
Create route handler: `app/api/cron/daily-snapshot/route.ts`
- **Method**: GET (Vercel cron)
- **Schedule**: `59 23 * * *` (daily at 23:59 UTC)
- **Steps**:
  1. **verifyCronSecret**
  2. **readWallet**: Get current balance and mode via `lib/wallet.ts`
  3. **calculateDailyMetrics**: Query transactions for today's UTC day using explicit boundaries:
     ```typescript
     const utcToday = new Date().toISOString().slice(0, 10); // '2026-02-24'
     // Query: WHERE created_at >= '{utcToday}T00:00:00Z' AND created_at < '{utcToday}T00:00:00Z'::timestamptz + interval '1 day'
     ```
     Sum revenue, ad spend, infra spend, compute spend from transactions.
  4. **countLeadsAndJobs**: Count today's leads and jobs using same UTC boundaries
  5. **insertSnapshot**: Insert into wallet_daily_snapshots with `snapshot_date = utcToday`
  6. **logAudit**

### 4. Owner SMS Commands
The SMS response handler from Phase 02 (`app/api/webhook/twilio/sms/route.ts`) should also handle owner messages:
- When the sender is `OWNER_PHONE`:
  - `status` → Reply with current wallet balance, mode, today's metrics
  - `pause` → `set_forced_mode($market_id, 'dead', 'owner_override')`, then pause all campaigns
  - `resume` → `clear_forced_mode($market_id)`, then adjust campaigns to recomputed mode
  - `balance` → Reply with current balance only
  - `fund [amount]` → Process seed funding (same as `/api/wallet/fund` endpoint)
  - `costs` → Reply with today's cost breakdown: infra, ads, compute, and total

### 5. Three-Bucket Budget Allocation

Daily available funds are allocated in strict priority order:

```
daily_available = wallet.balance / 3          -- never spend more than 1/3 of balance

-- Bucket 1: Infrastructure (non-negotiable)
infra_reserve = DAILY_INFRA_FIXED_CENTS + (today_calls × TWILIO_COST_PER_CALL_CENTS) + (today_sms × TWILIO_COST_PER_SMS_CENTS)

-- Bucket 2: Ads (growth engine)
ads_budget = MIN(
  mode_daily_budget,                          -- DAILY_SPEND_{MODE} env var
  spending_limits.daily_max,                  -- from spending_limits table
  daily_available - infra_reserve             -- what's left after infra
)

-- Bucket 3: Compute (discretionary, last funded)
remaining = daily_available - infra_reserve - ads_budget
compute_budget = MIN(
  remaining,
  COMPUTE_CAP_{MODE}_CENTS                   -- DEAD/SURVIVAL = 0, GROWTH = 100, THRIVING = 500
)
```

If the wallet can't cover infra + ads, ads are reduced first. If it can't cover infra alone, mode should already be DEAD.

### 6. Forced Mode & Mode Reason Reference

**forced_mode** (`wallet.forced_mode`): Nullable `wallet_mode` column. When set, overrides the computed mode regardless of balance. The `mode` column always holds the effective mode.

**mode_reason** (`wallet.mode_reason`): Tracks why the current mode was set.

| mode_reason        | Set By                    | Meaning                                        |
|--------------------|---------------------------|------------------------------------------------|
| `threshold`        | `update_wallet_balance()` | Normal: mode computed from balance + hysteresis |
| `owner_override`   | `set_forced_mode()`       | Owner manually paused/set mode via SMS         |
| `safety_lockout`   | `set_forced_mode()`       | System freeze (Phase 08)                       |
| `circuit_breaker`  | `set_forced_mode()`       | Automatic circuit breaker trip (Phase 07)      |

**Key rules:**
- `update_wallet_balance()` respects `forced_mode`: if set, the effective mode stays at `forced_mode` even if balance would compute differently.
- Only `clear_forced_mode()` removes the override and recomputes from balance.
- The `mode` column always reflects the effective mode (computed or forced).

## Files to Create
- `app/api/cron/daily-snapshot/route.ts`
- Wallet mode transition logic in `lib/wallet.ts` (extend existing module)
- Owner command handling in Phase 02's SMS handler

## Vercel Cron Config (add to `vercel.json`)
```json
{ "path": "/api/cron/daily-snapshot", "schedule": "59 23 * * *" }
```

## Database Tables Used
- `wallet` (read/update balance and mode)
- `wallet_events` (log mode changes, deposits, significant events)
- `wallet_daily_snapshots` (daily metrics)
- `transactions` (query for daily totals)
- `compute_usage` (track Claude API costs)
- `leads` (count for snapshots)
- `jobs` (count for snapshots)
- `audit_log` (log operations)

## API Integrations
- Twilio (owner SMS alerts and commands)
- Google Ads API (adjust campaign budgets on mode change)
- Supabase (read/write)

## Success Criteria
- [ ] Mode transitions work correctly at all four thresholds
- [ ] DEAD mode pauses all ad campaigns immediately
- [ ] SURVIVAL/GROWTH/THRIVING set correct daily budgets
- [ ] Mode change logged in wallet_events with before/after
- [ ] Owner receives SMS on DEAD and THRIVING transitions
- [ ] Daily snapshot captured with correct metrics
- [ ] Owner can SMS "status" and get wallet info
- [ ] Owner can SMS "pause" to force DEAD mode
- [ ] Owner can SMS "fund [amount]" to add funds
- [ ] Seed funding triggers mode recalculation

## Dependencies
- Phase 00 (database, wallet row)
- Phase 04 (payment collection — wallet balance changes)
