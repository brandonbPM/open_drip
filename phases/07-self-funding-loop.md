# Phase 07: Self-Funding Loop

## Required Context
- `context/schema.sql` — wallet, wallet_daily_snapshots, transactions, ad_performance tables
- `context/patterns.md` — TypeScript conventions
- `context/claude-prompts.md` — WEEKLY_REPORT, COMPUTE_ALLOCATION prompts
- `context/env-vars.md` — Owner phone, commission rate

## Goal
Close the self-funding loop: track all costs, compute unit economics, generate weekly owner reports via the Agent SDK, and implement circuit breakers that protect the system from runaway spending.

## Requirements

### 1. Cost Tracking
All costs tracked in the `transactions` table with appropriate types:
- `commission_earned` — revenue from plumber commissions (positive)
- `ad_spend` — Google Ads costs (negative)
- `infra_twilio` — Twilio per-call and per-SMS costs (negative)
- `infra_platform` — amortized daily fixed costs: Vercel + Supabase (negative)
- `compute_spend` — Claude API usage costs (negative)
- `seed_funding` — owner deposits (positive)
- `refund` — returned commissions (negative)
- `adjustment` — manual corrections (positive or negative)

### 2. Unit Economics Calculation
Create module: `lib/economics.ts`
- **Steps**:
  1. **fetchWeeklyData**: Aggregate last 7 days of transactions
  2. **fetchLeadCount**: Count leads from last 7 days
  3. **calculate**:
     - Total operating cost = total_ad_spend + total_infra_spend + total_compute_spend
     - Cost per lead = total_operating_cost / lead_count
     - Cost per job = total_operating_cost / jobs_paid
     - Revenue per job = total_revenue / jobs_paid
     - True profit per job = revenue_per_job - cost_per_job (revenue minus ALL costs)
     - ROAS = total_revenue / total_ad_spend
     - Net profit = total_revenue - total_operating_cost
     - Conversion rate = jobs_paid / lead_count × 100

### 3. Agent SDK: Weekly Report Task
Create agent tool: `agent/tools/weekly-report.ts`
- **Triggered by**: Vercel cron `app/api/cron/trigger-weekly-report/route.ts` (every Monday at 09:00 local time)
- **Steps**:
  1. **computeUnitEconomics**: Call economics functions via Supabase
  2. **fetchWalletStatus**: Current balance, mode, last mode change
  3. **fetchTopKeywords**: Best performing keyword by conversion rate
  4. **fetchErrorCount**: Unresolved errors from last week
  5. **generateReport**: Use WEEKLY_REPORT prompt (include infra_spend + compute_spend in input)
  6. **sendSMSSummary**: Send SMS version to OWNER_PHONE
  7. **storeReport**: Save detailed report in audit_log (action: 'weekly_report')

### 4. Agent SDK: Compute Allocation Task
Create agent tool: `agent/tools/compute-allocation.ts`
- **Triggered by**: Weekly report task (runs after report generation)
- Uses COMPUTE_ALLOCATION prompt to assess compute ROI
- Recommends model and frequency adjustments for next cycle

### 5. Weekly Report Trigger Cron
Create route handler: `app/api/cron/trigger-weekly-report/route.ts`
- **Method**: GET (Vercel cron)
- **Schedule**: `0 15 * * 1` (Monday at 15:00 UTC / 9:00 AM CT)
- **Steps**:
  1. **verifyCronSecret**
  2. **triggerAgent**: POST to `{AGENT_URL}/weekly-report` with `AGENT_TRIGGER_SECRET`
  3. Log trigger to audit_log

### 6. Circuit Breaker Cron
Create route handler: `app/api/cron/circuit-breaker/route.ts`
- **Method**: GET (Vercel cron)
- **Schedule**: `0 */4 * * *` (every 4 hours)
- **Step 0 — WalletModeGate**: Query wallet mode. If mode = 'dead' and campaigns are still active (Google Ads API shows enabled campaigns), force-pause them immediately via `set_forced_mode($market_id, 'dead', 'circuit_breaker')`.
- **Checks**:
  1. **DailySpendLimit**: If today's ad spend exceeds `spending_limits.daily_max`
     - Action: Pause all campaigns immediately, alert owner
  2. **WeeklySpendLimit**: If this week's ad spend exceeds `spending_limits.weekly_max`
     - Action: Pause campaigns until next week, alert owner
  3. **MonthlySpendLimit**: If this month's ad spend exceeds `spending_limits.monthly_max`
     - Action: Pause campaigns until next month, alert owner
  4. **NegativeROAS**: If ROAS < 0.5 for last 7 days (spending $2 for every $1 earned)
     - Action: Alert owner, recommend reducing spend
  5. **ZeroConversions**: If 3+ consecutive days with ad spend but zero leads
     - Action: Pause campaigns, alert owner
  6. **RapidBalanceDrop**: If wallet balance dropped >50% in 24 hours
     - Action: Alert owner immediately

