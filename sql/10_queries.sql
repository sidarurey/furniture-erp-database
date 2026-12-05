-- =====================================================================
-- 10_queries.sql — the 20 queries of scenario S1 (Part E)
--
-- Every query is a single SELECT (CTEs allowed). The comment above each one
-- states the business question and the number of rows it returns on the
-- data of sql/06_seed.sql (1 January – 31 December 2026).
--
-- Definitions used below
--   net sales        = total_amount (sum of the lines, without VAT) of orders
--                      that were shipped (status SHIPPED or INVOICED)
--   open balance     = invoice totals - payments (same as v_customer_balance)
--   available stock  = on_hand - reserved
--   last purchase price of a material = unit price of its most recent
--                      purchase-order line (cancelled orders excluded); a
--                      material not bought in 2026 uses its preferred offer
-- =====================================================================
SET search_path = erp, public;
\pset footer on

-- ---------------------------------------------------------------------
-- Q1. Every product with its number of BOM lines and the material cost of
--     one unit, using the preferred supplier's prices, waste included:
--     sum(net_quantity × (1 + waste_rate) × preferred price).
-- Expected rows: 24 (every product has a BOM)
-- ---------------------------------------------------------------------
SELECT i.item_code                                       AS product_code,
       i.name                                            AS product,
       p.list_price,
       count(*)                                          AS bom_lines,
       round(sum(b.net_quantity * (1 + b.waste_rate) * so.unit_price), 2) AS material_cost_per_unit,
       round(100 * sum(b.net_quantity * (1 + b.waste_rate) * so.unit_price) / p.list_price, 1)
                                                         AS cost_pct_of_list_price
FROM erp.product p
JOIN erp.item i            ON i.item_id = p.product_id
JOIN erp.bom_line b        ON b.product_id = p.product_id
JOIN erp.supplier_offer so ON so.material_id = b.material_id AND so.is_preferred
GROUP BY i.item_code, i.name, p.list_price
ORDER BY i.item_code;

-- ---------------------------------------------------------------------
-- Q2. Materials whose available stock in any warehouse is below their
--     reorder point, with the preferred supplier and its lead time.
-- Expected rows: 1
-- ---------------------------------------------------------------------
SELECT i.item_code                 AS material_code,
       i.name                      AS material,
       w.code                      AS warehouse,
       s.on_hand - s.reserved      AS available,
       s.reorder_point,
       sup.supplier_no,
       sup.name                    AS preferred_supplier,
       so.lead_time_days
FROM erp.stock s
JOIN erp.material m        ON m.material_id = s.item_id
JOIN erp.item i            ON i.item_id = s.item_id
JOIN erp.warehouse w       ON w.warehouse_id = s.warehouse_id
JOIN erp.supplier_offer so ON so.material_id = m.material_id AND so.is_preferred
JOIN erp.supplier sup      ON sup.supplier_id = so.supplier_id
WHERE s.on_hand - s.reserved < s.reorder_point
ORDER BY i.item_code, w.code;

-- ---------------------------------------------------------------------
-- Q3a. Customers who have never placed an order — with LEFT JOIN … IS NULL.
-- Expected rows: 2 (the two companies registered in December 2026)
-- ---------------------------------------------------------------------
SELECT c.customer_no, c.name, c.city, c.created_at
FROM erp.customer c
LEFT JOIN erp.sales_order o ON o.customer_id = c.customer_id
WHERE o.order_id IS NULL
ORDER BY c.customer_no;

-- ---------------------------------------------------------------------
-- Q3b. The same question with NOT EXISTS (same rows as Q3a).
-- Expected rows: 2
-- ---------------------------------------------------------------------
SELECT c.customer_no, c.name, c.city, c.created_at
FROM erp.customer c
WHERE NOT EXISTS (SELECT 1 FROM erp.sales_order o WHERE o.customer_id = c.customer_id)
ORDER BY c.customer_no;

-- ---------------------------------------------------------------------
-- Q4. Net sales per month for 2026, with the number of orders and the
--     average order value (orders counted in the month they were placed;
--     months without sales would show 0 because of generate_series).
-- Expected rows: 12
-- ---------------------------------------------------------------------
SELECT to_char(m.month, 'YYYY-MM')                 AS month,
       count(o.order_id)                           AS orders,
       coalesce(sum(o.total_amount), 0)            AS net_sales,
       round(coalesce(avg(o.total_amount), 0), 2)  AS avg_order_value
