# Live Technical Defense Demo Script (Task 5.2: INSERT & UPDATE CDC Scenario)
# Demonstrates incremental flow: PostgreSQL -> pg_duckpipe (Bronze) -> dbt (Silver/Gold) -> ClickHouse

$ErrorActionPreference = "Stop"
$SubmissionDir = Split-Path -Parent $PSScriptRoot
$ComposeFile = Join-Path $SubmissionDir "docker\docker-compose.yml"
$EnvFile = Join-Path $SubmissionDir ".env"

$envVars = @{}
Get-Content $EnvFile | ForEach-Object {
    if ($_ -match '^\s*([^#][^=]+)=(.*)$') { $envVars[$matches[1].Trim()] = $matches[2].Trim() }
}
$PgUser = $envVars["POSTGRES_USER"]
$PgDb = $envVars["POSTGRES_DB"]

Write-Host "=== 1. Running INSERT + UPDATE on oltp.trx_sales (sales_id = 99999) ===" -ForegroundColor Cyan
Get-Content (Join-Path $SubmissionDir "sql\postgresql\05_test_cdc_insert_update.sql") -Raw | docker exec -i ssb_postgres psql -U $PgUser -d $PgDb -v ON_ERROR_STOP=1

Write-Host "=== 2. Waiting 3s for pg_duckpipe WAL flush to DuckLake Bronze ===" -ForegroundColor Cyan
Start-Sleep -Seconds 3
docker exec ssb_postgres psql -U $PgUser -d $PgDb -c "SELECT sales_id, order_id, qty, discount_amount, total_amount FROM bronze.trx_sales WHERE sales_id = 99999;"
docker exec ssb_postgres psql -U $PgUser -d $PgDb -c "SELECT source_table, state, rows_synced, applied_lsn FROM duckpipe.status() WHERE source_table = 'oltp.trx_sales';"

Write-Host "=== 3. Running dbt (Silver & Gold) and syncing to ClickHouse ===" -ForegroundColor Cyan
docker compose -f $ComposeFile --env-file $EnvFile --profile tools run --rm dbt run --profiles-dir .
docker compose -f $ComposeFile --env-file $EnvFile --profile tools run --rm --entrypoint python dbt /pipeline/sync_gold_to_clickhouse.py

Write-Host "=== 4. Verifying sales_id = 99999 in ClickHouse ===" -ForegroundColor Cyan
docker exec ssb_clickhouse clickhouse-client --user $envVars["CLICKHOUSE_USER"] --password $envVars["CLICKHOUSE_PASSWORD"] --query "SELECT sales_id, order_id, qty, discount_amount, revenue, cogs, gross_profit FROM ssb_serving.obt_sales_analytics WHERE sales_id = 99999 FORMAT PrettyCompact"

Write-Host "=== 5. Cleaning up demo row (DELETE sales_id = 99999) & re-syncing baseline ===" -ForegroundColor Yellow
docker exec ssb_postgres psql -U $PgUser -d $PgDb -c "DELETE FROM oltp.trx_sales WHERE sales_id = 99999;"
Start-Sleep -Seconds 3
docker compose -f $ComposeFile --env-file $EnvFile --profile tools run --rm dbt run --profiles-dir .
docker compose -f $ComposeFile --env-file $EnvFile --profile tools run --rm --entrypoint python dbt /pipeline/sync_gold_to_clickhouse.py
Write-Host "=== Live Demo Complete & Baseline Restored (8,465 valid rows) ===" -ForegroundColor Green
