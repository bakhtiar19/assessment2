-- Task 2: Setup pg_duckpipe CDC from `oltp` schema to `bronze` (DuckLake)

-- 1. Ensure `postgres` role exists for pg_duckpipe's internal bgworker socket connection
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'postgres') THEN
        CREATE ROLE postgres WITH SUPERUSER REPLICATION LOGIN;
    END IF;
END
$$;

-- 2. Create target Bronze schema (DuckLake tables)
CREATE SCHEMA IF NOT EXISTS bronze;

-- 3. Register all operational source tables in pg_duckpipe (idempotent check)
DO $$
DECLARE
    tbl TEXT;
    target TEXT;
    tables_to_sync TEXT[] := ARRAY[
        'oltp.mst_outlet',
        'oltp.mst_menu',
        'oltp.mst_ingredient',
        'oltp.menu_recipe',
        'oltp.menu_price_history',
        'oltp.trx_sales'
    ];
BEGIN
    FOREACH tbl IN ARRAY tables_to_sync LOOP
        target := replace(tbl, 'oltp.', 'bronze.');
        IF NOT EXISTS (
            SELECT 1 FROM duckpipe.tables() WHERE source_table = tbl
        ) THEN
            PERFORM duckpipe.add_table(tbl, target);
        END IF;
    END LOOP;
END
$$; 
