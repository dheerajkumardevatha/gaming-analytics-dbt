-- =============================================================================
-- Model: fct_churn_signals
-- Layer: Mart / Retention
-- Grain: One row per player (current signals as of today)
-- Upstream: int_player_daily_activity, dim_player_segment
--
-- Purpose:
--   Rolling churn propensity signals for the CRM and VIP teams.
--   This is NOT a machine learning model — it's a rules-based signal table
--   that identifies players showing early warning signs of churning, so
--   the CRM team can trigger re-engagement campaigns.
--
-- Signals computed:
--   - days_since_last_bet: recency of last activity
--   - activity_trend: comparing last 7 days to previous 7 days
--   - declining_stake: stake in last 14d vs prior 14d
--   - missed_typical_active_days: days player would normally play but didn't
--   - churn_risk_band: low / medium / high / churned based on signal combo
--
-- Churn risk definitions:
--   churned   — no activity in 90+ days
--   high      — no activity in 30-89 days, OR activity dropped >60%
--   medium    — no activity in 14-29 days, OR activity dropped >30%
--   low       — active in last 14 days, some declining signals
--   healthy   — active in last 7 days, stable or growing
-- =============================================================================

with player_activity as (

    select * from {{ ref('int_player_daily_activity') }}

),

player_segments as (

    select
        player_id,
        player_segment,
        primary_product_90d
    from {{ ref('dim_player_segment') }}

),

-- Compute activity windows for each player
activity_windows as (

    select
        player_id,
        brand,
        country_code,

        max(transaction_date)                                           as last_bet_date,
        datediff('day', max(transaction_date), current_date())         as days_since_last_bet,

        -- Last 7 days vs prior 7 days
        sum(case when transaction_date >= current_date() - 7
                 then bets_placed else 0 end)                          as bets_last_7d,
        sum(case when transaction_date between current_date() - 14
                                          and current_date() - 8
                 then bets_placed else 0 end)                          as bets_prior_7d,

        -- Last 14 days vs prior 14 days (for stake trend)
        sum(case when transaction_date >= current_date() - 14
                 then stake_eur else 0 end)                            as stake_last_14d,
        sum(case when transaction_date between current_date() - 28
                                          and current_date() - 15
                 then stake_eur else 0 end)                            as stake_prior_14d,

        -- Typical active days per week (based on last 90-day average)
        count(distinct case
            when transaction_date >= current_date() - 90
             and bets_placed > 0
            then transaction_date
        end)                                                            as active_days_last_90d,

        -- How many of the last 7 calendar days had activity
        count(distinct case
            when transaction_date >= current_date() - 7
             and bets_placed > 0
            then transaction_date
        end)                                                            as active_days_last_7d,

        sum(case when transaction_date >= current_date() - 30
                 then stake_eur else 0 end)                            as stake_last_30d,
        sum(case when transaction_date >= current_date() - 30
                 then ggr_eur else 0 end)                              as ggr_last_30d

    from player_activity
    group by player_id, brand, country_code

),

with_signals as (

    select
        a.player_id,
        a.brand,
        a.country_code,
        s.player_segment,
        s.primary_product_90d,

        a.last_bet_date,
        a.days_since_last_bet,
        a.bets_last_7d,
        a.bets_prior_7d,
        a.stake_last_14d,
        a.stake_prior_14d,
        a.stake_last_30d,
        a.ggr_last_30d,
        a.active_days_last_90d,
        a.active_days_last_7d,

        -- Bet trend: positive = increasing, negative = declining
        (a.bets_last_7d - a.bets_prior_7d)                            as bet_volume_trend_7d,

        -- Stake trend percentage change
        {{ safe_divide(
            '(a.stake_last_14d - a.stake_prior_14d) * 100.0',
            'a.stake_prior_14d'
        ) }}                                                            as stake_trend_pct_14d,

        -- Expected active days per week based on 90d history
        -- (active_days_last_90d / 90 * 7) = typical days per week
        round(a.active_days_last_90d / 90.0 * 7, 1)                   as typical_active_days_per_week,

        -- Missed days vs typical (last 7 days)
        greatest(
            0,
            round(a.active_days_last_90d / 90.0 * 7, 0) - a.active_days_last_7d
        )                                                               as missed_typical_active_days,

        -- Churn risk band
        case
            when a.days_since_last_bet >= 90
                then 'churned'
            when a.days_since_last_bet >= 30
              or {{ safe_divide('(a.stake_last_14d - a.stake_prior_14d) * 100.0', 'a.stake_prior_14d') }} < -60
                then 'high'
            when a.days_since_last_bet >= 14
              or {{ safe_divide('(a.stake_last_14d - a.stake_prior_14d) * 100.0', 'a.stake_prior_14d') }} < -30
                then 'medium'
            when a.days_since_last_bet <= 7 and a.bets_last_7d >= a.bets_prior_7d
                then 'healthy'
            else 'low'
        end                                                             as churn_risk_band,

        current_timestamp()                                             as signals_calculated_at

    from activity_windows a
    left join player_segments s using (player_id)

)

select
    {{ dbt_utils.generate_surrogate_key(['player_id']) }}              as churn_signal_sk,
    *
from with_signals
