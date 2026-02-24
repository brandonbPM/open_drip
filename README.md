# Drip — Self-Funding AI Lead Engine

An autonomous system that buys Google Ads for emergency plumbing, routes inbound calls to available plumbers via call forwarding, collects payment (20% commission), and reinvests revenue to buy more ads. The system manages its own wallet and adjusts spend based on balance.

**Initial market:** Kansas City

## How It Works

```
Google Ads → Inbound Call → Twilio → Vercel webhook → Select Plumber → <Dial> Forward Call
Plumber answers → 30 min later: "Did you book?" → YES = confirmed
Plumber doesn't answer → Try next (up to 3x) → All miss? → Voicemail
Confirmed → 24h later: "DONE + total?" → DONE 450 → Stripe charge
Stripe commission (20%) → 75% Drip wallet / 25% owner → Wallet mode recalculated
Wallet funds → Google Ads spend (daily, mode-adjusted)
```

1. **Google Ads** run for emergency plumbing keywords in Kansas City
2. **Customer calls** the Twilio tracking number from the ad
3. **Vercel webhook** receives the call and selects the best available plumber (highest acceptance rate)
4. **Call is forwarded** directly to the plumber via Twilio `<Dial>`
5. **If plumber answers** → job status is `answered`, booking check scheduled
6. **If plumber doesn't answer** → call is forwarded to the next available plumber (up to 3 attempts); all miss → voicemail recorded
7. **30 min later**: SMS asks plumber "Did you book job #X? Reply YES or NO"
8. **YES** → job `confirmed`; **NO** → `job_lost`, move on
9. **24h after confirmed**: SMS asks "Is job done? Reply DONE and the total (e.g. DONE 450)"
10. **Stripe Connect** charges the plumber's account — 20% commission (75% to Drip wallet, 25% to owner), 80% to plumber
11. Drip's wallet balance updates and the **wallet mode** adjusts ad spend accordingly
12. Cycle repeats — the system funds its own growth

## Tech Stack

| Component | Technology | Role |
|-----------|-----------|------|
| Webhooks/Crons | Vercel (Next.js) | Twilio/Stripe webhooks, scheduled crons, API |
| Optimization | Fly.io (Agent SDK) | Autonomous ad optimization, weekly reports |
| Database | Supabase (Postgres + RLS) | All persistent state |
| Voice/SMS | Twilio | Call tracking, plumber communication |
| Payments | Stripe Connect | Plumber charges, commission split |
| Ads | Google Ads API | Campaign management, spend tracking |
| AI | Claude API (Sonnet + Opus) | SMS classification, ad optimization, compute self-investment |

## Conventions

- **Money in cents** (integer) — `$15.00` = `1500`. No floats.
- **Phone numbers in E.164** — `+18165551234`
- **All timestamps in UTC** — Postgres `timestamptz`
- **Enums are Postgres enums** — not application-level strings
- **Route handlers**: `app/api/{resource}/route.ts` (Next.js App Router)
- **Lib modules**: `lib/{service}.ts` — one file per external service

## Wallet Modes

The system self-regulates spending based on its wallet balance, allocating funds across three buckets in priority order: **Infrastructure → Ads → Compute**.

| Mode | Balance | Ad Spend | Compute | Behavior |
|------|---------|----------|---------|----------|
| DEAD | < $100 | $0/day | None | Pause all campaigns, alert owner |
| SURVIVAL | $100 – $500 | $10/day | Sonnet (weekly) | Proven keywords only, no experiments |
| GROWTH | $500 – $1,500 | $30/day | Sonnet daily, Opus weekly | Normal operations, expand cautiously |
| THRIVING | $1,500+ | $50+/day | Opus 2x/day | Max budget, test new keywords/copy |

Infrastructure costs (Twilio, Vercel, Supabase) are always covered first. Ad spend is the growth engine (second priority). Compute self-investment — using smarter AI models for optimization — is discretionary: last funded when profitable, first cut when money is tight. This creates a virtuous cycle: more revenue → higher wallet mode → Opus optimization → smarter ads → even more revenue.

Daily budget allocation formula:

```
daily_available  = balance / 3
infra_reserve    = fixed_daily + variable (Twilio per-call/SMS costs)
ads_budget       = MIN(mode_budget, spending_limit, daily_available - infra_reserve)
compute_budget   = MIN(remaining, mode_compute_cap)
```

