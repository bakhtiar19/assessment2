-- DuckLake verification queries (run via DuckDB attached to ssb_lake)

-- 1. Layer row counts
SELECT 'bronze.trx_sales' AS layer_table, COUNT(*) AS row_count FROM ssb_lake.bronze.trx_sales
UNION ALL SELECT 'silver.dim_date', COUNT(*) FROM ssb_lake.silver.dim_date
UNION ALL SELECT 'silver.dim_outlet', COUNT(*) FROM ssb_lake.silver.dim_outlet
UNION ALL SELECT 'silver.dim_menu', COUNT(*) FROM ssb_lake.silver.dim_menu
UNION ALL SELECT 'silver.fct_sales (all)', COUNT(*) FROM ssb_lake.silver.fct_sales
UNION ALL SELECT 'silver.fct_sales (valid)', COUNT(*) FROM ssb_lake.silver.fct_sales WHERE outlet_key > 0 AND menu_key != 999 AND qty > 0
UNION ALL SELECT 'gold.obt_sales_analytics', COUNT(*) FROM ssb_lake.gold.obt_sales_analytics;

-- 2. Data quality summary in Silver
SELECT
    COUNT(*) AS total_rows,
    SUM(CASE WHEN is_missing_outlet THEN 1 ELSE 0 END) AS missing_outlet_rows,
    SUM(CASE WHEN is_unknown_menu THEN 1 ELSE 0 END) AS unknown_menu_rows,
    SUM(CASE WHEN is_invalid_qty THEN 1 ELSE 0 END) AS invalid_qty_rows,
    SUM(CASE WHEN is_amount_mismatch THEN 1 ELSE 0 END) AS amount_mismatch_rows
FROM ssb_lake.silver.fct_sales;

-- 3. Gold KPI summary
SELECT
    COUNT(*) AS valid_rows,
    SUM(qty) AS total_qty,
    SUM(revenue) AS total_revenue,
    SUM(cogs) AS total_cogs,
    SUM(gross_profit) AS total_gross_profit,
    ROUND(SUM(gross_profit) / NULLIF(SUM(revenue), 0) * 100, 2) AS gross_margin_pct
FROM ssb_lake.gold.obt_sales_analytics;