FROM generate_series(DATE '2026-01-01', DATE '2026-12-01', INTERVAL '1 month') AS m(month)
LEFT JOIN erp.sales_order o
       ON o.order_date >= m.month AND o.order_date < m.month + INTERVAL '1 month'
      AND o.status IN ('SHIPPED', 'INVOICED')
GROUP BY m.month
ORDER BY m.month;

-- ---------------------------------------------------------------------
-- Q5. The top 3 customers by net sales in each city (window function;
--     cities with fewer than 3 buying customers show fewer rows).
-- Expected rows: 32 (12 cities; Eskişehir, Gaziantep and Muğla have fewer than 3 buying customers)
-- ---------------------------------------------------------------------
WITH customer_sales AS (
    SELECT c.city, c.customer_no, c.name, sum(o.total_amount) AS net_sales
    FROM erp.customer c
    JOIN erp.sales_order o ON o.customer_id = c.customer_id
    WHERE o.status IN ('SHIPPED', 'INVOICED')
    GROUP BY c.city, c.customer_no, c.name
), ranked AS (
    SELECT cs.*, rank() OVER (PARTITION BY city ORDER BY net_sales DESC) AS rank_in_city
    FROM customer_sales cs
)
SELECT city, rank_in_city, customer_no, name, net_sales
FROM ranked
WHERE rank_in_city <= 3
ORDER BY city, rank_in_city;

-- ---------------------------------------------------------------------
-- Q6. Sales representatives whose total net sales exceed the average of
--     all representatives (HAVING with a subquery).
-- Expected rows: 2
-- ---------------------------------------------------------------------
SELECT e.employee_no,
       e.first_name || ' ' || e.last_name AS sales_rep,
       count(*)                           AS orders,
       sum(o.total_amount)                AS net_sales
FROM erp.sales_order o
JOIN erp.employee e ON e.employee_id = o.sales_rep_id
WHERE o.status IN ('SHIPPED', 'INVOICED')
GROUP BY e.employee_id, e.employee_no, e.first_name, e.last_name
HAVING sum(o.total_amount) > (SELECT avg(rep_total)
                              FROM (SELECT sum(total_amount) AS rep_total
                                    FROM erp.sales_order
                                    WHERE status IN ('SHIPPED', 'INVOICED')
                                    GROUP BY sales_rep_id) per_rep)
ORDER BY net_sales DESC;

-- ---------------------------------------------------------------------
-- Q7. Products not sold in the last 90 days of the data (the 90 days up to
--     the last order date; cancelled orders do not count as sales).
-- Expected rows: 3 (P-CB-005, P-CH-004, P-SH-002 stopped selling in the summer)
-- ---------------------------------------------------------------------
SELECT i.item_code AS product_code,
       i.name      AS product,
       (SELECT max(o.order_date)
        FROM erp.sales_order o JOIN erp.sales_order_line l ON l.order_id = o.order_id
        WHERE l.product_id = p.product_id AND o.status <> 'CANCELLED') AS last_sold
FROM erp.product p
JOIN erp.item i ON i.item_id = p.product_id
WHERE NOT EXISTS (
    SELECT 1
    FROM erp.sales_order o
    JOIN erp.sales_order_line l ON l.order_id = o.order_id
    WHERE l.product_id = p.product_id
      AND o.status <> 'CANCELLED'
      AND o.order_date > (SELECT max(order_date) FROM erp.sales_order) - 90)
ORDER BY i.item_code;

-- ---------------------------------------------------------------------
-- Q8. Orders whose stored total differs from the sum of their lines
--     (consistency check).
-- Expected rows: 0
-- ---------------------------------------------------------------------
SELECT o.order_no, o.total_amount, coalesce(sum(l.line_total), 0) AS sum_of_lines
FROM erp.sales_order o
LEFT JOIN erp.sales_order_line l ON l.order_id = o.order_id
GROUP BY o.order_id, o.order_no, o.total_amount
HAVING o.total_amount <> coalesce(sum(l.line_total), 0);

