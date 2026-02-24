# Phase 04: Payment Collection

## Required Context
- `context/schema.sql` — transactions, wallet, wallet_events tables
- `context/patterns.md` — Stripe webhook validation, atomic wallet updates
- `context/env-vars.md` — Stripe variables, commission rates

## Goal
Charge the plumber's Stripe Connect account for the commission, log the transaction, and update the wallet balance.

## Requirements

### 1. Stripe Connect Onboarding
Create route handler: `app/api/stripe/onboard/route.ts`
- **Method**: POST (manual trigger per plumber)
- **Steps**:
  1. Create Stripe Connect account for plumber
  2. Generate onboarding link
  3. Send link to plumber via SMS
  4. Update plumber record: `stripe_account_id`, `stripe_onboarded = false`
- Plumber completes onboarding on their own → Stripe sends `account.updated` webhook

### 2. Stripe Account Webhook
Create route handler: `app/api/webhook/stripe/account/route.ts`
- **Method**: POST
- **Steps**:
  1. **validateStripeWebhook** (see `lib/stripe.ts`)
  2. **checkOnboardingComplete**: If `payouts_enabled` and `charges_enabled` are true
  3. **updatePlumber**: Set `stripe_onboarded = true`
  4. **logAudit**

### 3. Payment Collection Logic
Create module: `lib/payments.ts` (called from Phase 03 SMS handler when job becomes 'invoiced')
- **Steps**:
  1. **validatePlumber**: Confirm plumber has `stripe_onboarded = true`
  2. **createCharge**: Stripe Connect direct charge on plumber's account
     - Amount: `commission_amount` from job record (the 20% commission)
     - Application fee: `owner_amount` (25% of commission) — owner's cut via Stripe application_fee
     - The remaining 75% of commission goes to Drip's connected account
     - Description: "Drip lead commission - Job #{job_id}"
  3. **splitCommission**: Compute wallet and owner amounts after Stripe processing fees:
     ```typescript
     // Stripe takes ~2.9% + 30¢ on the charge — deduct before splitting
     const stripeFee = Math.round(commissionCents * 0.029) + 30;
     const netCommission = commissionCents - stripeFee;
     const walletAmount = Math.round(netCommission * env().WALLET_SHARE_RATE);   // 75% of net commission
     const ownerAmount = netCommission - walletAmount;                            // 25% of net commission
     ```
  4. **updateWalletBalance**: Single atomic call via `lib/wallet.ts`:
     ```typescript
     const result = await updateWalletBalance(
       marketId,
       walletAmount,             // 75% of net commission (after Stripe fees)
       'commission_earned',
       `Commission for job ${jobId} (wallet share)`,
       jobId,
       chargeId
     );
     // Returns: balance, mode, previous_mode, mode_changed, forced_mode, mode_reason
     ```
  5. **notifyIfModeChanged**: If `mode_changed === true`, handle mode transition (Phase 05)
  6. **updateJob**: Set status = 'paid', paid_at = now()
  7. **updateLead**: Set status = 'paid'
  8. **updatePlumber**: Increment total_jobs, recalculate acceptance_rate
  9. **logAudit**

### 4. Stripe Payment Webhook
Create route handler: `app/api/webhook/stripe/payment/route.ts`
- **Method**: POST
- **Steps**:
  1. **validateStripeWebhook**
  2. **checkIdempotency**: Check stripe_charge_id in transactions
  3. **handleSuccess**: If `payment_intent.succeeded`, confirm transaction was logged
  4. **handleFailure**: If `payment_intent.payment_failed`:
     - Log error
     - Update job status (keep as 'invoiced' for retry)
     - Alert owner via SMS
     - Schedule retry (max 3 attempts)

### 5. Wallet Mode Transition Logic
Mode transitions are computed atomically by `update_wallet_balance()` using hysteresis thresholds. See Phase 05 for the notification logic and forced_mode/mode_reason semantics. Do NOT implement mode calculation in application code — the database function handles it.

## Files to Create
- `app/api/stripe/onboard/route.ts`
- `app/api/webhook/stripe/account/route.ts`
- `app/api/webhook/stripe/payment/route.ts`
- `lib/payments.ts`

## Database Tables Used
- `jobs` (read invoice amounts, update status to 'paid')
- `leads` (update status to 'paid')
- `plumbers` (read Stripe account, update stats)
- `transactions` (log commission payment)
- `wallet` (update balance, mode)
- `wallet_events` (log mode changes)
- `audit_log` (log all operations)
- `error_log` (log payment failures)

## API Integrations
- Stripe Connect (create charges, handle webhooks)
- Twilio (send onboarding links, payment alerts)
- Supabase (read/write)

## Success Criteria
- [ ] Plumber Stripe Connect onboarding flow works
- [ ] Onboarding completion detected via webhook
- [ ] Commission charged to plumber's Stripe account
- [ ] Transaction logged with correct amounts (cents)
- [ ] Wallet balance updated atomically
- [ ] Wallet mode transitions correctly at thresholds
- [ ] Mode transitions logged in wallet_events
- [ ] DEAD mode triggers owner SMS alert
- [ ] Payment failures logged and retried (max 3)
- [ ] Stripe webhook signatures validated
- [ ] Idempotent: duplicate charge_ids don't double-process

## Dependencies
- Phase 00 (database, wallet row exists)
- Phase 03 (job confirmation — invoiced jobs)
