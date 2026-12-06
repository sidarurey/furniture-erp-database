-- =====================================================================
-- G2.4 Write skew — session A             (run with: concurrency/run.sh 4)
-- Scenario S1: two orders of the same customer are confirmed at the same
-- time; each fits the credit limit alone, together they exceed it (BR5).
--   customer C-011: credit limit 700,000.00, open balance 351,006.00,
--   no confirmed orders; SO-2026-9701 (session A) and SO-2026-9702
--   (session B): 12 × P-CH-004 each = 166,800.00 net, 200,160.00 with VAT.
--   One order: 351,006 + 200,160 = 551,166 <= 700,000 (allowed)
--   Both:      351,006 + 400,320 = 751,326 >  700,000 (BR5 broken)
-- A "naive" confirmation reads the exposure, checks it in the program and
-- then sets its own order to CONFIRMED. The two transactions read the
-- same rows but write DIFFERENT rows (each its own order): no write-write
-- conflict, so no row lock and no "concurrent update" error helps.
--
--   phase 1 (t=0)   READ COMMITTED   -> both commit, BR5 broken
--   phase 2 (t=5)   REPEATABLE READ  -> both commit, BR5 broken: a
--                   snapshot only protects against changes of the same
--                   row; it does not see that the other transaction
--                   changes what this one has read (write skew)
--   phase 3 (t=10)  SERIALIZABLE     -> SSI finds the read/write
--                   dependency cycle and aborts one transaction
--   phase 4 (t=15)  the real procedure erp.confirm_sales_order: it locks
--                   the customer row FOR UPDATE before it reads the
--                   exposure, so the second call waits and then fails BR5
--                   (the conflict is "materialised" on one row; this is
--                   why the system is safe under READ COMMITTED)
-- Between the phases session A puts the two orders back to DRAFT (a lab
-- reset with session_replication_role = replica, superuser only, which
-- skips the status trigger; never done in the application).
-- =====================================================================
\if :{?t0}
\else
\echo 'Start the two sessions with concurrency/run.sh 4 (it gives both the same start time t0).'
\quit
\endif
\set ON_ERROR_STOP off
\pset pager off
SET search_path = erp, public;
SET application_name = 'g2_4 session A';

\echo '[A setup] two DRAFT orders of C-011, 12 x P-CH-004 each'
INSERT INTO erp.sales_order (order_no, customer_id, sales_rep_id, warehouse_id, order_date)
SELECT v.no, c.customer_id, c.sales_rep_id, w.warehouse_id, current_date
FROM (VALUES ('SO-2026-9701'), ('SO-2026-9702')) AS v(no)
JOIN erp.customer c ON c.customer_no = 'C-011'
JOIN erp.warehouse w ON w.code = 'IST';
INSERT INTO erp.sales_order_line (order_id, line_no, product_id, quantity)
SELECT o.order_id, 1, i.item_id, 12
FROM erp.sales_order o JOIN erp.item i ON i.item_code = 'P-CH-004'
WHERE o.order_no IN ('SO-2026-9701', 'SO-2026-9702');

-- ---------------------------------------------------------------- phase 1
SELECT pg_sleep_until(:'t0'::timestamptz + interval '0 s') \g /dev/null
\echo '[A t=0.0] phase 1 (READ COMMITTED): check the credit of SO-2026-9701'
BEGIN ISOLATION LEVEL READ COMMITTED;
SELECT c.credit_limit,
       erp.customer_open_balance(c.customer_id) AS open_balance,
       (SELECT coalesce(sum(round(erp.order_total(o.order_id) * 1.2, 2)), 0)
        FROM erp.sales_order o
        WHERE o.customer_id = c.customer_id AND o.status IN ('CONFIRMED', 'SHIPPED')) AS confirmed,
       round(erp.order_total(me.order_id) * 1.2, 2) AS this_order
FROM erp.sales_order me JOIN erp.customer c ON c.customer_id = me.customer_id
WHERE me.order_no = 'SO-2026-9701' \gset
SELECT :open_balance + :confirmed + :this_order AS exposure,
       :open_balance + :confirmed + :this_order <= :credit_limit AS credit_ok \gset
\echo '[A] open balance' :open_balance '+ confirmed orders' :confirmed '+ this order' :this_order '=' :exposure '<= limit' :credit_limit '?' :credit_ok

SELECT pg_sleep_until(:'t0'::timestamptz + interval '1 s') \g /dev/null
\echo '[A t=1.0] confirm SO-2026-9701 and commit'
\if :credit_ok
UPDATE erp.sales_order SET status = 'CONFIRMED' WHERE order_no = 'SO-2026-9701';
\else
\echo '[A] credit limit exceeded, SO-2026-9701 stays DRAFT'
\endif
COMMIT;

