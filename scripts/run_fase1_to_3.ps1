# One-command runner for Fase 1 - Fase 3 on a new Windows device
# Prerequisites: Docker Desktop running + 6 CSV files placed in the parent folder (..\*.csv)

$ErrorActionPreference = "Stop"

$SubmissionDir = Split-Path -Parent $PSScriptRoot
$ParentDir = Split-Path -Parent $SubmissionDir
$ComposeFile = Join-Path $SubmissionDir "docker\docker-compose.yml"
$EnvFile = Join-Path $SubmissionDir ".env"
$EnvExample = Join-Path $SubmissionDir ".env.example"

Write-Host "=== 1. Checking .env and CSV files ===" -ForegroundColor Cyan
if (-not (Test-Path $EnvFile)) {
    Copy-Item $EnvExample $EnvFile
    Write-Host "Created .env from .env.example"
}

$RequiredCsvs = @(
    "mst_outlet.csv",
    "mst_menu.csv",
    "mst_ingredient.csv",
    "menu_recipe.csv",
    "menu_price_history.csv",
    "trx_sales.csv"
)
foreach ($csv in $RequiredCsvs) {
    $csvPath = Join-Path $ParentDir $csv
    if (-not (Test-Path $csvPath)) {
        throw "Missing CSV file: $csvPath. Put all 6 CSVs in $ParentDir before running."
    }
}

# Read POSTGRES_USER & POSTGRES_DB from .env
$envVars = @{}
Get-Content $EnvFile | ForEach-Object {
    if ($_ -match '^\s*([^#][^=]+)=(.*)$') {
        $envVars[$matches[1].Trim()] = $matches[2].Trim()
    }
}
$PgUser = $envVars["POSTGRES_USER"]
$PgDb = $envVars["POSTGRES_DB"]

Write-Host "=== 2. Starting PostgreSQL (pg_duckpipe) container ===" -ForegroundColor Cyan
docker compose -f $ComposeFile --env-file $EnvFile up -d --wait

Write-Host "=== 3. Running Fase 1: Schema DDL & Initial Load ===" -ForegroundColor Cyan
Get-Content (Join-Path $SubmissionDir "sql\postgresql\01_schema_ddl.sql") -Raw | docker exec -i ssb_postgres psql -U $PgUser -d $PgDb -v ON_ERROR_STOP=1
Get-Content (Join-Path $SubmissionDir "sql\postgresql\02_initial_load.sql") -Raw | docker exec -i ssb_postgres psql -U $PgUser -d $PgDb -v ON_ERROR_STOP=1
Get-Content (Join-Path $SubmissionDir "sql\postgresql\03_validate_initial_load.sql") -Raw | docker exec -i ssb_postgres psql -U $PgUser -d $PgDb -v ON_ERROR_STOP=1

Write-Host "=== 4. Running Fase 2: Setup CDC pg_duckpipe -> DuckLake Bronze ===" -ForegroundColor Cyan
Get-Content (Join-Path $SubmissionDir "sql\postgresql\04_setup_cdc_duckpipe.sql") -Raw | docker exec -i ssb_postgres psql -U $PgUser -d $PgDb -v ON_ERROR_STOP=1
Start-Sleep -Seconds 5
docker exec ssb_postgres psql -U $PgUser -d $PgDb -c "SELECT source_table, target_table, state, rows_synced FROM duckpipe.status() ORDER BY source_table;"

Write-Host "=== 5. Running Fase 3: Build dbt & Build Silver/Gold in DuckLake ===" -ForegroundColor Cyan
docker compose -f $ComposeFile --env-file $EnvFile --profile tools build dbt
docker compose -f $ComposeFile --env-file $EnvFile --profile tools run --rm dbt run --profiles-dir .
docker compose -f $ComposeFile --env-file $EnvFile --profile tools run --rm dbt test --profiles-dir .

Write-Host "=== DONE! Fase 1 - Fase 3 ready. ===" -ForegroundColor Green