-- ---------------------------------------------------------------------
-- Q9. For all PLANNED work orders together: the required quantity of each
--     material (net × (1 + waste) × quantity) against the available stock
--     in the work orders' warehouse, showing only shortages.
-- Expected rows: 2
-- ---------------------------------------------------------------------
WITH required AS (
    SELECT b.material_id, w.warehouse_id,
           sum(round(b.net_quantity * (1 + b.waste_rate) * w.quantity, 3)) AS required_qty
    FROM erp.work_order w
    JOIN erp.bom_line b ON b.product_id = w.product_id
    WHERE w.status = 'PLANNED'
    GROUP BY b.material_id, w.warehouse_id
)
SELECT i.item_code                         AS material_code,
       i.name                              AS material,
       wh.code                             AS warehouse,
       r.required_qty,
       s.on_hand - s.reserved              AS available,
       r.required_qty - (s.on_hand - s.reserved) AS shortage,
       i.unit
FROM required r
JOIN erp.stock s      ON s.item_id = r.material_id AND s.warehouse_id = r.warehouse_id
JOIN erp.item i       ON i.item_id = r.material_id
JOIN erp.warehouse wh ON wh.warehouse_id = r.warehouse_id
WHERE r.required_qty > s.on_hand - s.reserved
ORDER BY shortage DESC;

-- ---------------------------------------------------------------------
-- Q10. For each material, the cheapest supplier and the price difference
--      to the preferred supplier (0 when the preferred one is the cheapest).
-- Expected rows: 60
-- ---------------------------------------------------------------------
WITH cheapest AS (
    SELECT DISTINCT ON (material_id) material_id, supplier_id, unit_price
    FROM erp.supplier_offer
    ORDER BY material_id, unit_price, lead_time_days, supplier_id
)
SELECT i.item_code                       AS material_code,
       i.name                            AS material,
       cs.supplier_no                    AS cheapest_supplier,
       ch.unit_price                     AS cheapest_price,
       ps.supplier_no                    AS preferred_supplier,
       po.unit_price                     AS preferred_price,
       po.unit_price - ch.unit_price     AS price_difference
FROM cheapest ch
JOIN erp.item i            ON i.item_id = ch.material_id
JOIN erp.supplier cs       ON cs.supplier_id = ch.supplier_id
JOIN erp.supplier_offer po ON po.material_id = ch.material_id AND po.is_preferred
JOIN erp.supplier ps       ON ps.supplier_id = po.supplier_id
ORDER BY price_difference DESC, i.item_code;

-- ---------------------------------------------------------------------
-- Q11. Employees with their manager's name and their department's
--      headcount (self-join on employee; the general manager has none).
-- Expected rows: 30
-- ---------------------------------------------------------------------
SELECT e.employee_no,
       e.first_name || ' ' || e.last_name  AS employee,
       e.job_title,
       d.name                              AS department,
       m.first_name || ' ' || m.last_name  AS manager,
       (SELECT count(*) FROM erp.employee x WHERE x.department_id = e.department_id) AS department_headcount
FROM erp.employee e
JOIN erp.department d    ON d.department_id = e.department_id
LEFT JOIN erp.employee m ON m.employee_id = e.manager_id
ORDER BY d.name, e.employee_no;

-- ---------------------------------------------------------------------
-- Q12. Customers whose open balance (invoices - payments) is above 80 %
--      of their credit limit.
-- Expected rows: 3
-- ---------------------------------------------------------------------
WITH balance AS (
    SELECT o.customer_id,
           sum(i.total) - coalesce(sum((SELECT sum(p.amount) FROM erp.payment p
                                        WHERE p.invoice_id = i.invoice_id)), 0) AS open_balance
    FROM erp.invoice i
    JOIN erp.sales_order o ON o.order_id = i.order_id
    GROUP BY o.customer_id
)
SELECT c.customer_no, c.name, c.city, c.credit_limit, b.open_balance,
       round(100 * b.open_balance / c.credit_limit, 1) AS pct_of_limit
FROM balance b
JOIN erp.customer c ON c.customer_id = b.customer_id
WHERE b.open_balance > 0.8 * c.credit_limit
ORDER BY pct_of_limit DESC;

-- ---------------------------------------------------------------------
-- Q13. Average days from order to shipment per warehouse per quarter
--      (quarter of the order date).
-- Expected rows: 12 (3 warehouses × 4 quarters)
-- ---------------------------------------------------------------------
SELECT w.code                                                   AS warehouse,
       'Q' || extract(quarter FROM o.order_date)                AS quarter,
       count(*)                                                 AS shipped_orders,
       round(avg(o.shipped_at::date - o.order_date), 1)         AS avg_days_to_ship
FROM erp.sales_order o
JOIN erp.warehouse w ON w.warehouse_id = o.warehouse_id
WHERE o.shipped_at IS NOT NULL
GROUP BY w.code, extract(quarter FROM o.order_date)
ORDER BY w.code, quarter;

