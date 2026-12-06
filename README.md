# gaming-analytics-dbt

dbt project for gaming analytics — GGR, player retention, login funnels, churn signals, deposit funnel. Built for Snowflake.

The model structure reflects how the analytics layer was actually organised at Entain: raw event data in staging, intermediate aggregations, and business-ready marts that product managers and analysts could query directly without understanding the underlying data model.

---

## Model DAG

```
raw sources
    ↓
staging/          ← clean, rename, cast, filter voided transactions
    ↓
intermediate/     ← join, aggregate at player × day grain
    ↓
marts/
  ├── finance/    ← GGR, player segments
  ├── product/    ← login funnel, deposit funnel
  └── retention/  ← cohort retention, churn signals
```

Staging models are views. Intermediate models are ephemeral (no storage cost). Marts are tables, incrementally updated where the data volume justifies it.

---

## Key models

**`fct_ggr_daily`** — GGR by day × brand × product × country × platform. Grain matters: this model is the single source of truth for GGR, which means it needs to be exactly right. GGR = stakes − wins, pre-calculated at transaction level, aggregated here. Uses the `safe_divide` macro for hold percentage to handle zero-stake edge cases.

**`fct_player_retention_cohort`** — cohort by first transaction month, D1/D7/D14/D30/D60/D90 retention rates. This was the model that showed us player retention had been declining for two quarters before it showed up in GGR — leading indicator vs lagging.

**`fct_login_funnel`** — 4-step funnel: initiated → challenged → authenticated → session started. Segmented by platform, country, auth method. This model is what made the Android 12 OTP issue visible — the drop-off at step 3 by platform wasn't something you could see in aggregate GGR.

**`dim_player_segment`** — VIP/High/Mid/Low/Lapsed/Inactive based on 90-day trailing behaviour. Updated daily. Used by the CRM team to route players to the right campaigns.

**`fct_churn_signals`** — recency and frequency-based churn risk band. Early warning before a player churns, based on declining activity patterns.

---

## Tests

490 lines of schema.yml covering not_null, unique, accepted_values, relationships, and dbt_expectations range checks across all models. The `assert_ggr_non_negative` custom singular test catches the edge case where a data quality issue causes sustained negative GGR — not just a row-level check but a 7-day rolling window check with a minimum volume threshold to avoid false alarms on low-traffic days.

---

## Running locally with DuckDB

```bash
pip install dbt-duckdb
dbt run --profiles-dir . --target dev
dbt test
```

Profiles in `profiles.yml.example` — copy and edit with your connection details.

---

## Stack
dbt · Snowflake · SQL · dbt-utils · dbt-expectations
