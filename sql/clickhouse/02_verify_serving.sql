-- ClickHouse serving verification & analytical queries (matching Superset dashboard)

-- 1. Overall KPIs (Revenue, COGS, Gross Profit, Gross Margin %)
SELECT
    count() AS total_transactions,
    sum(qty) AS total_qty,
    sum(revenue) AS total_revenue,
    sum(cogs) AS total_cogs,
    sum(gross_profit) AS total_gross_profit,
    round(toFloat64(sum(gross_profit)) / nullIf(toFloat64(sum(revenue)), 0) * 100, 2) AS gross_margin_pct
FROM ssb_serving.obt_sales_analytics;

-- 2. Outlet Performance
SELECT
    outlet_name,
    outlet_city,
    count() AS transactions,
    sum(qty) AS total_qty,
    sum(revenue) AS total_revenue,
    sum(gross_profit) AS total_gross_profit,
    round(toFloat64(sum(gross_profit)) / nullIf(toFloat64(sum(revenue)), 0) * 100, 2) AS gross_margin_pct
FROM ssb_serving.obt_sales_analytics
GROUP BY outlet_name, outlet_city
ORDER BY total_revenue DESC;

-- 3. Menu Performance (Top 10 by Revenue)
SELECT
    menu_name,
    menu_category,
    sum(qty) AS total_qty,
    sum(revenue) AS total_revenue,
    sum(cogs) AS total_cogs,
    sum(gross_profit) AS total_gross_profit
FROM ssb_serving.obt_sales_analytics
GROUP BY menu_name, menu_category
ORDER BY total_revenue DESC
LIMIT 10;

-- 4. Monthly Time Trend
SELECT
    year_month,
    count() AS transactions,
    sum(qty) AS total_qty,
    sum(revenue) AS total_revenue,
    sum(cogs) AS total_cogs,
    sum(gross_profit) AS total_gross_profit
FROM ssb_serving.obt_sales_analytics
GROUP BY year_month
ORDER BY year_month;
