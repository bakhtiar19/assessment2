CREATE DATABASE IF NOT EXISTS ssb_serving;

CREATE TABLE IF NOT EXISTS ssb_serving.obt_sales_analytics
(
    sales_id                 UInt32,
    order_id                 String,
    line_id                  UInt16,
    transaction_datetime     DateTime,
    transaction_date         Date,
    payment_method           LowCardinality(String),

    date_key                 UInt32,
    year                     UInt16,
    quarter                  UInt8,
    month                    UInt8,
    month_name               LowCardinality(String),
    year_month               LowCardinality(String),
    day_of_week              UInt8,
    day_name                 LowCardinality(String),
    is_weekend               UInt8,
    transaction_hour         UInt8,

    outlet_id                UInt16,
    outlet_code              LowCardinality(String),
    outlet_name              LowCardinality(String),
    outlet_city              LowCardinality(String),
    outlet_region            LowCardinality(String),

    menu_id                  UInt16,
    menu_code                LowCardinality(String),
    menu_name                LowCardinality(String),
    menu_category            LowCardinality(String),
    has_recipe               UInt8,

    qty                      Int32,
    unit_price               Decimal(12, 2),
    historical_selling_price Nullable(Decimal(12, 2)),
    discount_amount          Decimal(12, 2),
    gross_sales_amount       Decimal(14, 2),
    revenue                  Decimal(14, 2),
    unit_cogs                Decimal(12, 4),
    cogs                     Decimal(14, 2),
    gross_profit             Decimal(14, 2),
    gross_margin_pct         Decimal(8, 4),

    is_amount_mismatch       UInt8,
    synced_at                DateTime DEFAULT now()
)
ENGINE = MergeTree()
ORDER BY (transaction_date, outlet_id, menu_id, sales_id);
