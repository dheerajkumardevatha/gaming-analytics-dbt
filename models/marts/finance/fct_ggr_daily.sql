-- =============================================================================
-- Model: fct_ggr_daily
-- Layer: Mart / Finance
-- Grain: One row per day × brand × product_type × country_code
-- Upstream: int_player_daily_activity → stg_player_transactions
--
-- Purpose:
--   Daily GGR reporting fact table, the primary table used by the finance
--   team for P&L reporting and by BI tools for GGR dashboards.
--
-- GGR definition used here:
--   GGR = total real-money stakes - total wins
--   Free bet stakes are excluded by default (see dbt var 'include_free_bets').
--
-- Hold % definition:
--   Hold % = GGR / Stakes × 100
--   Industry benchmark: 5–8% for sports, 3–5% for casino slots
--
-- Surrogate key:
--   The surrogate key is a hash of the natural key dimensions so the table
--   can be safely used as a dimension in other models without worrying about
--   integer overflow or join type mismatches.
-- =============================================================================

with transactions as (

    select * from {{ ref('stg_player_transactions') }}

),

daily_metrics as (

    select
        transaction_date,
        brand,
        product_type,
        country_code,
        platform,

        -- Player activity
        count(distinct player_id)                                       as active_players,

        -- Bet volume
        count(
            case when transaction_type = 'stake' then transaction_id end
        )                                                               as total_bets,

        -- Stakes (real money only unless var is set)
        sum(
            case
                when transaction_type = 'stake'
                     and (not is_free_bet or {{ var('include_free_bets') }})
                then amount_eur
                else 0
            end
        )                                                               as total_stake_eur,

        -- Free bet stakes tracked separately for bonus cost reporting
        sum(
            case
                when transaction_type = 'stake' and is_free_bet
                then amount_eur
                else 0
            end
        )                                                               as free_bet_stake_eur,

        -- Wins
        sum(
            case when transaction_type = 'win' then amount_eur else 0 end
        )                                                               as total_win_eur,

        -- GGR (pre-calculated — avoids rounding discrepancy from computing it in BI)
        sum(
            case
                when transaction_type = 'stake'
                     and (not is_free_bet or {{ var('include_free_bets') }})
                then amount_eur
                when transaction_type = 'win' then -amount_eur
                else 0
            end
        )                                                               as ggr_eur,

        -- Deposits (separate from gaming — useful for NGR calculation)
        sum(
            case when transaction_type = 'deposit' then amount_eur else 0 end
        )                                                               as total_deposit_eur,
        count(
            case when transaction_type = 'deposit' then transaction_id end
        )                                                               as total_deposits

    from transactions
    group by
        transaction_date,
        brand,
        product_type,
        country_code,
        platform

),

with_derived_metrics as (

    select
        -- Surrogate key for clean joins
        {{ dbt_utils.generate_surrogate_key([
            'transaction_date',
            'brand',
            'product_type',
            'country_code',
            'platform'
        ]) }}                                                           as ggr_daily_sk,

        transaction_date,
        brand,
        product_type,
        country_code,
        platform,

        -- Volume
        active_players,
        total_bets,

        -- Revenue
        total_stake_eur,
        free_bet_stake_eur,
        total_win_eur,
        ggr_eur,

        -- Hold percentage
        {{ safe_divide('ggr_eur * 100.0', 'total_stake_eur') }}       as hold_pct,

        -- Average stake per bet
        {{ safe_divide('total_stake_eur', 'total_bets') }}            as avg_stake_per_bet_eur,

        -- Average GGR per active player
        {{ safe_divide('ggr_eur', 'active_players') }}                as ggr_per_player_eur,

        -- Deposits
        total_deposit_eur,
        total_deposits,

        -- Data quality flag: negative GGR at this grain is unusual but can happen
        -- on days with high jackpot payouts. We flag rather than remove.
        (ggr_eur < 0)::boolean                                        as is_negative_ggr_day

    from daily_metrics

)

select * from with_derived_metrics
