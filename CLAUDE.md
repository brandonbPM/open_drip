# Drip — Self-Funding AI Lead Engine

## What This Is
An autonomous system that buys Google Ads for emergency plumbing, routes inbound calls to available plumbers via call forwarding, collects payment (20% commission), and reinvests revenue to buy more ads. The system manages its own wallet and adjusts spend based on balance.

**Initial market:** Kansas City

## Tech Stack
| Component       | Technology                | Role                                           |
|----------------|---------------------------|-------------------------------------------------|
| Webhooks/Crons | Vercel (Next.js)          | Twilio/Stripe webhooks, scheduled crons, API    |
| Optimization   | Fly.io (Agent SDK)        | Autonomous ad optimization, weekly reports       |
| Database       | Supabase (Postgres + RLS) | All persistent state                            |
| Voice/SMS      | Twilio                    | Call tracking, plumber communication            |
| Payments       | Stripe Connect            | Plumber charges, commission split               |
| Ads            | Google Ads API            | Campaign management, spend tracking             |
| AI             | Claude API (Sonnet + Opus)| SMS classification, ad optimization, compute self-investment |

## Key Conventions
- **Money is always stored in cents** (integer). $15.00 → 1500. No floats.
- **Phone numbers in E.164 format**: +18165551234
- **All timestamps in UTC** (Supabase `timestamptz`)
- **Enums are Postgres enums**, not application-level strings
- **Route handlers**: `app/api/{resource}/route.ts` (Next.js App Router)
- **Lib modules**: `lib/{service}.ts` — one file per external service or domain concern
- **Type definitions**: `types/database.ts` — Supabase-generated types
- **Cron jobs**: `vercel.json` defines schedules, route handlers execute logic
- **Agent tasks**: `agent/` directory — Agent SDK tools and autonomous loops
- **Claude model for routine tasks**: `claude-sonnet-4-20250514` (SMS classification, booking checks — always Sonnet)
- **Claude model for optimization**: Sonnet (DEAD/SURVIVAL/GROWTH daily) or `claude-opus-4-20250514` (GROWTH weekly, THRIVING primary) — model scales with wallet mode

## Four Wallet Modes
| Mode      | Balance Range   | Ad Spend | Compute                    | Behavior                                    |
|-----------|----------------|----------|----------------------------|---------------------------------------------|
| DEAD      | < $100         | $0/day   | None                       | Pause all ad spend, alert owner             |
| SURVIVAL  | $100 – $500    | $10/day  | Sonnet only (weekly)       | Minimal spend, proven keywords only         |
| GROWTH    | $500 – $1,500  | $30/day  | Sonnet daily, Opus weekly  | Normal operations, proven campaigns         |
| THRIVING  | $1,500+        | $50+/day | Opus 2x/day + weekly deep  | Increase budgets, experiment with new ads   |

Thresholds are env vars — tunable without code changes. Budget allocation priority: **Infra (Twilio + Stripe fees + platform) → Ads → Compute** (compute is discretionary, last funded).

## Architecture at a Glance
```
Google Ads → Inbound Call → Twilio → Vercel webhook → Select Plumber → <Dial> Forward Call
Plumber answers → Job "answered" → 30 min later: SMS "Did you book?" → YES = confirmed
Plumber doesn't answer → Try next plumber (up to 3 attempts) → All miss? → Voicemail
Confirmed → 24h later: SMS "DONE + total?" → Plumber replies DONE 450 → Stripe charge
Stripe commission (20%) → 75% Drip wallet / 25% owner → Wallet mode recalculated
Wallet funds → Google Ads spend (daily, mode-adjusted)

Deterministic flows (Vercel): webhooks, crons, SMS handling, payments
Autonomous flows (Agent SDK on Fly.io): ad optimization, weekly reports, compute allocation
```

## Loading Context for a Phase
Each phase file (`phases/00-foundation.md` through `phases/08-monitoring-guardrails.md`) is self-contained. To work on a phase, load:
1. This file (auto-loaded)
2. The phase file itself
3. Context files listed in the phase's `## Required Context` header

### Context Files
| File                        | Contains                                     |
|-----------------------------|----------------------------------------------|
| `context/schema.sql`       | Full Supabase schema (18 tables, all phases) |
| `context/patterns.md`      | TypeScript patterns, webhook security        |
| `context/claude-prompts.md`| 9 prompt templates for Claude API calls      |
| `context/env-vars.md`      | All environment variables by service         |

## Project Structure
```
drip/
├── CLAUDE.md              ← You are here (auto-loaded)
├── ARCHITECTURE.md        ← Full system design
├── DECISIONS.md           ← 15 architectural decisions
├── phases/                ← Phase implementation guides (00–08)
├── context/               ← Shared reference docs
│   ├── schema.sql         ← Complete database schema
│   ├── patterns.md        ← TypeScript + integration conventions
│   ├── claude-prompts.md  ← AI prompt templates
│   └── env-vars.md        ← Environment variable reference
├── app/                   ← Next.js App Router
│   ├── api/
│   │   ├── health/route.ts
│   │   ├── wallet/
│   │   │   ├── fund/route.ts
│   │   │   └── status/route.ts
│   │   ├── webhook/       ← Twilio + Stripe webhook handlers (Phase 01+)
│   │   └── cron/          ← Scheduled job handlers (Phase 02+)
│   ├── layout.tsx
│   └── page.tsx
├── lib/                   ← Shared modules (one per service/domain)
│   ├── audit.ts
│   ├── claude.ts
│   ├── env.ts
│   ├── errors.ts
│   ├── google-ads.ts
│   ├── sms.ts
│   ├── stripe.ts
│   ├── supabase.ts
│   ├── twilio.ts
│   ├── twiml.ts
│   └── wallet.ts
├── agent/                 ← Agent SDK (Fly.io) — ad optimization, reports
├── types/
│   └── database.ts        ← Supabase-generated types
├── supabase/
│   ├── migrations/        ← Database migration files
│   └── seed.sql
├── sql/                   ← Additional SQL files
├── vercel.json            ← Cron schedules + config
├── .env.example           ← Template for all env vars
└── README.md
```

## Quick Reference
- Commission rate: **20%** (configurable via env var)
- Commission split: **75% to Drip wallet / 25% to owner** (of the 20% commission; immediate, not batched)
- One Twilio number per market
- Plumber receives jobs via call forwarding. SMS used for booking confirmation, completion invoicing, and availability.
- Claude is **not** used for routing — only SMS classification (booking YES/NO, DONE + invoice, availability) and ad optimization
- Google Ads spend synced daily (polled, not real-time)
- Seed funding required to start ($2,500 recommended)
- **Budget allocation priority**: Infra (Twilio + Stripe fees + platform) → Ads → Compute (Claude API). Compute is discretionary — last funded, first cut.
- **Compute self-investment**: More profit → higher wallet mode → Opus model + more optimization runs → smarter ads → even more profit
