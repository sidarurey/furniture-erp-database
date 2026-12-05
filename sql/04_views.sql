-- =====================================================================
-- 04_views.sql — the five required views of scenario S1 and one updatable
-- view WITH CHECK OPTION (Part F).
--
--   v_stock_status        stock per item and warehouse with availability
--   v_open_sales_orders   orders that are not invoiced or cancelled yet
--   v_monthly_sales       invoiced sales per month
--   v_customer_balance    receivables and credit exposure per customer (BR5)
--   v_employee_directory  employees WITHOUT the confidential salary (BR12)
--   v_active_customers    updatable view WITH CHECK OPTION
-- =====================================================================
SET client_min_messages = warning;
SET search_path = erp, public;

-- ---------------------------------------------------------------------
-- v_stock_status: on hand, reserved, available and a below-reorder flag
-- for every item (product or material) in every warehouse.
-- ---------------------------------------------------------------------
CREATE VIEW erp.v_stock_status AS
SELECT s.item_id,
       i.item_code,
       i.name                               AS item_name,
       i.item_type,
       i.unit,
       w.warehouse_id,
       w.code                               AS warehouse_code,
       s.on_hand,
       s.reserved,
       s.on_hand - s.reserved               AS available,
       s.reorder_point,
       (s.on_hand - s.reserved) < s.reorder_point AS below_reorder
FROM erp.stock s
JOIN erp.item i      ON i.item_id = s.item_id
JOIN erp.warehouse w ON w.warehouse_id = s.warehouse_id;

COMMENT ON VIEW erp.v_stock_status IS
    'Stock per item and warehouse: on hand, reserved, available = on hand - reserved, below-reorder flag.';

-- ---------------------------------------------------------------------
-- v_open_sales_orders: orders still in progress (DRAFT, CONFIRMED or
-- SHIPPED but not invoiced yet), with customer, representative, warehouse
-- and the size of the order.
-- ---------------------------------------------------------------------
CREATE VIEW erp.v_open_sales_orders AS
SELECT o.order_id,
       o.order_no,
       o.order_date,
       o.status,
       c.customer_no,
       c.name                                AS customer_name,
       c.city                                AS customer_city,
       e.first_name || ' ' || e.last_name     AS sales_rep,
       w.code                                AS warehouse_code,
       (SELECT count(*) FROM erp.sales_order_line l WHERE l.order_id = o.order_id) AS line_count,
       o.total_amount,
       round(o.total_amount * 1.2, 2)         AS total_with_vat,
       o.confirmed_at
FROM erp.sales_order o
JOIN erp.customer c  ON c.customer_id = o.customer_id
JOIN erp.employee e  ON e.employee_id = o.sales_rep_id
JOIN erp.warehouse w ON w.warehouse_id = o.warehouse_id
WHERE o.status IN ('DRAFT', 'CONFIRMED', 'SHIPPED');

COMMENT ON VIEW erp.v_open_sales_orders IS
    'Sales orders that are not invoiced or cancelled yet (DRAFT, CONFIRMED, SHIPPED).';

-- ---------------------------------------------------------------------
-- v_monthly_sales: invoiced sales per calendar month (an order counts as
-- a sale when it is invoiced, i.e. after shipping).
-- ---------------------------------------------------------------------
CREATE VIEW erp.v_monthly_sales AS
SELECT date_trunc('month', i.invoice_date)::date AS month,
       count(*)                                 AS invoices,
       count(DISTINCT o.customer_id)            AS customers,
       sum(i.subtotal)                          AS net_sales,
       sum(i.vat_amount)                        AS vat_amount,
       sum(i.total)                             AS gross_sales,
       round(avg(i.subtotal), 2)                AS avg_invoice_net
FROM erp.invoice i
JOIN erp.sales_order o ON o.order_id = i.order_id
GROUP BY date_trunc('month', i.invoice_date);

COMMENT ON VIEW erp.v_monthly_sales IS
    'Invoiced sales per month: number of invoices and customers, net, VAT and gross amounts.';

