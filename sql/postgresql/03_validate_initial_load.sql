-- Task 1: Validation of Initial Load (Row Counts & Key Business Metrics)

SELECT 'staging.trx_sales_raw' AS table_name, COUNT(*) AS row_count FROM staging.trx_sales_raw
UNION ALL
SELECT 'oltp.trx_sales', COUNT(*) FROM oltp.trx_sales
UNION ALL
SELECT 'oltp.mst_outlet', COUNT(*) FROM oltp.mst_outlet
UNION ALL
SELECT 'oltp.mst_menu', COUNT(*) FROM oltp.mst_menu
UNION ALL
SELECT 'oltp.mst_ingredient', COUNT(*) FROM oltp.mst_ingredient
UNION ALL
SELECT 'oltp.menu_recipe', COUNT(*) FROM oltp.menu_recipe
UNION ALL
SELECT 'oltp.menu_price_history', COUNT(*) FROM oltp.menu_price_history
ORDER BY table_name;

-- Key business metrics in oltp.trx_sales vs raw staging
SELECT
    'staging_raw' AS source_layer,
    COUNT(*) AS total_rows,
    COUNT(DISTINCT sales_id::INTEGER) AS distinct_sales_id,
    SUM(qty::INTEGER) AS total_qty,
    SUM(total_amount::NUMERIC(12,2)) AS total_revenue,
    SUM(discount_amount::NUMERIC(12,2)) AS total_discount
FROM staging.trx_sales_raw
UNION ALL
SELECT
    'oltp_trx_sales',
    COUNT(*),
    COUNT(DISTINCT sales_id),
    SUM(qty),
    SUM(total_amount),
    SUM(discount_amount)
FROM oltp.trx_sales;
