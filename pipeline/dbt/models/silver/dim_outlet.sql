{{ config(materialized='table') }}

SELECT
    outlet_id              AS outlet_key,
    outlet_id,
    outlet_code,
    outlet_name,
    city,
    region,
    opening_date,
    status,
    TRUE                   AS is_known_outlet
FROM {{ source('bronze', 'mst_outlet') }}

UNION ALL

SELECT
    -1                     AS outlet_key,
    NULL::INTEGER          AS outlet_id,
    'UNKNOWN'              AS outlet_code,
    'Unknown Outlet'       AS outlet_name,
    'Unknown'              AS city,
    'Unknown'              AS region,
    NULL::DATE             AS opening_date,
    'UNKNOWN'              AS status,
    FALSE                  AS is_known_outlet
