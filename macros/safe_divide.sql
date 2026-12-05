{% macro safe_divide(numerator, denominator) %}
{#
  safe_divide(numerator, denominator)
  ────────────────────────────────────
  Returns NULL instead of raising a division-by-zero error.
  Equivalent to Snowflake's NULLIF(denominator, 0) pattern but as a
  macro so it can be used consistently across models without repetition.

  Also handles NULL denominators so callers don't need COALESCE wrappers.

  Usage:
    {{ safe_divide('ggr_eur * 100.0', 'total_stake_eur') }}
    → case when total_stake_eur = 0 or total_stake_eur is null
           then null
           else ggr_eur * 100.0 / total_stake_eur
      end

  Args:
    numerator   (str): SQL expression for the numerator
    denominator (str): SQL expression for the denominator
#}
    case
        when ({{ denominator }}) = 0 or ({{ denominator }}) is null
        then null
        else ({{ numerator }}) / ({{ denominator }})
    end
{% endmacro %}
