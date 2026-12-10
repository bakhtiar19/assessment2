{{ config(materialized='table') }}

WITH date_spine AS (
    SELECT CAST(gs AS DATE) AS full_date
    FROM generate_series(DATE '2026-01-01', DATE '2026-12-31', INTERVAL '1 day') AS t(gs)
)

SELECT
    CAST(strftime(full_date, '%Y%m%d') AS INTEGER) AS date_key,
    full_date,
    EXTRACT(YEAR FROM full_date)::INTEGER          AS year,
    EXTRACT(QUARTER FROM full_date)::INTEGER       AS quarter,
    EXTRACT(MONTH FROM full_date)::INTEGER         AS month,
    strftime(full_date, '%B')                      AS month_name,
    strftime(full_date, '%Y-%m')                   AS year_month,
    EXTRACT(DAY FROM full_date)::INTEGER           AS day_of_month,
    EXTRACT(ISODOW FROM full_date)::INTEGER        AS day_of_week,
    strftime(full_date, '%A')                      AS day_name,
    (EXTRACT(ISODOW FROM full_date) IN (6, 7))     AS is_weekend
FROM date_spine