-- ---------------------------------------------------------------------
-- Q14. Suppliers that can supply all materials of a given product
--      (relational division with NOT EXISTS … NOT EXISTS: there is no
--      material of the product that the supplier does not offer).
--      Product: P-CH-002 Beech Café Chair.
-- Expected rows: 1 (the wholesaler S-015)
-- ---------------------------------------------------------------------
SELECT s.supplier_no, s.name, s.city
FROM erp.supplier s
WHERE NOT EXISTS (
    SELECT 1
    FROM erp.bom_line b
    JOIN erp.item p ON p.item_id = b.product_id
    WHERE p.item_code = 'P-CH-002'
      AND NOT EXISTS (SELECT 1 FROM erp.supplier_offer so
                      WHERE so.supplier_id = s.supplier_id AND so.material_id = b.material_id))
ORDER BY s.supplier_no;

-- ---------------------------------------------------------------------
-- Q15. Cities that have customers but no warehouse (EXCEPT), and cities
--      that have both (INTERSECT), in one result.
-- Expected rows: 12 (9 + 3)
-- ---------------------------------------------------------------------
SELECT 'customers, no warehouse' AS kind, city
FROM (SELECT city FROM erp.customer EXCEPT SELECT city FROM erp.warehouse) only_customers
UNION ALL
SELECT 'customers and warehouse', city
FROM (SELECT city FROM erp.customer INTERSECT SELECT city FROM erp.warehouse) both_kinds
ORDER BY kind, city;

-- ---------------------------------------------------------------------
-- Q16. Inventory value per warehouse (on hand × last purchase price), with
--      subtotals per item type and a grand total row (ROLLUP). Materials
--      use their last purchase price; products use their material cost at
--      those prices (net × (1 + waste) per BOM line).
-- Expected rows: 8 (IST materials, IST products, IST subtotal, ANK products,
--                   ANK subtotal, IZM products, IZM subtotal, grand total)
-- ---------------------------------------------------------------------
WITH last_price AS (
    SELECT m.material_id,
           coalesce((SELECT l.unit_price
                     FROM erp.purchase_order_line l
                     JOIN erp.purchase_order po ON po.po_id = l.po_id
                     WHERE l.material_id = m.material_id AND po.status <> 'CANCELLED'
                     ORDER BY po.order_date DESC, l.po_line_id DESC
                     LIMIT 1),
                    (SELECT so.unit_price FROM erp.supplier_offer so
                     WHERE so.material_id = m.material_id AND so.is_preferred)) AS unit_price
    FROM erp.material m
), unit_value AS (
    SELECT material_id AS item_id, unit_price AS value FROM last_price
    UNION ALL
    SELECT b.product_id, round(sum(b.net_quantity * (1 + b.waste_rate) * lp.unit_price), 2)
    FROM erp.bom_line b JOIN last_price lp ON lp.material_id = b.material_id
    GROUP BY b.product_id
)
SELECT coalesce(w.code, 'ALL')            AS warehouse,
       coalesce(i.item_type::text, 'ALL') AS item_type,
       round(sum(s.on_hand * uv.value), 2) AS inventory_value
FROM erp.stock s
JOIN erp.warehouse w  ON w.warehouse_id = s.warehouse_id
JOIN erp.item i       ON i.item_id = s.item_id
JOIN unit_value uv    ON uv.item_id = s.item_id
WHERE s.on_hand > 0
GROUP BY ROLLUP (w.code, i.item_type)
ORDER BY w.code NULLS LAST, i.item_type NULLS LAST;

-- ---------------------------------------------------------------------
-- Q17. Percentage of orders shipped within 7 days, per month (month of
--      the order date).
-- Expected rows: 12
-- ---------------------------------------------------------------------
SELECT to_char(date_trunc('month', o.order_date), 'YYYY-MM')       AS month,
       count(*)                                                     AS shipped_orders,
       count(*) FILTER (WHERE o.shipped_at::date - o.order_date <= 7) AS within_7_days,
       round(100.0 * count(*) FILTER (WHERE o.shipped_at::date - o.order_date <= 7) / count(*), 1)
                                                                    AS pct_within_7_days
FROM erp.sales_order o
WHERE o.shipped_at IS NOT NULL
GROUP BY date_trunc('month', o.order_date)
ORDER BY month;

