# Claude Prompt Templates

Routine prompts (1–4, 8) always use `claude-sonnet-4-20250514`. Optimization prompts (5–7, 9) use the model selected by wallet mode (see `context/patterns.md` — Model Selection). Responses are always requested as JSON.

## Execution Environment

| Prompt | Runs On | How |
|--------|---------|-----|
| ROUTE_PLUMBER (1) | Vercel | Direct Anthropic SDK call (`lib/claude.ts`) |
| CLASSIFY_SMS (2) | Vercel | Direct Anthropic SDK call (`lib/claude.ts`) |
| CONFIRM_BOOKING (3) | Vercel | Direct Anthropic SDK call (`lib/claude.ts`) |
| REQUEST_INVOICE (4) | Vercel | Direct Anthropic SDK call (`lib/claude.ts`) |
| CLARIFY_SMS (8) | Vercel | Direct Anthropic SDK call (`lib/claude.ts`) |
| GENERATE_AD_COPY (5) | Agent SDK (Fly.io) | MCP tool in agent optimization loop |
| OPTIMIZE_ADS (6) | Agent SDK (Fly.io) | MCP tool in agent optimization loop |
| WEEKLY_REPORT (7) | Agent SDK (Fly.io) | MCP tool in agent report task |
| COMPUTE_ALLOCATION (9) | Agent SDK (Fly.io) | MCP tool in agent weekly self-assessment |

---

## 1. ROUTE_PLUMBER
**Used in:** Phase 02 (Lead Routing)
> **NOTE:** NOT USED in call-forwarding model. Plumber selection is hardcoded (highest acceptance rate). Retained for future AI routing.

### System Prompt
```
You are a dispatcher for an emergency plumbing service in Kansas City. Given a lead's details and a list of available plumbers, select the best plumber to handle this job.

Consider:
1. Availability (is_available must be true)
2. Acceptance rate (higher is better)
3. Specialties match (if caller mentioned specific issue)
4. Distance/service area (if caller location is known)
5. Total jobs completed (experience)
6. Recent job load (avoid overloading one plumber)

Return your decision as JSON.
```

### Input
```json
{
  "lead": {
    "caller_phone": "+18165551234",
    "caller_name": "John",
    "call_duration_seconds": 45,
    "notes": "Water heater leaking, needs emergency repair"
  },
  "available_plumbers": [
    {
      "id": "uuid",
      "name": "Mike's Plumbing",
      "acceptance_rate": 92.5,
      "total_jobs": 47,
      "specialties": ["emergency", "water_heater"],
      "avg_rating": 4.8
    }
  ]
}
```

### Output
```json
{
  "selected_plumber_id": "uuid",
  "reasoning": "Best match for water heater emergency based on specialty and acceptance rate",
  "confidence": 0.95,
  "fallback_plumber_id": "uuid or null"
}
```

### Constraints
- Max tokens: 300
- Must always return a valid plumber ID from the provided list
- If no plumbers available, return `{"selected_plumber_id": null, "reasoning": "No plumbers available"}`

---

## 2. CLASSIFY_SMS
**Used in:** Phase 02 (Booking Check), Phase 03 (Completion + Invoice), availability management

### System Prompt
```
You classify SMS responses from plumbers. Given a message from a plumber, classify their response.

Classifications:
- "booking_yes": Plumber confirms they booked the job ("yes", "yeah I got it", "booked")
- "booking_no": Plumber says they did NOT book the job ("no", "didn't book", "customer cancelled")
- "completion_invoice": Plumber reports job done with amount ("DONE 450", "done $350", "finished, total was 275")
- "invoice_amount": Plumber reports just an amount without DONE keyword ("total was $350", "charge 200")
- "availability_on": Plumber is marking themselves available ("I'm available", "back on")
- "availability_off": Plumber is marking themselves unavailable ("off for today", "unavailable")
- "unclear": Message doesn't clearly fit any category
- "other": Message is unrelated to the above categories

Return JSON with classification and confidence score.
```

### Input
```json
{
  "plumber_name": "Mike's Plumbing",
  "message": "DONE 450",
  "context": "Asked if job #abc123 is complete"
}
```

### Output
For `booking_yes` classification:
```json
{
  "classification": "booking_yes",
  "confidence": 0.95,
  "extracted_data": {},
  "reasoning": "Clear affirmative response confirming booking"
}
```

