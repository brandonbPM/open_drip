-- Drip: Complete Supabase Schema (18 tables)
-- All tables created in Phase 00. Subsequent phases use them — no migrations needed per phase.
-- Money is ALWAYS in cents (integer). Phones in E.164. Timestamps in UTC (timestamptz).

-- =============================================================================
-- ENUMS
-- =============================================================================

CREATE TYPE lead_status AS ENUM (
  'new',
  'contacted',
  'accepted',
  'declined',
  'no_response',
  'completed',
  'invoiced',
  'paid',
  'disputed'
);

CREATE TYPE job_status AS ENUM (
  'pending',
  'answered',
  'confirmed',
  'completed',
  'invoiced',
  'paid',
  'cancelled',
  'no_reply',
  'disputed'
);

CREATE TYPE wallet_mode AS ENUM (
  'dead',
  'survival',
  'growth',
  'thriving'
);

CREATE TYPE mode_reason_type AS ENUM (
  'threshold',
  'owner_override',
  'safety_lockout',
  'circuit_breaker'
);

CREATE TYPE transaction_type AS ENUM (
  'seed_funding',
  'commission_earned',
  'ad_spend',
  'infra_twilio',
  'infra_platform',
  'compute_spend',
  'refund',
  'adjustment',
  'payout'
);

CREATE TYPE sms_direction AS ENUM (
  'inbound',
  'outbound'
);

CREATE TYPE sms_classification AS ENUM (
  'booking_yes',
  'booking_no',
  'completion_invoice',
  'invoice_amount',
  'availability_on',
  'availability_off',
  'unclear',
  'other'
);

-- =============================================================================
-- TABLES
-- =============================================================================

-- Markets (multi-market ready, starting with Kansas City)
CREATE TABLE markets (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name          text NOT NULL,                          -- "Kansas City"
  slug          text NOT NULL UNIQUE,                   -- "kansas-city"
  state         text NOT NULL,                          -- "MO"
  area_codes    text[] NOT NULL DEFAULT '{}',           -- ["816", "913"]
  twilio_number text,                                   -- E.164: +18165551234
  is_active     boolean NOT NULL DEFAULT true,
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now()
);

