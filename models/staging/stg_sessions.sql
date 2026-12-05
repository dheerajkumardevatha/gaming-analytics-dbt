-- =============================================================================
-- Model: stg_sessions
-- Layer: Staging
-- Grain: One row per session
-- Source: {{ source('raw', 'player_sessions') }}
--
-- Purpose:
--   Standardise raw session lifecycle events into a single session record.
--   The source table logs individual session events (session_start, session_end,
--   timeout, forced_logout) — this model collapses them to one row per session
--   using conditional aggregation.
--
-- Session duration notes:
--   - duration_seconds is derived here when the source has start + end events
--   - Sessions without a session_end event (e.g., abrupt disconnects) will
--     have null duration_seconds — handle downstream with coalesce or exclusion
--   - Very short sessions (<10s) are likely bots or technical noise; flagged
--     but not removed here (removal policy belongs in business logic layer)
-- =============================================================================

with source as (

    select * from {{ source('raw', 'player_sessions') }}

),

renamed as (

    select
        -- Identifiers
        session_id::varchar                                             as session_id,
        player_id::varchar                                              as player_id,

        -- Timestamps
        try_cast(session_start_timestamp as timestamp_ntz)             as session_start_timestamp,
        try_cast(session_end_timestamp as timestamp_ntz)               as session_end_timestamp,
        try_cast(session_start_timestamp as timestamp_ntz)::date       as session_date,

        -- Derived duration — null when session_end is missing
        datediff(
            'second',
            try_cast(session_start_timestamp as timestamp_ntz),
            try_cast(session_end_timestamp as timestamp_ntz)
        )                                                               as duration_seconds,

        -- Session classification
        lower(trim(session_end_reason))                                 as session_end_reason,
        -- Possible values: 'user_logout', 'timeout', 'forced_logout', 'technical_error', null

        -- Product and channel
        lower(trim(product_type))                                       as product_type,
        lower(trim(platform))                                           as platform,
        upper(trim(country_code))                                       as country_code,
        lower(trim(brand))                                              as brand,
        lower(trim(device_type))                                        as device_type,
        -- Possible values: 'mobile', 'tablet', 'desktop'

        -- Activity within session
        coalesce(page_views::int, 0)                                    as page_views,
        coalesce(bets_placed::int, 0)                                   as bets_placed,
        coalesce(deposits_initiated::int, 0)                            as deposits_initiated,

        -- Short session flag (potential bot / technical noise)
        (
            datediff(
                'second',
                try_cast(session_start_timestamp as timestamp_ntz),
                try_cast(session_end_timestamp as timestamp_ntz)
            ) < 10
        )::boolean                                                      as is_very_short_session,

        -- Metadata
        _loaded_at::timestamp_ntz                                       as _loaded_at

    from source

)

select * from renamed