SELECT pg_sleep_until(:'t0'::timestamptz + interval '3 s') \g /dev/null
\echo '[A t=3.0] result of phase 1'
SELECT o.order_no, o.status FROM erp.sales_order o
WHERE o.order_no IN ('SO-2026-9701', 'SO-2026-9702') ORDER BY 1;
SELECT c.credit_limit,
       erp.customer_open_balance(c.customer_id)
       + (SELECT coalesce(sum(round(erp.order_total(o.order_id) * 1.2, 2)), 0)
          FROM erp.sales_order o
          WHERE o.customer_id = c.customer_id AND o.status IN ('CONFIRMED', 'SHIPPED')) AS exposure,
       CASE WHEN erp.customer_open_balance(c.customer_id)
                 + (SELECT coalesce(sum(round(erp.order_total(o.order_id) * 1.2, 2)), 0)
                    FROM erp.sales_order o
                    WHERE o.customer_id = c.customer_id AND o.status IN ('CONFIRMED', 'SHIPPED'))
                 <= c.credit_limit
            THEN 'BR5 holds' ELSE 'BR5 BROKEN' END AS br5
FROM erp.customer c WHERE c.customer_no = 'C-011';

SELECT pg_sleep_until(:'t0'::timestamptz + interval '4 s') \g /dev/null
\echo '[A] lab reset: both orders back to DRAFT'
SET session_replication_role = replica;
UPDATE erp.sales_order SET status = 'DRAFT', confirmed_at = NULL
WHERE order_no IN ('SO-2026-9701', 'SO-2026-9702');
RESET session_replication_role;

-- ---------------------------------------------------------------- phase 2
SELECT pg_sleep_until(:'t0'::timestamptz + interval '5 s') \g /dev/null
\echo '[A t=5.0] phase 2 (REPEATABLE READ): check the credit of SO-2026-9701'
BEGIN ISOLATION LEVEL REPEATABLE READ;
SELECT c.credit_limit,
       erp.customer_open_balance(c.customer_id) AS open_balance,
       (SELECT coalesce(sum(round(erp.order_total(o.order_id) * 1.2, 2)), 0)
        FROM erp.sales_order o
        WHERE o.customer_id = c.customer_id AND o.status IN ('CONFIRMED', 'SHIPPED')) AS confirmed,
       round(erp.order_total(me.order_id) * 1.2, 2) AS this_order
FROM erp.sales_order me JOIN erp.customer c ON c.customer_id = me.customer_id
WHERE me.order_no = 'SO-2026-9701' \gset
SELECT :open_balance + :confirmed + :this_order AS exposure,
       :open_balance + :confirmed + :this_order <= :credit_limit AS credit_ok \gset
\echo '[A] open balance' :open_balance '+ confirmed orders' :confirmed '+ this order' :this_order '=' :exposure '<= limit' :credit_limit '?' :credit_ok

SELECT pg_sleep_until(:'t0'::timestamptz + interval '6 s') \g /dev/null
\echo '[A t=6.0] confirm SO-2026-9701 and commit'
\if :credit_ok
UPDATE erp.sales_order SET status = 'CONFIRMED' WHERE order_no = 'SO-2026-9701';
\else
\echo '[A] credit limit exceeded, SO-2026-9701 stays DRAFT'
\endif
COMMIT;

SELECT pg_sleep_until(:'t0'::timestamptz + interval '8 s') \g /dev/null
\echo '[A t=8.0] result of phase 2'
SELECT o.order_no, o.status FROM erp.sales_order o
WHERE o.order_no IN ('SO-2026-9701', 'SO-2026-9702') ORDER BY 1;
SELECT c.credit_limit,
       erp.customer_open_balance(c.customer_id)
       + (SELECT coalesce(sum(round(erp.order_total(o.order_id) * 1.2, 2)), 0)
          FROM erp.sales_order o
          WHERE o.customer_id = c.customer_id AND o.status IN ('CONFIRMED', 'SHIPPED')) AS exposure,
       CASE WHEN erp.customer_open_balance(c.customer_id)
                 + (SELECT coalesce(sum(round(erp.order_total(o.order_id) * 1.2, 2)), 0)
                    FROM erp.sales_order o
                    WHERE o.customer_id = c.customer_id AND o.status IN ('CONFIRMED', 'SHIPPED'))
                 <= c.credit_limit
            THEN 'BR5 holds' ELSE 'BR5 BROKEN' END AS br5
FROM erp.customer c WHERE c.customer_no = 'C-011';

SELECT pg_sleep_until(:'t0'::timestamptz + interval '9 s') \g /dev/null
\echo '[A] lab reset: both orders back to DRAFT'
SET session_replication_role = replica;
UPDATE erp.sales_order SET status = 'DRAFT', confirmed_at = NULL
WHERE order_no IN ('SO-2026-9701', 'SO-2026-9702');
RESET session_replication_role;

