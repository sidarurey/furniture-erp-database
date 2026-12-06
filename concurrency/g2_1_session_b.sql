-- =====================================================================
-- G2.1 Lost update — session B          (run with: concurrency/run.sh 1)
-- See g2_1_session_a.sql. B takes 5 units of P-CH-003 in IST in every
-- phase, half a second after A.
-- =====================================================================
\if :{?t0}
\else
\echo 'Start the two sessions with concurrency/run.sh 1 (it gives both the same start time t0).'
\quit
\endif
\set ON_ERROR_STOP off
\pset pager off
SET search_path = erp, public;
SET application_name = 'g2_1 session B';

-- ---------------------------------------------------------------- phase 1
SELECT pg_sleep_until(:'t0'::timestamptz + interval '0.5 s') \g /dev/null
\echo '[B t=0.5] phase 1 (READ COMMITTED): read the stock level'
BEGIN;
SELECT s.on_hand AS b_on_hand
FROM erp.stock s JOIN erp.item i USING (item_id) JOIN erp.warehouse w USING (warehouse_id)
WHERE i.item_code = 'P-CH-003' AND w.code = 'IST' \gset
\echo '[B] read on_hand =' :b_on_hand

SELECT pg_sleep_until(:'t0'::timestamptz + interval '2 s') \g /dev/null
\echo '[B t=2.0] write back old - 5 and commit (A has already committed 90)'
UPDATE erp.stock SET on_hand = :b_on_hand - 5
WHERE item_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003')
  AND warehouse_id = (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IST');
COMMIT;

-- ---------------------------------------------------------------- phase 2
SELECT pg_sleep_until(:'t0'::timestamptz + interval '4.5 s') \g /dev/null
\echo '[B t=4.5] phase 2: lock and read — waits until A commits'
BEGIN;
SELECT s.on_hand AS b_on_hand
FROM erp.stock s JOIN erp.item i USING (item_id) JOIN erp.warehouse w USING (warehouse_id)
WHERE i.item_code = 'P-CH-003' AND w.code = 'IST'
FOR UPDATE OF s \gset
SELECT round(extract(epoch FROM clock_timestamp() - :'t0'::timestamptz)::numeric, 1) AS t_seconds;
\echo '[B] read on_hand =' :b_on_hand '(after A committed: the new value)'
UPDATE erp.stock SET on_hand = :b_on_hand - 5
WHERE item_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003')
  AND warehouse_id = (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IST');
COMMIT;

-- ---------------------------------------------------------------- phase 3
SELECT pg_sleep_until(:'t0'::timestamptz + interval '8.5 s') \g /dev/null
\echo '[B t=8.5] phase 3: atomic UPDATE ... WHERE — waits until A commits, then re-checks the new row'
BEGIN;
UPDATE erp.stock SET on_hand = on_hand - 5
WHERE item_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003')
  AND warehouse_id = (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IST')
  AND on_hand - 5 >= reserved
RETURNING on_hand;
SELECT round(extract(epoch FROM clock_timestamp() - :'t0'::timestamptz)::numeric, 1) AS t_seconds;
COMMIT;
