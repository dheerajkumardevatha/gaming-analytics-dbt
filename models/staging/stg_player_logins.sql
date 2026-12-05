-- =============================================================================
-- Model: stg_player_logins
-- Layer: Staging
-- Grain: One row per login attempt
-- Source: {{ source('raw', 'player_logins') }}
--
-- Purpose:
--   Standardise raw login event data for funnel analysis.
--   Each row represents one login attempt and captures the final outcome
--   (success or failure) along with the furthest funnel step reached.
--
-- Login funnel steps (in order):
--   1. initiated       — user triggered login (tapped button / loaded page)
--   2. challenged      — 2FA / captcha / KYC step presented
--   3. authenticated   — credentials validated
--   4. session_started — session token issued, player is in
--
-- A single row captures the furthest step completed. If a player dropped
-- at 'challenged', funnel_step = 'challenged' and login_success = false.
-- =============================================================================

with source as (

    select * from {{ source('raw', 'player_logins') }}

),

renamed as (

    select
        -- Identifiers
        login_attempt_id::varchar                                       as login_attempt_id,
        player_id::varchar                                              as player_id,
        -- player_id is null for attempts that never authenticated (we only
        -- have a device fingerprint for those — keep the row but flag it)
        device_fingerprint::varchar                                     as device_fingerprint,

        -- Timestamps
        try_cast(login_timestamp as timestamp_ntz)                      as login_timestamp,
        try_cast(login_timestamp as timestamp_ntz)::date                as login_date,

        -- Funnel step and outcome
        lower(trim(funnel_step))                                        as funnel_step,
        -- Possible values: 'initiated', 'challenged', 'authenticated', 'session_started'
        (login_success = 1 or login_success = true)::boolean           as login_success,

        -- Failure classification
        lower(trim(failure_reason))                                     as failure_reason,
        -- Possible values: 'wrong_password', 'account_locked', 'mfa_timeout',
        --                  '2fa_failed', 'captcha_failed', 'rate_limited', null

        -- Channel and authentication
        lower(trim(auth_method))                                        as auth_method,
        -- Possible values: 'password', 'sso_google', 'sso_apple', 'biometric', 'magic_link'
        lower(trim(platform))                                           as platform,
        upper(trim(country_code))                                       as country_code,
        lower(trim(brand))                                              as brand,

        -- Device context
        lower(trim(device_type))                                        as device_type,
        lower(trim(os_name))                                            as os_name,
        lower(trim(browser_name))                                       as browser_name,

        -- Time-to-authenticate in seconds (null if authentication not reached)
        time_to_authenticate_seconds::float                             as time_to_authenticate_seconds,

        -- Flags
        (is_new_device = 1 or is_new_device = true)::boolean           as is_new_device,
        (is_suspicious_ip = 1 or is_suspicious_ip = true)::boolean     as is_suspicious_ip,

        -- Metadata
        _loaded_at::timestamp_ntz                                       as _loaded_at

    from source

)

select * from renamed
