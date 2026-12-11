"""Sync DuckLake Gold (obt_sales_analytics) to ClickHouse serving layer using atomic table swap."""
import os
from pathlib import Path
import duckdb
import clickhouse_connect


def main() -> None:
    # 1. Connect to DuckLake (metadata in Postgres, parquet in /var/lib/postgresql/18/docker/pg_ducklake/)
    duck = duckdb.connect(":memory:")
    duck.execute("LOAD postgres; LOAD ducklake;")
    pg_dsn = (
        f"ducklake:postgres:dbname={os.environ['POSTGRES_DB']} "
        f"host={os.environ.get('POSTGRES_HOST', 'postgres')} "
        f"port={os.environ.get('POSTGRES_PORT', '5432')} "
        f"user={os.environ['POSTGRES_USER']} "
        f"password={os.environ['POSTGRES_PASSWORD']}"
    )
    duck.execute(
        f"ATTACH '{pg_dsn}' AS ssb_lake "
        "(METADATA_SCHEMA 'ducklake', DATA_PATH '/var/lib/postgresql/18/docker/pg_ducklake/')"
    )

    rel = duck.execute("""
        SELECT
            sales_id,
            order_id,
            line_id,
            transaction_datetime,
            transaction_date,
            payment_method,
            date_key,
            year,
            quarter,
            month,
            month_name,
            year_month,
            day_of_week,
            day_name,
            CAST(is_weekend AS INTEGER) AS is_weekend,
            transaction_hour,
            outlet_id,
            outlet_code,
            outlet_name,
            outlet_city,
            outlet_region,
            menu_id,
            menu_code,
            menu_name,
            menu_category,
            CAST(has_recipe AS INTEGER) AS has_recipe,
            qty,
            unit_price,
            historical_selling_price,
            discount_amount,
            gross_sales_amount,
            revenue,
            unit_cogs,
            cogs,
            gross_profit,
            gross_margin_pct,
            CAST(is_amount_mismatch AS INTEGER) AS is_amount_mismatch
        FROM ssb_lake.gold.obt_sales_analytics
    """)
    columns = [desc[0] for desc in rel.description]
    rows = rel.fetchall()
    print(f"Fetched {len(rows)} rows from ssb_lake.gold.obt_sales_analytics")

    # 2. Connect to ClickHouse
    ch_db = os.environ.get("CLICKHOUSE_DB", "ssb_serving")
    ch = clickhouse_connect.get_client(
        host=os.environ.get("CLICKHOUSE_HOST", "clickhouse"),
        port=int(os.environ.get("CLICKHOUSE_PORT", "8123")),
        username=os.environ.get("CLICKHOUSE_USER", "default"),
        password=os.environ["CLICKHOUSE_PASSWORD"],
    )

    # Ensure target DB and table exist
    ddl_sql = Path("/sql/clickhouse/01_ddl_obt_sales_analytics.sql").read_text()
    for stmt in [s.strip() for s in ddl_sql.split(";") if s.strip()]:
        ch.command(stmt)

    # Atomic swap via staging table so queries never see partial data
    staging_table = f"{ch_db}.obt_sales_analytics_staging"
    target_table = f"{ch_db}.obt_sales_analytics"

    ch.command(f"DROP TABLE IF EXISTS {staging_table}")
    ch.command(f"CREATE TABLE {staging_table} AS {target_table}")
    ch.insert(staging_table, rows, column_names=columns)
    ch.command(f"EXCHANGE TABLES {target_table} AND {staging_table}")
    ch.command(f"DROP TABLE IF EXISTS {staging_table}")

    # Verify target row count & metrics
    verify = ch.query(f"""
        SELECT
            count() AS row_count,
            sum(qty) AS total_qty,
            sum(revenue) AS total_revenue,
            sum(cogs) AS total_cogs,
            sum(gross_profit) AS total_gross_profit
        FROM {target_table}
    """).first_row
    print(
        f"ClickHouse {target_table}: rows={verify[0]}, qty={verify[1]}, "
        f"revenue={verify[2]}, cogs={verify[3]}, gross_profit={verify[4]}"
    )


if __name__ == "__main__":
    main()