Infrastructure is deducted first (non-negotiable), then ads are constrained by wallet mode and spending limits, then compute gets whatever is left up to a mode-dependent cap.

Thresholds and per-mode budgets are configurable via environment variables.

## Lead Lifecycle

```
new → contacted → accepted → completed → invoiced → paid
               → declined (→ re-routed as new)
               → no_response (→ re-routed or expired)
                                          → disputed
```

## Database

18 tables in Supabase, all created in Phase 00. Grouped by domain:

| Domain | Tables | Description |
|--------|--------|-------------|
| **Core** | `markets`, `plumbers`, `leads`, `call_logs`, `jobs`, `job_events` | Markets, plumber roster, leads from inbound calls, call records, jobs, and call forwarding events |
| **Communication** | `sms_messages` | All SMS messages with Claude classification and confidence scores |
| **Financial** | `transactions`, `wallet`, `wallet_events`, `wallet_daily_snapshots` | Money movements, per-market wallet balance/mode, mode change log, daily snapshots |
| **Ads** | `ad_campaigns`, `ad_performance` | Google Ads campaigns and daily performance metrics |
| **Compute** | `compute_usage` | Every Claude API call with token counts and cost |
| **System** | `error_log`, `audit_log`, `spending_limits`, `health_checks` | Error tracking, audit trail, per-market spend guardrails, service health |

RLS is enabled on all tables. The Vercel app and Agent container access via secret key (bypasses RLS). See [context/schema.sql](context/schema.sql) for full definitions.

## Scheduled Jobs

| Job | Schedule | Phase |
|-----|----------|-------|
| Booking check | Every 5 min (polls for jobs needing check) | 02 |
| Stale booking check | Every hour | 02 |
| Completion check | Every 4 hours | 03 |
| Daily ad spend sync | Daily at 06:00 UTC | 06 |
| Ad optimization (Agent) | Daily at 07:00 UTC | 06 |
| Wallet daily snapshot | Daily at 23:59 UTC | 05 |
| Weekly owner report (Agent) | Monday 15:00 UTC | 07 |
| Circuit breaker check | Every 4 hours | 07 |
| Health check | Every 15 min | 08 |
| Data cleanup | Weekly (Sunday 04:00 UTC) | 08 |

## Environment Variables

All variables are set in the Vercel dashboard (and Fly.io for agent container). Categories:

- **Supabase** — URL, secret key, publishable key
- **Twilio** — Account SID, auth token, phone number
- **Stripe** — Secret key, publishable key, webhook secret
- **Google Ads** — OAuth2 credentials, developer token, customer ID
- **Claude API** — Anthropic API key
- **Vercel** — Deployment URL, cron secret
- **Agent Container** — Agent URL, trigger secret

### Application Config (operator-tunable)

| Variable | Description | Default |
|----------|-------------|---------|
| `COMMISSION_RATE` | Commission percentage as decimal | `0.20` |
| `WALLET_SHARE_RATE` | % of commission that goes to Drip wallet | `0.75` |
| `WALLET_THRESHOLD_DEAD` | Balance below this = DEAD mode (cents) | `10000` |
| `WALLET_THRESHOLD_SURVIVAL` | Balance below this = SURVIVAL mode (cents) | `50000` |
| `WALLET_THRESHOLD_GROWTH` | Balance below this = GROWTH mode (cents) | `150000` |
| `DAILY_SPEND_SURVIVAL` | Daily ad budget in SURVIVAL mode (cents) | `1000` |
| `DAILY_SPEND_GROWTH` | Daily ad budget in GROWTH mode (cents) | `3000` |
| `DAILY_SPEND_THRIVING` | Daily ad budget in THRIVING mode (cents) | `5000` |
| `OWNER_PHONE` | Owner's phone for alerts (E.164) | — |
| `DIAL_TIMEOUT_SECONDS` | Ring time before treating as missed | `30` |
| `BOOKING_CHECK_DELAY_MINUTES` | Delay before booking check SMS | `30` |

See [context/env-vars.md](context/env-vars.md) for the complete reference.

## Error Handling

- Every route handler uses try/catch + `logError()` from `lib/errors.ts`
- **Critical errors** (payment failures, DEAD mode transition, all health checks failing) trigger an **owner SMS alert**
- **Non-critical errors** (SMS classification confidence < 0.7, Google Ads API rate limits, single health check degraded) are logged but do not alert
- All errors are written to the `error_log` table with source, error type, and input data for debugging

