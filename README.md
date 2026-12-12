# SSB Technical Assessment 2 — End-to-End Data Engineering Pipeline

Implementasi pipeline data *end-to-end* dari CSV initial load hingga dashboard analitik:
**CSV Initial Load → PostgreSQL (`oltp`) → CDC `pg_duckpipe` → DuckLake Bronze → dbt (Silver Star Schema & Gold OBT) → ClickHouse → Apache Superset**.

## Ringkasan Deliverables
- **Task 1 — PostgreSQL Source & Initial Load**: Schema `staging` & `oltp` ([sql/postgresql/01_schema_ddl.sql](sql/postgresql/01_schema_ddl.sql)), proses load idempotent ([sql/postgresql/02_initial_load.sql](sql/postgresql/02_initial_load.sql), [source/initial_load.ps1](source/initial_load.ps1)), dan validasi ([sql/postgresql/03_validate_initial_load.sql](sql/postgresql/03_validate_initial_load.sql)).
- **Task 2 — CDC `pg_duckpipe` ke DuckLake Bronze**: Replikasi incremental real-time berbasis PostgreSQL WAL (`applied_lsn`) dari `oltp.*` ke `bronze.*` ([sql/postgresql/04_setup_cdc_duckpipe.sql](sql/postgresql/04_setup_cdc_duckpipe.sql)).
- **Task 3 & 4 — DuckLake Silver Star Schema & Gold OBT (dbt)**: Transformasi SQL via `dbt-duckdb` (`DuckDB 1.5.1`) membentuk `dim_date`, `dim_outlet`, `dim_menu`, `fct_sales`, dan `obt_sales_analytics` beserta 21 data tests ([pipeline/dbt/](pipeline/dbt/)).
- **Task 5 — ClickHouse Serving**: Tabel `ssb_serving.obt_sales_analytics` ber-engine `MergeTree` ([sql/clickhouse/01_ddl_obt_sales_analytics.sql](sql/clickhouse/01_ddl_obt_sales_analytics.sql)) dengan refresh atomic table swap `EXCHANGE TABLES` ([pipeline/sync_gold_to_clickhouse.py](pipeline/sync_gold_to_clickhouse.py)).
- **Task 6 — Apache Superset Dashboard**: Terhubung eksklusif ke ClickHouse (`ClickHouse SSB Serving`), provisioned otomatis via [scripts/setup_superset_dashboard.py](scripts/setup_superset_dashboard.py) & diekspor ke [config/superset_dashboard_export.zip](config/superset_dashboard_export.zip).
- **Task 7 — End-to-End Reconciliation**: Rekonsiliasi otomatis lintas layer ([validation/reconcile_end_to_end.py](validation/reconcile_end_to_end.py)) dan hasil verifikasi ([validation/reconciliation_report.md](validation/reconciliation_report.md)).
- **Task 8 — Dokumentasi & Arsitektur**:
  - Diagram Arsitektur & Data Lineage: [architecture/architecture_diagram.md](architecture/architecture_diagram.md)
  - Dokumentasi Star Schema, OBT, Grain & Metrik: [documentation/data_model_and_lineage.md](documentation/data_model_and_lineage.md)
  - Daftar Asumsi, Desain CDC/Recovery/`DELETE`, & Production Readiness: [documentation/assumptions_and_limitations.md](documentation/assumptions_and_limitations.md)

---

## Struktur Folder
```text
submission/
├── README.md
├── .env.example
├── architecture/
│   └── architecture_diagram.md
├── config/
│   └── superset_dashboard_export.zip
├── docker/
│   ├── docker-compose.yml
│   ├── Dockerfile.dbt
│   └── Dockerfile.superset
├── documentation/
│   ├── assumptions_and_limitations.md
│   └── data_model_and_lineage.md
├── pipeline/
│   ├── sync_gold_to_clickhouse.py
│   └── dbt/
├── screenshots/
│   ├── README.md
│   └── superset_dashboard.png
├── scripts/
│   ├── run_pipeline.ps1
│   ├── setup_superset_dashboard.py
│   └── demo_live_cdc.ps1
├── source/
│   └── initial_load.ps1
├── sql/
│   ├── postgresql/
│   ├── ducklake/
│   └── clickhouse/
└── validation/
    ├── reconcile_end_to_end.py
    └── reconciliation_report.md
```

---

## Prasyarat & Setup Environment
1. **Docker Desktop** (dengan WSL2 backend pada Windows; untuk perangkat RAM 8 GB disarankan membatasi `%USERPROFILE%\.wslconfig` `memory=4500MB`).
2. Letakkan ke-6 file CSV dataset asli (`mst_outlet.csv`, `mst_menu.csv`, `mst_ingredient.csv`, `menu_recipe.csv`, `menu_price_history.csv`, `trx_sales.csv`) di **folder induk** satu tingkat di atas `submission/` (karena `docker-compose.yml` me-mount `../..:/data_csv:ro`).
3. Salin `.env.example` menjadi `.env` lalu sesuaikan nilai password lokal Anda:
   ```powershell
   Copy-Item .env.example .env
   ```

---

## Cara Menjalankan Pipeline

