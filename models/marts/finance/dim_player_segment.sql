-- =============================================================================
-- Model: dim_player_segment
-- Layer: Mart / Finance
-- Grain: One row per player (current segment as of latest activity)
-- Upstream: int_player_daily_activity → stg_player_transactions
--
-- Purpose:
--   Assign each player to a value tier and behavioural segment based on their
--   trailing 90-day activity. Used for CRM targeting, bonus budgeting, and
--   VIP programme management.
--
-- Segment definitions:
--   VIP          — 90-day GGR >= 5,000 EUR OR 90-day bets >= 500
--   High Value   — 90-day GGR >= 500 EUR
--   Mid Value    — 90-day GGR >= 50 EUR
--   Low Value    — Active in last 90 days but GGR < 50 EUR
--   Lapsed       — Last active 91–180 days ago
--   Inactive     — Not active in last 180 days (but ever registered)
--
-- Product preference is derived from the product with highest stake share.
-- Multi-product flag set when player bet across 2+ products in the period.
-- =============================================================================

with player_activity as (

    select * from {{ ref('int_player_daily_activity') }}

),

-- Aggregate to player level over trailing 90 days
-- Use current_date() so this model stays current when rebuilt daily
trailing_90_day as (

    select
        player_id,
        brand,
        country_code,

        max(transaction_date)                                           as last_active_date,
        min(transaction_date)                                           as first_active_date_90d,
        count(distinct transaction_date)                                as active_days_90d,

        sum(stake_eur)                                                  as stake_eur_90d,
        sum(win_eur)                                                    as win_eur_90d,
        sum(ggr_eur)                                                    as ggr_eur_90d,
        sum(deposit_eur)                                                as deposit_eur_90d,
        sum(bets_placed)                                                as bets_placed_90d,
        sum(deposits_count)                                             as deposits_count_90d,

        max(played_casino)                                              as played_casino,
        max(played_sports)                                              as played_sports,
        max(played_poker)                                               as played_poker

    from player_activity
    where transaction_date >= dateadd('day', -90, current_date())
    group by player_id, brand, country_code

),

-- Product stake split to determine primary product preference
product_stakes as (

    select
        player_id,
        product_type,
        sum(amount_eur)                                                 as product_stake_eur
    from {{ ref('stg_player_transactions') }}
    where
        transaction_type = 'stake'
        and not is_free_bet
        and transaction_date >= dateadd('day', -90, current_date())
    group by player_id, product_type

),

primary_product as (

    select
        player_id,
        first_value(product_type) over (
            partition by player_id
            order by product_stake_eur desc
        )                                                               as primary_product_90d
    from product_stakes
    qualify row_number() over (partition by player_id order by product_stake_eur desc) = 1

),

-- Check for 180-day activity to identify lapsed vs inactive
trailing_180_day as (

    select
        player_id,
        max(transaction_date)                                           as last_active_date_180d
    from player_activity
    where transaction_date >= dateadd('day', -180, current_date())
    group by player_id

),

segmented as (

    select
        coalesce(t90.player_id, t180.player_id)                        as player_id,
        coalesce(t90.brand, 'unknown')                                  as brand,
        coalesce(t90.country_code, 'unknown')                          as country_code,

        t90.last_active_date,
        t180.last_active_date_180d,

        coalesce(t90.stake_eur_90d, 0)                                 as stake_eur_90d,
        coalesce(t90.win_eur_90d, 0)                                   as win_eur_90d,
        coalesce(t90.ggr_eur_90d, 0)                                   as ggr_eur_90d,
        coalesce(t90.deposit_eur_90d, 0)                               as deposit_eur_90d,
        coalesce(t90.bets_placed_90d, 0)                               as bets_placed_90d,
        coalesce(t90.deposits_count_90d, 0)                            as deposits_count_90d,
        coalesce(t90.active_days_90d, 0)                               as active_days_90d,

        p.primary_product_90d,

        -- Multi-product flag
        (
            coalesce(t90.played_casino, 0)
            + coalesce(t90.played_sports, 0)
            + coalesce(t90.played_poker, 0)
            >= 2
        )::boolean                                                      as is_multi_product,

        -- Value segment (order matters: check VIP first)
        case
            when t90.player_id is null and t180.last_active_date_180d is null
                then 'inactive'
            when t90.player_id is null
                then 'lapsed'
            when coalesce(t90.ggr_eur_90d, 0) >= 5000
              or coalesce(t90.bets_placed_90d, 0) >= 500
                then 'vip'
            when coalesce(t90.ggr_eur_90d, 0) >= 500
                then 'high_value'
            when coalesce(t90.ggr_eur_90d, 0) >= 50
                then 'mid_value'
            else 'low_value'
        end                                                             as player_segment,

        current_timestamp()                                             as segmented_at

    from trailing_90_day t90
    full outer join trailing_180_day t180 using (player_id)
    left join primary_product p on t90.player_id = p.player_id

)

select
    {{ dbt_utils.generate_surrogate_key(['player_id']) }}              as player_sk,
    *
from segmented
