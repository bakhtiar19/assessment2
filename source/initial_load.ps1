# Task 1: Standalone Initial Load Runner (CSV -> PostgreSQL staging & oltp)
# Can be run independently or via scripts/run_pipeline.ps1

$ErrorActionPreference = "Stop"

$SubmissionDir = Split-Path -Parent $PSScriptRoot
$ParentDir = Split-Path -Parent $SubmissionDir
$ComposeFile = Join-Path $SubmissionDir "docker\docker-compose.yml"
$EnvFile = Join-Path $SubmissionDir ".env"

if (-not (Test-Path $EnvFile)) {
    throw "Missing .env file at $EnvFile. Copy .env.example to .env first."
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
        throw "Missing CSV file: $csvPath. Place all 6 CSV files in $ParentDir."
    }
}

$envVars = @{}
Get-Content $EnvFile | ForEach-Object {
    if ($_ -match '^\s*([^#][^=]+)=(.*)$') {
        $envVars[$matches[1].Trim()] = $matches[2].Trim()
    }
}
$PgUser = $envVars["POSTGRES_USER"]
$PgDb = $envVars["POSTGRES_DB"]

Write-Host "=== Starting PostgreSQL container ===" -ForegroundColor Cyan
docker compose -f $ComposeFile --env-file $EnvFile up -d --wait postgres

Write-Host "=== Creating schemas/tables & loading 6 CSVs ===" -ForegroundColor Cyan
Get-Content (Join-Path $SubmissionDir "sql\postgresql\01_schema_ddl.sql") -Raw | docker exec -i ssb_postgres psql -U $PgUser -d $PgDb -v ON_ERROR_STOP=1
Get-Content (Join-Path $SubmissionDir "sql\postgresql\02_initial_load.sql") -Raw | docker exec -i ssb_postgres psql -U $PgUser -d $PgDb -v ON_ERROR_STOP=1
Get-Content (Join-Path $SubmissionDir "sql\postgresql\03_validate_initial_load.sql") -Raw | docker exec -i ssb_postgres psql -U $PgUser -d $PgDb -v ON_ERROR_STOP=1
