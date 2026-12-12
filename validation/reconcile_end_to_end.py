"""End-to-end reconciliation across CSV, PostgreSQL, DuckLake (Bronze/Silver/Gold), and ClickHouse."""
import csv
import os
from decimal import Decimal
from pathlib import Path
import duckdb
import psycopg2
import clickhouse_connect


def read_csv_totals(csv_path: Path) -> dict:
    rows = 0
    qty = 0
    revenue = Decimal("0")
    with csv_path.open("r", encoding="utf-8", newline="") as f:
        for row in csv.DictReader(f):
            rows += 1
            qty += int(row["qty"])
            revenue += Decimal(row["total_amount"])
    return {"rows": rows, "qty": qty, "revenue": revenue}


def main() -> None:
    csv_path = Path("/project_root/trx_sales.csv")
    csv_stats = read_csv_totals(csv_path) if csv_path.exists() else None

    # PostgreSQL (staging & oltp)
    pg_conn = psycopg2.connect(
        host=os.environ.get("POSTGRES_HOST", "postgres"),
        port=int(os.environ.get("POSTGRES_PORT", "5432")),
        dbname=os.environ["POSTGRES_DB"],
        user=os.environ["POSTGRES_USER"],
        password=os.environ["POSTGRES_PASSWORD"],
    )
    with pg_conn.cursor() as cur:
        cur.execute("SELECT COUNT(*), SUM(qty::INT), SUM(total_amount::NUMERIC(14,2)) FROM staging.trx_sales_raw")
        pg_stg = cur.fetchone()
        cur.execute("SELECT COUNT(*), SUM(qty), SUM(total_amount) FROM oltp.trx_sales")
        pg_oltp = cur.fetchone()
    pg_conn.close()

    # DuckLake (Bronze, Silver, Gold)
    duck = duckdb.connect(":memory:")
    duck.execute("LOAD postgres; LOAD ducklake;")
    dsn = (
        f"ducklake:postgres:dbname={os.environ['POSTGRES_DB']} "
        f"host={os.environ.get('POSTGRES_HOST', 'postgres')} "
        f"port={os.environ.get('POSTGRES_PORT', '5432')} "
        f"user={os.environ['POSTGRES_USER']} "
        f"password={os.environ['POSTGRES_PASSWORD']}"
    )
    duck.execute(
        f"ATTACH '{dsn}' AS ssb_lake "
        "(METADATA_SCHEMA 'ducklake', DATA_PATH '/var/lib/postgresql/18/docker/pg_ducklake/')"
    )
    dl_bronze = duck.execute("SELECT COUNT(*), SUM(qty), SUM(total_amount) FROM ssb_lake.bronze.trx_sales").fetchone()
    dl_silver_all = duck.execute(
        "SELECT COUNT(*), SUM(qty), SUM(revenue), SUM(cogs), SUM(gross_profit) FROM ssb_lake.silver.fct_sales"
    ).fetchone()
    dl_silver_valid = duck.execute(
        """
        SELECT COUNT(*), SUM(qty), SUM(revenue), SUM(cogs), SUM(gross_profit)
        FROM ssb_lake.silver.fct_sales
        WHERE outlet_key > 0 AND menu_key != 999 AND qty > 0
        """
    ).fetchone()
    dl_gold = duck.execute(
        "SELECT COUNT(*), SUM(qty), SUM(revenue), SUM(cogs), SUM(gross_profit) FROM ssb_lake.gold.obt_sales_analytics"
    ).fetchone()
    dq_breakdown = duck.execute(
        """
        SELECT
            SUM(CASE WHEN is_missing_outlet THEN 1 ELSE 0 END) AS missing_outlet,
            SUM(CASE WHEN is_unknown_menu THEN 1 ELSE 0 END) AS unknown_menu,
            SUM(CASE WHEN is_invalid_qty THEN 1 ELSE 0 END) AS invalid_qty,
            SUM(CASE WHEN is_amount_mismatch THEN 1 ELSE 0 END) AS amount_mismatch
        FROM ssb_lake.silver.fct_sales
        """
    ).fetchone()

    # ClickHouse serving
    ch = clickhouse_connect.get_client(
        host=os.environ.get("CLICKHOUSE_HOST", "clickhouse"),
        port=int(os.environ.get("CLICKHOUSE_PORT", "8123")),
        username=os.environ.get("CLICKHOUSE_USER", "default"),
        password=os.environ["CLICKHOUSE_PASSWORD"],
    )
    ch_db = os.environ.get("CLICKHOUSE_DB", "ssb_serving")
    ch_stats = ch.query(
        f"SELECT count(), sum(qty), sum(revenue), sum(cogs), sum(gross_profit) FROM {ch_db}.obt_sales_analytics"
    ).first_row

    print("=== END-TO-END RECONCILIATION ===")
    if csv_stats:
        print(f"0. CSV trx_sales.csv       : rows={csv_stats['rows']}, qty={csv_stats['qty']}, revenue={csv_stats['revenue']:.2f}")
    print(f"1. PG staging.trx_sales_raw: rows={pg_stg[0]}, qty={pg_stg[1]}, revenue={pg_stg[2]:.2f}")
    print(f"2. PG oltp.trx_sales       : rows={pg_oltp[0]}, qty={pg_oltp[1]}, revenue={pg_oltp[2]:.2f}")
    print(f"3. DuckLake bronze         : rows={dl_bronze[0]}, qty={dl_bronze[1]}, revenue={dl_bronze[2]:.2f}")
    print(f"4. DuckLake silver (all)   : rows={dl_silver_all[0]}, qty={dl_silver_all[1]}, revenue={dl_silver_all[2]:.2f}, cogs={dl_silver_all[3]:.2f}, gp={dl_silver_all[4]:.2f}")
    print(f"5. DuckLake silver (valid) : rows={dl_silver_valid[0]}, qty={dl_silver_valid[1]}, revenue={dl_silver_valid[2]:.2f}, cogs={dl_silver_valid[3]:.2f}, gp={dl_silver_valid[4]:.2f}")
    print(f"6. DuckLake gold OBT       : rows={dl_gold[0]}, qty={dl_gold[1]}, revenue={dl_gold[2]:.2f}, cogs={dl_gold[3]:.2f}, gp={dl_gold[4]:.2f}")
    print(f"7. ClickHouse serving      : rows={ch_stats[0]}, qty={ch_stats[1]}, revenue={ch_stats[2]:.2f}, cogs={ch_stats[3]:.2f}, gp={ch_stats[4]:.2f}")
    print(
        f"\nDQ Flags in Silver: missing_outlet={dq_breakdown[0]}, unknown_menu={dq_breakdown[1]}, "
        f"invalid_qty={dq_breakdown[2]}, amount_mismatch={dq_breakdown[3]}"
    )

    # Assertions
    assert pg_oltp[0] == dl_bronze[0] == dl_silver_all[0], "Mismatch between OLTP, Bronze, and Silver(all)!"
    assert dl_silver_valid[0] == dl_gold[0] == ch_stats[0], "Mismatch between Silver(valid), Gold, and ClickHouse!"
    assert dl_gold[2] == ch_stats[2] and dl_gold[3] == ch_stats[3] and dl_gold[4] == ch_stats[4], "Financial metric mismatch Gold vs ClickHouse!"
    print("\nALL RECONCILIATION ASSERTIONS PASSED.")


if __name__ == "__main__":
    main()
