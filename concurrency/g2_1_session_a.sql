-- =====================================================================
-- G2.1 Lost update — session A          (run with: concurrency/run.sh 1)
-- Scenario S1: two sessions read the same stock level and write back
-- "old − quantity". Product P-CH-003 in warehouse IST, on hand set to 100.
--
-- The UPDATEs below write erp.stock directly, as a naive application
-- would ("read, compute in the program, write back"). This is exactly
-- what Part I forbids for the clerk roles: in the real system only the
-- ledger trigger and the procedures change stock, and they use the
-- fixes shown in phases 2 and 3. The lab database is rebuilt by run.sh;
-- the last step puts on_hand back to the ledger sum (BR6).
--
--   phase 1  READ COMMITTED, read + write back   -> one update is lost
--   phase 2  fix 1: SELECT … FOR UPDATE           -> B waits, 85
--   phase 3  fix 2: one atomic UPDATE … WHERE     -> B waits, 85; a
--            withdrawal larger than the available stock changes 0 rows
-- =====================================================================
\if :{?t0}
\else
\echo 'Start the two sessions with concurrency/run.sh 1 (it gives both the same start time t0).'
\quit
\endif
\set ON_ERROR_STOP off
\pset pager off
SET search_path = erp, public;
SET application_name = 'g2_1 session A';

\echo '[A setup] P-CH-003 in IST: on_hand = 100, reserved = 0'
UPDATE erp.stock SET on_hand = 100
WHERE item_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003')
  AND warehouse_id = (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IST');

-- ---------------------------------------------------------------- phase 1
SELECT pg_sleep_until(:'t0'::timestamptz + interval '0 s') \g /dev/null
\echo '[A t=0.0] phase 1 (READ COMMITTED): read the stock level'
BEGIN;
SELECT s.on_hand AS a_on_hand
FROM erp.stock s JOIN erp.item i USING (item_id) JOIN erp.warehouse w USING (warehouse_id)
WHERE i.item_code = 'P-CH-003' AND w.code = 'IST' \gset
\echo '[A] read on_hand =' :a_on_hand

SELECT pg_sleep_until(:'t0'::timestamptz + interval '1 s') \g /dev/null
\echo '[A t=1.0] write back old - 10 and commit'
UPDATE erp.stock SET on_hand = :a_on_hand - 10
WHERE item_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003')
  AND warehouse_id = (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IST');
COMMIT;

SELECT pg_sleep_until(:'t0'::timestamptz + interval '3 s') \g /dev/null
\echo '[A t=3.0] result: 100 - 10 - 5 should be 85'
SELECT s.on_hand AS on_hand_after_phase_1
FROM erp.stock s JOIN erp.item i USING (item_id) JOIN erp.warehouse w USING (warehouse_id)
WHERE i.item_code = 'P-CH-003' AND w.code = 'IST';

-- ---------------------------------------------------------------- phase 2
SELECT pg_sleep_until(:'t0'::timestamptz + interval '4 s') \g /dev/null
\echo '[A t=4.0] phase 2 (fix 1, SELECT ... FOR UPDATE): reset to 100, lock and read'
UPDATE erp.stock SET on_hand = 100
WHERE item_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003')
  AND warehouse_id = (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IST');
BEGIN;
SELECT s.on_hand AS a_on_hand
FROM erp.stock s JOIN erp.item i USING (item_id) JOIN erp.warehouse w USING (warehouse_id)
WHERE i.item_code = 'P-CH-003' AND w.code = 'IST'
FOR UPDATE OF s \gset
\echo '[A] read on_hand =' :a_on_hand '(row locked)'

SELECT pg_sleep_until(:'t0'::timestamptz + interval '5.5 s') \g /dev/null
\echo '[A t=5.5] write back old - 10 and commit (B is waiting for the row lock)'
UPDATE erp.stock SET on_hand = :a_on_hand - 10
WHERE item_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003')
  AND warehouse_id = (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IST');
COMMIT;

SELECT pg_sleep_until(:'t0'::timestamptz + interval '7 s') \g /dev/null
\echo '[A t=7.0] result after phase 2'
SELECT s.on_hand AS on_hand_after_phase_2
FROM erp.stock s JOIN erp.item i USING (item_id) JOIN erp.warehouse w USING (warehouse_id)
WHERE i.item_code = 'P-CH-003' AND w.code = 'IST';

-- ---------------------------------------------------------------- phase 3
SELECT pg_sleep_until(:'t0'::timestamptz + interval '8 s') \g /dev/null
\echo '[A t=8.0] phase 3 (fix 2, atomic UPDATE ... WHERE): reset to 100, take 10'
UPDATE erp.stock SET on_hand = 100
WHERE item_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003')
  AND warehouse_id = (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IST');
BEGIN;
UPDATE erp.stock SET on_hand = on_hand - 10
WHERE item_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003')
  AND warehouse_id = (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IST')
  AND on_hand - 10 >= reserved
RETURNING on_hand;

SELECT pg_sleep_until(:'t0'::timestamptz + interval '9.5 s') \g /dev/null
\echo '[A t=9.5] commit (B is waiting for the row lock)'
COMMIT;

SELECT pg_sleep_until(:'t0'::timestamptz + interval '11 s') \g /dev/null
\echo '[A t=11.0] try to take 95 more: only 85 left, the condition fails'
UPDATE erp.stock SET on_hand = on_hand - 95
WHERE item_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003')
  AND warehouse_id = (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IST')
  AND on_hand - 95 >= reserved
RETURNING on_hand;
SELECT s.on_hand AS on_hand_after_phase_3
FROM erp.stock s JOIN erp.item i USING (item_id) JOIN erp.warehouse w USING (warehouse_id)
WHERE i.item_code = 'P-CH-003' AND w.code = 'IST';

\echo '[A cleanup] on_hand back to the ledger sum (BR6)'
UPDATE erp.stock s SET on_hand = (SELECT coalesce(sum(m.quantity), 0) FROM erp.stock_movement m
                                  WHERE m.item_id = s.item_id AND m.warehouse_id = s.warehouse_id)
WHERE item_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003')
  AND warehouse_id = (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IST')
RETURNING on_hand;
