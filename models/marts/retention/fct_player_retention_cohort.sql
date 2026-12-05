-- =============================================================================
-- Model: fct_player_retention_cohort
-- Layer: Mart / Retention
-- Grain: One row per cohort_month × retention_period
-- Upstream: int_player_daily_activity, stg_player_transactions
--
-- Purpose:
--   Cohort retention analysis showing D1, D7, D14, D30, D60, D90 retention
--   rates for player cohorts grouped by their first transaction month.
--
-- Cohort definition:
--   A player's cohort is determined by the calendar month of their first
--   real-money transaction (not registration — registration can happen weeks
--   before first play).
--
-- Retained definition:
--   A player is "retained" in a period if they placed at least one real-money
--   bet in that window. The window is calculated from the player's individual
--   first transaction date, not the cohort start date.
--
--   D1  = active on day 1 (days 1–1 after first transaction)
--   D7  = active in days 2–7
--   D14 = active in days 8–14
--   D30 = active in days 15–30
--   D60 = active in days 31–60
--   D90 = active in days 61–90
--
-- Only complete cohorts are shown. A cohort is "complete" for a period if
-- enough calendar time has passed for all players in the cohort to have
-- had the opportunity to be retained. E.g., the D30 rate for the current
-- month's cohort won't be shown until 30 days after the cohort's end date.
-- =============================================================================

with player_activity as (

    select * from {{ ref('int_player_daily_activity') }}

),

-- Step 1: Find each player's first transaction date (cohort anchor)
player_first_txn as (

    select
        player_id,
        brand,
        country_code,
        min(transaction_date)                                           as first_transaction_date,
        date_trunc('month', min(transaction_date))                     as cohort_month

    from player_activity
    where bets_placed > 0  -- Only count days with actual betting activity
    group by player_id, brand, country_code

),

-- Step 2: For each player, generate their activity flags per retention period
-- We join activity back to itself using the first transaction date as the anchor
player_retention_flags as (

    select
        pf.player_id,
        pf.cohort_month,
        pf.first_transaction_date,
        pf.brand,
        pf.country_code,

        -- D1: active on calendar day 1 after first transaction
        max(case
            when pa.transaction_date = pf.first_transaction_date + 1
             and pa.bets_placed > 0
            then 1 else 0
        end)                                                            as retained_d1,

        -- D7: active at some point in days 2-7
        max(case
            when pa.transaction_date between
                 pf.first_transaction_date + 2
             and pf.first_transaction_date + 7
             and pa.bets_placed > 0
            then 1 else 0
        end)                                                            as retained_d7,

        -- D14: active at some point in days 8-14
        max(case
            when pa.transaction_date between
                 pf.first_transaction_date + 8
             and pf.first_transaction_date + 14
             and pa.bets_placed > 0
            then 1 else 0
        end)                                                            as retained_d14,

        -- D30: active at some point in days 15-30
        max(case
            when pa.transaction_date between
                 pf.first_transaction_date + 15
             and pf.first_transaction_date + 30
             and pa.bets_placed > 0
            then 1 else 0
        end)                                                            as retained_d30,

        -- D60: active at some point in days 31-60
        max(case
            when pa.transaction_date between
                 pf.first_transaction_date + 31
             and pf.first_transaction_date + 60
             and pa.bets_placed > 0
            then 1 else 0
        end)                                                            as retained_d60,

        -- D90: active at some point in days 61-90
        max(case
            when pa.transaction_date between
                 pf.first_transaction_date + 61
             and pf.first_transaction_date + 90
             and pa.bets_placed > 0
            then 1 else 0
        end)                                                            as retained_d90

    from player_first_txn pf
    left join player_activity pa
        on pf.player_id = pa.player_id
       and pf.brand = pa.brand
    group by
        pf.player_id,
        pf.cohort_month,
        pf.first_transaction_date,
        pf.brand,
        pf.country_code

),

-- Step 3: Aggregate to cohort level
cohort_aggregated as (

    select
        cohort_month,
        brand,
        country_code,

        count(distinct player_id)                                       as cohort_size,

        sum(retained_d1)                                                as retained_d1_count,
        sum(retained_d7)                                                as retained_d7_count,
        sum(retained_d14)                                               as retained_d14_count,
        sum(retained_d30)                                               as retained_d30_count,
        sum(retained_d60)                                               as retained_d60_count,
        sum(retained_d90)                                               as retained_d90_count,

        -- Cohort maturity: the month the cohort is "complete" for each period
        -- A cohort is complete for DX when today >= cohort_month + X days + 1 month buffer
        min(first_transaction_date) + 1                                 as cohort_start_plus_1d,
        min(first_transaction_date) + 7                                 as cohort_start_plus_7d,
        min(first_transaction_date) + 14                                as cohort_start_plus_14d,
        min(first_transaction_date) + 30                                as cohort_start_plus_30d,
        min(first_transaction_date) + 60                                as cohort_start_plus_60d,
        min(first_transaction_date) + 90                                as cohort_start_plus_90d

    from player_retention_flags
    group by cohort_month, brand, country_code

),

-- Step 4: Calculate rates and add completeness flags
with_rates as (

    select
        {{ dbt_utils.generate_surrogate_key([
            'cohort_month',
            'brand',
            'country_code'
        ]) }}                                                           as cohort_sk,

        cohort_month,
        brand,
        country_code,
        cohort_size,

        retained_d1_count,
        retained_d7_count,
        retained_d14_count,
        retained_d30_count,
        retained_d60_count,
        retained_d90_count,

        -- Retention rates (null when cohort is not yet complete for that period)
        case when current_date() >= cohort_start_plus_1d
             then {{ safe_divide('retained_d1_count * 100.0', 'cohort_size') }}
        end                                                             as retention_rate_d1,

        case when current_date() >= cohort_start_plus_7d
             then {{ safe_divide('retained_d7_count * 100.0', 'cohort_size') }}
        end                                                             as retention_rate_d7,

        case when current_date() >= cohort_start_plus_14d
             then {{ safe_divide('retained_d14_count * 100.0', 'cohort_size') }}
        end                                                             as retention_rate_d14,

        case when current_date() >= cohort_start_plus_30d
             then {{ safe_divide('retained_d30_count * 100.0', 'cohort_size') }}
        end                                                             as retention_rate_d30,

        case when current_date() >= cohort_start_plus_60d
             then {{ safe_divide('retained_d60_count * 100.0', 'cohort_size') }}
        end                                                             as retention_rate_d60,

        case when current_date() >= cohort_start_plus_90d
             then {{ safe_divide('retained_d90_count * 100.0', 'cohort_size') }}
        end                                                             as retention_rate_d90,

        -- Completeness flags for BI tools to filter incomplete cohorts
        (current_date() >= cohort_start_plus_1d)::boolean              as is_d1_complete,
        (current_date() >= cohort_start_plus_7d)::boolean              as is_d7_complete,
        (current_date() >= cohort_start_plus_14d)::boolean             as is_d14_complete,
        (current_date() >= cohort_start_plus_30d)::boolean             as is_d30_complete,
        (current_date() >= cohort_start_plus_60d)::boolean             as is_d60_complete,
        (current_date() >= cohort_start_plus_90d)::boolean             as is_d90_complete

    from cohort_aggregated

)

select * from with_rates
