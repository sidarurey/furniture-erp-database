-- =====================================================================
-- G2.3 Deadlock — session A             (run with: concurrency/run.sh 3)
-- Scenario S1: two sessions reserve two products in opposite order.
--   A reserves 1 × P-CH-003, then 1 × P-CH-002 (both in IST)
--   B reserves 1 × P-CH-002, then 1 × P-CH-003
-- Each holds the row lock of its first product and waits for the other's:
-- a cycle. After deadlock_timeout (1 s) PostgreSQL detects it and aborts
-- one of the two transactions with "ERROR: deadlock detected"; the other
-- then gets its lock and goes on.
-- Phase 2 removes the deadlock: both lock the products in one consistent
-- order (by item_id, which is what erp.confirm_sales_order does with its
-- "ORDER BY product_id" loop): the second session only waits, it is
-- never part of a cycle.
-- Phase 1 transactions end with ROLLBACK. In phase 2 BOTH transactions
-- COMMIT; session A records the reserved quantities before phase 2 and
-- checks with a query afterwards that each product's final value equals
-- start + 1 (A) + 1 (B), i.e. no reservation was lost; then it puts the
-- two values back (cleanup).
-- (Direct writes to erp.stock: see the note in g2_1_session_a.sql.)
-- =====================================================================
\if :{?t0}
\else
\echo 'Start the two sessions with concurrency/run.sh 3 (it gives both the same start time t0).'
\quit
\endif
\set ON_ERROR_STOP off
\pset pager off
SET search_path = erp, public;
SET application_name = 'g2_3 session A';

-- ---------------------------------------------------------------- phase 1
SELECT pg_sleep_until(:'t0'::timestamptz + interval '0 s') \g /dev/null
\echo '[A t=0] phase 1: reserve P-CH-003 first'
BEGIN;
UPDATE erp.stock SET reserved = reserved + 1
WHERE item_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003')
  AND warehouse_id = (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IST');

SELECT pg_sleep_until(:'t0'::timestamptz + interval '0 s' + interval '1 s') \g /dev/null
\echo '[A t=1] then reserve P-CH-002 (locked by the other session)'
UPDATE erp.stock SET reserved = reserved + 1
WHERE item_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-002')
  AND warehouse_id = (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IST');
ROLLBACK;
SELECT round(extract(epoch FROM clock_timestamp() - :'t0'::timestamptz)::numeric, 1) AS t_seconds;

-- ---------------------------------------------------------------- phase 2
SELECT pg_sleep_until(:'t0'::timestamptz + interval '0 s' + interval '4 s') \g /dev/null
\echo '[A t=4] phase 2 start values (committed state before both transactions)'
SELECT max(s.reserved) FILTER (WHERE i.item_code = 'P-CH-002') AS start_002,
       max(s.reserved) FILTER (WHERE i.item_code = 'P-CH-003') AS start_003
FROM erp.stock s JOIN erp.item i USING (item_id) JOIN erp.warehouse w USING (warehouse_id)
WHERE i.item_code IN ('P-CH-002', 'P-CH-003') AND w.code = 'IST' \gset
\echo 'start reserved: P-CH-002 =' :start_002 ', P-CH-003 =' :start_003

SELECT pg_sleep_until(:'t0'::timestamptz + interval '0 s' + interval '5 s') \g /dev/null
\echo '[A t=5] phase 2: lock both products in item_id order, then reserve'
BEGIN;
SELECT i.item_code, s.reserved
FROM erp.stock s JOIN erp.item i USING (item_id) JOIN erp.warehouse w USING (warehouse_id)
WHERE i.item_code IN ('P-CH-002', 'P-CH-003') AND w.code = 'IST'
ORDER BY s.item_id
FOR UPDATE OF s;
SELECT round(extract(epoch FROM clock_timestamp() - :'t0'::timestamptz)::numeric, 1) AS t_seconds;
UPDATE erp.stock SET reserved = reserved + 1
WHERE item_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003')
  AND warehouse_id = (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IST');
UPDATE erp.stock SET reserved = reserved + 1
WHERE item_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-002')
  AND warehouse_id = (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IST');

SELECT pg_sleep_until(:'t0'::timestamptz + interval '0 s' + interval '6.5 s') \g /dev/null
\echo '[A t=6.5] done, commit'
COMMIT;
SELECT round(extract(epoch FROM clock_timestamp() - :'t0'::timestamptz)::numeric, 1) AS t_seconds;

SELECT pg_sleep_until(:'t0'::timestamptz + interval '0 s' + interval '8 s') \g /dev/null
\echo '[A t=8] check: both transactions committed, final = start + 2 for each product'
SELECT i.item_code,
       CASE i.item_code WHEN 'P-CH-002' THEN :start_002 ELSE :start_003 END AS start_reserved,
       2 AS changes_a_plus_b,
       s.reserved AS final_reserved,
       CASE WHEN s.reserved = CASE i.item_code WHEN 'P-CH-002' THEN :start_002 ELSE :start_003 END + 2
            THEN 'PASS' ELSE 'FAIL' END AS result
FROM erp.stock s JOIN erp.item i USING (item_id) JOIN erp.warehouse w USING (warehouse_id)
WHERE i.item_code IN ('P-CH-002', 'P-CH-003') AND w.code = 'IST'
ORDER BY s.item_id;

\echo '[A] cleanup: give the two test reservations back'
UPDATE erp.stock SET reserved = reserved - 2
WHERE item_id IN (SELECT item_id FROM erp.item WHERE item_code IN ('P-CH-002', 'P-CH-003'))
  AND warehouse_id = (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IST');
