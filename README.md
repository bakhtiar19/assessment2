# SSB Technical Assessment 2 — End-to-End Data Engineering Pipeline

Solusi pipeline data *end-to-end* dari CSV initial load hingga dashboard analitik:
**CSV Initial Load → PostgreSQL (`oltp`) → CDC `pg_duckpipe` → DuckLake Bronze → dbt (Silver Star Schema & Gold OBT) → ClickHouse → Apache Superset**.

## Status Deliverables
- [x] **Fase 1 (Task 1)**: PostgreSQL (`pgducklake/pgduckpipe:18-main`), DDL schema `staging` & `oltp`, idempotent initial load 6 CSV.
- [x] **Fase 2 (Task 2)**: Real-time CDC `pg_duckpipe` (`oltp.*` → DuckLake `bronze.*`) mendukung `INSERT`, `UPDATE`, dan `DELETE` dengan tracking `applied_lsn`.
- [x] **Fase 3 (Task 3 & 4)**: `dbt-duckdb` (`DuckDB 1.5.1`) membangun Silver Star Schema (`dim_date`, `dim_outlet`, `dim_menu`, `fct_sales`) & Gold OBT (`obt_sales_analytics`), lulus 21/21 data test.
- [x] **Fase 4 (Task 5 & 6)**: ClickHouse serving (`ssb_serving.obt_sales_analytics`, engine `MergeTree`, atomic swap) & Apache Superset (`ClickHouse SSB Serving` + dashboard script).
- [x] **Fase 5 (Task 7 & 8)**: Script & query rekonsiliasi end-to-end, diagram arsitektur, dokumentasi data model, asumsi/keterbatasan, dan script demo live.

---

## Struktur Repository
```text
submission/
├── README.md
├── .env.example
├── architecture/
│   └── architecture_diagram.md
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
├── scripts/
│   ├── run_fase1_to_3.ps1
│   ├── setup_superset_dashboard.py
│   └── demo_live_cdc.ps1
├── sql/
│   ├── postgresql/
│   ├── ducklake/
│   └── clickhouse/
└── validation/
    └── reconcile_end_to_end.py
```

---

## Prasyarat & Setup Environment
1. **Docker Desktop** (Windows WSL2 backend; untuk RAM 8 GB disarankan atur `%USERPROFILE%\.wslconfig` `memory=4500MB`).
2. Letakkan 6 file CSV dataset asli di **folder induk** di luar `submission/` (misal `SSB/*.csv` sementara repo ini berada di `SSB/submission/`).
3. Salin `.env.example` menjadi `.env`:
   ```powershell
   Copy-Item .env.example .env
   ```

---

## Urutan Menjalankan Pipeline (End-to-End)

### 1. Fase 1–3 (Otomatis 1 Perintah)
```powershell
.\scripts\run_fase1_to_3.ps1
```
*(Menyalakan PostgreSQL, load 6 CSV ke `staging` & `oltp`, mengaktifkan CDC `pg_duckpipe` ke `bronze.*`, build image `dbt`, lalu menjalankan `dbt run` dan `dbt test`).*

### 2. Fase 4 — Nyalakan ClickHouse & Sinkronkan Gold
```powershell
docker compose -f docker/docker-compose.yml --env-file .env up -d --wait clickhouse
docker compose -f docker/docker-compose.yml --env-file .env --profile tools run --rm --entrypoint python dbt /pipeline/sync_gold_to_clickhouse.py
```

### 3. Fase 4 — Nyalakan & Inisialisasi Apache Superset
```powershell
docker compose -f docker/docker-compose.yml --env-file .env up -d --build --wait superset
```
Inisialisasi user admin, metadata DB, dan koneksi ClickHouse (gunakan nilai dari `.env`):
```powershell
docker exec ssb_superset superset db upgrade
docker exec ssb_superset superset fab create-admin --username admin --firstname Admin --lastname SSB --email admin@ssb.local --password <SUPERSET_ADMIN_PASSWORD>
docker exec ssb_superset superset init
docker exec ssb_superset superset set_database_uri -d "ClickHouse SSB Serving" -u "clickhousedb+connect://default:<CLICKHOUSE_PASSWORD>@clickhouse:8123/ssb_serving"
```
Lalu buat dataset, 4 chart wajib, dan dashboard `SSB Sales Analytics` secara otomatis (dijalankan di dalam container `ssb_superset` tanpa perlu Python di host):
```powershell
Get-Content scripts/setup_superset_dashboard.py -Raw | docker exec -i -e SUPERSET_ADMIN_USER=admin -e SUPERSET_ADMIN_PASSWORD=<SUPERSET_ADMIN_PASSWORD> ssb_superset python -
```
Atau impor langsung dari [config/superset_dashboard_export.zip](config/superset_dashboard_export.zip) melalui UI Superset.  
Akses Superset di **http://localhost:8088**.

---

## Validasi & Rekonsiliasi End-to-End (Task 7)
Jalankan script rekonsiliasi lintas seluruh layer (CSV → PostgreSQL → DuckLake Bronze/Silver/Gold → ClickHouse):
```powershell
docker compose -f docker/docker-compose.yml --env-file .env --profile tools run --rm --entrypoint python dbt /validation/reconcile_end_to_end.py
```
Query verifikasi SQL tambahan tersedia di:
- [sql/postgresql/03_validate_initial_load.sql](sql/postgresql/03_validate_initial_load.sql)
- [sql/ducklake/01_verify_layers.sql](sql/ducklake/01_verify_layers.sql)
- [sql/clickhouse/02_verify_serving.sql](sql/clickhouse/02_verify_serving.sql)

---

## Demo Live Technical Defense (`INSERT` & `UPDATE`)
```powershell
.\scripts\demo_live_cdc.ps1
```

---

## Troubleshooting Dasar
- **PostgreSQL 18 restart loop**: pastikan volume di `docker-compose.yml` di-mount ke `/var/lib/postgresql` (bukan `/var/lib/postgresql/data`).
- **`pg_duckpipe` worker `FATAL: role "postgres" does not exist`**: sudah ditangani otomatis oleh `04_setup_cdc_duckpipe.sql` yang membuat role `postgres` jika belum ada.
- **DuckDB / DuckLake catalog version mismatch**: `Dockerfile.dbt` mengunci `duckdb==1.5.1` agar cocok dengan katalog DuckLake `0.4` milik `pg_ducklake`.
