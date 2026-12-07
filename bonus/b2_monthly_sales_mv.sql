-- =====================================================================
-- bonus/b2_monthly_sales_mv.sql — BONUS (S1): monthly sales materialized
-- view and its refresh strategy
--
-- NOT part of build.sh. Run it on a built database (it can be run again):
--   psql -X -v ON_ERROR_STOP=1 -d cmpe351 -f bonus/b2_monthly_sales_mv.sql
-- Saved output: bonus/output/b2_monthly_sales_mv.out
--
-- erp.mv_monthly_sales — invoiced sales per month and product category:
-- invoices, customers, units and net sales (VAT excluded). A sale counts
-- when it is invoiced, exactly as in the live view erp.v_monthly_sales
-- (04_views.sql); the materialized view adds the split by category, which
-- needs the 4-table join invoice → invoice_line → sales_order_line →
-- product. The result is small (12 months × 6 categories = 72 rows) while
-- the join reads every invoice line of the year, so it is worth storing.
--
-- REFRESH STRATEGY
--   When does the data change? Only when an invoice is written, which in
--   this ERP happens once per shipment (erp.ship_sales_order invoices on
--   the shipping day). Old months practically never change; the reports
--   that read the view (monthly sales meeting, the window analysis in
--   b3_window_analytics.sql) are read many times a day.
--   1. Scheduled: once a night, after the last shipment of the day,
--        CALL erp.refresh_monthly_sales();
--      e.g. from cron:  0 2 * * *  psql -d cmpe351 -c 'CALL erp.refresh_monthly_sales()'
--      (or pg_cron, if installed). So the data is at most one day old.
--   2. On demand: the accountant calls the same procedure before the
--      month-end report; erp.mv_monthly_sales_is_stale() tells whether an
--      invoice was written since the last refresh, so a refresh is only
--      run when it changes something.
--   3. REFRESH ... CONCURRENTLY: the refresh computes the new result and
--      applies only the differences, so readers are NOT blocked while it
--      runs (a plain REFRESH takes an ACCESS EXCLUSIVE lock and every
--      SELECT on the view would wait). CONCURRENTLY needs a UNIQUE index
--      on the view: mv_monthly_sales_uk (month, category).
--   4. Not chosen: refreshing from a trigger on invoice. Every shipment
--      would recompute the whole year, and the refreshes of concurrent
--      shipments would queue behind each other (only one refresh of a view
--      can run at a time), so shipping would get slower for a report that
--      does not need to be up to the second. Who needs today's figures uses
--      the live view erp.v_monthly_sales.
--   Every refresh is written to erp.mv_refresh_log (when, how long, and
--   the invoice count / last invoice id it saw).
--
-- SECURITY: a materialized view is a table of its own; row-level security
-- of sales_order does NOT apply to it. So it is granted only to roles that
-- may see all sales anyway (accountant, auditor, erp_admin) — not to
-- sales_clerk, who sees only the own customers' orders (RLS bonus).
-- =====================================================================
\set ON_ERROR_STOP on
\pset pager off
SET search_path = erp, public;

DROP PROCEDURE IF EXISTS erp.refresh_monthly_sales();
DROP FUNCTION IF EXISTS erp.mv_monthly_sales_is_stale();
DROP MATERIALIZED VIEW IF EXISTS erp.mv_monthly_sales;
DROP TABLE IF EXISTS erp.mv_refresh_log;

CREATE MATERIALIZED VIEW erp.mv_monthly_sales AS
SELECT date_trunc('month', inv.invoice_date)::date AS month,
       p.category,
       count(DISTINCT inv.invoice_id)                AS invoices,
       count(DISTINCT o.customer_id)                 AS customers,
       sum(il.quantity)                              AS units,
       sum(il.line_total)                            AS net_sales
FROM erp.invoice inv
JOIN erp.invoice_line il      ON il.invoice_id = inv.invoice_id
JOIN erp.sales_order_line sol ON sol.order_id = il.order_id AND sol.line_no = il.order_line_no
JOIN erp.product p            ON p.product_id = sol.product_id
JOIN erp.sales_order o        ON o.order_id = inv.order_id
GROUP BY 1, 2
WITH DATA;

