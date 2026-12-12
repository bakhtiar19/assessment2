# Assumptions, CDC Design, Limitations & Production Readiness

## 1. Explicit Data Quality & Business Assumptions
Profiling the 6 source CSVs revealed the following anomalies, handled explicitly as follows:
1. **20 Exact Duplicate Rows in `trx_sales.csv`** (8,520 raw rows → 8,500 unique `sales_id`):
   - *Assumption*: Exact row-level duplicates are POS retry/export artifacts. Raw rows are preserved in `staging.trx_sales_raw` for audit, and deduplicated by `sales_id` into `oltp.trx_sales` so `PRIMARY KEY (sales_id)` can be enforced for `pg_duckpipe` CDC.
2. **10 Rows with `outlet_id IS NULL`** (and float formatting like `1.0` in CSV):
   - *Assumption*: Preserved in `oltp` and `bronze` (cast to `INTEGER` or `NULL`), mapped to `outlet_key = -1` (`Unknown Outlet`) in Silver `fct_sales`, and excluded from Gold OBT analytical KPIs.
3. **10 Rows with Orphan `menu_id = 999`**:
   - *Assumption*: Preserved in `oltp` and `bronze` (no hard FK on `oltp.trx_sales`), mapped to `menu_key = 999` (`Unknown Menu`) in Silver, and excluded from Gold OBT.
4. **15 Rows with `qty <= 0` (`0` or `-1`) despite positive `total_amount`**:
   - *Assumption*: Likely POS quantity entry errors/adjustments. Flagged `is_invalid_qty = TRUE` in Silver and excluded from Gold OBT so unit economics and COGS are not distorted.
5. **20 Rows with `qty > 0` where `qty * unit_price - discount_amount != total_amount`**:
   - *Assumption*: `total_amount` is treated as the authoritative POS collected `revenue`, while `is_amount_mismatch = TRUE` is retained in both Silver and Gold for auditability.
6. **Missing Recipe for `menu_id = 23` (*Pisang Goreng*)**:
   - *Assumption*: `menu_recipe.csv` covers 29 of 30 menus (`menu_id = 23` has no ingredients). Rather than dropping valid sales or producing `NULL` sums, `dim_menu` sets `has_recipe = FALSE` and `unit_cogs = 0`, so `gross_profit = revenue - 0` remains additive and transparent.

---

## 2. CDC (`pg_duckpipe`) Tracking, Recovery & DELETE Design
- **Change Tracking**: `pg_duckpipe` uses PostgreSQL logical replication slots and tracks WAL progress via **`applied_lsn`** (visible in `duckpipe.status()`).
- **Duplicate Processing & Idempotency**: Sync mode is `upsert` keyed by table `PRIMARY KEY`. Replaying WAL events overwrites by PK without creating duplicate rows.
- **Retry, Restart & Recovery**: Transient errors increment `consecutive_failures` and schedule `retry_at` automatically. On container restart, the worker resumes from the last committed `applied_lsn`.
- **DELETE Behavior**: Observed during testing that `pg_duckpipe` propagates hard `DELETE`s from `oltp` to `bronze`. In a production analytical lakehouse, soft-delete flags (`is_deleted`, `deleted_at`) at the OLTP source or an append-only CDC audit log would be preferred over hard deletes so historical records are never lost.

---

## 3. Limitations & Production Readiness Improvements
1. **Orchestration**: Currently triggered via CLI/PowerShell scripts (`dbt run` + `sync_gold_to_clickhouse.py`). Production would use Airflow/Dagster/Prefect with scheduled SLAs and alerting.
2. **Incremental Gold & ClickHouse Sync**: Currently Gold (`8,465` rows) and ClickHouse use full table rebuild + atomic swap (`~1.2s`). At millions of rows, `fct_sales` and `obt_sales_analytics` should switch to dbt incremental models (`updated_at` / partition overwrite) and incremental ClickHouse inserts/merges (`ReplacingMergeTree`).
3. **Storage**: DuckLake Parquet files currently share the local Docker `pgdata` volume (`/var/lib/postgresql/18/docker/pg_ducklake/`). Production should use S3/GCS/MinIO object storage for decoupled compute and storage.
4. **Secrets & Access Control**: Local `.env` credentials are used for development; production should use a secrets manager, TLS, and non-default RBAC roles in ClickHouse and Superset.
