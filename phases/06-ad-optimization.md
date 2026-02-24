# Phase 06: Ad Optimization

## Required Context
- `context/schema.sql` — ad_campaigns, ad_performance, wallet, spending_limits tables
- `context/patterns.md` — TypeScript conventions, Claude API calls
- `context/claude-prompts.md` — GENERATE_AD_COPY, OPTIMIZE_ADS prompts
- `context/env-vars.md` — Google Ads variables, daily spend variables

## Goal
Integrate Google Ads API to manage Kansas City emergency plumber campaigns, sync daily performance data, and use the Agent SDK to autonomously optimize ad spend based on wallet mode.

## Requirements

### 1. Initial Campaign Setup
Create route handler: `app/api/ads/setup/route.ts`
- **Method**: POST (manual trigger, run once for initial setup)
- **Steps**:
  1. Create Google Ads campaign: "kc-emergency-plumber" via `lib/google-ads.ts`
  2. Create ad group: "emergency-general"
  3. Add initial keywords:
     - `emergency plumber kansas city` (exact match)
     - `24 hour plumber kansas city` (exact match)
     - `emergency plumbing kansas city` (phrase match)
     - `plumber near me kansas city` (broad match)
     - `burst pipe plumber KC` (exact match)
     - `water heater repair kansas city` (exact match)
  4. Generate initial ad copy with GENERATE_AD_COPY prompt via Agent SDK
  5. Set daily budget based on current wallet mode
  6. Log campaign to `ad_campaigns` table
  7. Log to audit_log

### 2. Daily Ad Spend Sync Cron
Create route handler: `app/api/cron/ad-sync/route.ts`
- **Method**: GET (Vercel cron)
- **Schedule**: `0 6 * * *` (daily at 06:00 UTC — after Google Ads data finalizes)
- **Steps**:
  1. **verifyCronSecret**
  2. **hardGate**: Query wallet mode via `lib/wallet.ts`. If mode = 'dead' OR forced_mode = 'dead', exit immediately — do NOT proceed to process spend.
  3. **fetchGoogleAdsData**: Query Google Ads API via `lib/google-ads.ts` for yesterday's metrics per campaign (impressions, clicks, cost, conversions)
  4. **storePerformance**: Insert into `ad_performance` table
  5. **updateWalletBalance**: Atomic call via `lib/wallet.ts`:
     ```typescript
     const result = await updateWalletBalance(
       marketId,
       -costCents,              // negative = money out
       'ad_spend',
       `Google Ads spend for ${date}`
     );
     ```
  6. **handleModeChange**: If `mode_changed`, handle transition (Phase 05 logic)
  7. **logAudit**

### 3. Agent SDK: Ad Optimization Task
Deploy Agent SDK container on Fly.io: `agent/`

Create agent tool: `agent/tools/optimize-ads.ts`
- **Triggered by**: Vercel cron `app/api/cron/trigger-optimization/route.ts` (daily at 07:00 UTC; second run at 19:00 UTC when THRIVING)
- **Steps**:
  1. **hardGate**: Query wallet mode. If 'dead' or forced_mode = 'dead', exit immediately.
  2. **checkComputeBudget**: Query today's compute spend from `compute_usage`. If `spent_today >= COMPUTE_CAP_{MODE}_CENTS`, skip optimization.
  3. **selectModel**: Pick Sonnet or Opus based on mode (see `context/patterns.md` — Model Selection)
  4. **fetchRecentPerformance**: Last 7 days of ad_performance data
  5. **fetchSpendingLimits**: Get limits from spending_limits table
  6. **analyzeWithClaude**: Use OPTIMIZE_ADS prompt with selected model. Pass wallet mode, performance data, current budget, `compute_budget_remaining_cents`.
  7. **logComputeUsage**: Insert into `compute_usage` table with token counts and cost
  8. **applyRecommendations**: Based on Claude's response:
     - Pause underperforming keywords
     - Adjust bids on performers
     - Update daily budget (within spending_limits)
     - Add new test keywords (GROWTH/THRIVING only, within experiment caps)
  9. **updateCampaigns**: Apply changes via Google Ads API
  10. **logChanges**: Log all changes to audit_log

**Second daily run (THRIVING only):** At 19:00 UTC, re-run optimization if `OPTIMIZATION_RUNS_THRIVING >= 2` and compute budget permits.

### 4. Optimization Trigger Cron
Create route handler: `app/api/cron/trigger-optimization/route.ts`
- **Method**: GET (Vercel cron)
- **Schedule**: `0 7 * * *` (daily at 07:00 UTC — after ad sync)
- **Steps**:
  1. **verifyCronSecret**
  2. **hardGate**: Check wallet mode. Skip if DEAD.
  3. **triggerAgent**: POST to `{AGENT_URL}/optimize` with `AGENT_TRIGGER_SECRET`
  4. Log trigger to audit_log

