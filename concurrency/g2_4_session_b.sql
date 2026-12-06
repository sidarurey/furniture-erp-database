-- =====================================================================
-- G2.4 Write skew — session B             (run with: concurrency/run.sh 4)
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
SET application_name = 'g2_4 session B';

-- ---------------------------------------------------------------- phase 1
SELECT pg_sleep_until(:'t0'::timestamptz + interval '0.5 s') \g /dev/null
\echo '[B t=0.5] phase 1 (READ COMMITTED): check the credit of SO-2026-9702'
BEGIN ISOLATION LEVEL READ COMMITTED;
SELECT c.credit_limit,
       erp.customer_open_balance(c.customer_id) AS open_balance,
       (SELECT coalesce(sum(round(erp.order_total(o.order_id) * 1.2, 2)), 0)
        FROM erp.sales_order o
        WHERE o.customer_id = c.customer_id AND o.status IN ('CONFIRMED', 'SHIPPED')) AS confirmed,
       round(erp.order_total(me.order_id) * 1.2, 2) AS this_order
FROM erp.sales_order me JOIN erp.customer c ON c.customer_id = me.customer_id
WHERE me.order_no = 'SO-2026-9702' \gset
SELECT :open_balance + :confirmed + :this_order AS exposure,
       :open_balance + :confirmed + :this_order <= :credit_limit AS credit_ok \gset
\echo '[B] open balance' :open_balance '+ confirmed orders' :confirmed '+ this order' :this_order '=' :exposure '<= limit' :credit_limit '?' :credit_ok

SELECT pg_sleep_until(:'t0'::timestamptz + interval '2 s') \g /dev/null
\echo '[B t=2.0] confirm SO-2026-9702 and commit'
\if :credit_ok
UPDATE erp.sales_order SET status = 'CONFIRMED' WHERE order_no = 'SO-2026-9702';
\else
\echo '[B] credit limit exceeded, SO-2026-9702 stays DRAFT'
\endif
COMMIT;

-- ---------------------------------------------------------------- phase 2
SELECT pg_sleep_until(:'t0'::timestamptz + interval '5.5 s') \g /dev/null
\echo '[B t=5.5] phase 2 (REPEATABLE READ): check the credit of SO-2026-9702'
BEGIN ISOLATION LEVEL REPEATABLE READ;
SELECT c.credit_limit,
       erp.customer_open_balance(c.customer_id) AS open_balance,
       (SELECT coalesce(sum(round(erp.order_total(o.order_id) * 1.2, 2)), 0)
        FROM erp.sales_order o
        WHERE o.customer_id = c.customer_id AND o.status IN ('CONFIRMED', 'SHIPPED')) AS confirmed,
       round(erp.order_total(me.order_id) * 1.2, 2) AS this_order
FROM erp.sales_order me JOIN erp.customer c ON c.customer_id = me.customer_id
WHERE me.order_no = 'SO-2026-9702' \gset
SELECT :open_balance + :confirmed + :this_order AS exposure,
       :open_balance + :confirmed + :this_order <= :credit_limit AS credit_ok \gset
\echo '[B] open balance' :open_balance '+ confirmed orders' :confirmed '+ this order' :this_order '=' :exposure '<= limit' :credit_limit '?' :credit_ok

SELECT pg_sleep_until(:'t0'::timestamptz + interval '7 s') \g /dev/null
\echo '[B t=7.0] confirm SO-2026-9702 and commit'
\if :credit_ok
UPDATE erp.sales_order SET status = 'CONFIRMED' WHERE order_no = 'SO-2026-9702';
\else
\echo '[B] credit limit exceeded, SO-2026-9702 stays DRAFT'
\endif
COMMIT;

-- ---------------------------------------------------------------- phase 3
SELECT pg_sleep_until(:'t0'::timestamptz + interval '10.5 s') \g /dev/null
\echo '[B t=10.5] phase 3 (SERIALIZABLE): check the credit of SO-2026-9702'
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT c.credit_limit,
       erp.customer_open_balance(c.customer_id) AS open_balance,
       (SELECT coalesce(sum(round(erp.order_total(o.order_id) * 1.2, 2)), 0)
        FROM erp.sales_order o
        WHERE o.customer_id = c.customer_id AND o.status IN ('CONFIRMED', 'SHIPPED')) AS confirmed,
       round(erp.order_total(me.order_id) * 1.2, 2) AS this_order
FROM erp.sales_order me JOIN erp.customer c ON c.customer_id = me.customer_id
WHERE me.order_no = 'SO-2026-9702' \gset
SELECT :open_balance + :confirmed + :this_order AS exposure,
       :open_balance + :confirmed + :this_order <= :credit_limit AS credit_ok \gset
\echo '[B] open balance' :open_balance '+ confirmed orders' :confirmed '+ this order' :this_order '=' :exposure '<= limit' :credit_limit '?' :credit_ok

SELECT pg_sleep_until(:'t0'::timestamptz + interval '12 s') \g /dev/null
\echo '[B t=12.0] confirm SO-2026-9702 and commit'
\if :credit_ok
UPDATE erp.sales_order SET status = 'CONFIRMED' WHERE order_no = 'SO-2026-9702';
\else
\echo '[B] credit limit exceeded, SO-2026-9702 stays DRAFT'
\endif
COMMIT;

-- ---------------------------------------------------------------- phase 4
SELECT pg_sleep_until(:'t0'::timestamptz + interval '15.5 s') \g /dev/null
\echo '[B t=15.5] phase 4: CALL erp.confirm_sales_order for SO-2026-9702 — waits for A'
SELECT order_id AS b_order FROM erp.sales_order WHERE order_no = 'SO-2026-9702' \gset
CALL erp.confirm_sales_order(:b_order);
SELECT round(extract(epoch FROM clock_timestamp() - :'t0'::timestamptz)::numeric, 1) AS t_seconds;
