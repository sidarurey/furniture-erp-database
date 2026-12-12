-- =====================================================================
-- docs/demo/video_demo.sql — the steps shown in the live demo (docs/demo/DEMO.md)
--
-- Usage:   ./build.sh cmpe351
--          psql -X -d cmpe351 -f docs/demo/video_demo.sql
--
-- Runs in one transaction that is rolled back, so it can be repeated.
-- Errors are expected in steps 3 and 4; they are caught and printed.
-- Step 2b checks the result of the shipment against the expected values
-- and stops the run with an error if anything differs.
-- =====================================================================
\set ON_ERROR_STOP 1
SET search_path = erp, public;
BEGIN;

\echo '== 1. a new order for C-002 in IST: 3 x P-CH-003 (order date today)'
INSERT INTO erp.sales_order (order_no, customer_id, sales_rep_id, warehouse_id, order_date)
SELECT 'SO-2026-9801', c.customer_id, c.sales_rep_id, w.warehouse_id, current_date
FROM erp.customer c, erp.warehouse w
WHERE c.customer_no = 'C-002' AND w.code = 'IST';
INSERT INTO erp.sales_order_line (order_id, line_no, product_id, quantity)
SELECT o.order_id, 1, i.item_id, 3
FROM erp.sales_order o, erp.item i
WHERE o.order_no = 'SO-2026-9801' AND i.item_code = 'P-CH-003';
SELECT order_no, status, total_amount FROM erp.sales_order WHERE order_no = 'SO-2026-9801';

\echo '== 2. procedure confirm_sales_order (credit check BR5, reservation BR2), then ship_sales_order (ledger, BR1)'
SELECT s.on_hand AS start_on_hand, s.reserved AS start_reserved FROM erp.stock s
JOIN erp.item i ON i.item_id = s.item_id JOIN erp.warehouse w ON w.warehouse_id = s.warehouse_id
WHERE i.item_code = 'P-CH-003' AND w.code = 'IST' \gset
\echo 'stock of P-CH-003 in IST before: on hand' :start_on_hand ', reserved' :start_reserved
SELECT order_id AS demo_order FROM erp.sales_order WHERE order_no = 'SO-2026-9801' \gset
SELECT set_config('demo.order', :'demo_order', true) AS demo_order_set \gset
CALL erp.confirm_sales_order(:demo_order);
CALL erp.ship_sales_order(:demo_order);
SELECT order_no, status FROM erp.sales_order WHERE order_no = 'SO-2026-9801';
SELECT s.on_hand, s.reserved FROM erp.stock s
JOIN erp.item i ON i.item_id = s.item_id JOIN erp.warehouse w ON w.warehouse_id = s.warehouse_id
WHERE i.item_code = 'P-CH-003' AND w.code = 'IST';
SELECT movement_type, quantity, moved_at::date FROM erp.stock_movement
WHERE sales_order_id = :demo_order ORDER BY movement_id;

\echo '== 2b. check after shipping (lecturer issue #6): expected stock and order status together'
SELECT o.order_no,
       o.status                         AS status,      'INVOICED'                    AS expected_status,
       s.on_hand,                                       :start_on_hand - 3            AS expected_on_hand,
       s.reserved,                                      :start_reserved::numeric      AS expected_reserved,
       (SELECT sum(m.quantity) FROM erp.stock_movement m
        WHERE m.sales_order_id = o.order_id)                                         AS ledger_qty,
       -3                                                                            AS expected_ledger_qty,
       (SELECT count(*) FROM erp.invoice v WHERE v.order_id = o.order_id)      AS invoices,
       CASE WHEN o.status = 'INVOICED'
             AND s.on_hand  = :start_on_hand - 3
             AND s.reserved = :start_reserved
             AND (SELECT sum(m.quantity) FROM erp.stock_movement m WHERE m.sales_order_id = o.order_id) = -3
             AND (SELECT count(*) FROM erp.invoice v WHERE v.order_id = o.order_id) = 1
            THEN 'PASS' ELSE 'FAIL' END AS result
FROM erp.sales_order o
JOIN erp.stock s ON s.item_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003')
                AND s.warehouse_id = o.warehouse_id
WHERE o.order_id = :demo_order \gset check_
\echo 'status' :check_status '(expected' :check_expected_status '), on hand' :check_on_hand '(expected' :check_expected_on_hand '), reserved' :check_reserved '(expected' :check_expected_reserved '), ledger' :check_ledger_qty '(expected' :check_expected_ledger_qty '), invoices' :check_invoices '(expected 1) ->' :check_result
SELECT :'check_result' = 'PASS' AS demo_ok \gset
\if :demo_ok
\else
    DO $$ BEGIN RAISE EXCEPTION 'FAIL: stock or order status after shipping is not as expected'; END $$;
\endif

\echo '== 3. a business rule refuses: shipping the same order again'
DO $$
BEGIN
    CALL erp.ship_sales_order(current_setting('demo.order')::integer);
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'refused: %', SQLERRM;
END $$;

\echo '== 4. a denied permission: the sales clerk reads salaries (BR12), the auditor too'
SET ROLE sales_clerk;
DO $$
BEGIN
    PERFORM sum(salary) FROM erp.employee;
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'sales_clerk denied: %', SQLERRM;
END $$;
RESET ROLE;
SET ROLE auditor;
DO $$
BEGIN
    PERFORM sum(salary) FROM erp.employee;
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'auditor denied: %', SQLERRM;
END $$;
SELECT count(*) AS audit_rows_visible,
       count(*) FILTER (WHERE column_name = 'salary') AS salary_rows_visible
FROM erp.audit_log;
RESET ROLE;

ROLLBACK;
