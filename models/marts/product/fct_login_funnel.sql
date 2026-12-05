-- =============================================================================
-- Model: fct_login_funnel
-- Layer: Mart / Product
-- Grain: One row per day × brand × platform × country_code × auth_method
-- Upstream: stg_player_logins
--
-- Purpose:
--   Login funnel conversion table for the product and authentication teams.
--   Shows how many login attempts reach each step and the drop-off rate
--   between steps.
--
-- Funnel steps (in order):
--   initiated → challenged → authenticated → session_started
--
-- How funnel counts work:
--   Each column counts attempts that reached AT LEAST that step.
--   So initiated_count >= challenged_count >= authenticated_count >= session_started_count.
--   This is a "reached at least" funnel, not a "dropped exactly at" funnel.
--
-- Drop-off rates:
--   challenged_dropoff_pct   = % of initiated attempts that stopped at challenged
--   authentication_dropoff_pct = % of challenged attempts that did not authenticate
--   session_dropoff_pct      = % of authenticated attempts that did not get a session
-- =============================================================================

with logins as (

    select * from {{ ref('stg_player_logins') }}

),

funnel_counts as (

    select
        login_date,
        brand,
        platform,
        country_code,
        auth_method,

        -- Total attempts at each funnel step
        -- Using conditional sums to preserve additive nature of the fact table
        count(login_attempt_id)                                         as total_attempts,

        sum(case when funnel_step in ('initiated','challenged','authenticated','session_started')
                 then 1 else 0 end)                                    as initiated_count,

        sum(case when funnel_step in ('challenged','authenticated','session_started')
                 then 1 else 0 end)                                    as challenged_count,

        sum(case when funnel_step in ('authenticated','session_started')
                 then 1 else 0 end)                                    as authenticated_count,

        sum(case when funnel_step = 'session_started'
                 then 1 else 0 end)                                    as session_started_count,

        -- Success rate (session_started / initiated)
        sum(case when login_success then 1 else 0 end)                 as successful_logins,

        -- Failure reason breakdown (top categories)
        sum(case when failure_reason = 'wrong_password' then 1 else 0 end)
                                                                        as failed_wrong_password,
        sum(case when failure_reason = 'account_locked' then 1 else 0 end)
                                                                        as failed_account_locked,
        sum(case when failure_reason = '2fa_failed' then 1 else 0 end)
                                                                        as failed_2fa,
        sum(case when failure_reason = 'mfa_timeout' then 1 else 0 end)
                                                                        as failed_mfa_timeout,
        sum(case when failure_reason = 'captcha_failed' then 1 else 0 end)
                                                                        as failed_captcha,
        sum(case when failure_reason = 'rate_limited' then 1 else 0 end)
                                                                        as failed_rate_limited,

        -- Security signals
        sum(case when is_new_device then 1 else 0 end)                 as new_device_attempts,
        sum(case when is_suspicious_ip then 1 else 0 end)              as suspicious_ip_attempts,

        -- Performance
        avg(case when login_success then time_to_authenticate_seconds end)
                                                                        as avg_auth_seconds_success,
        avg(time_to_authenticate_seconds)                               as avg_auth_seconds_all,
        percentile_cont(0.95) within group (
            order by time_to_authenticate_seconds
        )                                                               as p95_auth_seconds

    from logins
    group by
        login_date,
        brand,
        platform,
        country_code,
        auth_method

),

with_rates as (

    select
        {{ dbt_utils.generate_surrogate_key([
            'login_date',
            'brand',
            'platform',
            'country_code',
            'auth_method'
        ]) }}                                                           as login_funnel_sk,

        login_date,
        brand,
        platform,
        country_code,
        auth_method,

        -- Funnel step counts
        initiated_count,
        challenged_count,
        authenticated_count,
        session_started_count,
        successful_logins,
        total_attempts,

        -- Overall conversion rate (initiated → session)
        {{ safe_divide('session_started_count * 100.0', 'initiated_count') }}
                                                                        as overall_conversion_pct,

        -- Step-by-step conversion rates
        {{ safe_divide('challenged_count * 100.0', 'initiated_count') }}
                                                                        as step1_to_step2_pct,

        {{ safe_divide('authenticated_count * 100.0', 'challenged_count') }}
                                                                        as step2_to_step3_pct,

        {{ safe_divide('session_started_count * 100.0', 'authenticated_count') }}
                                                                        as step3_to_step4_pct,

        -- Drop-off counts at each step
        (initiated_count - challenged_count)                            as dropped_at_challenged,
        (challenged_count - authenticated_count)                        as dropped_at_authentication,
        (authenticated_count - session_started_count)                   as dropped_at_session_start,

        -- Failure reasons
        failed_wrong_password,
        failed_account_locked,
        failed_2fa,
        failed_mfa_timeout,
        failed_captcha,
        failed_rate_limited,

        -- Security
        new_device_attempts,
        suspicious_ip_attempts,

        -- Performance
        avg_auth_seconds_success,
        avg_auth_seconds_all,
        p95_auth_seconds

    from funnel_counts

)

select * from with_rates