- **Tripping**: When a circuit breaker trips, it calls `set_forced_mode($market_id, 'dead', 'circuit_breaker')` to lock the wallet in DEAD mode.
- **Recovery**: Circuit breakers can only be reset by:
  - Owner SMS command: `resume` → calls `clear_forced_mode()` which recomputes mode from balance
  - Automatic: next period (daily/weekly/monthly) for spend limits → calls `clear_forced_mode()`
  - Manual: owner adjusts spending_limits in database, then sends `resume`

### 7. Reinvestment Logic (Three-Priority Allocation)
Revenue is reinvested via the three-bucket allocation (see Phase 05, Section 5):

1. **Infrastructure (priority 1)**: Fixed costs (Vercel, Supabase) amortized daily via `infra_platform` transactions. Variable costs (Twilio per-call/SMS) tracked per-event via `infra_twilio` transactions. Always covered first.
2. **Ads (priority 2)**: Google Ads spend adjusted by wallet mode. The growth engine — this is what generates the next round of revenue. Budget constrained by mode + spending limits + available balance after infra.
3. **Compute (priority 3, discretionary)**: Claude API costs for optimization. More profit → better AI model (Opus vs Sonnet) → smarter ads → even more profit. First thing cut when money is tight, last thing funded.

The self-improvement loop:
1. Ads generate leads (Phase 06 → Phase 01)
2. Leads become jobs (Phase 02 → Phase 03)
3. Jobs generate revenue (Phase 03 → Phase 04)
4. Revenue enters wallet (Phase 04)
5. Wallet mode determines budgets for all three buckets (Phase 05)
6. Higher wallet mode → more compute budget → Opus optimization → smarter ads
7. Smarter ads → better conversion → more revenue → higher wallet mode
8. Loop repeats and self-improves

**Weekly compute ROI check**: The COMPUTE_ALLOCATION prompt (prompt #9) runs weekly via the Agent SDK to assess whether compute spend is generating positive ROI. If not, the system recommends downgrading to cheaper models or fewer optimization runs.

## Files to Create
- `lib/economics.ts`
- `app/api/cron/trigger-weekly-report/route.ts`
- `app/api/cron/circuit-breaker/route.ts`
- `agent/tools/weekly-report.ts`
- `agent/tools/compute-allocation.ts`

## Vercel Cron Config (add to `vercel.json`)
```json
{ "path": "/api/cron/trigger-weekly-report", "schedule": "0 15 * * 1" },
{ "path": "/api/cron/circuit-breaker", "schedule": "0 */4 * * *" }
```

## Database Tables Used
- `transactions` (aggregate revenue/spend — including infra + compute types)
- `wallet` (current balance, mode, lifetime spend tracking)
- `wallet_daily_snapshots` (historical data for trends, incl. infra + compute)
- `compute_usage` (Claude API cost tracking for ROI analysis)
- `leads` (count for unit economics)
- `jobs` (count for unit economics)
- `ad_performance` (keyword performance)
- `spending_limits` (circuit breaker thresholds)
- `error_log` (error count for report)
- `audit_log` (store reports, log operations)

## API Integrations
- Claude API (WEEKLY_REPORT, COMPUTE_ALLOCATION — via Agent SDK)
- Twilio (send weekly SMS, circuit breaker alerts)
- Google Ads API (pause campaigns on circuit breaker trip)
- Supabase (read/write)

## Success Criteria
- [ ] Unit economics calculated correctly (cost per lead, ROAS, etc.)
- [ ] Weekly report sent to owner every Monday via Agent SDK
- [ ] SMS summary under 320 chars (2 segments)
- [ ] Detailed report stored in audit_log
- [ ] Circuit breaker: daily spend limit pauses campaigns
- [ ] Circuit breaker: weekly spend limit pauses campaigns
- [ ] Circuit breaker: monthly spend limit pauses campaigns
- [ ] Circuit breaker: negative ROAS alerts owner
- [ ] Circuit breaker: zero conversions for 3 days alerts owner
- [ ] Circuit breaker: rapid balance drop alerts owner
- [ ] Owner can resume after circuit breaker trip
- [ ] Self-funding loop operates without manual intervention

## Dependencies
- Phase 04 (payments — revenue must be flowing)
- Phase 05 (wallet — mode system must be working)
- Phase 06 (ads — spend data must be syncing, agent container deployed)
