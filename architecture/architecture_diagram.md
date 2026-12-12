# Architecture & Data Lineage

## End-to-End Pipeline Architecture

```mermaid
flowchart LR
    CSV["6 Source CSVs<br/>(Initial Load Only)"] -->|"COPY + Deduplicate"| PG_STG["PostgreSQL<br/>staging.trx_sales_raw<br/>(8,520 rows)"]
    PG_STG -->|"DISTINCT ON sales_id"| PG_OLTP["PostgreSQL<br/>oltp.* (PK enforced)<br/>trx_sales: 8,500 rows"]
    PG_OLTP -->|"pg_duckpipe CDC<br/>(Logical WAL / applied_lsn)"| DL_BRONZE["DuckLake Bronze<br/>bronze.*<br/>(Source-aligned Parquet)"]
    DL_BRONZE -->|"dbt-duckdb<br/>Star Schema + DQ Flags"| DL_SILVER["DuckLake Silver<br/>dim_date, dim_outlet,<br/>dim_menu, fct_sales"]
    DL_SILVER -->|"dbt-duckdb<br/>Valid Tx Filter + Join"| DL_GOLD["DuckLake Gold<br/>obt_sales_analytics<br/>(8,465 valid rows)"]
    DL_GOLD -->|"Atomic Swap<br/>EXCHANGE TABLES"| CH["ClickHouse Serving<br/>ssb_serving.obt_sales_analytics<br/>(MergeTree)"]
    CH -->|"clickhouse-connect"| SUP["Apache Superset<br/>SSB Sales Analytics<br/>Dashboard"]
```

## Data Lineage Summary
1. **CSV → PostgreSQL (`staging` & `oltp`)**:
   - Raw CSVs are loaded via idempotent `COPY` into `staging.trx_sales_raw` (8,520 rows) and master tables.
   - Exact duplicate `sales_id` rows (20 rows) are deduplicated into `oltp.trx_sales` (8,500 rows) with `PRIMARY KEY (sales_id)` required by `pg_duckpipe`.
   - After initial load, CSVs are never read again by downstream layers.
2. **PostgreSQL (`oltp`) → DuckLake Bronze (`bronze`)**:
   - `pg_duckpipe` captures `INSERT`, `UPDATE`, and `DELETE` from PostgreSQL WAL logical replication (`applied_lsn`) and upserts into DuckLake columnar Parquet tables under schema `bronze`.
3. **DuckLake Bronze → DuckLake Silver (`silver`)**:
   - `dbt-duckdb` attaches the PostgreSQL-backed DuckLake catalog (`ducklake` metadata schema + shared Parquet `DATA_PATH`) and builds the Star Schema (`dim_date`, `dim_outlet`, `dim_menu`, `fct_sales`).
4. **DuckLake Silver → DuckLake Gold (`gold`)**:
   - `dbt-duckdb` joins `fct_sales` with dimensions and filters to valid analytical transactions (`outlet_key > 0 AND menu_key != 999 AND qty > 0`, yielding 8,465 rows) into `obt_sales_analytics`.
5. **DuckLake Gold → ClickHouse (`ssb_serving`) → Apache Superset**:
   - `sync_gold_to_clickhouse.py` reads `gold.obt_sales_analytics` from DuckLake, loads a staging ClickHouse table, and performs an atomic `EXCHANGE TABLES` swap into `ssb_serving.obt_sales_analytics` (`MergeTree`).
   - Apache Superset queries ClickHouse exclusively via `clickhouse-connect`.

## Technology Choices & Trade-Offs
| Layer | Choice | Rationale & Trade-Off |
|---|---|---|
| Operational Source | PostgreSQL 18 (`pgducklake/pgduckpipe:18-main`) | Mandatory source; single image bundles `pg_duckdb`, `pg_ducklake`, and `pg_duckpipe` cleanly. |
| CDC | `pg_duckpipe` (upsert mode) | Native PG logical replication to DuckLake without external Kafka/Debezium overhead; trade-off: requires PK on source tables and `postgres` role for bgworker. |
| Lakehouse & Transform | DuckLake + `dbt-duckdb` (DuckDB 1.5.1) | Matches `pg_ducklake` catalog v0.4; SQL-first models with automated 21 data tests; trade-off: pinned to DuckDB 1.5.1 for catalog compatibility. |
| Serving | ClickHouse 24.8 (`MergeTree` + atomic swap) | Fast columnar aggregations for Superset; atomic `EXCHANGE TABLES` avoids partial reads on refresh; trade-off: batch/micro-batch refresh vs sub-second streaming. |
| BI Consumer | Apache Superset 4.1.1 + `clickhouse-connect` | Mandatory BI layer; connects strictly to ClickHouse, never PostgreSQL or DuckLake. |
