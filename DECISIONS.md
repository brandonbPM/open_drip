# Architectural Decisions

Decisions already made for Drip. These are not open for debate during implementation — they are constraints.

## 1. Hybrid Vercel + Agent SDK Architecture (Not Monolithic)
**Decision:** Deterministic business logic (webhooks, crons, SMS handling, payments) runs on Vercel as Next.js route handlers. Autonomous optimization (ad analysis, weekly reports, compute allocation) runs on Fly.io via the Agent SDK.
**Rationale:** Vercel excels at webhooks and crons — instant cold starts, auto-scaling, zero ops. Agent SDK excels at autonomous multi-step reasoning and tool use. Separating the two keeps deterministic flows fast and reliable while giving optimization tasks the flexibility of agent reasoning.
**Consequence:** Two deployment targets: Vercel for webhooks/crons/API, Fly.io for Agent container. Vercel triggers the Agent via HTTP POST with a shared secret. All shared state lives in Supabase.

## 2. Money Stored as Cents (Integers)
**Decision:** All monetary values are `integer` type representing cents. $15.00 = 1500.
**Rationale:** Eliminates floating-point rounding errors. Standard practice for financial systems.
**Consequence:** All API responses, database queries, and calculations use cents. Convert to dollars only at display time.

## 3. Single Twilio Number Per Market
**Decision:** One phone number per geographic market (e.g., one 816/913 number for Kansas City).
**Rationale:** Simplifies routing — all calls to that number are for that market. Local area code builds trust.
**Consequence:** Multi-market means buying additional numbers. Market is identified by the Twilio number that received the call.

## 4. Stripe Connect Direct Charges
**Decision:** Use Stripe Connect with direct charges. Platform fee (commission) taken at charge time.
**Rationale:** Money flows directly: plumber keeps 80%, 20% commission split: 75% Drip wallet, 25% owner. No need to hold funds.
**Consequence:** Each plumber must complete Stripe Connect onboarding. Commission is collected instantly, not batched.

## 5. Call Forwarding for Job Dispatch + Post-Call Booking Check
**Decision:** Plumbers receive jobs via call forwarding. After answering, a booking check SMS confirms the plumber actually took the job. SMS also used for completion invoicing and availability. No app, no portal.
**Rationale:** Call forwarding is faster and more natural for emergency plumbing. But answering a forwarded call doesn't guarantee the plumber booked the job — a post-call booking check (30 min later) confirms it explicitly.
**Consequence:** Job confirmation requires explicit SMS YES after call. Answering a call doesn't guarantee the plumber booked it. Three handler groups: (A) inbound call + forwarding webhooks, (B) booking check cron + SMS handler, (C) completion check cron + SMS handler. Claude classifies booking replies and DONE + amount invoices.

## 6. 20% Flat Commission
**Decision:** Drip takes 20% of every job's invoice amount as commission.
**Rationale:** Simple, transparent. Industry standard for lead gen is 10-30%. 20% is competitive.
**Consequence:** Revenue per job = invoice_amount × 0.20. Stored as `commission_rate` env var for tunability.

## 7. Four Wallet Modes
**Decision:** The system operates in one of four modes based on wallet balance: DEAD, SURVIVAL, GROWTH, THRIVING.
**Rationale:** Prevents the system from spending money it doesn't have. Graduated response is safer than a binary on/off.
**Consequence:** Every ad spend decision checks current wallet mode. Thresholds are env vars.

| Mode     | Threshold       |
|----------|----------------|
| DEAD     | < $100         |
| SURVIVAL | $100 – $500    |
| GROWTH   | $500 – $1,500  |
| THRIVING | $1,500+        |