-- needed by REFRESH ... CONCURRENTLY, and the natural key of a row
CREATE UNIQUE INDEX mv_monthly_sales_uk ON erp.mv_monthly_sales (month, category);

COMMENT ON MATERIALIZED VIEW erp.mv_monthly_sales IS
    'Invoiced net sales per month and product category. Refreshed nightly and on demand with CALL erp.refresh_monthly_sales() (CONCURRENTLY).';

CREATE TABLE erp.mv_refresh_log (
    refresh_id     integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    view_name      text        NOT NULL,
    refreshed_at   timestamptz NOT NULL DEFAULT clock_timestamp(),
    refreshed_by   text        NOT NULL DEFAULT session_user,
    duration_ms    numeric(10,1) NOT NULL,
    invoices_seen  bigint      NOT NULL,     -- count(*) of erp.invoice at refresh time
    last_invoice   integer                   -- max(invoice_id) at refresh time
);
COMMENT ON TABLE erp.mv_refresh_log IS 'One row per refresh of a materialized view (who, when, how long, which invoices it saw).';

-- the state the view was built from (the CREATE above counts as the first refresh)
INSERT INTO erp.mv_refresh_log (view_name, duration_ms, invoices_seen, last_invoice)
SELECT 'erp.mv_monthly_sales', 0, count(*), max(invoice_id) FROM erp.invoice;

CREATE FUNCTION erp.mv_monthly_sales_is_stale()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = erp, pg_temp
AS $$
    SELECT (SELECT (count(*), max(invoice_id)) FROM erp.invoice)
           IS DISTINCT FROM
           (SELECT (invoices_seen, last_invoice) FROM erp.mv_refresh_log
            WHERE view_name = 'erp.mv_monthly_sales'
            ORDER BY refresh_id DESC LIMIT 1);
$$;
COMMENT ON FUNCTION erp.mv_monthly_sales_is_stale() IS
    'true when an invoice was written (or removed) after the last refresh of erp.mv_monthly_sales.';

CREATE PROCEDURE erp.refresh_monthly_sales()
LANGUAGE plpgsql
SECURITY DEFINER                          -- REFRESH needs the owner; callers only get EXECUTE
SET search_path = erp, pg_temp
AS $$
DECLARE
    v_start timestamptz := clock_timestamp();
BEGIN
    REFRESH MATERIALIZED VIEW CONCURRENTLY erp.mv_monthly_sales;
    INSERT INTO erp.mv_refresh_log (view_name, duration_ms, invoices_seen, last_invoice)
    SELECT 'erp.mv_monthly_sales',
           round(extract(epoch FROM clock_timestamp() - v_start)::numeric * 1000, 1),
           count(*), max(invoice_id)
    FROM erp.invoice;
END;
$$;
COMMENT ON PROCEDURE erp.refresh_monthly_sales() IS
    'REFRESH MATERIALIZED VIEW CONCURRENTLY erp.mv_monthly_sales (readers are not blocked) and log it.';

-- least privilege
REVOKE ALL ON erp.mv_monthly_sales, erp.mv_refresh_log FROM PUBLIC;
REVOKE ALL ON FUNCTION erp.mv_monthly_sales_is_stale() FROM PUBLIC;
REVOKE ALL ON PROCEDURE erp.refresh_monthly_sales() FROM PUBLIC;
GRANT SELECT  ON erp.mv_monthly_sales TO accountant, auditor, erp_admin;
GRANT SELECT  ON erp.mv_refresh_log   TO accountant, auditor, erp_admin;
GRANT EXECUTE ON FUNCTION erp.mv_monthly_sales_is_stale() TO accountant, auditor, erp_admin;
GRANT EXECUTE ON PROCEDURE erp.refresh_monthly_sales()    TO accountant, erp_admin;

-- =====================================================================
-- Demonstration
-- =====================================================================
\echo '== D1: the materialized view (first 12 rows)'
SELECT * FROM erp.mv_monthly_sales ORDER BY month, category LIMIT 12;

\echo '== D2: it agrees with the live view: per month, the sum over categories = v_monthly_sales'
SELECT CASE WHEN count(*) = 0 THEN 'PASS net sales equal in every month'
            ELSE 'FAIL ' || count(*) || ' months differ' END AS consistency
