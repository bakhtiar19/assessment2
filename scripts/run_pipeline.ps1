# Full End-to-End Pipeline Runner (Task 1 to Task 7)
# Prerequisites: Docker Desktop running + 6 source CSVs placed in parent folder (..\*.csv)

$ErrorActionPreference = "Stop"

$SubmissionDir = Split-Path -Parent $PSScriptRoot
$ComposeFile = Join-Path $SubmissionDir "docker\docker-compose.yml"
$EnvFile = Join-Path $SubmissionDir ".env"
$EnvExample = Join-Path $SubmissionDir ".env.example"

if (-not (Test-Path $EnvFile)) {
    Copy-Item $EnvExample $EnvFile
    Write-Host "Created .env from .env.example (update placeholder passwords for custom setup)." -ForegroundColor Yellow
}

$envVars = @{}
Get-Content $EnvFile | ForEach-Object {
    if ($_ -match '^\s*([^#][^=]+)=(.*)$') {
        $envVars[$matches[1].Trim()] = $matches[2].Trim()
    }
}
$PgUser = $envVars["POSTGRES_USER"]
$PgDb = $envVars["POSTGRES_DB"]
$ChUser = $envVars["CLICKHOUSE_USER"]
$ChPass = $envVars["CLICKHOUSE_PASSWORD"]
$ChDb = $envVars["CLICKHOUSE_DB"]
$SupUser = $envVars["SUPERSET_ADMIN_USER"]
$SupPass = $envVars["SUPERSET_ADMIN_PASSWORD"]

Write-Host "=== [1/6] Task 1: PostgreSQL Schema & Initial Load ===" -ForegroundColor Cyan
& (Join-Path $SubmissionDir "source\initial_load.ps1")

Write-Host "=== [2/6] Task 2: Enable pg_duckpipe CDC to DuckLake Bronze ===" -ForegroundColor Cyan
Get-Content (Join-Path $SubmissionDir "sql\postgresql\04_setup_cdc_duckpipe.sql") -Raw | docker exec -i ssb_postgres psql -U $PgUser -d $PgDb -v ON_ERROR_STOP=1
Start-Sleep -Seconds 5
docker exec ssb_postgres psql -U $PgUser -d $PgDb -c "SELECT source_table, target_table, state, rows_synced, applied_lsn FROM duckpipe.status() ORDER BY source_table;"

Write-Host "=== [3/6] Task 3 & 4: Build dbt & Transform Bronze -> Silver -> Gold ===" -ForegroundColor Cyan
docker compose -f $ComposeFile --env-file $EnvFile --profile tools build dbt
docker compose -f $ComposeFile --env-file $EnvFile --profile tools run --rm dbt run --profiles-dir .
docker compose -f $ComposeFile --env-file $EnvFile --profile tools run --rm dbt test --profiles-dir .

Write-Host "=== [4/6] Task 5: Start ClickHouse & Sync Gold OBT ===" -ForegroundColor Cyan
docker compose -f $ComposeFile --env-file $EnvFile up -d --wait clickhouse
docker compose -f $ComposeFile --env-file $EnvFile --profile tools run --rm --entrypoint python dbt /pipeline/sync_gold_to_clickhouse.py

Write-Host "=== [5/6] Task 6: Start & Provision Apache Superset Dashboard ===" -ForegroundColor Cyan
docker compose -f $ComposeFile --env-file $EnvFile up -d --build --wait superset
docker exec ssb_superset superset db upgrade
docker exec ssb_superset superset fab create-admin --username $SupUser --firstname Admin --lastname SSB --email admin@ssb.local --password $SupPass
docker exec ssb_superset superset init
$ChUri = "clickhousedb+connect://${ChUser}:${ChPass}@clickhouse:8123/${ChDb}"
docker exec ssb_superset superset set_database_uri -d "ClickHouse SSB Serving" -u $ChUri
Get-Content (Join-Path $SubmissionDir "scripts\setup_superset_dashboard.py") -Raw | docker exec -i -e "SUPERSET_ADMIN_USER=$SupUser" -e "SUPERSET_ADMIN_PASSWORD=$SupPass" ssb_superset python -

Write-Host "=== [6/6] Task 7: End-to-End Reconciliation ===" -ForegroundColor Cyan
docker compose -f $ComposeFile --env-file $EnvFile --profile tools run --rm --entrypoint python dbt /validation/reconcile_end_to_end.py

Write-Host "=== PIPELINE COMPLETE! Superset Dashboard: http://localhost:8088/superset/dashboard/1/ ===" -ForegroundColor Green
