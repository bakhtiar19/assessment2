# Data Model, Grain, and Metric Definitions

## 1. DuckLake Silver — Star Schema

### Fact Table: `silver.fct_sales`
- **Grain**: 1 row per sales transaction line item (`sales_id`).
- **Primary Key**: `sales_id`
- **Foreign Keys**:
  - `date_key` → `silver.dim_date(date_key)`
  - `outlet_key` → `silver.dim_outlet(outlet_key)` (`-1` for `NULL` `outlet_id`)
  - `menu_key` → `silver.dim_menu(menu_key)` (`999` for unknown `menu_id = 999`)
- **Historical Pricing Verification**:
  - Range join against `bronze.menu_price_history` on `menu_id` and `transaction_date BETWEEN effective_from AND COALESCE(effective_to, '9999-12-31')`.
  - Observed result: 0 price mismatches for all 8,490 known-menu rows.
- **Data Quality Flags** (all 8,500 source rows preserved for audit):
  - `is_missing_outlet` (10 rows)
  - `is_unknown_menu` (10 rows)
  - `is_invalid_qty` (15 rows where `qty <= 0`)
  - `is_amount_mismatch` (35 rows where `qty * unit_price - discount_amount != total_amount`)
  - `is_valid_transaction` (`outlet_id IS NOT NULL AND is_known_menu AND qty > 0` → 8,465 rows)

### Dimension Tables
1. **`silver.dim_date`** (365 rows): Continuous 2026 calendar (`date_key` `YYYYMMDD`, `year`, `quarter`, `month`, `month_name`, `year_month`, `day_of_week`, `day_name`, `is_weekend`).
2. **`silver.dim_outlet`** (11 rows): 10 active outlets (`outlet_id` 1–10) + 1 Kimball unknown member (`outlet_key = -1`, `Unknown Outlet`).
3. **`silver.dim_menu`** (31 rows): 30 menus (`menu_id` 1–30) + 1 Kimball unknown member (`menu_key = 999`, `Unknown Menu`). Computes `unit_cogs = COALESCE(SUM(recipe.quantity_needed * ingredient.price_per_unit), 0)` and `has_recipe` boolean (`FALSE` for `menu_id = 23` *Pisang Goreng* and `999`).

### Metric Definitions
- `gross_sales_amount` = `qty * unit_price`
- `revenue` = `total_amount` (net POS transaction amount after discount)
- `cogs` = `CASE WHEN qty > 0 THEN ROUND(qty * unit_cogs, 2) ELSE 0 END`
- `gross_profit` = `revenue - cogs`
- `gross_margin_pct` = `CASE WHEN revenue > 0 THEN ROUND((revenue - cogs) / revenue, 4) ELSE 0 END`

---

## 2. DuckLake Gold — One Big Table (`gold.obt_sales_analytics`)

- **Use Case**: Single denormalized analytical dataset powering ClickHouse serving and Apache Superset dashboards (outlet performance, menu performance, time trends, revenue/COGS/margin KPIs) with zero runtime joins.
- **Grain**: 1 row per valid transaction line item (`sales_id`, 8,465 rows).
- **Source & Filter Logic**: Joins `fct_sales` with `dim_date`, `dim_outlet`, and `dim_menu`, filtering to valid analytical transactions (`outlet_key > 0 AND menu_key != 999 AND qty > 0`).
  *(Note: Filtering on explicit integer keys/qty avoids a DuckDB 1.5.1 DuckLake boolean zone-map pushdown edge case).*

---

## 3. ClickHouse Serving (`ssb_serving.obt_sales_analytics`)

- **Engine**: `MergeTree()` with `ORDER BY (transaction_date, outlet_id, menu_id, sales_id)` to optimize date-range, outlet, and menu aggregations.
- **Data Types**: `LowCardinality(String)` for categorical dimensions (`outlet_name`, `menu_name`, `menu_category`, `payment_method`), `Decimal(14, 2)` for financial measures (`revenue`, `cogs`, `gross_profit`).
- **Refresh Strategy**: Atomic table swap via `sync_gold_to_clickhouse.py` (`CREATE TABLE ..._staging` → bulk insert → `EXCHANGE TABLES` → drop staging), ensuring idempotent re-runs and zero partial-read downtime.