See [context/patterns.md](context/patterns.md) for full conventions and error handling patterns.

## Project Structure

```
drip/
├── CLAUDE.md              ← AI assistant context (auto-loaded)
├── ARCHITECTURE.md        ← Full system design + data flow diagrams
├── DECISIONS.md           ← 15 architectural decisions
├── phases/                ← Phase implementation guides (00–08)
│   ├── 00-foundation.md
│   ├── 01-call-tracking.md
│   ├── 02-lead-routing.md
│   ├── 03-job-confirmation.md
│   ├── 04-payment-collection.md
│   ├── 05-agent-wallet.md
│   ├── 06-ad-optimization.md
│   ├── 07-self-funding-loop.md
│   └── 08-monitoring-guardrails.md
├── context/               ← Shared reference docs
│   ├── schema.sql         ← Complete Supabase schema (18 tables)
│   ├── patterns.md        ← TypeScript + integration conventions
│   ├── claude-prompts.md  ← AI prompt templates
│   └── env-vars.md        ← Environment variable reference
├── app/                   ← Next.js App Router
│   ├── api/               ← Route handlers (webhooks, crons, API)
│   ├── layout.tsx
│   └── page.tsx
├── lib/                   ← Shared modules (one per service/domain)
├── agent/                 ← Agent SDK (Fly.io) — optimization + reports
├── types/                 ← TypeScript type definitions
├── supabase/              ← Migrations + seed data
├── sql/                   ← Additional SQL files
├── vercel.json            ← Cron schedules + deployment config
└── README.md              ← You are here
```

## Implementation Phases

| # | Phase | Description |
|---|-------|-------------|
| 00 | Foundation | Supabase schema, Next.js + Vercel setup, lib modules |
| 01 | Call Tracking | Twilio webhook route handlers + call forwarding pipeline |
| 02 | Booking Check | SMS webhook + booking-check/stale-booking crons |
| 03 | Completion + Invoice | Completion-check cron + SMS completion handler |
| 04 | Payment Collection | Stripe webhook route handler + payment logic |
| 05 | Agent Wallet | Wallet lib + daily-snapshot cron |
| 06 | Ad Optimization | Agent SDK tools + optimize/sync crons |
| 07 | Self-Funding Loop | Agent weekly-report + circuit-breaker + compute-allocation |
| 08 | Monitoring & Guardrails | Health-check cron + data-cleanup cron + owner commands |

## Key Design Decisions

- **Hybrid architecture** — deterministic flows on Vercel (webhooks, crons), autonomous optimization on Fly.io (Agent SDK)
- **Money in cents** — all monetary values are integers (e.g., $15.00 = 1500)
- **Call forwarding + booking check** — plumber answers the call directly, then confirms booking via SMS; DONE + amount for invoicing
- **Immediate commission split** — 75% of commission to Drip wallet / 25% to owner at charge time, no batching
- **Daily ad sync** — Google Ads data polled once per day (not real-time)
- **Single Twilio number per market** — local area code for trust
- **Seed funding required** — $2,500 recommended to start in THRIVING mode

See [DECISIONS.md](DECISIONS.md) for the full list of 15 architectural decisions.

## Getting Started

**Seed funding is required.** The self-funding loop has a bootstrap problem: ads need money, money needs revenue, revenue needs leads, leads need ads. The owner must deposit initial funds into the wallet before launch. $2,500 is recommended to start in THRIVING mode ($50+/day ads with Opus optimization). Under $100 puts the system in DEAD mode (no ad spend). $100-$500 is SURVIVAL mode (minimal $10/day spend, proven keywords only).

1. Clone the repo and run `npm install`
2. Review [ARCHITECTURE.md](ARCHITECTURE.md) for the full system design
3. Set environment variables in Vercel dashboard (see [context/env-vars.md](context/env-vars.md))
4. Deploy the schema: `npx supabase db push` (migrations in `supabase/migrations/`)
5. Deploy to Vercel: `vercel --prod`
6. Deposit seed funds via `/api/wallet/fund` ($2,500 recommended)
7. Deploy Agent container to Fly.io (Phase 06)
8. Work through each phase sequentially starting with [phases/01-call-tracking.md](phases/01-call-tracking.md)
