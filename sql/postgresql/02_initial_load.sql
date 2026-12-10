-- Task 1: Idempotent Initial Load from CSVs mounted at /data_csv
-- Safe to re-run: truncates staging and reloads/upserts cleanly.

BEGIN;

-- Load master tables via staging or direct COPY (idempotent with TEMP tables)
CREATE TEMP TABLE tmp_mst_outlet (LIKE oltp.mst_outlet) ON COMMIT DROP;
COPY tmp_mst_outlet FROM '/data_csv/mst_outlet.csv' WITH (FORMAT csv, HEADER true);
INSERT INTO oltp.mst_outlet
SELECT * FROM tmp_mst_outlet
ON CONFLICT (outlet_id) DO UPDATE SET
    outlet_code  = EXCLUDED.outlet_code,
    outlet_name  = EXCLUDED.outlet_name,
    city         = EXCLUDED.city,
    region       = EXCLUDED.region,
    opening_date = EXCLUDED.opening_date,
    status       = EXCLUDED.status;

CREATE TEMP TABLE tmp_mst_menu (LIKE oltp.mst_menu) ON COMMIT DROP;
COPY tmp_mst_menu FROM '/data_csv/mst_menu.csv' WITH (FORMAT csv, HEADER true);
INSERT INTO oltp.mst_menu
SELECT * FROM tmp_mst_menu
ON CONFLICT (menu_id) DO UPDATE SET
    menu_code     = EXCLUDED.menu_code,
    menu_name     = EXCLUDED.menu_name,
    category      = EXCLUDED.category,
    selling_price = EXCLUDED.selling_price,
    status        = EXCLUDED.status;

CREATE TEMP TABLE tmp_mst_ingredient (LIKE oltp.mst_ingredient) ON COMMIT DROP;
COPY tmp_mst_ingredient FROM '/data_csv/mst_ingredient.csv' WITH (FORMAT csv, HEADER true);
INSERT INTO oltp.mst_ingredient
SELECT * FROM tmp_mst_ingredient
ON CONFLICT (ingredient_id) DO UPDATE SET
    ingredient_code = EXCLUDED.ingredient_code,
    ingredient_name = EXCLUDED.ingredient_name,
    unit            = EXCLUDED.unit,
    price_per_unit  = EXCLUDED.price_per_unit,
    status          = EXCLUDED.status;

CREATE TEMP TABLE tmp_menu_recipe (LIKE oltp.menu_recipe) ON COMMIT DROP;
COPY tmp_menu_recipe FROM '/data_csv/menu_recipe.csv' WITH (FORMAT csv, HEADER true);
INSERT INTO oltp.menu_recipe
SELECT * FROM tmp_menu_recipe
ON CONFLICT (menu_id, ingredient_id) DO UPDATE SET
    quantity_needed = EXCLUDED.quantity_needed;

CREATE TEMP TABLE tmp_menu_price_history (LIKE oltp.menu_price_history) ON COMMIT DROP;
COPY tmp_menu_price_history FROM '/data_csv/menu_price_history.csv' WITH (FORMAT csv, HEADER true, NULL '');
INSERT INTO oltp.menu_price_history
SELECT * FROM tmp_menu_price_history
ON CONFLICT (price_history_id) DO UPDATE SET
    menu_id        = EXCLUDED.menu_id,
    effective_from = EXCLUDED.effective_from,
    effective_to   = EXCLUDED.effective_to,
    selling_price  = EXCLUDED.selling_price;

-- Load raw trx_sales into staging (keeps all 8,520 raw rows for audit)
TRUNCATE TABLE staging.trx_sales_raw;
COPY staging.trx_sales_raw FROM '/data_csv/trx_sales.csv' WITH (FORMAT csv, HEADER true, NULL '');

-- Deduplicate exact duplicate sales_id rows and cast types into oltp.trx_sales
INSERT INTO oltp.trx_sales (
    sales_id, order_id, line_id, transaction_datetime,
    outlet_id, menu_id, qty, unit_price, discount_amount, total_amount, payment_method
)
SELECT DISTINCT ON (sales_id::INTEGER)
    sales_id::INTEGER,
    order_id,
    line_id::INTEGER,
    transaction_datetime::TIMESTAMP,
    NULLIF(TRIM(outlet_id), '')::NUMERIC::INTEGER,
    menu_id::INTEGER,
    qty::INTEGER,
    unit_price::NUMERIC(12,2),
    discount_amount::NUMERIC(12,2),
    total_amount::NUMERIC(12,2),
    payment_method
FROM staging.trx_sales_raw
ORDER BY sales_id::INTEGER
ON CONFLICT (sales_id) DO UPDATE SET
    order_id             = EXCLUDED.order_id,
    line_id              = EXCLUDED.line_id,
    transaction_datetime = EXCLUDED.transaction_datetime,
    outlet_id            = EXCLUDED.outlet_id,
    menu_id              = EXCLUDED.menu_id,
    qty                  = EXCLUDED.qty,
    unit_price           = EXCLUDED.unit_price,
    discount_amount      = EXCLUDED.discount_amount,
    total_amount         = EXCLUDED.total_amount,
    payment_method       = EXCLUDED.payment_method,
    updated_at           = NOW();

COMMIT;
