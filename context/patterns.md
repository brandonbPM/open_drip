# TypeScript Patterns & Conventions

## Project Structure Conventions

### Route Handlers (Vercel)
- **Webhooks**: `app/api/webhook/{service}/{event}/route.ts` (e.g., `app/api/webhook/twilio/voice/route.ts`)
- **Cron jobs**: `app/api/cron/{job-name}/route.ts` (e.g., `app/api/cron/booking-check/route.ts`)
- **API endpoints**: `app/api/{resource}/route.ts` (e.g., `app/api/wallet/status/route.ts`)

### Lib Modules
- One file per external service or domain concern: `lib/twilio.ts`, `lib/stripe.ts`, `lib/wallet.ts`
- Export typed functions, not classes
- All Supabase queries live in the relevant lib module (e.g., wallet queries in `lib/wallet.ts`)

### Agent Tasks (Fly.io)
- Agent SDK tools in `agent/tools/` — one file per tool
- Agent loop configuration in `agent/index.ts`
- Triggered by Vercel cron or manual API call

## Request Handler Pattern

Every route handler follows this structure:

```typescript
import { NextRequest, NextResponse } from 'next/server';
import { logError } from '@/lib/errors';
import { logAudit } from '@/lib/audit';

export async function POST(request: NextRequest) {
  try {
    // 1. Validate request (signature, auth, etc.)
    // 2. Parse and normalize input
    // 3. Business logic
    // 4. Store result in Supabase
    // 5. Log audit trail
    return NextResponse.json({ success: true });
  } catch (error) {
    await logError({
      source: 'webhook/twilio/voice',
      error: error instanceof Error ? error.message : String(error),
      input: await request.text(),
    });
    return NextResponse.json({ error: 'Internal error' }, { status: 500 });
  }
}
```

### Cron Handler Pattern

```typescript
import { NextRequest, NextResponse } from 'next/server';

export async function GET(request: NextRequest) {
  // Verify cron secret
  const authHeader = request.headers.get('authorization');
  if (authHeader !== `Bearer ${process.env.CRON_SECRET}`) {
    return NextResponse.json({ error: 'Unauthorized' }, { status: 401 });
  }

  try {
    // Business logic
    return NextResponse.json({ success: true });
  } catch (error) {
    await logError({ source: 'cron/booking-check', error: String(error) });
    return NextResponse.json({ error: 'Internal error' }, { status: 500 });
  }
}
```

### Error Handling Pattern

Use try/catch + `logError()` in every handler:

```typescript
import { logError, alertOwner } from '@/lib/errors';

try {
  // business logic
} catch (error) {
  const errorRecord = await logError({
    source: 'webhook/stripe/payment',
    error: error instanceof Error ? error.message : String(error),
    severity: 'critical', // or 'warning', 'info'
    input: JSON.stringify(requestBody),
  });

  // Critical errors alert the owner
  if (errorRecord.severity === 'critical') {
    await alertOwner(`Payment failure: ${error}`);
  }
}
```

Critical errors that trigger owner SMS alert:
- Payment failures
- Wallet mode transitions to DEAD
- All health checks failing
- Unhandled exceptions in any handler

Non-critical errors logged but no alert:
- SMS classification confidence < 0.7 (retry with CLARIFY_SMS prompt)
- Google Ads API rate limits (retry next cycle)
- Individual health check degraded

## Supabase Access

- **Always use the secret key** (`sb_secret_...`) via `lib/supabase.ts` — the app is the backend, it needs full access
- Use the Supabase JS client for standard queries
- For complex queries, use `.rpc()` to call Postgres functions
- Always include `market_id` in queries for future multi-market support

### Common Query Patterns

**Insert with returning:**
```sql
INSERT INTO leads (market_id, caller_phone, source)
VALUES ($1, $2, 'google_ads')
RETURNING id, status, created_at;
```

**Update with returning:**
```sql
UPDATE leads SET status = $1, routed_to = $2, updated_at = now()
WHERE id = $3
RETURNING *;
```

**Wallet balance update (use function — never raw UPDATE):**
```sql
SELECT * FROM update_wallet_balance(
  $market_id,        -- uuid
  $delta,            -- integer (positive = in, negative = out)
  $txn_type,         -- transaction_type enum
  $description,      -- text (optional)
  $job_id,           -- uuid (optional)
  $stripe_charge_id, -- text (optional)
  $stripe_transfer_id, -- text (optional)
  $metadata          -- jsonb (optional, default '{}')
);
-- Returns: balance, mode, previous_mode, mode_changed, forced_mode, mode_reason
-- Atomically: locks row, updates balance, computes mode (hysteresis + forced_mode),
-- logs transaction, logs wallet_event if mode changed.
```