-- ---------------------------------------------------------------------
-- Q18. ABC classification of materials by consumption value in 2026
--      (quantity consumed by production × last purchase price):
--      A = the materials that make up the top 80 % of the value,
--      B = the next 15 %, C = the rest.
-- Expected rows: 57 (the materials consumed by production in 2026: 11 A, 14 B, 32 C)
-- ---------------------------------------------------------------------
WITH last_price AS (
    SELECT m.material_id,
           coalesce((SELECT l.unit_price
                     FROM erp.purchase_order_line l
                     JOIN erp.purchase_order po ON po.po_id = l.po_id
                     WHERE l.material_id = m.material_id AND po.status <> 'CANCELLED'
                     ORDER BY po.order_date DESC, l.po_line_id DESC
                     LIMIT 1),
                    (SELECT so.unit_price FROM erp.supplier_offer so
                     WHERE so.material_id = m.material_id AND so.is_preferred)) AS unit_price
    FROM erp.material m
), consumption AS (
    SELECT m.item_id AS material_id,
           -sum(m.quantity)                  AS consumed_qty,
           -sum(m.quantity) * lp.unit_price  AS consumption_value
    FROM erp.stock_movement m
    JOIN last_price lp ON lp.material_id = m.item_id
    WHERE m.movement_type = 'PRODUCTION_OUT'
      AND m.moved_at >= TIMESTAMPTZ '2026-01-01 00:00+03' AND m.moved_at < TIMESTAMPTZ '2027-01-01 00:00+03'
    GROUP BY m.item_id, lp.unit_price
), cumulative AS (
    SELECT c.*,
           sum(consumption_value) OVER (ORDER BY consumption_value DESC, material_id) AS running_value,
           sum(consumption_value) OVER ()                                            AS total_value
    FROM consumption c
)
SELECT i.item_code                                        AS material_code,
       i.name                                             AS material,
       round(consumed_qty, 3)                             AS consumed_qty,
       round(consumption_value, 2)                        AS consumption_value,
       round(100 * running_value / total_value, 1)        AS cumulative_pct,
       CASE WHEN running_value - consumption_value < 0.80 * total_value THEN 'A'
            WHEN running_value - consumption_value < 0.95 * total_value THEN 'B'
            ELSE 'C' END                                  AS abc_class
FROM cumulative cu
JOIN erp.item i ON i.item_id = cu.material_id
ORDER BY consumption_value DESC;

-- ---------------------------------------------------------------------
-- Q19. Movement history of one material in one warehouse with the running
--      balance after each movement: M-002 Beech lumber in IST. The last
--      running balance equals stock.on_hand (BR6).
-- Expected rows: 51
-- ---------------------------------------------------------------------
SELECT m.moved_at,
       m.movement_type,
       m.quantity,
       sum(m.quantity) OVER (ORDER BY m.moved_at, m.movement_id) AS running_balance,
       coalesce(po.po_no, wo.wo_no, m.note)                       AS document
FROM erp.stock_movement m
JOIN erp.item i      ON i.item_id = m.item_id
JOIN erp.warehouse w ON w.warehouse_id = m.warehouse_id
LEFT JOIN erp.goods_receipt g        ON g.receipt_id = m.receipt_id
LEFT JOIN erp.purchase_order_line pl ON pl.po_line_id = g.po_line_id
LEFT JOIN erp.purchase_order po      ON po.po_id = pl.po_id
LEFT JOIN erp.work_order wo          ON wo.work_order_id = m.work_order_id
WHERE i.item_code = 'M-002' AND w.code = 'IST'
ORDER BY m.moved_at, m.movement_id;

-- ---------------------------------------------------------------------
-- Q20. Payments made after the invoice due date, with the days late and
--      the customer's total late amount (window SUM per customer).
-- Expected rows: 218
-- ---------------------------------------------------------------------
SELECT c.customer_no,
       c.name                              AS customer,
       i.invoice_no,
       i.due_date,
       p.payment_date,
       p.payment_date - i.due_date         AS days_late,
       p.amount,
       sum(p.amount) OVER (PARTITION BY c.customer_id) AS customer_total_late
FROM erp.payment p
JOIN erp.invoice i     ON i.invoice_id = p.invoice_id
JOIN erp.sales_order o ON o.order_id = i.order_id
JOIN erp.customer c    ON c.customer_id = o.customer_id
WHERE p.payment_date > i.due_date
ORDER BY customer_total_late DESC, c.customer_no, p.payment_date;