### Opsi A — Otomatis End-to-End (1 Perintah)
Dari dalam folder `submission/`:
```powershell
.\scripts\run_pipeline.ps1
```
Script ini menjalankan berurutan: PostgreSQL container → DDL & Initial Load CSV → aktivasi CDC `pg_duckpipe` → `dbt run` & `dbt test` (Silver & Gold) → ClickHouse container & atomic sync → Superset init & pembuatan dashboard → rekonsiliasi end-to-end.

### Opsi B — Langkah demi Langkah (Manual)

#### 1. PostgreSQL Source & Initial Load (Task 1)
```powershell
.\source\initial_load.ps1
```

#### 2. CDC `pg_duckpipe` ke DuckLake Bronze (Task 2)
```powershell
Get-Content sql/postgresql/04_setup_cdc_duckpipe.sql -Raw | docker exec -i ssb_postgres psql -U <POSTGRES_USER> -d <POSTGRES_DB> -v ON_ERROR_STOP=1
docker exec ssb_postgres psql -U <POSTGRES_USER> -d <POSTGRES_DB> -c "SELECT source_table, target_table, state, rows_synced, applied_lsn FROM duckpipe.status() ORDER BY source_table;"
```

#### 3. Transformasi dbt ke DuckLake Silver & Gold (Task 3 & 4)
```powershell
docker compose -f docker/docker-compose.yml --env-file .env --profile tools build dbt
docker compose -f docker/docker-compose.yml --env-file .env --profile tools run --rm dbt run --profiles-dir .
docker compose -f docker/docker-compose.yml --env-file .env --profile tools run --rm dbt test --profiles-dir .
```

#### 4. ClickHouse Serving Sync (Task 5)
```powershell
docker compose -f docker/docker-compose.yml --env-file .env up -d --wait clickhouse
docker compose -f docker/docker-compose.yml --env-file .env --profile tools run --rm --entrypoint python dbt /pipeline/sync_gold_to_clickhouse.py
```

#### 5. Apache Superset & Dashboard (Task 6)
```powershell
docker compose -f docker/docker-compose.yml --env-file .env up -d --build --wait superset
docker exec ssb_superset superset db upgrade
docker exec ssb_superset superset fab create-admin --username <SUPERSET_ADMIN_USER> --firstname Admin --lastname SSB --email admin@ssb.local --password <SUPERSET_ADMIN_PASSWORD>
docker exec ssb_superset superset init
docker exec ssb_superset superset set_database_uri -d "ClickHouse SSB Serving" -u "clickhousedb+connect://<CLICKHOUSE_USER>:<CLICKHOUSE_PASSWORD>@clickhouse:8123/<CLICKHOUSE_DB>"
Get-Content scripts/setup_superset_dashboard.py -Raw | docker exec -i -e SUPERSET_ADMIN_USER=<SUPERSET_ADMIN_USER> -e SUPERSET_ADMIN_PASSWORD=<SUPERSET_ADMIN_PASSWORD> ssb_superset python -
```
Buka dashboard di **http://localhost:8088/superset/dashboard/1/** (atau impor bundle [config/superset_dashboard_export.zip](config/superset_dashboard_export.zip) dari UI Superset).

![SSB Sales Analytics Dashboard](screenshots/superset_dashboard.png)

---

## Validasi & Rekonsiliasi End-to-End (Task 7)
```powershell
docker compose -f docker/docker-compose.yml --env-file .env --profile tools run --rm --entrypoint python dbt /validation/reconcile_end_to_end.py
```
Query verifikasi per layer:
- PostgreSQL: [sql/postgresql/03_validate_initial_load.sql](sql/postgresql/03_validate_initial_load.sql)
- DuckLake (Bronze, Silver, Gold): [sql/ducklake/01_verify_layers.sql](sql/ducklake/01_verify_layers.sql)
- ClickHouse Serving: [sql/clickhouse/02_verify_serving.sql](sql/clickhouse/02_verify_serving.sql)

---

## Skenario Perubahan Source (`INSERT` & `UPDATE` Demo)
Untuk menjalankan simulasi perubahan incremental dari PostgreSQL hingga ClickHouse:
```powershell
.\scripts\demo_live_cdc.ps1
```

---

## Troubleshooting Dasar
- **PostgreSQL 18 container restart loop**: Image PostgreSQL 18+ menyimpan cluster di bawah `/var/lib/postgresql/<major>/...`; pastikan volume di-mount ke `/var/lib/postgresql` (bukan `/var/lib/postgresql/data`).
- **`pg_duckpipe` worker `role "postgres" does not exist`**: Background worker `pg_duckpipe` terhubung melalui local socket menggunakan role `postgres`; [sql/postgresql/04_setup_cdc_duckpipe.sql](sql/postgresql/04_setup_cdc_duckpipe.sql) otomatis memastikan role tersebut tersedia.
- **DuckLake catalog version mismatch**: `pg_ducklake` pada image ini memakai katalog DuckLake v0.4 (`DuckDB 1.5.1`), sehingga [docker/Dockerfile.dbt](docker/Dockerfile.dbt) mengunci `duckdb==1.5.1`.