-- ---------------------------------------------------------------------
-- v_customer_balance: what each customer has been invoiced and has paid,
-- the open balance (= invoices - payments) and the credit still available.
-- Credit exposure (BR5) = open balance + CONFIRMED orders with 20 % VAT.
-- ---------------------------------------------------------------------
CREATE VIEW erp.v_customer_balance AS
WITH inv AS (
    SELECT o.customer_id, sum(i.total) AS invoiced
    FROM erp.invoice i JOIN erp.sales_order o ON o.order_id = i.order_id
    GROUP BY o.customer_id
), paid AS (
    SELECT o.customer_id, sum(p.amount) AS paid, max(p.payment_date) AS last_payment_date
    FROM erp.payment p
    JOIN erp.invoice i     ON i.invoice_id = p.invoice_id
    JOIN erp.sales_order o ON o.order_id = i.order_id
    GROUP BY o.customer_id
), committed AS (
    SELECT customer_id, sum(round(total_amount * 1.2, 2)) AS confirmed_orders
    FROM erp.sales_order
    WHERE status = 'CONFIRMED'
    GROUP BY customer_id
)
SELECT c.customer_id,
       c.customer_no,
       c.name,
       c.customer_type,
       c.city,
       c.credit_limit,
       coalesce(inv.invoiced, 0)                                  AS invoiced_total,
       coalesce(paid.paid, 0)                                     AS paid_total,
       coalesce(inv.invoiced, 0) - coalesce(paid.paid, 0)         AS open_balance,
       coalesce(committed.confirmed_orders, 0)                    AS confirmed_orders,
       c.credit_limit - (coalesce(inv.invoiced, 0) - coalesce(paid.paid, 0))
                      - coalesce(committed.confirmed_orders, 0)    AS available_credit,
       paid.last_payment_date
FROM erp.customer c
LEFT JOIN inv       ON inv.customer_id = c.customer_id
LEFT JOIN paid      ON paid.customer_id = c.customer_id
LEFT JOIN committed ON committed.customer_id = c.customer_id;

COMMENT ON VIEW erp.v_customer_balance IS
    'Per customer: invoiced, paid, open balance, confirmed (uninvoiced) orders incl. VAT and the credit still available (BR5).';

-- ---------------------------------------------------------------------
-- v_employee_directory: the employee list for everyone who is not HR or
-- an administrator. It hides the confidential column salary (BR12); the
-- other roles get SELECT on this view only, not on erp.employee
-- (05_security.sql).
-- ---------------------------------------------------------------------
CREATE VIEW erp.v_employee_directory AS
SELECT e.employee_id,
       e.employee_no,
       e.first_name,
       e.last_name,
       e.email,
       e.phone,
       d.code                               AS department_code,
       d.name                               AS department,
       e.job_title,
       m.first_name || ' ' || m.last_name   AS manager,
       e.hire_date,
       e.is_active
FROM erp.employee e
JOIN erp.department d     ON d.department_id = e.department_id
LEFT JOIN erp.employee m  ON m.employee_id = e.manager_id;

COMMENT ON VIEW erp.v_employee_directory IS
    'Employee directory without the confidential salary column (BR12).';

-- ---------------------------------------------------------------------
-- v_active_customers: updatable view WITH CHECK OPTION.
-- Sales clerks maintain customer data (address, e-mail, payment terms)
-- through this view. It shows only active customers, and CHECK OPTION
-- rejects any INSERT or UPDATE whose result would not be visible in the
-- view: a clerk cannot deactivate a customer through it (that is an
-- administrator's decision, because of BR10 customers are deactivated,
-- never deleted).
-- It is automatically updatable: one base table, no aggregates, DISTINCT,
-- GROUP BY, set operations or window functions.
-- ---------------------------------------------------------------------
CREATE VIEW erp.v_active_customers AS
SELECT customer_id, customer_no, customer_type, name, tax_no, city, address, email,
       credit_limit, payment_terms_days, sales_rep_id, created_at, is_active
FROM erp.customer
WHERE is_active
WITH CASCADED CHECK OPTION;

COMMENT ON VIEW erp.v_active_customers IS
    'Updatable view of active customers WITH CHECK OPTION: changes that would make the row inactive are rejected.';

-- The demonstration (an allowed update and an update that CHECK OPTION
-- rejects) needs data, so it runs after the seed: see sql/20_tests.sql.