### 5. Budget Control by Wallet Mode (Three-Bucket)
Daily budget uses three-bucket allocation (see Phase 05, Section 5):

```
daily_available = wallet.balance / 3

-- 1. Infrastructure (always covered first)
infra_reserve = DAILY_INFRA_FIXED_CENTS + estimated_variable_infra

-- 2. Ads (growth engine, second priority)
ads_budget = MIN(
  mode_daily_budget,                    -- DAILY_SPEND_{MODE} env var
  spending_limits.daily_max,            -- from spending_limits table
  daily_available - infra_reserve       -- what's left after infra
)

-- 3. Compute (discretionary, last funded)
compute_budget = MIN(
  daily_available - infra_reserve - ads_budget,
  COMPUTE_CAP_{MODE}_CENTS              -- 0 for DEAD/SURVIVAL
)
```

### 6. Campaign Pause/Resume (Declarative/Idempotent)
When wallet mode changes (from Phase 05's mode transition logic), set campaign budgets to absolute values — not relative changes. Running twice produces the same result.

- **DEAD**: `SET daily_budget = 0` on all campaigns (pause). Compute budget = 0.
- **SURVIVAL**: `SET daily_budget = DAILY_SPEND_SURVIVAL` on proven campaigns. Experimental keywords paused.
- **GROWTH**: `SET daily_budget = DAILY_SPEND_GROWTH` on all campaigns.
- **THRIVING**: `SET daily_budget = DAILY_SPEND_THRIVING` on all campaigns. Enable experimental keywords.

### 7. Compute-Driven Behaviors

| Mode     | Model                           | Opt Runs/Day | Ad Experiments/Week | Keyword Tests/Week |
|----------|--------------------------------|-------------|--------------------|--------------------|
| DEAD     | None                           | 0           | 0                  | 0                  |
| SURVIVAL | Sonnet (weekly only)           | 0           | 0                  | 0                  |
| GROWTH   | Sonnet daily, Opus weekly      | 1           | 1–2                | 1                  |
| THRIVING | Opus 2x/day + weekly deep      | 2           | 3–5                | 2–3                |

All values are configurable via env vars (`OPTIMIZATION_RUNS_{MODE}`, `AD_EXPERIMENTS_{MODE}`, `KEYWORD_EXPERIMENTS_{MODE}`).

## Files to Create
- `app/api/ads/setup/route.ts`
- `app/api/cron/ad-sync/route.ts`
- `app/api/cron/trigger-optimization/route.ts`
- `agent/index.ts` — Agent SDK entry point
- `agent/tools/optimize-ads.ts` — Optimization tool
- `agent/tools/generate-ad-copy.ts` — Ad copy generation tool
- `agent/Dockerfile` — Fly.io deployment

## Vercel Cron Config (add to `vercel.json`)
```json
{ "path": "/api/cron/ad-sync", "schedule": "0 6 * * *" },
{ "path": "/api/cron/trigger-optimization", "schedule": "0 7 * * *" }
```

## Database Tables Used
- `ad_campaigns` (manage campaigns)
- `ad_performance` (store daily metrics)
- `wallet` (read balance/mode, update after spend)
- `wallet_events` (triggered by mode changes from spend)
- `transactions` (log ad spend + compute spend)
- `compute_usage` (track Claude API costs per call)
- `spending_limits` (read caps)
- `audit_log` (log all operations)
- `error_log` (log API errors)

## API Integrations
- Google Ads API (campaign management, reporting)
- Claude API (GENERATE_AD_COPY, OPTIMIZE_ADS — via Agent SDK)
- Supabase (read/write)

## Success Criteria
- [ ] Google Ads campaign created for Kansas City market
- [ ] Initial keywords and ad copy deployed
- [ ] Daily spend synced from Google Ads to transactions table
- [ ] Wallet balance deducted by daily ad spend
- [ ] Agent SDK analyzes performance and recommends optimizations
- [ ] Budget respects wallet mode limits
- [ ] Budget respects spending_limits table caps
- [ ] Campaigns paused when wallet enters DEAD mode
- [ ] Campaigns resumed when wallet exits DEAD mode
- [ ] Ad performance data stored for trending/analysis
- [ ] New keywords tested only in GROWTH/THRIVING modes
- [ ] Agent container deployed on Fly.io

## Dependencies
- Phase 00 (database + Vercel setup)
- Phase 05 (wallet management — mode determines budget)
