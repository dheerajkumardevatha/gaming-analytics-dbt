-- =============================================================================
-- Model: fct_deposit_funnel
-- Layer: Mart / Product
-- Grain: One row per day × brand × platform × payment_method
-- Upstream: stg_player_transactions, stg_sessions
--
-- Purpose:
--   Deposit conversion funnel from session-level deposit intent to confirmed
--   deposit. Used by the payments and product teams to identify where players
--   abandon the deposit flow.
--
-- Funnel steps:
--   1. deposits_initiated    — player started a deposit flow (from stg_sessions)
--   2. deposits_submitted    — player submitted payment details
--   3. deposits_processing   — payment gateway accepted the request
--   4. deposits_confirmed    — deposit landed in player account
--
-- Steps 2-4 come from the transaction table using transaction_type flags.
-- Step 1 comes from session-level deposit_initiated counts.
--
-- Note: First deposit conversion is tracked separately (first_deposit_rate)
-- as it has very different characteristics from repeat deposits.
-- =============================================================================

with sessions as (

    select
        session_date,
        brand,
        platform,
        country_code,
        sum(deposits_initiated)                                         as deposits_initiated
    from {{ ref('stg_sessions') }}
    group by session_date, brand, platform, country_code

),

transactions as (

    select * from {{ ref('stg_player_transactions') }}
    where transaction_type in ('deposit', 'deposit_submitted', 'deposit_processing')

),

deposit_steps as (

    select
        transaction_date,
        brand,
        platform,
        country_code,
        lower(trim(coalesce(payment_method, 'unknown')))                as payment_method,

        count(
            case when transaction_type = 'deposit_submitted' then transaction_id end
        )                                                               as deposits_submitted,

        count(
            case when transaction_type = 'deposit_processing' then transaction_id end
        )                                                               as deposits_processing,

        count(
            case when transaction_type = 'deposit' then transaction_id end
        )                                                               as deposits_confirmed,

        sum(
            case when transaction_type = 'deposit' then amount_eur else 0 end
        )                                                               as confirmed_deposit_eur,

        -- Average confirmed deposit size
        avg(
            case when transaction_type = 'deposit' then amount_eur end
        )                                                               as avg_deposit_eur,

        count(distinct
            case when transaction_type = 'deposit' then player_id end
        )                                                               as unique_depositing_players

    from transactions
    group by
        transaction_date,
        brand,
        platform,
        country_code,
        payment_method

),

joined as (

    select
        coalesce(d.transaction_date, s.session_date)                   as event_date,
        coalesce(d.brand, s.brand)                                      as brand,
        coalesce(d.platform, s.platform)                                as platform,
        coalesce(d.country_code, s.country_code)                       as country_code,
        coalesce(d.payment_method, 'unknown')                          as payment_method,

        coalesce(s.deposits_initiated, 0)                              as deposits_initiated,
        coalesce(d.deposits_submitted, 0)                              as deposits_submitted,
        coalesce(d.deposits_processing, 0)                             as deposits_processing,
        coalesce(d.deposits_confirmed, 0)                              as deposits_confirmed,

        coalesce(d.confirmed_deposit_eur, 0)                           as confirmed_deposit_eur,
        d.avg_deposit_eur,
        coalesce(d.unique_depositing_players, 0)                       as unique_depositing_players

    from deposit_steps d
    full outer join sessions s
        on d.transaction_date = s.session_date
       and d.brand = s.brand
       and d.platform = s.platform
       and d.country_code = s.country_code

),

with_rates as (

    select
        {{ dbt_utils.generate_surrogate_key([
            'event_date',
            'brand',
            'platform',
            'country_code',
            'payment_method'
        ]) }}                                                           as deposit_funnel_sk,

        event_date,
        brand,
        platform,
        country_code,
        payment_method,

        deposits_initiated,
        deposits_submitted,
        deposits_processing,
        deposits_confirmed,

        -- Overall conversion: initiated → confirmed
        {{ safe_divide('deposits_confirmed * 100.0', 'deposits_initiated') }}
                                                                        as initiated_to_confirmed_pct,

        -- Step-level conversion rates
        {{ safe_divide('deposits_submitted * 100.0', 'deposits_initiated') }}
                                                                        as initiated_to_submitted_pct,

        {{ safe_divide('deposits_processing * 100.0', 'deposits_submitted') }}
                                                                        as submitted_to_processing_pct,

        {{ safe_divide('deposits_confirmed * 100.0', 'deposits_processing') }}
                                                                        as processing_to_confirmed_pct,

        -- Drop-offs
        (deposits_initiated - deposits_submitted)                      as dropped_at_submission,
        (deposits_submitted - deposits_processing)                     as dropped_at_processing,
        (deposits_processing - deposits_confirmed)                     as dropped_at_confirmation,

        -- Revenue
        confirmed_deposit_eur,
        avg_deposit_eur,
        unique_depositing_players

    from joined

)

select * from with_rates
