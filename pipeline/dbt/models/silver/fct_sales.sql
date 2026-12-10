{{ config(materialized='table') }}

WITH sales_src AS (
    SELECT
        sales_id,
        order_id,
        line_id,
        CAST(transaction_datetime AS TIMESTAMP)            AS transaction_datetime,
        CAST(transaction_datetime AS DATE)                 AS transaction_date,
        outlet_id,
        menu_id,
        qty,
        CAST(unit_price AS DECIMAL(12,2))                  AS unit_price,
        CAST(discount_amount AS DECIMAL(12,2))             AS discount_amount,
        CAST(total_amount AS DECIMAL(12,2))                AS total_amount,
        payment_method
    FROM {{ source('bronze', 'trx_sales') }}
)

SELECT
    s.sales_id,
    s.order_id,
    s.line_id,
    CAST(strftime(s.transaction_date, '%Y%m%d') AS INTEGER) AS date_key,
    COALESCE(o.outlet_key, -1)                              AS outlet_key,
    COALESCE(m.menu_key, 999)                               AS menu_key,
    s.transaction_datetime,
    s.transaction_date,
    s.payment_method,

    -- Quantities & Pricing
    s.qty,
    s.unit_price,
    CAST(ph.selling_price AS DECIMAL(12,2))                 AS historical_selling_price,
    (ph.selling_price IS NOT NULL AND s.unit_price = ph.selling_price) AS price_matches_history,
    s.discount_amount,
    CAST(s.qty * s.unit_price AS DECIMAL(14,2))             AS gross_sales_amount,

    -- Core Financial Metrics
    s.total_amount                                          AS revenue,
    CAST(COALESCE(m.unit_cogs, 0) AS DECIMAL(12,4))         AS unit_cogs,
    CAST(
        CASE
            WHEN s.qty > 0 THEN ROUND(s.qty * COALESCE(m.unit_cogs, 0), 2)
            ELSE 0
        END AS DECIMAL(14,2)
    )                                                       AS cogs,
    CAST(
        s.total_amount - CASE
            WHEN s.qty > 0 THEN ROUND(s.qty * COALESCE(m.unit_cogs, 0), 2)
            ELSE 0
        END AS DECIMAL(14,2)
    )                                                       AS gross_profit,
    CAST(
        CASE
            WHEN s.total_amount > 0 THEN
                ROUND(
                    (s.total_amount - CASE WHEN s.qty > 0 THEN ROUND(s.qty * COALESCE(m.unit_cogs, 0), 2) ELSE 0 END)
                    / s.total_amount,
                    4
                )
            ELSE 0
        END AS DECIMAL(8,4)
    )                                                       AS gross_margin_pct,

    -- Data Quality Flags (for transparent audit & reconciliation)
    (s.outlet_id IS NULL)                                   AS is_missing_outlet,
    (m.menu_key IS NULL OR NOT m.is_known_menu)             AS is_unknown_menu,
    (s.qty <= 0)                                            AS is_invalid_qty,
    ((s.qty * s.unit_price - s.discount_amount) != s.total_amount) AS is_amount_mismatch,
    (
        s.outlet_id IS NOT NULL
        AND COALESCE(m.is_known_menu, FALSE)
        AND s.qty > 0
    )                                                       AS is_valid_transaction
FROM sales_src s
LEFT JOIN {{ ref('dim_outlet') }} o
    ON s.outlet_id = o.outlet_id
LEFT JOIN {{ ref('dim_menu') }} m
    ON s.menu_id = m.menu_id
LEFT JOIN {{ source('bronze', 'menu_price_history') }} ph
    ON s.menu_id = ph.menu_id
    AND s.transaction_date >= ph.effective_from
    AND s.transaction_date <= COALESCE(ph.effective_to, DATE '9999-12-31')