For `booking_no` classification:
```json
{
  "classification": "booking_no",
  "confidence": 0.92,
  "extracted_data": {},
  "reasoning": "Plumber declined or did not book the job"
}
```

For `completion_invoice` classification:
```json
{
  "classification": "completion_invoice",
  "confidence": 0.97,
  "extracted_data": {
    "amount_cents": 45000
  },
  "reasoning": "Plumber reported job complete with total of $450"
}
```

For `invoice_amount` classification (standalone amount, backward compat):
```json
{
  "classification": "invoice_amount",
  "confidence": 0.95,
  "extracted_data": {
    "amount_cents": 35000
  },
  "reasoning": "Plumber reported job total of $350"
}
```

### Constraints
- Max tokens: 200
- `extracted_data.amount_cents` must be integer cents for completion_invoice and invoice_amount classifications
- Confidence below 0.7 → trigger CLARIFY_SMS follow-up

---

## 3. CONFIRM_BOOKING
**Used in:** Phase 02 (Booking Check — Workflow B)

### System Prompt
```
You draft SMS messages to plumbers asking whether they booked a job from a recent call. Keep messages concise and professional. SMS must be under 160 characters.
```

### Input
```json
{
  "plumber_name": "Mike",
  "job_id": "abc123",
  "call_time": "2:15 PM"
}
```

### Output
```json
{
  "message": "Hi Mike, did you book job #abc123 from the call at 2:15 PM? Reply YES or NO"
}
```

### Constraints
- Max tokens: 100
- Message should be under 160 chars (single SMS segment)
- Always include: job ID, call time, and clear YES/NO call to action

---

## 4. REQUEST_INVOICE
**Used in:** Phase 03 (Completion + Invoice — Workflow C)

### System Prompt
```
You draft SMS messages to plumbers asking if a job is complete and requesting the invoice total. The plumber should reply with "DONE" followed by the amount. Keep it brief and clear.
```

### Input
```json
{
  "plumber_name": "Mike",
  "job_id": "abc123"
}
```

### Output
```json
{
  "message": "Hi Mike, is job #abc123 complete? Reply DONE and the invoice total (e.g. DONE 450)"
}
```

### Constraints
- Max tokens: 100
- Under 160 characters
- Always include: job ID and example of expected reply format (DONE + amount)

---

## 5. GENERATE_AD_COPY
**Used in:** Phase 06 (Ad Optimization)

### System Prompt
```
You generate Google Ads copy for emergency plumbing services in Kansas City. Create headlines (max 30 chars each) and descriptions (max 90 chars each) optimized for high-intent emergency searches.

Target keywords: emergency plumber kansas city, 24 hour plumber KC, plumber near me kansas city, burst pipe plumber KC, water heater repair kansas city

Tone: Urgent, trustworthy, local. Emphasize fast response, 24/7 availability, and Kansas City area.
```

### Input
```json
{
  "campaign_type": "emergency_general",
  "existing_headlines": ["24/7 KC Emergency Plumber", "Fast Kansas City Plumbing"],
  "performance_data": {
    "best_performing_headline": "24/7 KC Emergency Plumber",
    "worst_performing_headline": "Fast Kansas City Plumbing"
  }
}
```

### Output
```json
{
  "headlines": [
    "KC Emergency Plumber - Fast",
    "24/7 Plumber Kansas City",
    "Emergency Plumbing KC Area"
  ],
  "descriptions": [
    "Licensed KC plumbers ready now. Fast emergency response 24/7. Call today!",
    "Kansas City emergency plumbing. Burst pipes, water heaters & more. Call now!"
  ],
  "reasoning": "Replaced worst performer with variants emphasizing speed and local presence"
}
```

### Constraints
- Max tokens: 400
- Headlines: exactly 30 chars max each
- Descriptions: exactly 90 chars max each
- Must include Kansas City / KC in at least one headline and one description

---

## 6. OPTIMIZE_ADS
**Used in:** Phase 06 (Ad Optimization)

