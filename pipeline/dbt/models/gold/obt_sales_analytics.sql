{{ config(materialized='table') }}

SELECT
    -- Transaction Identifiers (Grain: 1 row per valid sales_id line item)
    f.sales_id,
    f.order_id,
    f.line_id,
    f.transaction_datetime,
    f.transaction_date,
    f.payment_method,

    -- Time Attributes
    d.date_key,
    d.year,
    d.quarter,
    d.month,
    d.month_name,
    d.year_month,
    d.day_of_week,
    d.day_name,
    d.is_weekend,
    EXTRACT(HOUR FROM f.transaction_datetime)::INTEGER AS transaction_hour,

    -- Outlet Attributes
    o.outlet_id,
    o.outlet_code,
    o.outlet_name,
    o.city                                             AS outlet_city,
    o.region                                           AS outlet_region,

    -- Menu Attributes
    m.menu_id,
    m.menu_code,
    m.menu_name,
    m.category                                         AS menu_category,
    m.has_recipe,

    -- Measures
    f.qty,
    f.unit_price,
    f.historical_selling_price,
    f.discount_amount,
    f.gross_sales_amount,
    f.revenue,
    f.unit_cogs,
    f.cogs,
    f.gross_profit,
    f.gross_margin_pct,

    -- Audit Flag (kept for transparency on 20 arithmetic-mismatch rows with qty > 0)
    f.is_amount_mismatch
FROM {{ ref('fct_sales') }} f
INNER JOIN {{ ref('dim_date') }} d
    ON f.date_key = d.date_key
INNER JOIN {{ ref('dim_outlet') }} o
    ON f.outlet_key = o.outlet_key
INNER JOIN {{ ref('dim_menu') }} m
    ON f.menu_key = m.menu_key
WHERE f.outlet_key > 0
  AND f.menu_key != 999
  AND f.qty > 0
