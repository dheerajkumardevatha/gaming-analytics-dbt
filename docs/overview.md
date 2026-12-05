# gaming_analytics — dbt Project Overview

## What This Project Does

This dbt project builds the analytics semantic layer for a multi-brand gaming operator. It transforms raw event data from Snowflake into clean, tested, documented models that answer three questions the business asks daily:

1. **Finance**: How much GGR did we generate, by brand, product, and market?
2. **Product**: Where are players dropping off in the login and deposit flows?
3. **Retention**: Which player cohorts are churning and who is at risk right now?

---

## DAG Structure

```
raw.player_transactions  ──┐
raw.player_sessions      ──┤──► [staging] ──► [intermediate] ──► [marts]
raw.player_logins        ──┘
raw.player_registrations ──┘
```

### Staging layer

Thin views. No business logic. Responsibilities:
- Rename columns to snake_case
- Cast types (VARCHAR timestamps, 0/1 booleans)
- Filter voided transactions
- Document column meaning

### Intermediate layer

Ephemeral CTEs compiled inline into mart queries. Responsibilities:
- Pre-aggregate to player × day grain (reused by multiple marts)
- Join sessions to transaction amounts
- Keep mart SQL readable by extracting complex joins

### Marts layer

Physical tables rebuilt daily. Three subdomains:

**finance/**
- `fct_ggr_daily` — The GGR reporting table. Brand × product × country × date grain.
- `dim_player_segment` — Current player value tier (VIP, high, mid, low, lapsed, inactive)

**product/**
- `fct_login_funnel` — Login funnel step conversion and drop-off by platform and auth method
- `fct_deposit_funnel` — Deposit conversion from initiated to confirmed by payment method

**retention/**
- `fct_player_retention_cohort` — D1/D7/D14/D30/D60/D90 cohort retention rates
- `fct_churn_signals` — Per-player churn risk band and trailing activity signals

---

## Key Metric Definitions

### GGR (Gross Gaming Revenue)
```
GGR = real-money stakes - wins
```
Free bet stakes are excluded by default. Controlled by `var('include_free_bets')`.

### Hold %
```
Hold % = GGR / Stakes × 100
```
Industry benchmarks: sports 5–8%, casino slots 3–5%, poker 2–4%.

### Cohort Retention (D30)
```
D30 retention = players who bet in days 15–30 after first transaction
                ÷ total players in cohort
                × 100
```
Anchored to the player's individual first transaction date, not the cohort start date.

### Churn Risk Band
| Band | Condition |
|------|-----------|
| healthy | Active in last 7 days, stable or growing activity |
| low | Active in last 14 days, some declining signals |
| medium | Inactive 14–29 days, OR stake dropped >30% vs prior period |
| high | Inactive 30–89 days, OR stake dropped >60% |
| churned | No activity in 90+ days |

---

## Assumptions and Known Limitations

**Currency**
EUR normalisation is computed by an upstream pipeline (not in this project). The `amount_eur` column is taken as-is from the raw table. FX rate methodology is mid-market rate on transaction date.

**Free bets**
The standard GGR definition excludes free bet stakes. Enabling `var('include_free_bets')` will inflate GGR for markets with heavy bonus activity. The free bet cost is tracked separately in `free_bet_stake_eur`.

**Deposit funnel step 1**
Deposits initiated (step 1) comes from session event counts, not a separate transaction type. If a player initiates a deposit outside a tracked session, it will not appear in the funnel. This affects the absolute count of step 1 but not conversion rates between steps 2–4.

**Cohort completeness**
Retention rates are null until the cohort has matured. Use the `is_dX_complete` flags in `fct_player_retention_cohort` to filter your BI queries and avoid showing partial cohort data.

**Churn signals**
The churn risk bands in `fct_churn_signals` are rules-based. They are good enough for CRM triggering but should not be used as a substitute for a proper ML churn model for high-value player decisions.

---

## Running in Production

Models are scheduled via dbt Cloud or Airflow to run once per day, after the raw data loads complete (typically 06:00 UTC).

Build order controlled by dbt's DAG:
1. Seeds (dim_country)
2. Staging models (views — fast)
3. Intermediate models (ephemeral — compiled inline)
4. Finance marts
5. Product marts
6. Retention marts (depends on dim_player_segment from step 4)

Full build time on a Snowflake MEDIUM warehouse: approximately 8–12 minutes.

---

## Contacts

Built and maintained by the Enterprise Analytics team. Raise issues via the data team Slack channel or create a GitHub issue on this repository.
