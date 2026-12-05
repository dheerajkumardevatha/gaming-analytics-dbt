{% macro generate_schema_name(custom_schema_name, node) -%}
{#
  generate_schema_name(custom_schema_name, node)
  ───────────────────────────────────────────────
  Routes models to the correct Snowflake schema based on their layer.

  Default dbt behaviour appends the custom schema to the target schema,
  producing names like `dbt_dev_finance`. This override uses the custom
  schema name directly in production and staging, and prefixes with the
  user's target schema in dev (so individual developers don't clobber each other).

  Behaviour:
    - dev target:        dbt_<user>_<custom_schema>   e.g. dbt_dheeraj_finance
    - staging/prod:      <custom_schema>               e.g. finance

  This keeps dev schemas isolated per developer while keeping production
  schemas clean (no target schema prefix).

  Args:
    custom_schema_name: the +schema: value from dbt_project.yml
    node: the dbt node being compiled (provides target, etc.)
#}

    {%- set default_schema = target.schema -%}
    {%- if custom_schema_name is none -%}

        {{ default_schema }}

    {%- elif target.name == 'prod' or target.name == 'staging' -%}

        {# Production and staging: use the custom schema name directly #}
        {{ custom_schema_name | trim }}

    {%- else -%}

        {# Dev: prefix with developer's personal schema to avoid collisions #}
        {{ default_schema }}_{{ custom_schema_name | trim }}

    {%- endif -%}

{%- endmacro %}
