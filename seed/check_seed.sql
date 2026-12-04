-- Checks the data loaded by sql/06_seed.sql: the assignment's minimum volumes
-- for scenario S1 and the consistency rules that the data must satisfy.
--   psql -X -d cmpe351 -f seed/check_seed.sql        (every row must say PASS)
SET search_path = erp, public;

WITH checks(check_name, actual, ok) AS (
    -- minimum volumes (assignment, S1)
    SELECT 'warehouses >= 3',              count(*), count(*) >= 3   FROM warehouse
    UNION ALL SELECT 'departments >= 6',   count(*), count(*) >= 6   FROM department
    UNION ALL SELECT 'employees >= 25',    count(*), count(*) >= 25  FROM employee
    UNION ALL SELECT 'customers >= 50',    count(*), count(*) >= 50  FROM customer
    UNION ALL SELECT 'customer cities >= 8', count(DISTINCT city), count(DISTINCT city) >= 8 FROM customer
    UNION ALL SELECT 'suppliers >= 12',    count(*), count(*) >= 12  FROM supplier
    UNION ALL SELECT 'products >= 20',     count(*), count(*) >= 20  FROM product
    UNION ALL SELECT 'materials >= 60',    count(*), count(*) >= 60  FROM material
    UNION ALL SELECT 'products without BOM = 0', count(*), count(*) = 0
              FROM product p WHERE NOT EXISTS (SELECT 1 FROM bom_line b WHERE b.product_id = p.product_id)
    UNION ALL SELECT 'supplier offers >= 120', count(*), count(*) >= 120 FROM supplier_offer
    UNION ALL SELECT 'sales orders >= 400', count(*), count(*) >= 400 FROM sales_order
    UNION ALL SELECT 'sales order lines >= 1200', count(*), count(*) >= 1200 FROM sales_order_line
    UNION ALL SELECT 'purchase orders >= 100', count(*), count(*) >= 100 FROM purchase_order
    UNION ALL SELECT 'work orders >= 60',  count(*), count(*) >= 60  FROM work_order
    UNION ALL SELECT 'shipped orders without invoice = 0', count(*), count(*) = 0
              FROM sales_order o WHERE o.status IN ('SHIPPED', 'INVOICED')
               AND NOT EXISTS (SELECT 1 FROM invoice i WHERE i.order_id = o.order_id)
    UNION ALL SELECT 'payments >= 250',    count(*), count(*) >= 250 FROM payment
    -- consistency
    UNION ALL SELECT 'BR1 negative stock = 0', count(*), count(*) = 0 FROM stock WHERE on_hand < 0
    UNION ALL SELECT 'BR6 stock <> sum of ledger = 0', count(*), count(*) = 0
              FROM stock s WHERE s.on_hand <> (SELECT coalesce(sum(m.quantity), 0) FROM stock_movement m
                                               WHERE m.item_id = s.item_id AND m.warehouse_id = s.warehouse_id)
    UNION ALL SELECT 'BR1 ledger never negative over time = 0', count(*), count(*) = 0
              FROM (SELECT sum(quantity) OVER (PARTITION BY item_id, warehouse_id ORDER BY moved_at, movement_id) AS bal
                    FROM stock_movement) r WHERE bal < 0
    UNION ALL SELECT 'BR2 reserved = lines of CONFIRMED orders', count(*), count(*) = 0
              FROM stock s WHERE s.reserved <> (SELECT coalesce(sum(l.quantity), 0)
                                                FROM sales_order o JOIN sales_order_line l USING (order_id)
                                                WHERE o.status = 'CONFIRMED' AND l.product_id = s.item_id
                                                  AND o.warehouse_id = s.warehouse_id)
    UNION ALL SELECT 'every shipped order has its ISSUE movements', count(*), count(*) = 0
              FROM sales_order_line l JOIN sales_order o USING (order_id)
              WHERE o.status IN ('SHIPPED', 'INVOICED')
                AND -l.quantity <> (SELECT coalesce(sum(m.quantity), 0) FROM stock_movement m
                                    WHERE m.sales_order_id = o.order_id AND m.item_id = l.product_id)
    UNION ALL SELECT 'order total <> sum of lines = 0 (query 8)', count(*), count(*) = 0
              FROM sales_order o WHERE o.total_amount <> (SELECT coalesce(sum(line_total), 0)
                                                          FROM sales_order_line l WHERE l.order_id = o.order_id)
    UNION ALL SELECT 'BR4 lines priced at the list price of the order date', count(*), count(*) = 0
              FROM sales_order_line l JOIN sales_order o USING (order_id) JOIN product p USING (product_id)
              WHERE o.order_date >= DATE '2026-07-01' AND l.unit_price > p.list_price
    UNION ALL SELECT 'BR7 completed WO consumed its BOM', count(*), count(*) = 0
              FROM work_order w JOIN bom_line b ON b.product_id = w.product_id
              WHERE w.status = 'COMPLETED'
                AND round(b.net_quantity * (1 + b.waste_rate) * w.quantity, 3)
                    <> -(SELECT coalesce(sum(m.quantity), 0) FROM stock_movement m
                         WHERE m.work_order_id = w.work_order_id AND m.item_id = b.material_id)
    UNION ALL SELECT 'BR8 received = sum of goods receipts', count(*), count(*) = 0
              FROM purchase_order_line l
              WHERE l.quantity_received <> (SELECT coalesce(sum(g.quantity), 0) FROM goods_receipt g
                                            WHERE g.po_line_id = l.po_line_id)
    UNION ALL SELECT 'BR9 invoice subtotal = sum of its lines', count(*), count(*) = 0
              FROM invoice i WHERE i.subtotal <> (SELECT sum(line_total) FROM invoice_line l WHERE l.invoice_id = i.invoice_id)
    UNION ALL SELECT 'BR9 payments never exceed the invoice total', count(*), count(*) = 0
              FROM invoice i WHERE (SELECT coalesce(sum(amount), 0) FROM payment p WHERE p.invoice_id = i.invoice_id) > i.total
    UNION ALL SELECT 'transfers come in pairs', count(*), count(*) = 0
              FROM (SELECT transfer_ref FROM stock_movement WHERE transfer_ref IS NOT NULL
                    GROUP BY transfer_ref HAVING sum(quantity) <> 0 OR count(*) <> 2) t
              WHERE transfer_ref NOT IN (SELECT transfer_ref FROM stock_movement
                                         WHERE movement_type = 'TRANSFER_OUT' AND moved_at::date >= DATE '2026-12-02')
    UNION ALL SELECT 'BR11 audit rows for every 1 July price change', count(*), count(*) >= 10
              FROM audit_log WHERE table_name = 'product' AND column_name = 'list_price'
    -- data that the queries need
    UNION ALL SELECT 'Q3 customers without orders >= 2', count(*), count(*) >= 2
              FROM customer c WHERE NOT EXISTS (SELECT 1 FROM sales_order o WHERE o.customer_id = c.customer_id)
    UNION ALL SELECT 'Q7 products not sold in the last 90 days >= 1', count(*), count(*) >= 1
              FROM product p WHERE NOT EXISTS (
                  SELECT 1 FROM sales_order_line l JOIN sales_order o USING (order_id)
                  WHERE l.product_id = p.product_id AND o.status <> 'CANCELLED'
                    AND o.order_date > (SELECT max(order_date) FROM sales_order) - 90)
    UNION ALL SELECT 'Q9 PLANNED work orders exist', count(*), count(*) >= 1 FROM work_order WHERE status = 'PLANNED'
    UNION ALL SELECT 'Q20 late payments exist', count(*), count(*) >= 1
              FROM payment p JOIN invoice i USING (invoice_id) WHERE p.payment_date > i.due_date
)
SELECT CASE WHEN ok THEN 'PASS' ELSE 'FAIL' END AS result, check_name, actual FROM checks;