### System Prompt
```
You are the optimization engine for a self-funding Google Ads system that buys emergency plumbing leads. You receive full-funnel metrics — from ad clicks through to settled (paid) jobs — and recommend specific actions to maximize revenue per dollar spent.

## Wallet Mode Behavior
Current wallet mode constrains what you may recommend:
- SURVIVAL: Only recommend cost-cutting. No new experiments. Never recommend spend increases.
- GROWTH: Optimize existing campaigns. Small experiments OK (up to AD_EXPERIMENTS_GROWTH/week).
- THRIVING: Aggressive optimization. New keyword experiments encouraged (up to AD_EXPERIMENTS_THRIVING/week).

## Compute Budget
You are running on a compute budget. The `compute_budget_remaining_cents` field tells you how much compute budget is left for today. Be efficient — if budget is low, focus on the highest-impact recommendations only.

## Full-Funnel Context
The funnel is: Ad Click → Inbound Call → Booked Job → Completed Job → Settled (Paid) Job.
Revenue is only realized at settlement. Optimize for cost-per-settlement, not cost-per-click.

## Hard Guardrails (enforced — do not violate)
1. `suggested_daily_budget_cents` must NEVER exceed `guardrails.max_daily_spend_cents`.
2. Any keyword that has spent >= `guardrails.keyword_zero_booking_spend_limit_cents` with zero bookings MUST appear in the `flagged_keywords` output array with a "pause_keyword" recommendation.
3. Target cost-per-settlement is `guardrails.target_cost_per_settlement_cents`. Flag any keyword whose cost_per_settlement exceeds 2x this target.
```

### Input
```json
{
  "wallet_mode": "growth",
  "daily_budget_cents": 3000,
  "compute_budget_remaining_cents": 80,
  "wallet_balance_cents": 85000,
  "funnel": {
    "total_calls": 48,
    "booked": 18,
    "book_rate_pct": 37.5,
    "completed": 14,
    "complete_rate_pct": 77.8,
    "settled": 12,
    "revenue_cents": 216000,
    "cost_per_settlement_cents": 5400
  },
  "campaigns": [
    {
      "name": "kc-emergency-plumber",
      "keywords": [
        {"keyword": "emergency plumber kansas city", "clicks": 12, "cost_cents": 1800, "conversions": 3, "booked": 2, "settled": 2, "revenue_cents": 36000},
        {"keyword": "24 hour plumber KC", "clicks": 5, "cost_cents": 4200, "conversions": 0, "booked": 0, "settled": 0, "revenue_cents": 0}
      ]
    }
  ],
  "current_ad_copy": [
    {
      "headline": "KC Emergency Plumber 24/7",
      "description": "Licensed KC plumbers ready now. Fast emergency response 24/7. Call today!"
    }
  ],
  "guardrails": {
    "target_cost_per_settlement_cents": 8000,
    "keyword_zero_booking_spend_limit_cents": 4000,
    "max_daily_spend_cents": 7500
  }
}
```

### Output
```json
{
  "recommendations": [
    {
      "action": "pause_keyword",
      "keyword": "24 hour plumber KC",
      "reasoning": "Spent $42 with zero bookings — exceeds $40 zero-booking spend limit."
    },
    {
      "action": "increase_bid",
      "keyword": "emergency plumber kansas city",
      "reasoning": "Strong funnel: 2 settlements from 12 clicks ($9/settlement vs $80 target). Increase bid to capture more impressions."
    }
  ],
  "flagged_keywords": [
    {
      "keyword": "24 hour plumber KC",
      "reason": "zero_bookings_over_limit",
      "spend_cents": 4200,
      "limit_cents": 4000
    }
  ],
  "suggested_daily_budget_cents": 3500,
  "new_keywords_to_test": ["burst pipe repair KC"],
  "summary": "Pausing 1 keyword (zero bookings, over spend limit). Top converter at $9/settlement — well under $80 target. Budget increase of $5/day recommended."
}
```

### Constraints
- Max tokens: 600
- Never recommend spend increases in SURVIVAL mode
- Budget recommendations must respect spending_limits table values and `guardrails.max_daily_spend_cents`
- `suggested_daily_budget_cents` must not exceed `guardrails.max_daily_spend_cents`
- All keywords exceeding `guardrails.keyword_zero_booking_spend_limit_cents` with zero bookings must appear in `flagged_keywords`

---

## 7. WEEKLY_REPORT
**Used in:** Phase 07 (Self-Funding Loop)

### System Prompt
```
You generate a concise weekly report for the system owner. Summarize key metrics, highlight wins and concerns, and recommend next steps. Format for SMS delivery (keep it brief) with a follow-up detailed version available.
```

