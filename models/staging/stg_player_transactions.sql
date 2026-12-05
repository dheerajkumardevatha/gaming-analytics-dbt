-- =============================================================================
-- Model: stg_player_transactions
-- Layer: Staging
-- Grain: One row per transaction
-- Source: {{ source('raw', 'player_transactions') }}
--
-- Purpose:
--   Clean and standardise raw transaction events before any business logic.
--   Covers all transaction types: stake, win, deposit, withdrawal, bonus.
--
-- Key transforms:
--   - Rename columns to snake_case
--   - Cast date/timestamp columns explicitly (Snowflake variant sources can
--     land these as VARCHAR)
--   - Normalise booleans that arrive as 0/1 integers
--   - Filter voided transactions (they should not affect any metric)
--
-- NOT done here:
--   - Currency conversion (amount_eur already calculated upstream by the
--     FX rate pipeline)
--   - Any aggregation or joining to other tables
-- =============================================================================

with source as (

    select * from {{ source('raw', 'player_transactions') }}

),

renamed as (

    select
        -- Identifiers
        transaction_id::varchar                                         as transaction_id,
        player_id::varchar                                              as player_id,
        session_id::varchar                                             as session_id,

        -- Dates and timestamps (explicitly cast — source arrives as VARCHAR in some loads)
        try_cast(transaction_timestamp as timestamp_ntz)                as transaction_timestamp,
        try_cast(transaction_timestamp as timestamp_ntz)::date          as transaction_date,

        -- Transaction classification
        lower(trim(transaction_type))                                   as transaction_type,
        -- Possible values: 'stake', 'win', 'deposit', 'withdrawal', 'bonus_credit', 'bonus_debit'
        lower(trim(product_type))                                       as product_type,
        -- Possible values: 'casino', 'sports', 'poker', 'bingo', 'virtual'

        -- Amounts
        amount_local_currency::float                                    as amount_local_currency,
        upper(trim(currency_code))                                      as currency_code,
        amount_eur::float                                               as amount_eur,
        -- amount_eur is calculated by upstream FX pipeline using mid-market rate on transaction date

        -- Flags (source stores as integer 0/1)
        (is_free_bet = 1 or is_free_bet = true)::boolean                as is_free_bet,
        (is_voided = 1 or is_voided = true)::boolean                    as is_voided,
        (is_cashout = 1 or is_cashout = false)::boolean                 as is_cashout,

        -- Dimensions
        lower(trim(brand))                                              as brand,
        -- Possible values: 'betmgm', 'ladbrokes', 'coral', 'bwin', 'partypoker'
        upper(trim(country_code))                                       as country_code,
        lower(trim(platform))                                           as platform,
        -- Possible values: 'web', 'ios', 'android', 'retail'

        -- Metadata
        _loaded_at::timestamp_ntz                                       as _loaded_at

    from source

),

-- Voided transactions must not appear in any downstream model.
-- A transaction is voided when the operator reverses it (e.g., technical fault,
-- manual adjustment). Void rate is typically <0.5% but can spike during incidents.
filtered as (

    select *
    from renamed
    where not is_voided

)

select * from filtered
