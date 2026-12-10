-- Task 1: Source Operational Schema (PostgreSQL)
-- Schema `staging` holds raw CSV rows for auditability.
-- Schema `oltp` holds the clean-typed operational source tables with Primary Keys
-- required by pg_duckpipe logical replication CDC.

CREATE SCHEMA IF NOT EXISTS staging;
CREATE SCHEMA IF NOT EXISTS oltp;

-- 1. Master Outlet
CREATE TABLE IF NOT EXISTS oltp.mst_outlet (
    outlet_id    INTEGER PRIMARY KEY,
    outlet_code  VARCHAR(10) NOT NULL UNIQUE,
    outlet_name  VARCHAR(100) NOT NULL,
    city         VARCHAR(100) NOT NULL,
    region       VARCHAR(100) NOT NULL,
    opening_date DATE NOT NULL,
    status       VARCHAR(20) NOT NULL
);

-- 2. Master Menu
CREATE TABLE IF NOT EXISTS oltp.mst_menu (
    menu_id       INTEGER PRIMARY KEY,
    menu_code     VARCHAR(10) NOT NULL UNIQUE,
    menu_name     VARCHAR(100) NOT NULL,
    category      VARCHAR(50) NOT NULL,
    selling_price NUMERIC(12,2) NOT NULL,
    status        VARCHAR(20) NOT NULL
);

-- 3. Master Ingredient
CREATE TABLE IF NOT EXISTS oltp.mst_ingredient (
    ingredient_id   INTEGER PRIMARY KEY,
    ingredient_code VARCHAR(10) NOT NULL UNIQUE,
    ingredient_name VARCHAR(100) NOT NULL,
    unit            VARCHAR(20) NOT NULL,
    price_per_unit  NUMERIC(12,4) NOT NULL,
    status          VARCHAR(20) NOT NULL
);

-- 4. Menu Recipe (Bill of Materials)
CREATE TABLE IF NOT EXISTS oltp.menu_recipe (
    menu_id         INTEGER NOT NULL REFERENCES oltp.mst_menu(menu_id),
    ingredient_id   INTEGER NOT NULL REFERENCES oltp.mst_ingredient(ingredient_id),
    quantity_needed NUMERIC(12,4) NOT NULL CHECK (quantity_needed > 0),
    PRIMARY KEY (menu_id, ingredient_id)
);

-- 5. Menu Price History
CREATE TABLE IF NOT EXISTS oltp.menu_price_history (
    price_history_id INTEGER PRIMARY KEY,
    menu_id          INTEGER NOT NULL REFERENCES oltp.mst_menu(menu_id),
    effective_from   DATE NOT NULL,
    effective_to     DATE NULL,
    selling_price    NUMERIC(12,2) NOT NULL,
    CHECK (effective_to IS NULL OR effective_to >= effective_from)
);

-- 6. Raw Staging for trx_sales (accepts float strings like '1.0', nulls, duplicates)
CREATE TABLE IF NOT EXISTS staging.trx_sales_raw (
    sales_id             TEXT,
    order_id             TEXT,
    line_id              TEXT,
    transaction_datetime TEXT,
    outlet_id            TEXT,
    menu_id              TEXT,
    qty                  TEXT,
    unit_price           TEXT,
    discount_amount      TEXT,
    total_amount         TEXT,
    payment_method       TEXT
);

-- 7. Operational Sales Transactions (Source of Truth for CDC)
-- Note: No hard FK on outlet_id / menu_id so source anomalies (NULL outlet_id,
-- orphan menu_id=999, qty<=0) are preserved in source & Bronze and handled in Silver.
CREATE TABLE IF NOT EXISTS oltp.trx_sales (
    sales_id             INTEGER PRIMARY KEY,
    order_id             VARCHAR(20) NOT NULL,
    line_id              INTEGER NOT NULL,
    transaction_datetime TIMESTAMP NOT NULL,
    outlet_id            INTEGER NULL,
    menu_id              INTEGER NOT NULL,
    qty                  INTEGER NOT NULL,
    unit_price           NUMERIC(12,2) NOT NULL,
    discount_amount      NUMERIC(12,2) NOT NULL DEFAULT 0,
    total_amount         NUMERIC(12,2) NOT NULL,
    payment_method       VARCHAR(30) NOT NULL,
    updated_at           TIMESTAMP NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_trx_sales_dt ON oltp.trx_sales (transaction_datetime);
CREATE INDEX IF NOT EXISTS idx_trx_sales_order ON oltp.trx_sales (order_id, line_id);