### Hard Gate Pattern

Every handler that spends money (ad sync, ad optimization, compute) must independently verify wallet mode before executing. This is defense-in-depth — don't rely on upstream code to have already checked.

```typescript
// Step 0 of every spend handler: Hard Gate
const wallet = await getWallet(marketId);
if (wallet.mode === 'dead' || wallet.forced_mode === 'dead') {
  return; // EXIT immediately — do NOT proceed to spend money
}
```

## Claude API Calls

All Claude API calls use the `@anthropic-ai/sdk` TypeScript client via `lib/claude.ts`:

```typescript
import Anthropic from '@anthropic-ai/sdk';
import { env } from '@/lib/env';

const anthropic = new Anthropic({ apiKey: env.CLAUDE_API_KEY });

export async function classifySms(input: ClassifySmsInput) {
  const response = await anthropic.messages.create({
    model: 'claude-sonnet-4-20250514',
    max_tokens: 200,
    system: CLASSIFY_SMS_SYSTEM_PROMPT,
    messages: [{ role: 'user', content: JSON.stringify(input) }],
  });

  const result = JSON.parse(response.content[0].type === 'text' ? response.content[0].text : '');
  return result as ClassifySmsOutput;
}
```

### Compute Cost Tracking

Every Claude API call must log its token usage and cost to the `compute_usage` table:

```typescript
async function trackComputeUsage(
  marketId: string,
  model: string,
  promptName: string,
  usage: { input_tokens: number; output_tokens: number }
) {
  const costPer1kOutput = model.includes('opus')
    ? parseInt(process.env.CLAUDE_OPUS_COST_PER_1K_OUTPUT || '6')
    : parseInt(process.env.CLAUDE_SONNET_COST_PER_1K_OUTPUT || '2');
  const costPer1kInput = Math.ceil(costPer1kOutput / 5);

  const costCents = Math.ceil(
    (usage.input_tokens / 1000) * costPer1kInput +
    (usage.output_tokens / 1000) * costPer1kOutput
  );

  // Insert into compute_usage
  // Deduct from wallet via update_wallet_balance()
}
```

### Model Selection

Select the Claude model based on wallet mode and prompt type. Routine prompts (CLASSIFY_SMS, CONFIRM_BOOKING, REQUEST_INVOICE, CLARIFY_SMS) always use Sonnet. Optimization prompts (OPTIMIZE_ADS, GENERATE_AD_COPY, WEEKLY_REPORT) use the mode-appropriate model:

```typescript
function selectModel(walletMode: string, isOptimization: boolean): string {
  if (!isOptimization) return 'claude-sonnet-4-20250514';

  switch (walletMode) {
    case 'dead':
    case 'survival':
      return 'claude-sonnet-4-20250514';
    case 'growth':
      return process.env.OPTIMIZATION_MODEL_GROWTH || 'claude-sonnet-4-20250514';
    case 'thriving':
      return process.env.OPTIMIZATION_MODEL_THRIVING || 'claude-opus-4-20250514';
    default:
      return 'claude-sonnet-4-20250514';
  }
}
```

## Webhook Security

### Twilio Signature Validation

Every Twilio webhook must validate the `X-Twilio-Signature` header:

```typescript
import crypto from 'crypto';

export function validateTwilioSignature(
  url: string,
  params: Record<string, string>,
  signature: string
): boolean {
  const authToken = process.env.TWILIO_AUTH_TOKEN!;
  const sortedKeys = Object.keys(params).sort();
  let data = url;
  for (const key of sortedKeys) {
    data += key + params[key];
  }
  const expected = crypto
    .createHmac('sha1', authToken)
    .update(Buffer.from(data, 'utf-8'))
    .digest('base64');
  return expected === signature;
}
```

### Stripe Webhook Signature Validation

Validate `Stripe-Signature` header using webhook secret:

```typescript
import Stripe from 'stripe';

const stripe = new Stripe(process.env.STRIPE_SECRET_KEY!);

export function validateStripeWebhook(
  payload: string,
  signature: string
): Stripe.Event {
  return stripe.webhooks.constructEvent(
    payload,
    signature,
    process.env.STRIPE_WEBHOOK_SECRET!
  );
}
```

