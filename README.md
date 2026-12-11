# SSB Technical Assessment 2 — End-to-End Data Engineering Pipeline

Proyek ini dibangun bertahap (*step-by-step*) mengikuti arsitektur wajib:
**CSV Initial Load → PostgreSQL (`oltp`) → CDC `pg_duckpipe` → DuckLake Bronze → dbt (Silver Star Schema & Gold OBT) → ClickHouse → Apache Superset**.

## Status Progres Saat Ini
- [x] **Fase 1**: Setup Docker (`pgducklake/pgduckpipe:18-main`), DDL schema `staging` & `oltp`, serta initial load idempotent 6 file CSV.
- [x] **Fase 2**: CDC real-time `pg_duckpipe` dari `oltp.*` ke DuckLake `bronze.*` (teruji `INSERT`, `UPDATE`, `DELETE`).
- [x] **Fase 3**: Transformasi **dbt-duckdb** (`DuckDB 1.5.1` + `ducklake`) dari `bronze.*` ke **Silver Star Schema** (`dim_date`, `dim_outlet`, `dim_menu`, `fct_sales`) dan **Gold OBT** (`obt_sales_analytics`), lolos 21/21 data test.
- [x] **Fase 4**: ClickHouse serving layer (`ssb_serving.obt_sales_analytics`) & Apache Superset container (`clickhouse-connect` terpasang, koneksi otomatis terdaftar).
- [ ] **Fase 5**: End-to-end reconciliation, dashboard final, & dokumentasi arsitektur.

---

## Cara Melanjutkan di Perangkat Lain

### Cara Cepat (1 Perintah Otomatis untuk Fase 1–3)
1. Install & nyalakan **Docker Desktop**.
2. Letakkan 6 file CSV dataset asli di **folder induk** di luar `submission/` (misal `SSB/*.csv` sementara repo ini di `SSB/submission/`).
3. Jalankan script otomatis dari dalam folder `submission/`:
   ```powershell
   .\scripts\run_fase1_to_3.ps1
   ```
   Script ini otomatis membuat `.env` dari `.env.example`, menyalakan `ssb_postgres`, menjalankan DDL + initial load, mengaktifkan CDC `pg_duckpipe`, membangun image `dbt`, dan menjalankan `dbt run` + `dbt test`.

### Cara Manual (Langkah demi Langkah)

### 1. Prasyarat
- Docker Desktop (dengan WSL2 backend pada Windows).
- Letakkan 6 file CSV dataset asli di **folder induk** di luar `submission/` (misal `SSB/*.csv` sementara repo ini berada di `SSB/submission/`), karena `docker-compose.yml` me-mount `../..:/data_csv:ro`.

### 2. Siapkan `.env`
Salin template `.env.example` menjadi `.env` (file `.env` di-ignore oleh Git):
```powershell
Copy-Item .env.example .env
```
Lalu sesuaikan nilai password di `.env` bila perlu.

### 3. Nyalakan PostgreSQL (`pg_duckpipe`) & Initial Load (Fase 1)
```powershell
docker compose -f docker/docker-compose.yml --env-file .env up -d --wait

Get-Content sql/postgresql/01_schema_ddl.sql -Raw | docker exec -i ssb_postgres psql -U ssb_user -d ssb_db -v ON_ERROR_STOP=1
Get-Content sql/postgresql/02_initial_load.sql -Raw | docker exec -i ssb_postgres psql -U ssb_user -d ssb_db -v ON_ERROR_STOP=1
Get-Content sql/postgresql/03_validate_initial_load.sql -Raw | docker exec -i ssb_postgres psql -U ssb_user -d ssb_db -v ON_ERROR_STOP=1
```

### 4. Aktifkan CDC `pg_duckpipe` ke DuckLake Bronze (Fase 2)
```powershell
Get-Content sql/postgresql/04_setup_cdc_duckpipe.sql -Raw | docker exec -i ssb_postgres psql -U ssb_user -d ssb_db -v ON_ERROR_STOP=1
docker exec ssb_postgres psql -U ssb_user -d ssb_db -c "SELECT source_table, target_table, state, rows_synced FROM duckpipe.status() ORDER BY source_table;"
```

### 5. Build & Jalankan dbt untuk Silver & Gold (Fase 3)
```powershell
docker compose -f docker/docker-compose.yml --env-file .env --profile tools build dbt
docker compose -f docker/docker-compose.yml --env-file .env --profile tools run --rm dbt run --profiles-dir .
docker compose -f docker/docker-compose.yml --env-file .env --profile tools run --rm dbt test --profiles-dir .
```
