# Drip Architecture

## System Data Flow

```
┌─────────────┐     ┌─────────┐     ┌──────────┐     ┌──────────┐
│ Google Ads   │────▶│ Customer │────▶│  Twilio   │────▶│  Vercel  │
│ (KC market)  │     │  sees ad │     │ (inbound  │     │ (webhook │
│              │     │  & calls │     │  call)    │     │  handler)│
└─────────────┘     └─────────┘     └──────────┘     └────┬─────┘
                                                          │
                                         ┌────────────────┘
                                         ▼
                                    ┌──────────┐     ┌──────────┐
                                    │  Vercel   │────▶│ Supabase │
                                    │ (select   │     │ (log lead│
                                    │  plumber, │     │  + call  │
                                    │  create   │     │  + job)  │
                                    │  job)     │     └──────────┘
                                    └────┬─────┘
                                         │
                                         ▼
                                    ┌──────────┐
                                    │  Twilio   │──── Forward call
                                    │ (<Dial>   │     to best available
                                    │  TwiML)   │     plumber
                                    └────┬─────┘
                                         │
                                         ▼
                              ┌─────────────────────┐
                              │  Plumber answers?    │
                              │  YES → Job answered  │
                              │  NO  → Try next      │
                              │        (up to 3x)    │
                              │  ALL MISS → Voicemail│
                              └────────┬────────────┘
                                       │
                                       ▼
                              ┌─────────────────────┐
                              │  Booking Check (30m) │
                              │  SMS: "Did you book?"│
                              │  YES → confirmed     │
                              │  NO  → job_lost      │
                              └────────┬────────────┘
                                       │
                                       ▼
                              ┌─────────────────────┐
                              │  Completion (24-48h) │
                              │  SMS: "DONE + total" │
                              │  → invoiced          │
                              └────────┬────────────┘
                                       │
                                       ▼
                                  ┌──────────┐     ┌──────────┐
                                  │  Stripe   │────▶│ Supabase │
                                  │ Connect   │     │ (log txn │
                                  │ (charge   │     │  update  │
                                  │  plumber) │     │  wallet) │
                                  └────┬─────┘     └──────────┘
                                       │
                                       ▼
                              ┌─────────────────────┐
                              │  Commission Split    │
                              │  75% of commission   │
                              │    → Drip Wallet     │
                              │  25% → Owner         │
                              └────────┬────────────┘
                                       │
                                       ▼
                                  ┌──────────┐
                                  │  Wallet   │──── Mode recalculated
                                  │  Balance  │     (DEAD/SURVIVAL/
                                  │  Updated  │      GROWTH/THRIVING)
                                  └────┬─────┘
                                       │
                                       ▼
                              ┌─────────────────────┐
                              │  Daily Ad Spend      │
                              │  Adjusted by wallet  │
                              │  mode                │
                              └─────────────────────┘
                                       │
                                       ▼
                              (Loop back to Google Ads)
```

## Hybrid Architecture

Drip uses a **two-tier architecture** that separates deterministic flows from autonomous optimization:

### Tier 1: Vercel (Next.js) — Deterministic Flows
- Receives all webhooks (Twilio calls, SMS, Stripe events)
- Runs scheduled cron jobs (booking checks, ad sync, health checks)
- Executes multi-step deterministic logic (route → SMS → classify → charge)
- Makes direct API calls (Claude for SMS classification, Supabase, Twilio, Stripe)
- All route handlers in `app/api/` — fast, stateless, serverless

### Tier 2: Fly.io (Agent SDK) — Autonomous Optimization
- Long-running Agent SDK container for complex, multi-step optimization
- Ad performance analysis and optimization (OPTIMIZE_ADS, GENERATE_AD_COPY prompts)
- Weekly owner reports (WEEKLY_REPORT prompt)
- Compute allocation self-assessment (COMPUTE_ALLOCATION prompt)
- Triggered by Vercel crons via HTTP POST with `AGENT_TRIGGER_SECRET`
- Has full access to Supabase and Google Ads API

### Why Two Tiers?
- **Vercel** excels at webhooks and crons: instant cold starts, auto-scaling, zero ops
- **Agent SDK** excels at autonomous multi-step reasoning: tool use loops, long-running analysis
- Deterministic flows (call routing, SMS classification, payment) don't need agent autonomy
- Optimization flows benefit from agent reasoning and tool selection

## Component Responsibilities

### Vercel (Webhooks + Crons)
- Receives all inbound webhooks (Twilio calls/SMS, Stripe events)
- Runs all scheduled crons (booking checks, ad sync, health checks, snapshots)
- SMS classification via direct Claude API calls (`lib/claude.ts`)
- Payment processing via Stripe Connect (`lib/stripe.ts`, `lib/payments.ts`)
- Wallet balance updates via Supabase RPC (`lib/wallet.ts`)
- Triggers Agent container for optimization tasks

### Fly.io Agent (Autonomous Optimization)
- Daily ad optimization (analyze performance → recommend changes → apply via Google Ads API)
- Weekly owner reports (aggregate data → generate report → send SMS)
- Compute allocation self-assessment (evaluate ROI of AI spend)
- Ad copy generation (create new headlines/descriptions based on performance)

### Supabase (Database + Auth)
- Stores all persistent state (leads, jobs, plumbers, transactions, wallet)
- Row-Level Security for future multi-market isolation
- Service role access from Vercel and Agent (bypasses RLS for backend operations)
- Postgres enums enforce valid states
- RPC functions for atomic operations (`update_wallet_balance`, `select_next_plumber`, etc.)