## Call Forwarding Pattern

### TwiML `<Dial>` with Action Callback

When forwarding a call to a plumber, return TwiML with a `<Dial>` verb that includes an `action` URL. Twilio will POST to the action URL when the dial attempt ends, reporting the outcome.

```xml
<?xml version="1.0" encoding="UTF-8"?>
<Response>
  <Dial action="https://drip.vercel.app/api/webhook/twilio/dial-status" timeout="30">
    +18165550001
  </Dial>
</Response>
```

- `timeout`: Seconds to ring before treating as no-answer (use `DIAL_TIMEOUT_SECONDS` env var, default 30)
- `action`: URL that receives the dial outcome

### DialCallStatus Values

Twilio POSTs `DialCallStatus` to the action URL with one of these values:

| Status       | Meaning                                         |
|-------------|--------------------------------------------------|
| `completed`  | Plumber answered the call                       |
| `no-answer`  | Rang for full timeout, plumber didn't pick up   |
| `busy`       | Plumber's line was busy                         |
| `failed`     | Call could not be placed (network/number issue) |
| `canceled`   | Caller hung up before plumber answered          |

### Re-routing Pattern

If the dial status is not `completed`, attempt to forward the call to the next available plumber:

1. Query for next available plumber (exclude already-tried plumbers via `job_events`)
2. If found and `route_attempts < 3`: respond with new `<Dial>` TwiML targeting the next plumber
3. If no plumber found or `route_attempts >= 3`: respond with `<Say>` apology message and mark lead as `no_response`

```xml
<!-- On miss — try next plumber -->
<?xml version="1.0" encoding="UTF-8"?>
<Response>
  <Dial action="https://drip.vercel.app/api/webhook/twilio/dial-status" timeout="30">
    +18165550002
  </Dial>
</Response>
```

```xml
<!-- All attempts exhausted — record voicemail -->
<?xml version="1.0" encoding="UTF-8"?>
<Response>
  <Say>All plumbers are busy. Please leave a message after the beep.</Say>
  <Record maxLength="120" action="https://drip.vercel.app/api/webhook/twilio/voicemail" />
</Response>
```

### job_events Logging

Log every forwarding attempt and outcome to the `job_events` table:

| event_type             | When                                              |
|------------------------|---------------------------------------------------|
| `call_forwarded`       | Call forwarded to a plumber (before outcome)       |
| `call_answered`        | Plumber answered the forwarded call                |
| `call_missed`          | Plumber did not answer (no-answer/busy/failed)     |
| `call_completed`       | Call ended (final duration logging)                |
| `voicemail_left`       | Caller left voicemail after all plumbers missed    |
| `booking_check_sent`   | Booking check SMS sent to plumber                  |
| `booking_confirmed`    | Plumber replied YES to booking check               |
| `booking_lost`         | Plumber replied NO or didn't respond to booking    |

## Data Format Rules

| Field         | Format                | Example               |
|---------------|----------------------|------------------------|
| Phone numbers | E.164                | +18165551234           |
| Money         | Integer cents        | 1500 (= $15.00)       |
| Timestamps    | UTC timestamptz      | 2026-01-15T14:30:00Z  |
| UUIDs         | Postgres gen_random  | auto-generated         |
| Percentages   | numeric(5,2)         | 85.50                  |

## Vercel-Specific Notes

- **Webhook URLs**: Based on deployment URL. Format: `https://drip.vercel.app/api/webhook/{service}/{event}`
- **Cron jobs**: Defined in `vercel.json` under the `crons` key. Each cron hits a route handler.
- **Environment variables**: Set in Vercel dashboard under Settings → Environment Variables
- **Edge runtime**: Use `export const runtime = 'edge'` only if needed (most handlers use Node.js runtime)
- **Request timeout**: Vercel serverless functions have a 60s timeout (Pro plan). Long-running tasks should be delegated to the Agent container.

## Idempotency

All webhook handlers must be idempotent:
- **Twilio**: Use `twilio_call_sid` / `twilio_message_sid` as unique key. Check before insert.
- **Stripe**: Use `stripe_charge_id` as unique key. Check before processing.
- **Pattern**: Always `SELECT` before `INSERT`. If exists, return existing record. If not, process and insert.
