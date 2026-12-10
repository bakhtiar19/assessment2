-- Task 2 Demo: Test real-time CDC (INSERT & UPDATE) from oltp.trx_sales -> bronze.trx_sales
-- Uses a dedicated test sales_id = 99999 so it does not collide with initial CSV rows (1..8500).

-- 1. INSERT new transaction into operational source
INSERT INTO oltp.trx_sales (
    sales_id, order_id, line_id, transaction_datetime,
    outlet_id, menu_id, qty, unit_price, discount_amount, total_amount, payment_method
) VALUES (
    99999, 'ORD999999', 1, '2026-04-01 10:00:00',
    1, 1, 2, 30096.00, 0.00, 60192.00, 'QRIS'
)
ON CONFLICT (sales_id) DO NOTHING;

-- 2. UPDATE that transaction (e.g. customer changes qty from 2 to 3 and gets 1000 discount)
UPDATE oltp.trx_sales
SET qty = 3,
    discount_amount = 1000.00,
    total_amount = (3 * unit_price) - 1000.00,
    updated_at = NOW()
WHERE sales_id = 99999;
