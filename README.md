# gaming-analytics-dbt

A production dbt project for gaming analytics covering GGR reporting, player retention cohorts, login funnels, and deposit conversion. Built for a multi-brand operator running casino, sports, and poker products across web and mobile.

---

## What This Solves

Operators running multiple gaming brands accumulate transaction, session, and login data across different source systems. This project standardises that data into a single semantic layer so finance, product, and retention teams can answer questions without writing their own SQL against raw tables.

Specific problems this addresses:
- GGR (Gross Gaming Revenue) fluctuates by brand and product, but raw tables don't normalise currency — analysts were doing ad-hoc EUR conversions
- Retention is tracked inconsistently: some teams use calendar months, others use rolling 30-day windows. This project defines one canonical cohort methodology
- Login funnel analysis requires joining three separate source tables; the mart pre-joins them with consistent step definitions
- Deposit conversion was computed differently by product and marketing — this unifies the definition

---

## DAG Overview

```
raw source tables
      │
      ▼
[staging]          → views, light cleaning, rename to snake_case, cast types
      │
      ▼
[intermediate]     → ephemeral CTEs, business logic, joins across staging
      │
      ▼
[marts]            → tables consumed by BI tools and analysts
   ├── finance/    → GGR, player segments
   ├── product/    → login funnel, deposit funnel
   └── retention/  → cohort retention, churn signals
```

Staging models are intentionally thin — only type casting, renaming, and filtering voided records. All business logic lives in intermediate or marts.

---

## Quick Start

### Prerequisites
- dbt-snowflake >= 1.7.0
- Snowflake account with access to the raw schema
- Python 3.10+

### Setup

```bash
# Clone and install
git clone https://github.com/dheerajdevatha/gaming-analytics-dbt.git
cd gaming-analytics-dbt
pip install dbt-snowflake

# Configure your profile (copy example, fill in credentials)
cp profiles.yml.example ~/.dbt/profiles.yml

# Install packages
dbt deps

# Validate connection
dbt debug

# Run everything
dbt build
```

### Run specific layers

```bash
# Staging only
dbt run --select staging

# Finance mart only
dbt run --select marts.finance

# Single model + its upstream dependencies
dbt run --select +fct_ggr_daily

# Run tests only
dbt test

# Generate and serve docs
dbt docs generate && dbt docs serve
```

---

## Key Models

| Model | Layer | Grain | Description |
|-------|-------|-------|-------------|
| `stg_player_transactions` | Staging | 1 row per transaction | Cleaned transactions: stakes, wins, deposits, withdrawals |
| `stg_sessions` | Staging | 1 row per session | Player sessions with start/end, duration, product |
| `stg_player_logins` | Staging | 1 row per login attempt | Login events with step outcomes and auth method |
| `int_player_daily_activity` | Intermediate | 1 row per player × day | Aggregated daily activity per player across products |
| `int_session_metrics` | Intermediate | 1 row per session | Session-level metrics: duration, bet count, GGR |
| `fct_ggr_daily` | Mart / Finance | 1 row per day × brand × product × country | Daily GGR with hold %, active players, total bets |
| `dim_player_segment` | Mart / Finance | 1 row per player | Current player value tier and behavioral segment |
| `fct_login_funnel` | Mart / Product | 1 row per day × platform × country × auth_method | Login funnel with step completion and drop-off rates |
| `fct_deposit_funnel` | Mart / Product | 1 row per day × brand × platform | Deposit funnel from initiated to confirmed |
| `fct_player_retention_cohort` | Mart / Retention | 1 row per cohort × period | D1/D7/D14/D30 retention rates by acquisition cohort |
| `fct_churn_signals` | Mart / Retention | 1 row per player | Rolling churn probability signals based on activity recency |

---

## Project Conventions

### Naming
- Staging models: `stg_<source_table>`
- Intermediate models: `int_<description>`
- Fact tables: `fct_<subject>`
- Dimension tables: `dim_<entity>`

### Currency
All amount columns in marts are denominated in EUR (`_eur` suffix). Local currency amounts are available in staging (`amount_local_currency` + `currency_code`).

### Dates
- `_date` columns are `DATE` type
- `_timestamp` columns are `TIMESTAMP_NTZ`
- All timestamps are stored in UTC

### GGR Definition
`ggr_eur = total_stake_eur - total_win_eur`

Free bets are excluded from stake by default. Set `include_free_bets = true` in your dbt vars to include them.

---

## Seeds

| File | Description |
|------|-------------|
| `dim_country.csv` | 50-row reference table: country code, region, regulatory status, default currency |

---

## Custom Macros

| Macro | Purpose |
|-------|---------|
| `safe_divide(numerator, denominator)` | Division that returns null instead of divide-by-zero error |
| `generate_schema_name(schema, node)` | Routes models to correct Snowflake schemas by layer |

---

## Tests

Built-in dbt tests are defined in `schema.yml`. Custom singular tests live in `tests/`.

| Test | Type | What It Checks |
|------|------|----------------|
| `assert_ggr_non_negative` | Singular | GGR at product + country level should not be persistently negative (flags data issues) |

---

## Packages Used

| Package | Version | Purpose |
|---------|---------|---------|
| dbt-utils | ^1.1.0 | `date_spine`, `generate_surrogate_key`, `safe_divide` helpers |
| dbt-expectations | ^0.10.0 | Extended schema tests (value ranges, row counts, regex) |

---

## Source Data Notes

This project is built against **synthetic/sample data** that mirrors the structure of a real gaming operator's data warehouse. The raw schema contains:

- `raw.player_transactions` — stake, win, deposit, withdrawal events
- `raw.player_sessions` — session lifecycle events
- `raw.player_logins` — authentication funnel events
- `raw.player_registrations` — player account creation

Column names and conventions follow the Entain Business Semantic Layer (BSL) pattern where applicable.
