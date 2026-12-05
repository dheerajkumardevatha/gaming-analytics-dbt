-- =============================================================================
-- Model: int_player_daily_activity
-- Layer: Intermediate (ephemeral)
-- Grain: One row per player × transaction_date
-- Upstream: stg_player_transactions
--
-- Purpose:
--   Aggregate per-player, per-day activity metrics across all products.
--   This is a reusable building block used by both the finance mart
--   (fct_ggr_daily) and the retention mart (fct_player_retention_cohort).
--
--   Because this is ephemeral, it compiles as a CTE into downstream models
--   rather than creating a physical table. This keeps the warehouse clean
--   while still DRY-ing up the aggregation logic.
--
-- Free bet handling:
--   By default, free bet stakes are excluded from stake_eur to match the
--   standard GGR definition. Set var('include_free_bets') = true to include.
-- =============================================================================

with transactions as (

    select * from {{ ref('stg_player_transactions') }}

),

daily_aggregated as (

    select
        player_id,
        transaction_date,
        brand,
        country_code,

        -- Stake: optionally exclude free bets (controlled by dbt var)
        sum(
            case
                when transaction_type = 'stake'
                     and (
                         not is_free_bet
                         or {{ var('include_free_bets') }}
                     )
                then amount_eur
                else 0
            end
        )                                                               as stake_eur,

        -- Win (all wins, free or otherwise)
        sum(
            case when transaction_type = 'win' then amount_eur else 0 end
        )                                                               as win_eur,

        -- GGR at player-day level
        sum(
            case
                when transaction_type = 'stake'
                     and (not is_free_bet or {{ var('include_free_bets') }})
                then amount_eur
                when transaction_type = 'win' then -amount_eur
                else 0
            end
        )                                                               as ggr_eur,

        -- Deposits and withdrawals (separate from gaming activity)
        sum(
            case when transaction_type = 'deposit' then amount_eur else 0 end
        )                                                               as deposit_eur,
        sum(
            case when transaction_type = 'withdrawal' then amount_eur else 0 end
        )                                                               as withdrawal_eur,

        -- Volume metrics
        count(
            case when transaction_type = 'stake' then transaction_id end
        )                                                               as bets_placed,
        count(
            case when transaction_type = 'win' then transaction_id end
        )                                                               as wins_settled,
        count(
            case when transaction_type = 'deposit' then transaction_id end
        )                                                               as deposits_count,

        -- Free bet specific
        sum(
            case when transaction_type = 'stake' and is_free_bet then amount_eur else 0 end
        )                                                               as free_bet_stake_eur,

        -- Product mix flags (used for segmentation downstream)
        max(case when product_type = 'casino' and transaction_type = 'stake' then 1 else 0 end)
                                                                        as played_casino,
        max(case when product_type = 'sports' and transaction_type = 'stake' then 1 else 0 end)
                                                                        as played_sports,
        max(case when product_type = 'poker' and transaction_type = 'stake' then 1 else 0 end)
                                                                        as played_poker

    from transactions
    group by
        player_id,
        transaction_date,
        brand,
        country_code

)

select * from daily_aggregated