## 8. 75/25 Commission Split — Immediate, Not Batched
**Decision:** When a payment is collected, Stripe processing fees (~2.9% + 30¢) are deducted first, then the net commission is split immediately: 75% to Drip's wallet for ad reinvestment, 25% to the owner as platform fee.
**Rationale:** Batching adds complexity and cash flow delay. Stripe Connect handles the split at charge time via application_fee (owner's 25% cut). Stripe fees come off the top before the split.
**Consequence:** The wallet balance updates with every successful payment (receiving 75% of net commission). No reconciliation jobs needed. Effective take rate is slightly less than 20% after Stripe fees.

## 9. Supabase Over Firebase
**Decision:** Supabase (Postgres) for all data storage.
**Rationale:** Real SQL with joins, transactions, and enums. Row-Level Security for future multi-tenancy. Better fit for relational data (leads, jobs, plumbers, transactions).
**Consequence:** All queries are standard SQL. Schema is enforced at the database level.

## 10. Claude for All AI Tasks
**Decision:** Use Anthropic's Claude API for all AI tasks (routing, classification, ad copy, reports).
**Rationale:** Single vendor simplifies integration. Claude excels at structured reasoning and following instructions.
**Consequence:** `claude-sonnet-4-20250514` for high-frequency tasks (routing, SMS classification). Opus reserved for complex analysis only if needed.

## 11. Google Ads Polled Daily (Not Real-Time)
**Decision:** Sync Google Ads spend and performance data once per day, not in real-time.
**Rationale:** Google Ads data has inherent reporting delay (up to 3 hours). Daily sync is sufficient for budget decisions.
**Consequence:** Wallet balance reflects ad spend with up to 24-hour lag. Acceptable for daily budget mode.

## 12. Seed Funding Required
**Decision:** The system requires an initial cash injection (seed) to start buying ads.
**Rationale:** The self-funding loop needs revenue to exist, which requires leads, which requires ads, which requires money. Bootstrap problem.
**Consequence:** Owner deposits seed funds into the wallet before launch. Recommended: $2,500 to start in THRIVING mode.

## 13. Vercel + Fly.io (Not Monolithic)
**Decision:** Use Vercel for webhook/cron hosting and Fly.io for the Agent SDK container, instead of a single monolithic deployment.
**Rationale:** Vercel provides zero-ops webhook hosting with instant cold starts, auto-scaling, and built-in cron scheduling. Fly.io provides persistent containers for long-running agent tasks. Each platform is used for what it does best.
**Consequence:** Two deployment targets with Supabase as shared state. Vercel handles all inbound webhooks and scheduled jobs. Agent container handles autonomous optimization. Communication between them is via HTTP POST with shared secret.

## 14. Three-Bucket Budget Allocation (Infra → Ads → Compute)
**Decision:** Revenue is allocated in strict priority order: infrastructure costs first, then ad spend, then compute self-investment. Infra is non-negotiable, ads are the growth engine, compute is discretionary.
**Rationale:** The system must cover its own operating costs (Twilio, Vercel, Supabase, Stripe processing fees) before spending on growth. Ads are the revenue generator. Compute self-investment (Opus over Sonnet, more optimization runs) is the last thing funded and first thing cut — it only happens when the system can genuinely afford it.
**Consequence:** Daily budget formula becomes: `infra_reserve` deducted first, then `ads_budget` constrained by mode + limits, then `compute_budget` gets whatever is left (up to a mode-dependent cap). Three new transaction types (`infra_twilio`, `infra_platform`, `compute_spend`) keep each bucket independently queryable.

## 15. Compute Self-Investment Tied to Wallet Mode
**Decision:** The Claude model used for optimization and the number of optimization runs scale with wallet mode. DEAD/SURVIVAL = Sonnet only (minimal). GROWTH = Sonnet daily + Opus weekly. THRIVING = Opus primary with 2x daily runs.
**Rationale:** More profit should yield smarter optimization, creating a virtuous cycle: more revenue → better AI → smarter ads → even more revenue. But compute is expensive, so it's the first thing cut when money is tight.
**Consequence:** No separate `compute_tier` column needed — compute behavior is derived from wallet mode (1:1 mapping). Model selection and optimization frequency are env-var driven for tunability.
