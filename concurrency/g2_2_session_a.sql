-- =====================================================================
-- G2.2 Repeatable read — session A      (run with: concurrency/run.sh 2)
-- Experiment G2.1 phase 1 again, under REPEATABLE READ: both sessions
-- read on_hand = 100 of P-CH-003 in IST and write back "old − quantity".
-- A commits first; B's UPDATE then fails with
--   ERROR: could not serialize access due to concurrent update
-- because the row B wants to change was changed by a transaction that
-- committed after B's snapshot was taken. B rolls back and retries with
-- a new snapshot (90 → 85): no update is lost.
-- (Direct writes to erp.stock: see the note in g2_1_session_a.sql.)
-- =====================================================================
\if :{?t0}
\else
\echo 'Start the two sessions with concurrency/run.sh 2 (it gives both the same start time t0).'
\quit
\endif
\set ON_ERROR_STOP off
\pset pager off
SET search_path = erp, public;
SET application_name = 'g2_2 session A';

\echo '[A setup] P-CH-003 in IST: on_hand = 100, reserved = 0'
UPDATE erp.stock SET on_hand = 100
WHERE item_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003')
  AND warehouse_id = (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IST');

SELECT pg_sleep_until(:'t0'::timestamptz + interval '0 s') \g /dev/null
\echo '[A t=0.0] REPEATABLE READ: read the stock level'
BEGIN ISOLATION LEVEL REPEATABLE READ;
SELECT s.on_hand AS a_on_hand
FROM erp.stock s JOIN erp.item i USING (item_id) JOIN erp.warehouse w USING (warehouse_id)
WHERE i.item_code = 'P-CH-003' AND w.code = 'IST' \gset
\echo '[A] read on_hand =' :a_on_hand

SELECT pg_sleep_until(:'t0'::timestamptz + interval '1 s') \g /dev/null
\echo '[A t=1.0] write back old - 10 (not committed yet)'
UPDATE erp.stock SET on_hand = :a_on_hand - 10
WHERE item_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003')
  AND warehouse_id = (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IST');

SELECT pg_sleep_until(:'t0'::timestamptz + interval '2.5 s') \g /dev/null
\echo '[A t=2.5] commit (B is waiting for the row lock since t=1.5)'
COMMIT;

SELECT pg_sleep_until(:'t0'::timestamptz + interval '5 s') \g /dev/null
\echo '[A t=5.0] result: 100 - 10 - 5 = 85, nothing lost'
SELECT s.on_hand AS on_hand_after
FROM erp.stock s JOIN erp.item i USING (item_id) JOIN erp.warehouse w USING (warehouse_id)
WHERE i.item_code = 'P-CH-003' AND w.code = 'IST';

\echo '[A cleanup] on_hand back to the ledger sum (BR6)'
UPDATE erp.stock s SET on_hand = (SELECT coalesce(sum(m.quantity), 0) FROM erp.stock_movement m
                                  WHERE m.item_id = s.item_id AND m.warehouse_id = s.warehouse_id)
WHERE item_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003')
  AND warehouse_id = (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IST')
RETURNING on_hand;