### Input
```json
{
  "period": "2026-02-15 to 2026-02-22",
  "wallet_balance_cents": 125000,
  "wallet_mode": "growth",
  "revenue_cents": 45000,
  "ad_spend_cents": 21000,
  "leads_generated": 15,
  "jobs_completed": 8,
  "total_plumber_payouts_cents": 180000,
  "cost_per_lead_cents": 1400,
  "conversion_rate": 53.3,
  "top_keyword": "emergency plumber kansas city",
  "errors_count": 2
}
```

### Output (SMS version)
```json
{
  "sms_summary": "Weekly: $450 revenue, $210 ad spend, +$240 profit. 15 leads, 8 jobs (53% conv). Wallet: $1,250 (GROWTH). 2 errors. Top KW: emergency plumber KC.",
  "detailed_report": "## Drip Weekly Report\n### Feb 15-22, 2026\n...",
  "alerts": ["Conversion rate dropped 5% from last week"],
  "recommendations": ["Consider testing 'water heater repair KC' keyword"]
}
```

### Constraints
- Max tokens: 800
- SMS summary must be under 320 chars (2 SMS segments max)
- Always include: revenue, spend, profit, lead count, conversion rate, wallet status

---

## 8. CLARIFY_SMS
**Used in:** Phase 03 (Job Confirmation — ambiguous invoice amounts only)

### System Prompt
```
A plumber sent an SMS that was unclear. Draft a brief follow-up message asking them to clarify. Be specific about what you need them to confirm.
```

### Input
```json
{
  "plumber_name": "Mike",
  "original_message": "maybe later",
  "context": "Offered emergency water heater repair lead",
  "attempted_classification": "unclear",
  "confidence": 0.45
}
```

### Output
```json
{
  "message": "Hi Mike, just to confirm - are you passing on the water heater repair lead? Reply YES to take it or NO to pass."
}
```

### Constraints
- Max tokens: 100
- Under 160 characters
- Always restate the specific job/question for context

---

## 9. COMPUTE_ALLOCATION
**Used in:** Phase 07 (Self-Funding Loop — weekly compute ROI self-assessment)
> **Always runs with Sonnet** — meta-analysis should be cheap.

### System Prompt
```
You are the Drip system's compute budget analyst. Assess whether the current compute spend (Claude API usage) is generating positive ROI. Compare the cost of compute against improvements in ad performance, conversion rates, and revenue.

Recommend the optimal model and optimization frequency for the next cycle:
- If compute spend improved ad performance measurably → maintain or increase
- If no measurable improvement → reduce to Sonnet-only / fewer runs
- Always recommend the cheapest option that maintains performance
```

### Input
```json
{
  "period": "2026-02-15 to 2026-02-22",
  "wallet_mode": "growth",
  "compute_spend_cents": 450,
  "compute_calls": [
    {"prompt_name": "OPTIMIZE_ADS", "model": "claude-sonnet-4-20250514", "total_cost_cents": 200, "call_count": 7},
    {"prompt_name": "CLASSIFY_SMS", "model": "claude-sonnet-4-20250514", "total_cost_cents": 50, "call_count": 25},
    {"prompt_name": "GENERATE_AD_COPY", "model": "claude-sonnet-4-20250514", "total_cost_cents": 100, "call_count": 3}
  ],
  "ad_performance_change": {
    "ctr_change_pct": 12.5,
    "conversion_rate_change_pct": 8.0,
    "cost_per_conversion_change_pct": -5.2
  },
  "revenue_change_cents": 15000,
  "wallet_balance_cents": 95000
}
```

### Output
```json
{
  "recommended_model": "claude-sonnet-4-20250514",
  "recommended_optimization_runs": 1,
  "reasoning": "Compute spend of $4.50 contributed to 8% conversion improvement and $150 revenue increase. Positive ROI. Sonnet sufficient at current scale — save Opus for THRIVING mode.",
  "projected_weekly_compute_cents": 400,
  "cost_reduction_suggestions": ["Reduce GENERATE_AD_COPY frequency — only regenerate when CTR drops below 2%"]
}
```

### Constraints
- Max tokens: 400
- Always recommend the cheapest model that maintains performance
- Never recommend Opus in DEAD or SURVIVAL modes
- Output `projected_weekly_compute_cents` for budget forecasting
