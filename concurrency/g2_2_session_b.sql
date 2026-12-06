-- =====================================================================
-- G2.2 Repeatable read — session B      (run with: concurrency/run.sh 2)
-- See g2_2_session_a.sql.
-- =====================================================================
\if :{?t0}
\else
\echo 'Start the two sessions with concurrency/run.sh 2 (it gives both the same start time t0).'
\quit
\endif
\set ON_ERROR_STOP off
\pset pager off
SET search_path = erp, public;
SET application_name = 'g2_2 session B';

SELECT pg_sleep_until(:'t0'::timestamptz + interval '0.5 s') \g /dev/null
\echo '[B t=0.5] REPEATABLE READ: read the stock level (the snapshot is taken now)'
BEGIN ISOLATION LEVEL REPEATABLE READ;
SELECT s.on_hand AS b_on_hand
FROM erp.stock s JOIN erp.item i USING (item_id) JOIN erp.warehouse w USING (warehouse_id)
WHERE i.item_code = 'P-CH-003' AND w.code = 'IST' \gset
\echo '[B] read on_hand =' :b_on_hand

SELECT pg_sleep_until(:'t0'::timestamptz + interval '1.5 s') \g /dev/null
\echo '[B t=1.5] write back old - 5 — waits for A, then fails when A commits'
UPDATE erp.stock SET on_hand = :b_on_hand - 5
WHERE item_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003')
  AND warehouse_id = (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IST');
ROLLBACK;
SELECT round(extract(epoch FROM clock_timestamp() - :'t0'::timestamptz)::numeric, 1) AS t_seconds;

SELECT pg_sleep_until(:'t0'::timestamptz + interval '3.5 s') \g /dev/null
\echo '[B t=3.5] retry the whole transaction with a new snapshot'
BEGIN ISOLATION LEVEL REPEATABLE READ;
SELECT s.on_hand AS b_on_hand
FROM erp.stock s JOIN erp.item i USING (item_id) JOIN erp.warehouse w USING (warehouse_id)
WHERE i.item_code = 'P-CH-003' AND w.code = 'IST' \gset
\echo '[B] read on_hand =' :b_on_hand
UPDATE erp.stock SET on_hand = :b_on_hand - 5
WHERE item_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003')
  AND warehouse_id = (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IST');
COMMIT;
