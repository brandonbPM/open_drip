# Phase 00: Foundation

## Required Context
- `context/schema.sql` — Full database schema
- `context/patterns.md` — TypeScript conventions
- `context/env-vars.md` — Environment variables

## Goal
Set up the Supabase database, Next.js project on Vercel, and Agent SDK container on Fly.io. Create a health check endpoint and seed funding endpoint to verify all services are reachable.

## Status: Complete

Phase 0 scaffold has been built. The following is a record of what was implemented.

## What Was Built

### 1. Supabase Setup
- Supabase project created with all migrations in `supabase/migrations/`
- Full schema: 18 tables, enums, indexes, RLS policies
- Kansas City market seed row + wallet + spending limits in `supabase/seed.sql`
- RPC functions: `update_wallet_balance()`, `set_forced_mode()`, `clear_forced_mode()`, `find_job_by_call_sid()`, `select_next_plumber()`, `find_job_for_booking_check()`, `find_stale_booking_checks()`

### 2. Next.js Project (Vercel)
- Next.js App Router project initialized
- TypeScript configured (`tsconfig.json`)
- Vercel deployment config (`vercel.json`)
- Test framework (`vitest.config.ts`)

### 3. Lib Modules
- `lib/env.ts` — Environment variable access with validation
- `lib/supabase.ts` — Supabase client initialization
- `lib/twilio.ts` — Twilio client + signature validation
- `lib/twiml.ts` — TwiML response builders
- `lib/stripe.ts` — Stripe client initialization
- `lib/claude.ts` — Anthropic SDK client + prompt functions
- `lib/sms.ts` — SMS sending helper
- `lib/wallet.ts` — Wallet queries and balance updates
- `lib/google-ads.ts` — Google Ads API client
- `lib/errors.ts` — Error logging to Supabase + owner alerts
- `lib/audit.ts` — Audit log helper

### 4. Route Handlers
- `app/api/health/route.ts` — Health check endpoint (pings Supabase, Twilio, Stripe, Claude)
- `app/api/wallet/status/route.ts` — Wallet balance and mode query
- `app/api/wallet/fund/route.ts` — Seed funding endpoint

### 5. Types
- `types/database.ts` — Supabase-generated TypeScript types

## Database Tables Created
- `markets` (seed data)
- `wallet` (seed data)
- `spending_limits` (seed data)
- `health_checks` (health check results)
- `transactions` (seed funding)
- `wallet_events` (seed funding events)
- `audit_log` (all operations)
- All 18 tables from the schema

## Success Criteria
- [x] All 18 tables created with correct columns and types
- [x] All enums created (lead_status, job_status, wallet_mode, transaction_type, sms_direction, sms_classification)
- [x] Kansas City market row exists
- [x] Wallet row exists with balance=0, mode='dead'
- [x] Spending limits row exists with defaults
- [x] Health check endpoint responds at `/api/health`
- [x] Seed funding endpoint accepts amount and updates wallet correctly
- [x] All env vars documented in `.env.example`
- [x] Next.js project builds and deploys to Vercel

## Dependencies
None — this is the first phase.