-- ---------------------------------------------------------------- phase 3
SELECT pg_sleep_until(:'t0'::timestamptz + interval '10 s') \g /dev/null
\echo '[A t=10.0] phase 3 (SERIALIZABLE): check the credit of SO-2026-9701'
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT c.credit_limit,
       erp.customer_open_balance(c.customer_id) AS open_balance,
       (SELECT coalesce(sum(round(erp.order_total(o.order_id) * 1.2, 2)), 0)
        FROM erp.sales_order o
        WHERE o.customer_id = c.customer_id AND o.status IN ('CONFIRMED', 'SHIPPED')) AS confirmed,
       round(erp.order_total(me.order_id) * 1.2, 2) AS this_order
FROM erp.sales_order me JOIN erp.customer c ON c.customer_id = me.customer_id
WHERE me.order_no = 'SO-2026-9701' \gset
SELECT :open_balance + :confirmed + :this_order AS exposure,
       :open_balance + :confirmed + :this_order <= :credit_limit AS credit_ok \gset
\echo '[A] open balance' :open_balance '+ confirmed orders' :confirmed '+ this order' :this_order '=' :exposure '<= limit' :credit_limit '?' :credit_ok

SELECT pg_sleep_until(:'t0'::timestamptz + interval '11 s') \g /dev/null
\echo '[A t=11.0] confirm SO-2026-9701 and commit'
\if :credit_ok
UPDATE erp.sales_order SET status = 'CONFIRMED' WHERE order_no = 'SO-2026-9701';
\else
\echo '[A] credit limit exceeded, SO-2026-9701 stays DRAFT'
\endif
COMMIT;

SELECT pg_sleep_until(:'t0'::timestamptz + interval '13 s') \g /dev/null
\echo '[A t=13.0] result of phase 3'
SELECT o.order_no, o.status FROM erp.sales_order o
WHERE o.order_no IN ('SO-2026-9701', 'SO-2026-9702') ORDER BY 1;
SELECT c.credit_limit,
       erp.customer_open_balance(c.customer_id)
       + (SELECT coalesce(sum(round(erp.order_total(o.order_id) * 1.2, 2)), 0)
          FROM erp.sales_order o
          WHERE o.customer_id = c.customer_id AND o.status IN ('CONFIRMED', 'SHIPPED')) AS exposure,
       CASE WHEN erp.customer_open_balance(c.customer_id)
                 + (SELECT coalesce(sum(round(erp.order_total(o.order_id) * 1.2, 2)), 0)
                    FROM erp.sales_order o
                    WHERE o.customer_id = c.customer_id AND o.status IN ('CONFIRMED', 'SHIPPED'))
                 <= c.credit_limit
            THEN 'BR5 holds' ELSE 'BR5 BROKEN' END AS br5
FROM erp.customer c WHERE c.customer_no = 'C-011';

SELECT pg_sleep_until(:'t0'::timestamptz + interval '14 s') \g /dev/null
\echo '[A] lab reset: both orders back to DRAFT'
SET session_replication_role = replica;
UPDATE erp.sales_order SET status = 'DRAFT', confirmed_at = NULL
WHERE order_no IN ('SO-2026-9701', 'SO-2026-9702');
RESET session_replication_role;

-- ---------------------------------------------------------------- phase 4
SELECT pg_sleep_until(:'t0'::timestamptz + interval '15 s') \g /dev/null
\echo '[A t=15.0] phase 4: CALL erp.confirm_sales_order for SO-2026-9701 (commit at t=16.5)'
SELECT order_id AS a_order FROM erp.sales_order WHERE order_no = 'SO-2026-9701' \gset
BEGIN;
CALL erp.confirm_sales_order(:a_order);
SELECT pg_sleep_until(:'t0'::timestamptz + interval '16.5 s') \g /dev/null
\echo '[A t=16.5] commit (B waits for the customer row lock since t=15.5)'
COMMIT;
SELECT pg_sleep_until(:'t0'::timestamptz + interval '18 s') \g /dev/null
\echo '[A t=18.0] result of phase 4'
SELECT o.order_no, o.status FROM erp.sales_order o
WHERE o.order_no IN ('SO-2026-9701', 'SO-2026-9702') ORDER BY 1;
SELECT c.credit_limit,
       erp.customer_open_balance(c.customer_id)
       + (SELECT coalesce(sum(round(erp.order_total(o.order_id) * 1.2, 2)), 0)
          FROM erp.sales_order o
          WHERE o.customer_id = c.customer_id AND o.status IN ('CONFIRMED', 'SHIPPED')) AS exposure,
       CASE WHEN erp.customer_open_balance(c.customer_id)
                 + (SELECT coalesce(sum(round(erp.order_total(o.order_id) * 1.2, 2)), 0)
                    FROM erp.sales_order o
                    WHERE o.customer_id = c.customer_id AND o.status IN ('CONFIRMED', 'SHIPPED'))
                 <= c.credit_limit
            THEN 'BR5 holds' ELSE 'BR5 BROKEN' END AS br5
FROM erp.customer c WHERE c.customer_no = 'C-011';