FROM (SELECT month, sum(net_sales) AS net FROM erp.mv_monthly_sales GROUP BY month) mv
FULL JOIN (SELECT month, net_sales AS net FROM erp.v_monthly_sales) v USING (month)
WHERE mv.net IS DISTINCT FROM v.net;

\echo '== D3: cost — computing the result vs reading the stored rows'
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF, TIMING OFF, SUMMARY ON)
SELECT date_trunc('month', inv.invoice_date)::date AS month, p.category,
       count(DISTINCT inv.invoice_id), count(DISTINCT o.customer_id), sum(il.quantity), sum(il.line_total)
FROM erp.invoice inv
JOIN erp.invoice_line il      ON il.invoice_id = inv.invoice_id
JOIN erp.sales_order_line sol ON sol.order_id = il.order_id AND sol.line_no = il.order_line_no
JOIN erp.product p            ON p.product_id = sol.product_id
JOIN erp.sales_order o        ON o.order_id = inv.order_id
GROUP BY 1, 2;
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF, TIMING OFF, SUMMARY ON)
SELECT * FROM erp.mv_monthly_sales;

\echo '== D4: a new sale makes the view stale until the refresh (all inside BEGIN … ROLLBACK)'
BEGIN;
INSERT INTO erp.sales_order (order_no, customer_id, sales_rep_id, warehouse_id, order_date)
SELECT 'SO-2026-9801', c.customer_id, c.sales_rep_id, w.warehouse_id, current_date
FROM erp.customer c, erp.warehouse w
WHERE c.customer_no = 'C-002' AND w.code = 'IST';
INSERT INTO erp.sales_order_line (order_id, line_no, product_id, quantity)
SELECT o.order_id, 1, i.item_id, 2
FROM erp.sales_order o, erp.item i
WHERE o.order_no = 'SO-2026-9801' AND i.item_code = 'P-CH-001';
SELECT order_id AS demo_order FROM erp.sales_order WHERE order_no = 'SO-2026-9801' \gset
CALL erp.confirm_sales_order(:demo_order);
CALL erp.ship_sales_order(:demo_order);          -- writes the invoice

\echo '   after the shipment: stale, and this month differs between the stored and the live figures'
SELECT erp.mv_monthly_sales_is_stale() AS is_stale;
SELECT (SELECT sum(net_sales) FROM erp.mv_monthly_sales WHERE month = date_trunc('month', current_date)::date) AS stored_net_this_month,
       (SELECT net_sales      FROM erp.v_monthly_sales  WHERE month = date_trunc('month', current_date)::date) AS live_net_this_month;

CALL erp.refresh_monthly_sales();

\echo '   after CALL erp.refresh_monthly_sales(): fresh, and the figures agree again'
SELECT erp.mv_monthly_sales_is_stale() AS is_stale;
SELECT (SELECT sum(net_sales) FROM erp.mv_monthly_sales WHERE month = date_trunc('month', current_date)::date) AS stored_net_this_month,
       (SELECT net_sales      FROM erp.v_monthly_sales  WHERE month = date_trunc('month', current_date)::date) AS live_net_this_month;
SELECT view_name, refreshed_by, duration_ms, invoices_seen, last_invoice
FROM erp.mv_refresh_log ORDER BY refresh_id;
ROLLBACK;

\echo '== D5: the locks a CONCURRENTLY refresh holds on the view: ExclusiveLock, which conflicts with'
\echo '   another refresh but not with the AccessShareLock of a SELECT, so readers are not blocked'
\echo '   (a plain REFRESH would hold AccessExclusiveLock and block every SELECT)'
BEGIN;
CALL erp.refresh_monthly_sales();
SELECT mode, granted FROM pg_locks
WHERE relation = 'erp.mv_monthly_sales'::regclass AND pid = pg_backend_pid();
ROLLBACK;

\echo '== D6: privileges'
SET ROLE accountant;
SELECT count(*) AS rows_seen_by_accountant FROM erp.mv_monthly_sales;
RESET ROLE;
\set ON_ERROR_STOP off
SET ROLE sales_clerk;
SELECT count(*) FROM erp.mv_monthly_sales;          -- denied: no RLS on a materialized view, so no grant
CALL erp.refresh_monthly_sales();                   -- denied
RESET ROLE;
\set ON_ERROR_STOP on
