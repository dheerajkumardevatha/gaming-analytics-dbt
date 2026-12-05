-- =============================================================================
-- Singular Test: assert_ggr_non_negative
-- =============================================================================
-- Purpose:
--   Detect sustained negative GGR at the product × country grain over a
--   rolling 7-day window. A single negative GGR day is expected (jackpots,
--   promos), but if GGR is negative in aggregate over 7 consecutive days for
--   a given product × country, that signals a data issue (e.g., wins being
--   double-counted, stakes missing from the pipeline).
--
-- How dbt singular tests work:
--   The test passes when this query returns ZERO rows.
--   Each row returned is treated as a test failure.
--
-- What this catches:
--   - Stakes pipeline dropping rows (ggr becomes deeply negative)
--   - Win events duplicated in the source
--   - Currency conversion errors causing amount_eur to blow up
--   - Incorrect voided transaction filtering (wins counted, stakes not)
--
-- What this does NOT catch (intentional exclusions):
--   - Single-day negative GGR (normal jackpot days) → filtered out
--   - Negative GGR for very small groups (<10 bets) → too noisy
-- =============================================================================

with daily_ggr as (

    select
        transaction_date,
        product_type,
        country_code,
        brand,
        sum(ggr_eur)        as ggr_eur,
        sum(total_bets)     as total_bets

    from {{ ref('fct_ggr_daily') }}

    -- Only look at the last 30 days to keep the test fast
    where transaction_date >= dateadd('day', -30, current_date())

    group by transaction_date, product_type, country_code, brand

),

rolling_7d as (

    select
        transaction_date,
        product_type,
        country_code,
        brand,
        ggr_eur,
        total_bets,

        -- 7-day rolling GGR sum (current day + 6 prior)
        sum(ggr_eur) over (
            partition by product_type, country_code, brand
            order by transaction_date
            rows between 6 preceding and current row
        )                   as rolling_7d_ggr_eur,

        -- 7-day rolling bet count (to exclude low-volume noise)
        sum(total_bets) over (
            partition by product_type, country_code, brand
            order by transaction_date
            rows between 6 preceding and current row
        )                   as rolling_7d_bets

    from daily_ggr

)

-- Return rows where the 7-day rolling GGR is negative AND volume is meaningful.
-- Each returned row = one test failure.
select
    transaction_date,
    product_type,
    country_code,
    brand,
    rolling_7d_ggr_eur,
    rolling_7d_bets,
    'Sustained negative GGR over 7 days with significant bet volume' as failure_reason

from rolling_7d
where
    rolling_7d_ggr_eur < -1000      -- More than €1,000 negative (not just rounding)
    and rolling_7d_bets >= 100       -- At least 100 bets to exclude noise
    -- Only flag complete 7-day windows (need 7 days of data to roll)
    and transaction_date >= dateadd('day', -23, current_date())
