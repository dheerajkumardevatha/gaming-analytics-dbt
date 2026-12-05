-- =============================================================================
-- Model: int_session_metrics
-- Layer: Intermediate (ephemeral)
-- Grain: One row per session
-- Upstream: stg_sessions, stg_player_transactions
--
-- Purpose:
--   Enrich session records with transaction-level metrics.
--   The sessions source only has behavioural counts (page_views, bets_placed);
--   this model joins in actual financial amounts so downstream models can
--   analyse session value alongside session behaviour.
--
-- Note on bets_placed discrepancy:
--   The source-level bets_placed count comes from the session event stream,
--   while the transaction join gives us bets with financial amounts. These
--   can differ slightly due to timing (session events lag a few seconds).
--   We preserve both and use the transaction count as the financial source
--   of truth.
-- =============================================================================

with sessions as (

    select * from {{ ref('stg_sessions') }}

),

session_transactions as (

    -- Aggregate transactions to session grain for the join
    select
        session_id,
        sum(case when transaction_type = 'stake' and not is_free_bet then amount_eur else 0 end)
                                                                        as session_stake_eur,
        sum(case when transaction_type = 'win' then amount_eur else 0 end)
                                                                        as session_win_eur,
        sum(
            case
                when transaction_type = 'stake' and not is_free_bet then amount_eur
                when transaction_type = 'win' then -amount_eur
                else 0
            end
        )                                                               as session_ggr_eur,
        count(case when transaction_type = 'stake' then 1 end)         as txn_bets_placed,
        count_if(transaction_type = 'deposit')                         as txn_deposits

    from {{ ref('stg_player_transactions') }}
    where session_id is not null
    group by session_id

),

enriched as (

    select
        s.session_id,
        s.player_id,
        s.session_date,
        s.session_start_timestamp,
        s.session_end_timestamp,
        s.duration_seconds,
        s.session_end_reason,
        s.product_type,
        s.platform,
        s.country_code,
        s.brand,
        s.device_type,
        s.page_views,

        -- Use transaction-based bet count as financial source of truth;
        -- fall back to session event count when transaction data is missing
        coalesce(t.txn_bets_placed, s.bets_placed)                     as bets_placed,
        s.bets_placed                                                   as session_event_bets_placed,

        s.deposits_initiated,
        coalesce(t.txn_deposits, 0)                                    as deposits_completed,

        -- Financial metrics (null when no transactions in session)
        coalesce(t.session_stake_eur, 0)                               as session_stake_eur,
        coalesce(t.session_win_eur, 0)                                 as session_win_eur,
        coalesce(t.session_ggr_eur, 0)                                 as session_ggr_eur,

        -- Derived metrics
        case
            when s.duration_seconds > 0 and t.txn_bets_placed > 0
            then s.duration_seconds / t.txn_bets_placed
            else null
        end                                                             as seconds_per_bet,

        -- Session activity tier (useful for segmentation)
        case
            when coalesce(t.session_ggr_eur, 0) >= 100 then 'high_value'
            when coalesce(t.session_ggr_eur, 0) >= 20  then 'medium_value'
            when coalesce(t.txn_bets_placed, 0) > 0    then 'low_value'
            else 'browse_only'
        end                                                             as session_value_tier,

        s.is_very_short_session

    from sessions s
    left join session_transactions t using (session_id)

)

select * from enriched