-- Plumbers
CREATE TABLE plumbers (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  market_id           uuid NOT NULL REFERENCES markets(id),
  name                text NOT NULL,
  phone               text NOT NULL,                    -- E.164
  email               text,
  is_available        boolean NOT NULL DEFAULT true,
  stripe_account_id   text,                             -- Stripe Connect account
  stripe_onboarded    boolean NOT NULL DEFAULT false,
  avg_rating          numeric(3,2) DEFAULT 0,
  total_jobs          integer NOT NULL DEFAULT 0,
  acceptance_rate     numeric(5,2) DEFAULT 0,           -- percentage
  specialties         text[] NOT NULL DEFAULT '{}',     -- ["emergency", "drain", "water_heater"]
  service_radius_miles integer DEFAULT 25,
  notes               text,
  created_at          timestamptz NOT NULL DEFAULT now(),
  updated_at          timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_plumbers_market ON plumbers(market_id);
CREATE INDEX idx_plumbers_available ON plumbers(market_id, is_available) WHERE is_available = true;

-- Leads (one per inbound call)
CREATE TABLE leads (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  market_id       uuid NOT NULL REFERENCES markets(id),
  caller_phone    text NOT NULL,                        -- E.164
  caller_name     text,
  status          lead_status NOT NULL DEFAULT 'new',
  source          text DEFAULT 'google_ads',
  ad_campaign_id  uuid,                                 -- FK to ad_campaigns if attributable
  routed_to       uuid REFERENCES plumbers(id),
  route_attempts  integer NOT NULL DEFAULT 0,
  notes           text,
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_leads_market ON leads(market_id);
CREATE INDEX idx_leads_status ON leads(status);
CREATE INDEX idx_leads_created ON leads(created_at DESC);

-- Call Logs (raw Twilio call data)
CREATE TABLE call_logs (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  lead_id         uuid REFERENCES leads(id),
  twilio_call_sid text NOT NULL UNIQUE,
  from_number     text NOT NULL,                        -- E.164
  to_number       text NOT NULL,                        -- E.164
  direction       text NOT NULL DEFAULT 'inbound',
  status          text NOT NULL,                        -- Twilio call status
  duration_seconds integer DEFAULT 0,
  recording_url   text,
  forwarded_to    text,                                 -- E.164 of plumber
  created_at      timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_call_logs_lead ON call_logs(lead_id);
CREATE INDEX idx_call_logs_sid ON call_logs(twilio_call_sid);

-- Jobs (one per accepted lead)
CREATE TABLE jobs (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  lead_id         uuid NOT NULL REFERENCES leads(id),
  plumber_id      uuid NOT NULL REFERENCES plumbers(id),
  market_id       uuid NOT NULL REFERENCES markets(id),
  status          job_status NOT NULL DEFAULT 'pending',
  invoice_amount  integer,                              -- cents
  commission_amount integer,                            -- cents (invoice × commission_rate)
  plumber_payout  integer,                              -- cents (invoice − commission)
  completed_at    timestamptz,
  invoiced_at     timestamptz,
  paid_at         timestamptz,
  notes           text,
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_jobs_plumber ON jobs(plumber_id);
CREATE INDEX idx_jobs_status ON jobs(status);
CREATE INDEX idx_jobs_market ON jobs(market_id);

-- Job Events (call forwarding attempts and outcomes)
CREATE TABLE job_events (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  job_id           uuid NOT NULL REFERENCES jobs(id),
  event_type       text NOT NULL,  -- 'call_forwarded', 'call_answered', 'call_missed', 'call_completed', 'voicemail_left', 'booking_check_sent', 'booking_confirmed', 'booking_lost'
  plumber_id       uuid REFERENCES plumbers(id),
  twilio_call_sid  text,
  duration_seconds integer,
  metadata         jsonb DEFAULT '{}',
  created_at       timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_job_events_job ON job_events(job_id);
CREATE INDEX idx_job_events_created ON job_events(created_at DESC);

-- SMS Messages (used for invoice collection and alerts — NOT for routing)
CREATE TABLE sms_messages (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  lead_id         uuid REFERENCES leads(id),
  plumber_id      uuid REFERENCES plumbers(id),
  direction       sms_direction NOT NULL,
  from_number     text NOT NULL,                        -- E.164
  to_number       text NOT NULL,                        -- E.164
  body            text NOT NULL,
  twilio_message_sid text,
  classification  sms_classification,                   -- Claude's classification
  classification_confidence numeric(3,2),               -- 0.00 to 1.00
  raw_classification_response jsonb,                    -- Full Claude response for debugging
  created_at      timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_sms_lead ON sms_messages(lead_id);
CREATE INDEX idx_sms_plumber ON sms_messages(plumber_id);

-- Transactions (all money movements)
CREATE TABLE transactions (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  market_id       uuid REFERENCES markets(id),
  job_id          uuid REFERENCES jobs(id),
  type            transaction_type NOT NULL,
  amount          integer NOT NULL,                     -- cents (positive = money in, negative = money out)
  description     text,
  stripe_charge_id text,
  stripe_transfer_id text,
  metadata        jsonb DEFAULT '{}',
  created_at      timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_transactions_type ON transactions(type);
CREATE INDEX idx_transactions_job ON transactions(job_id);
CREATE INDEX idx_transactions_created ON transactions(created_at DESC);

-- Wallet (single row per market — the system's balance)
CREATE TABLE wallet (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  market_id       uuid NOT NULL REFERENCES markets(id) UNIQUE,
  balance         integer NOT NULL DEFAULT 0,           -- cents
  mode            wallet_mode NOT NULL DEFAULT 'dead',
  forced_mode     wallet_mode DEFAULT NULL,             -- when set, overrides computed mode
  mode_reason     mode_reason_type NOT NULL DEFAULT 'threshold', -- why mode was set
  last_mode_change timestamptz NOT NULL DEFAULT now(),
  total_revenue   integer NOT NULL DEFAULT 0,           -- lifetime cents earned
  total_ad_spend  integer NOT NULL DEFAULT 0,           -- lifetime cents spent on ads
  total_infra_spend integer NOT NULL DEFAULT 0,        -- lifetime cents spent on infra (Twilio + platform)
  total_compute_spend integer NOT NULL DEFAULT 0,      -- lifetime cents spent on compute (Claude API)
  total_commission integer NOT NULL DEFAULT 0,          -- lifetime cents commission
  updated_at      timestamptz NOT NULL DEFAULT now()
);

-- Wallet Events (log every mode change and significant event)
CREATE TABLE wallet_events (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  market_id       uuid NOT NULL REFERENCES markets(id),
  event_type      text NOT NULL,                        -- 'mode_change', 'deposit', 'spend', 'revenue'
  previous_mode   wallet_mode,
  new_mode        wallet_mode,
  balance_before  integer NOT NULL,                     -- cents
  balance_after   integer NOT NULL,                     -- cents
  trigger_description text,                             -- what caused this event
  metadata        jsonb DEFAULT '{}',
  created_at      timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_wallet_events_market ON wallet_events(market_id);
CREATE INDEX idx_wallet_events_created ON wallet_events(created_at DESC);

-- Wallet Daily Snapshots
CREATE TABLE wallet_daily_snapshots (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  market_id       uuid NOT NULL REFERENCES markets(id),
  snapshot_date   date NOT NULL,
  balance         integer NOT NULL,                     -- cents at end of day
  mode            wallet_mode NOT NULL,
  revenue_today   integer NOT NULL DEFAULT 0,           -- cents earned today
  ad_spend_today  integer NOT NULL DEFAULT 0,           -- cents spent on ads today
  infra_spend_today integer NOT NULL DEFAULT 0,        -- cents spent on infra today
  compute_spend_today integer NOT NULL DEFAULT 0,      -- cents spent on compute today
  leads_today     integer NOT NULL DEFAULT 0,
  jobs_today      integer NOT NULL DEFAULT 0,
  created_at      timestamptz NOT NULL DEFAULT now(),
  UNIQUE(market_id, snapshot_date)
);

-- Ad Campaigns
CREATE TABLE ad_campaigns (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  market_id           uuid NOT NULL REFERENCES markets(id),
  google_campaign_id  text NOT NULL,
  name                text NOT NULL,
  status              text NOT NULL DEFAULT 'active',   -- active, paused, removed
  daily_budget        integer NOT NULL,                 -- cents
  keywords            text[] DEFAULT '{}',
  created_at          timestamptz NOT NULL DEFAULT now(),
  updated_at          timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_ad_campaigns_market ON ad_campaigns(market_id);

-- Ad Performance (daily metrics per campaign)
CREATE TABLE ad_performance (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  campaign_id         uuid NOT NULL REFERENCES ad_campaigns(id),
  market_id           uuid NOT NULL REFERENCES markets(id),
  report_date         date NOT NULL,
  impressions         integer NOT NULL DEFAULT 0,
  clicks              integer NOT NULL DEFAULT 0,
  cost                integer NOT NULL DEFAULT 0,       -- cents
  conversions         integer NOT NULL DEFAULT 0,
  cost_per_click      integer DEFAULT 0,                -- cents
  cost_per_conversion integer DEFAULT 0,                -- cents
  created_at          timestamptz NOT NULL DEFAULT now(),
  UNIQUE(campaign_id, report_date)
);

CREATE INDEX idx_ad_performance_date ON ad_performance(report_date DESC);

-- Error Log
CREATE TABLE error_log (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  market_id       uuid REFERENCES markets(id),
  workflow_name   text NOT NULL,
  node_name       text,
  error_type      text NOT NULL,
  error_message   text NOT NULL,
  stack_trace     text,
  input_data      jsonb,
  resolved        boolean NOT NULL DEFAULT false,
  resolved_at     timestamptz,
  created_at      timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_error_log_unresolved ON error_log(resolved) WHERE resolved = false;
CREATE INDEX idx_error_log_created ON error_log(created_at DESC);

-- Audit Log
CREATE TABLE audit_log (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  market_id       uuid REFERENCES markets(id),
  actor           text NOT NULL,                        -- 'system', 'owner', workflow name
  action          text NOT NULL,                        -- 'mode_change', 'payment_collected', etc.
  entity_type     text,                                 -- 'lead', 'job', 'wallet', etc.
  entity_id       uuid,
  details         jsonb DEFAULT '{}',
  created_at      timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_audit_log_entity ON audit_log(entity_type, entity_id);
CREATE INDEX idx_audit_log_created ON audit_log(created_at DESC);

-- Spending Limits (guardrails)
CREATE TABLE spending_limits (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  market_id       uuid NOT NULL REFERENCES markets(id) UNIQUE,
  daily_max       integer NOT NULL DEFAULT 5000,        -- cents ($50 default)
  weekly_max      integer NOT NULL DEFAULT 25000,       -- cents ($250 default)
  monthly_max     integer NOT NULL DEFAULT 80000,       -- cents ($800 default)
  per_lead_max    integer NOT NULL DEFAULT 2500,        -- cents ($25 default)
  is_active       boolean NOT NULL DEFAULT true,
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now()
);

-- Health Checks
CREATE TABLE health_checks (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  service         text NOT NULL,                        -- 'twilio', 'stripe', 'google_ads', 'supabase', 'claude'
  status          text NOT NULL,                        -- 'healthy', 'degraded', 'down'
  response_time_ms integer,
  error_message   text,
  checked_at      timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_health_checks_service ON health_checks(service, checked_at DESC);

-- Compute Usage (tracks every Claude API call with token counts and cost)
CREATE TABLE compute_usage (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  market_id       uuid NOT NULL REFERENCES markets(id),
  model           text NOT NULL,                          -- 'claude-sonnet-4-20250514' or 'claude-opus-4-20250514'
  prompt_name     text NOT NULL,                          -- 'OPTIMIZE_ADS', 'CLASSIFY_SMS', etc.
  input_tokens    integer NOT NULL,
  output_tokens   integer NOT NULL,
  cost_cents      integer NOT NULL,                       -- cost in cents
  metadata        jsonb DEFAULT '{}',
  created_at      timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_compute_usage_market ON compute_usage(market_id);
CREATE INDEX idx_compute_usage_created ON compute_usage(created_at DESC);
CREATE INDEX idx_compute_usage_prompt ON compute_usage(prompt_name);

-- =============================================================================
-- ROW LEVEL SECURITY
-- =============================================================================
-- Enable RLS on all tables for future multi-market isolation.
-- Backend accesses via secret key (bypasses RLS).
-- These policies are for future dashboard/API access.

ALTER TABLE markets ENABLE ROW LEVEL SECURITY;
ALTER TABLE plumbers ENABLE ROW LEVEL SECURITY;
ALTER TABLE leads ENABLE ROW LEVEL SECURITY;
ALTER TABLE call_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE jobs ENABLE ROW LEVEL SECURITY;
ALTER TABLE job_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE sms_messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE transactions ENABLE ROW LEVEL SECURITY;
ALTER TABLE wallet ENABLE ROW LEVEL SECURITY;
ALTER TABLE wallet_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE wallet_daily_snapshots ENABLE ROW LEVEL SECURITY;
ALTER TABLE ad_campaigns ENABLE ROW LEVEL SECURITY;
ALTER TABLE ad_performance ENABLE ROW LEVEL SECURITY;
ALTER TABLE error_log ENABLE ROW LEVEL SECURITY;
ALTER TABLE audit_log ENABLE ROW LEVEL SECURITY;
ALTER TABLE spending_limits ENABLE ROW LEVEL SECURITY;
ALTER TABLE health_checks ENABLE ROW LEVEL SECURITY;
ALTER TABLE compute_usage ENABLE ROW LEVEL SECURITY;

-- Secret key bypass policies (backend uses secret key)
-- No anon/authenticated policies needed yet — all access is from the backend.

-- =============================================================================
-- FUNCTIONS (see supabase/migrations/20260223000000_wallet_hardening.sql)
-- =============================================================================
-- update_wallet_balance(market_id, delta, txn_type, description, job_id, stripe_charge_id, stripe_transfer_id, metadata)
--   → Locks wallet row, updates balance, computes mode with hysteresis, respects forced_mode,
--     logs transaction + wallet_event. Returns: balance, mode, previous_mode, mode_changed, forced_mode, mode_reason.
--
-- set_forced_mode(market_id, mode, reason)
--   → Locks mode to given value (owner_override, circuit_breaker, safety_lockout).
--     Returns: balance, mode, previous_mode, forced_mode, mode_reason.
--
-- clear_forced_mode(market_id)
--   → Clears forced override, recomputes mode from balance.
--     Returns: balance, mode, previous_mode, forced_mode, mode_reason.
