# Environment Variables

All variables are set in the Vercel dashboard (Settings → Environment Variables) for webhook/cron functions, and as environment variables on the Fly.io agent container.

---

## Supabase
| Variable               | Description                          | Example                                      |
|------------------------|--------------------------------------|----------------------------------------------|
| `SUPABASE_URL`         | Supabase project API URL             | `https://xxxxx.supabase.co`                  |
| `SUPABASE_SECRET_KEY`  | Secret key (bypasses RLS)            | `sb_secret_xxxxx`                            |
| `SUPABASE_PUBLISHABLE_KEY` | Publishable key (for future public access) | `sb_publishable_xxxxx`               |

## Twilio
| Variable              | Description                    | Example                 |
|-----------------------|--------------------------------|-------------------------|
| `TWILIO_ACCOUNT_SID`  | Twilio Account SID             | `ACxxxxx`               |
| `TWILIO_AUTH_TOKEN`   | Twilio Auth Token              | `xxxxx`                 |
| `TWILIO_PHONE_NUMBER` | Twilio number (KC market)      | `+18165551234`          |

## Stripe
| Variable                | Description                           | Example           |
|-------------------------|---------------------------------------|-------------------|
| `STRIPE_SECRET_KEY`     | Stripe secret key                     | `sk_live_xxxxx`   |
| `STRIPE_PUBLISHABLE_KEY`| Stripe publishable key               | `pk_live_xxxxx`   |
| `STRIPE_WEBHOOK_SECRET` | Webhook endpoint signing secret       | `whsec_xxxxx`     |

## Google Ads
| Variable                     | Description                          | Example            |
|------------------------------|--------------------------------------|--------------------|
| `GOOGLE_ADS_CLIENT_ID`      | OAuth2 client ID                     | `xxxxx.apps...`    |
| `GOOGLE_ADS_CLIENT_SECRET`  | OAuth2 client secret                 | `xxxxx`            |
| `GOOGLE_ADS_REFRESH_TOKEN`  | OAuth2 refresh token                 | `xxxxx`            |
| `GOOGLE_ADS_DEVELOPER_TOKEN`| Google Ads API developer token       | `xxxxx`            |
| `GOOGLE_ADS_CUSTOMER_ID`    | Google Ads account ID (no dashes)    | `1234567890`       |

## Claude API
| Variable          | Description                | Example          |
|-------------------|----------------------------|------------------|
| `CLAUDE_API_KEY`  | Anthropic API key          | `sk-ant-xxxxx`   |

## Vercel
| Variable                | Description                              | Example                                    |
|-------------------------|------------------------------------------|--------------------------------------------|
| `VERCEL_URL`            | Auto-provisioned deployment URL          | `drip-xxx.vercel.app`                      |
| `CRON_SECRET`           | Secret for authenticating cron requests  | `xxxxx`                                    |

## Agent Container (Fly.io)
| Variable                  | Description                              | Example                                    |
|---------------------------|------------------------------------------|--------------------------------------------|
| `AGENT_URL`               | Agent container URL                      | `https://drip-agent.fly.dev`               |
| `AGENT_TRIGGER_SECRET`    | Secret for triggering agent tasks        | `xxxxx`                                    |

## Application Config
| Variable                     | Description                                  | Default  |
|------------------------------|----------------------------------------------|----------|
| `COMMISSION_RATE`            | Commission percentage as decimal             | `0.20`   |
| `WALLET_SHARE_RATE`          | % of commission that goes to Drip wallet     | `0.75`   |
| `WALLET_THRESHOLD_DEAD`      | Downshift: below this = DEAD (cents)         | `10000`  |
| `WALLET_THRESHOLD_SURVIVAL`  | Downshift: below this = SURVIVAL (cents)     | `50000`  |
| `WALLET_THRESHOLD_GROWTH`    | Downshift: below this = GROWTH (cents)       | `150000` |
| `WALLET_THRESHOLD_THRIVING`  | Downshift: at or above GROWTH (cents)        | `150000` |
| `WALLET_UPSHIFT_SURVIVAL`    | Upshift: DEAD→SURVIVAL threshold (cents)     | `12000`  |
| `WALLET_UPSHIFT_GROWTH`      | Upshift: SURVIVAL→GROWTH threshold (cents)   | `55000`  |
| `WALLET_UPSHIFT_THRIVING`    | Upshift: GROWTH→THRIVING threshold (cents)   | `165000` |
| `DAILY_SPEND_SURVIVAL`       | Daily ad budget in SURVIVAL mode (cents)     | `1000`   |
| `DAILY_SPEND_GROWTH`         | Daily ad budget in GROWTH mode (cents)       | `3000`   |
| `DAILY_SPEND_THRIVING`       | Daily ad budget in THRIVING mode (cents)     | `5000`   |
| `OWNER_PHONE`                | Owner's phone for alerts (E.164)             | `+1xxxxx`|
| `DEFAULT_MARKET_ID`          | UUID of Kansas City market                   | `uuid`   |
| `DIAL_TIMEOUT_SECONDS`       | How long to ring plumber before treating as missed | `30` |
| `BOOKING_CHECK_DELAY_MINUTES`| Delay before sending booking check SMS       | `30`     |
| `INVOICE_CHECK_HOURS_FIRST`  | Hours after booking to send first completion check  | `24` |
| `INVOICE_CHECK_HOURS_SECOND` | Hours after booking to send second completion check | `48` |
| `TARGET_COST_PER_SETTLEMENT_CENTS` | Target max cost per settled (paid) job           | `8000` |
| `KEYWORD_ZERO_BOOKING_SPEND_LIMIT_CENTS` | Flag keywords exceeding this spend with 0 bookings | `4000` |

