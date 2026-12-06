-- =====================================================================
-- perf/generate_perf_data.sql — performance data for the index
-- experiments of Part F (sql/07_indexes.sql)
--
-- NOT part of build.sh. Load it after a full build:
--   ./build.sh cmpe351_perf
--   psql -X -v ON_ERROR_STOP=1 -d cmpe351_perf -f perf/generate_perf_data.sql
--
-- What it adds: 300,000 extra rows in the large table erp.stock_movement
-- (the ledger), i.e. 75,000 round-trip transfers of 4 rows each:
--
--   transfer 1  IST -> B :  TRANSFER_IN  at B   (+q)
--                            TRANSFER_OUT at IST (-q)
--   transfer 2  B -> IST :  TRANSFER_IN  at IST (+q)
--                            TRANSFER_OUT at B   (-q)
--
-- B is IZM or ANK, q is 1..5 units, the date is a working-day time in
-- 2026. Every round trip is net zero for both warehouses, so the rows go
-- through the normal ledger trigger (trg_stock_movement_apply: BR1 checked
-- for every row) and still stock = SUM(ledger) (BR6) at the end, and the
-- results of the normal queries about stock levels do not change.
-- Only products and materials that have at least 10 units available in IST
-- are moved, so the IST balance never drops below the reserved quantity.
--
-- Deterministic: setseed(0.351) and transfer_ref = md5('perf-…')::uuid,
-- so two runs on two fresh builds produce the same rows.
-- Runtime: about 30–60 s (one trigger call per row).
-- =====================================================================
\set ON_ERROR_STOP on
SET search_path = erp, public;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM erp.stock_movement WHERE note = 'perf data') THEN
        RAISE EXCEPTION 'performance data is already loaded (rows with note = ''perf data'' exist); rebuild the database first';
    END IF;
END $$;

\timing on
BEGIN;

SELECT setseed(0.351);

-- the round trips: trip number, item, the other warehouse, quantity, time
CREATE TEMP TABLE perf_trip ON COMMIT DROP AS
WITH src AS (                               -- candidate items, numbered 0..n-1
    SELECT row_number() OVER (ORDER BY s.item_id) - 1 AS k, s.item_id
    FROM erp.stock s
    JOIN erp.warehouse w ON w.warehouse_id = s.warehouse_id
    WHERE w.code = 'IST' AND s.on_hand - s.reserved >= 10
), r AS (                                   -- the random numbers, drawn once per trip
    SELECT t.trip, random() AS r_item, random() AS r_wh, random() AS r_q,
           random() AS r_day, random() AS r_min
    FROM generate_series(1, 75000) AS t(trip)
    ORDER BY t.trip
)
SELECT r.trip,
       src.item_id,
       ist.warehouse_id                                         AS ist_id,
       CASE WHEN r.r_wh < 0.6 THEN izm.warehouse_id
            ELSE ank.warehouse_id END                           AS other_id,
       (1 + floor(r.r_q * 5))::numeric                          AS q,
       TIMESTAMPTZ '2026-01-02 08:00+03'
         + floor(r.r_day * 363) * INTERVAL '1 day'
         + floor(r.r_min * 600) * INTERVAL '1 minute'           AS t0
FROM r
JOIN src ON src.k = floor(r.r_item * (SELECT count(*) FROM src))
CROSS JOIN (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IST') ist
CROSS JOIN (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IZM') izm
CROSS JOIN (SELECT warehouse_id FROM erp.warehouse WHERE code = 'ANK') ank;

-- 4 rows per trip, inserted trip by trip (AFTER ROW triggers fire in this order)
INSERT INTO erp.stock_movement
       (item_id, warehouse_id, movement_type, quantity, moved_at, created_by, transfer_ref, note)
SELECT p.item_id, v.warehouse_id, v.movement_type, v.qty, v.moved_at, 'perf_generator', v.ref, 'perf data'
FROM perf_trip p
CROSS JOIN LATERAL (VALUES
    (1, p.other_id, 'TRANSFER_IN'::erp.movement_type,   p.q, p.t0,                         md5('perf-out-' || p.trip)::uuid),
    (2, p.ist_id,   'TRANSFER_OUT'::erp.movement_type, -p.q, p.t0,                         md5('perf-out-' || p.trip)::uuid),
    (3, p.ist_id,   'TRANSFER_IN'::erp.movement_type,   p.q, p.t0 + INTERVAL '3 hours',    md5('perf-back-' || p.trip)::uuid),
    (4, p.other_id, 'TRANSFER_OUT'::erp.movement_type, -p.q, p.t0 + INTERVAL '3 hours',    md5('perf-back-' || p.trip)::uuid)
) AS v(leg, warehouse_id, movement_type, qty, moved_at, ref)
ORDER BY p.trip, v.leg;

COMMIT;
\timing off

-- the stock table got one UPDATE per row: clean it up and refresh statistics
VACUUM ANALYZE erp.stock;
VACUUM ANALYZE erp.stock_movement;

-- checks: row count, and stock = ledger still holds (BR6)
SELECT count(*) AS perf_rows FROM erp.stock_movement WHERE note = 'perf data';
SELECT count(*) AS all_movements FROM erp.stock_movement;
SELECT CASE WHEN count(*) = 0 THEN 'PASS stock = SUM(ledger) for every stock row'
            ELSE 'FAIL ' || count(*) || ' stock rows differ from the ledger' END AS br6_check
FROM erp.stock s
LEFT JOIN (SELECT item_id, warehouse_id, sum(quantity) AS q
           FROM erp.stock_movement GROUP BY 1, 2) m USING (item_id, warehouse_id)
WHERE s.on_hand <> coalesce(m.q, 0);