### Twilio (Voice + SMS)
- One number per market (Kansas City: 816 or 913 area code)
- Inbound calls trigger webhook to Vercel
- Call forwarding via `<Dial>` TwiML with action callback for outcome tracking
- Inbound SMS trigger webhook to Vercel
- Outbound SMS for invoicing and alerts only

### Stripe Connect (Payments)
- Direct charges to plumber's connected account
- Platform fee (20% commission) taken at charge time
- Webhook events (payment success/failure) → Vercel

### Google Ads API
- Campaign/ad group/keyword management
- Daily spend and performance data polled by Vercel cron
- Budget adjustments based on wallet mode (applied by Agent or mode transition handler)
- Initial market: Kansas City emergency plumbing keywords

### Claude API (AI)
- **Via Vercel (direct SDK)**: SMS classification (booking confirmation, completion invoices, availability toggling), booking check and invoice request SMS generation
- **Via Agent SDK**: Ad copy generation, performance analysis and optimization suggestions, weekly owner reports, compute allocation self-assessment
- Compute self-investment: in GROWTH/THRIVING, uses Opus for deeper optimization. All API calls tracked in `compute_usage` table with token counts and cost.

## Lead State Machine

```
new → contacted → accepted → completed → invoiced → paid
                → declined (→ re-routed as new)
                → no_response (→ re-routed or expired)
                                           → disputed
```

| Status      | Meaning                                      |
|-------------|----------------------------------------------|
| new         | Call received, not yet routed                 |
| contacted   | Call answered by plumber, awaiting booking check |
| accepted    | Plumber confirmed booking via SMS             |
| declined    | Plumber declined, lead may be re-routed       |
| no_response | Call unanswered after all forwarding attempts |
| completed   | Job done, awaiting invoice amount             |
| invoiced    | Invoice amount received, payment pending      |
| paid        | Commission collected, revenue split complete  |
| disputed    | Payment disputed or issue raised              |

## Job State Machine

```
pending → answered → confirmed → invoiced → paid
       → cancelled                         → disputed
       → no_reply
```

| Status    | Meaning                                           |
|-----------|---------------------------------------------------|
| pending   | Call forwarded to plumber, not yet answered        |
| answered  | Plumber answered the call, awaiting booking check  |
| confirmed | Plumber confirmed booking via SMS (YES reply)      |
| invoiced  | DONE + amount received, commission calculated      |
| paid      | Stripe charge complete, revenue split done         |
| cancelled | Missed call OR plumber said NO to booking          |
| no_reply  | Plumber never responded to booking check SMS       |
| disputed  | Payment or service dispute                         |

## Wallet Modes

| Mode     | Balance         | Ad Spend    | Infra        | Compute                    | Behavior                              |
|----------|----------------|-------------|--------------|----------------------------|---------------------------------------|
| DEAD     | < $100         | $0/day      | Covered      | $0 (none)                  | Pause campaigns, alert owner          |
| SURVIVAL | $100 – $500    | $10/day     | Covered      | Sonnet only (weekly)       | Proven keywords only, no experiments  |
| GROWTH   | $500 – $1,500  | $30/day     | Covered      | Sonnet daily, Opus weekly  | Normal operations, expand cautiously  |
| THRIVING | $1,500+        | $50+/day    | Covered      | Opus 2x/day + weekly deep  | Max budget, test new keywords/copy    |

Budget allocation priority: **Infrastructure → Ads → Compute**. Infra is non-negotiable, ads are the growth engine, compute self-investment is discretionary (last funded, first cut).

Mode transitions are logged in `wallet_events`. Daily snapshots stored in `wallet_daily_snapshots`.

## Webhook Integration Table

| Source       | Event              | Route Handler Path                        | Phase |
|--------------|--------------------|-------------------------------------------|-------|
| Twilio       | Inbound call       | `/api/webhook/twilio/voice`               | 01    |
| Twilio       | Dial status        | `/api/webhook/twilio/dial-status`         | 01    |
| Twilio       | Voicemail recording| `/api/webhook/twilio/voicemail`           | 01    |
| Twilio       | Inbound SMS        | `/api/webhook/twilio/sms`                 | 02    |
| Twilio       | Call status update  | `/api/webhook/twilio/status`             | 01    |
| Stripe       | Payment succeeded  | `/api/webhook/stripe/payment`             | 04    |
| Stripe       | Payment failed     | `/api/webhook/stripe/payment`             | 04    |
| Stripe       | Account updated    | `/api/webhook/stripe/account`             | 04    |

## Scheduled Jobs (Vercel Crons)

| Job                    | Cron Schedule          | Route Path                          | Phase |
|------------------------|------------------------|-------------------------------------|-------|
| Booking check          | `*/5 * * * *`          | `/api/cron/booking-check`           | 02    |
| Stale booking check    | `0 * * * *`            | `/api/cron/stale-booking-check`     | 02    |
| Completion check       | `0 */4 * * *`          | `/api/cron/completion-check`        | 03    |
| Daily ad sync          | `0 6 * * *`            | `/api/cron/ad-sync`                 | 06    |
| Trigger optimization   | `0 7 * * *`            | `/api/cron/trigger-optimization`    | 06    |
| Daily snapshot         | `59 23 * * *`          | `/api/cron/daily-snapshot`          | 05    |
| Weekly report trigger  | `0 15 * * 1`           | `/api/cron/trigger-weekly-report`   | 07    |
| Circuit breaker        | `0 */4 * * *`          | `/api/cron/circuit-breaker`         | 07    |
| Health check           | `*/15 * * * *`         | `/api/cron/health-check`            | 08    |
| Data cleanup           | `0 4 * * 0`            | `/api/cron/data-cleanup`            | 08    |