## Budget Allocation Config
| Variable                         | Description                                          | Default                       |
|----------------------------------|------------------------------------------------------|-------------------------------|
| `DAILY_INFRA_FIXED_CENTS`        | Amortized daily fixed costs (Vercel + Supabase)      | `200`                         |
| `TWILIO_COST_PER_CALL_CENTS`     | Est. Twilio cost per inbound call                    | `5`                           |
| `TWILIO_COST_PER_SMS_CENTS`      | Est. Twilio cost per SMS segment                     | `1`                           |
| `CLAUDE_SONNET_COST_PER_1K_OUTPUT` | Sonnet output cost per 1K tokens (cents)           | `2`                           |
| `CLAUDE_OPUS_COST_PER_1K_OUTPUT` | Opus output cost per 1K tokens (cents)               | `6`                           |
| `COMPUTE_CAP_GROWTH_CENTS`       | Max daily compute spend in GROWTH                    | `100`                         |
| `COMPUTE_CAP_THRIVING_CENTS`     | Max daily compute spend in THRIVING                  | `500`                         |
| `OPTIMIZATION_MODEL_GROWTH`      | Model for optimization in GROWTH                     | `claude-sonnet-4-20250514`    |
| `OPTIMIZATION_MODEL_THRIVING`    | Model for optimization in THRIVING                   | `claude-opus-4-20250514`      |
| `OPTIMIZATION_RUNS_GROWTH`       | Optimization runs/day in GROWTH                      | `1`                           |
| `OPTIMIZATION_RUNS_THRIVING`     | Optimization runs/day in THRIVING                    | `2`                           |
| `AD_EXPERIMENTS_GROWTH`          | Max new ad experiments/week in GROWTH                | `2`                           |
| `AD_EXPERIMENTS_THRIVING`        | Max new ad experiments/week in THRIVING               | `5`                           |
| `KEYWORD_EXPERIMENTS_GROWTH`     | Max new keywords/week in GROWTH                      | `1`                           |
| `KEYWORD_EXPERIMENTS_THRIVING`   | Max new keywords/week in THRIVING                    | `3`                           |

## Wallet Mode Logic (reference — hysteresis)

Mode transitions use **hysteresis** to prevent thrashing at boundaries. Downshift uses lower thresholds, upshift uses higher thresholds.

```
# Downshift thresholds (WALLET_THRESHOLD_*)
# Used when balance is DROPPING from a higher mode
DEAD:     balance < 10000   ($100)
SURVIVAL: balance < 50000   ($500)
GROWTH:   balance < 150000  ($1,500)

# Upshift thresholds (WALLET_UPSHIFT_*)
# Used when balance is RISING from a lower mode
SURVIVAL: balance >= 12000  ($120)   — DEAD→SURVIVAL
GROWTH:   balance >= 55000  ($550)   — SURVIVAL→GROWTH
THRIVING: balance >= 165000 ($1,650) — GROWTH→THRIVING

# Example: balance at $510 in SURVIVAL mode
#   Downshift to DEAD? No ($510 >= $100)
#   Upshift to GROWTH? No ($510 < $550)
#   → Stays SURVIVAL (no thrashing at the $500 boundary)
```

**forced_mode override**: When `wallet.forced_mode IS NOT NULL`, it overrides the computed mode regardless of balance. Set via `set_forced_mode()`, cleared via `clear_forced_mode()`. Used for owner pause, circuit breakers, and safety lockouts.

All mode computation happens inside the `update_wallet_balance()` Supabase function. Do NOT compute mode in application code.
