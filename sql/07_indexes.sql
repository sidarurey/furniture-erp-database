-- =====================================================================
-- 07_indexes.sql — indexes and EXPLAIN (ANALYZE, BUFFERS) experiments
-- Scenario S1 Furniture ERP · schema erp · Final, Part F
--
-- Part 1 (always, also in build.sh): creates the indexes.
-- Part 2 (only when the performance data is loaded): the experiments.
--   ./build.sh cmpe351_perf
--   psql -X -v ON_ERROR_STOP=1 -d cmpe351_perf -f perf/generate_perf_data.sql
--   psql -X -v ON_ERROR_STOP=1 -d cmpe351_perf -f sql/07_indexes.sql
-- In build.sh the large table has only ~4,500 rows, so Part 2 is skipped.
-- The real output of Part 2 is saved in perf/explain_results.txt and
-- discussed in the report; the short analysis is in the comments below.
--
-- The large table is erp.stock_movement (the stock ledger, 304,469 rows
-- with the performance data: 36 MB, ~4,000 pages). PostgreSQL already has
-- an index for every PRIMARY KEY and UNIQUE constraint, but NOT for
-- foreign keys, so the joins and filters below scanned the whole ledger.
-- =====================================================================
SET client_min_messages = warning;
SET search_path = erp, public;

-- ---------------------------------------------------------------------
-- Part 1. The indexes
-- ---------------------------------------------------------------------

-- (1) Composite index — the history of one item in one warehouse
--     (Q19, the running balance; also every ledger check of BR6 that
--     groups by item and warehouse).
--     Column order: the two equality columns first (item_id, then
--     warehouse_id), then the range/sort column moved_at. With this order
--     the index finds the (item, warehouse) part of the tree directly and
--     returns its rows already sorted by time, so the window function
--     needs no big sort. (moved_at first would make every equality
--     lookup a scan of the whole time range.) item_id is first because
--     it is far more selective than warehouse_id (3 values) and because
--     the foreign key sm_stock_fk (item_id, warehouse_id) → stock is
--     then covered by the leading columns too.
DROP INDEX IF EXISTS erp.sm_item_wh_time_idx;
CREATE INDEX sm_item_wh_time_idx
    ON erp.stock_movement (item_id, warehouse_id, moved_at);

-- (2) Foreign-key index — stock_movement.sales_order_id → sales_order.
--     Used by the join "the shipments of a customer's orders" and by the
--     FK check when a sales order is deleted (BR10: without the index
--     every DELETE on sales_order scans the whole ledger).
DROP INDEX IF EXISTS erp.sm_sales_order_idx;
CREATE INDEX sm_sales_order_idx
    ON erp.stock_movement (sales_order_id);

--     The other foreign keys of the ledger and of the order lines, used
--     by joins of the procedures and the queries (same reason, not
--     measured separately):
DROP INDEX IF EXISTS erp.sm_work_order_idx;
CREATE INDEX sm_work_order_idx ON erp.stock_movement (work_order_id);
DROP INDEX IF EXISTS erp.so_customer_idx;
CREATE INDEX so_customer_idx   ON erp.sales_order (customer_id);
DROP INDEX IF EXISTS erp.sol_product_idx;
CREATE INDEX sol_product_idx   ON erp.sales_order_line (product_id);
DROP INDEX IF EXISTS erp.pay_invoice_idx;
CREATE INDEX pay_invoice_idx   ON erp.payment (invoice_id);

-- (3) Partial index — production consumption (Q18, ABC analysis; Q9).
--     Only PRODUCTION_OUT rows (1,711 of 304,469 = 0.6 %) are indexed, so
--     the index is tiny and stays in memory; the rows of all other
--     movement types are never written to it. INCLUDE (item_id, quantity)
--     lets the query be answered by an index-only scan.
DROP INDEX IF EXISTS erp.sm_production_out_idx;
CREATE INDEX sm_production_out_idx
    ON erp.stock_movement (moved_at) INCLUDE (item_id, quantity)
    WHERE movement_type = 'PRODUCTION_OUT';

-- (4) Expression index — the daily ledger report: "all movements of one
--     calendar day in Istanbul". The query filters on the local date, an
--     expression; a plain index on moved_at cannot be used for it.
--     timezone('Europe/Istanbul', timestamptz) is IMMUTABLE, so it may be
--     indexed (the time zone is a constant, not the session setting).
DROP INDEX IF EXISTS erp.sm_local_day_idx;
CREATE INDEX sm_local_day_idx
    ON erp.stock_movement (((moved_at AT TIME ZONE 'Europe/Istanbul')::date));

-- (5) Expression index on lower(email) — customer lookup by e-mail,
--     case-insensitive (the sales clerk types the address as the customer
--     wrote it). Used in experiment 5 as the index PostgreSQL does NOT use.
DROP INDEX IF EXISTS erp.customer_lower_email_idx;
CREATE INDEX customer_lower_email_idx
    ON erp.customer (lower(email));

-- ---------------------------------------------------------------------
-- Part 2. The experiments (only with the performance data)
-- ---------------------------------------------------------------------
SELECT count(*) >= 300000 AS perf_loaded FROM erp.stock_movement \gset
\if :perf_loaded

-- ANALYZE first, so the planner works with fresh statistics (row counts,
-- most common values of movement_type, histograms of moved_at, and the
-- statistics of the expression indexes).
ANALYZE;

\pset pager off
\echo
\echo '=== ANALYZE done; all measurements below use fresh statistics ==='
-- warm the cache once, so "before" and "after" both read from shared buffers
SELECT count(*) AS warmup_rows FROM erp.stock_movement;

-- =====================================================================
-- Experiment 1 — composite index (Q19: history of M-002 in IST, 51 rows)
-- "Before" runs inside a transaction that drops the index; ROLLBACK brings
-- the index back (DROP INDEX is transactional in PostgreSQL).
-- =====================================================================
\echo
\echo '=== Experiment 1 BEFORE (no sm_item_wh_time_idx) ==='
BEGIN;
DROP INDEX erp.sm_item_wh_time_idx;
EXPLAIN (ANALYZE, BUFFERS)
SELECT m.moved_at, m.movement_type, m.quantity,
       sum(m.quantity) OVER (ORDER BY m.moved_at, m.movement_id) AS running_balance
FROM erp.stock_movement m
JOIN erp.item i      ON i.item_id = m.item_id
JOIN erp.warehouse w ON w.warehouse_id = m.warehouse_id
WHERE i.item_code = 'M-002' AND w.code = 'IST'
ORDER BY m.moved_at, m.movement_id;
ROLLBACK;

\echo '=== Experiment 1 AFTER (sm_item_wh_time_idx) ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT m.moved_at, m.movement_type, m.quantity,
       sum(m.quantity) OVER (ORDER BY m.moved_at, m.movement_id) AS running_balance
FROM erp.stock_movement m
JOIN erp.item i      ON i.item_id = m.item_id
JOIN erp.warehouse w ON w.warehouse_id = m.warehouse_id
WHERE i.item_code = 'M-002' AND w.code = 'IST'
ORDER BY m.moved_at, m.movement_id;

-- Result (perf/explain_results.txt): 8.57 ms -> 0.07 ms, buffers 4,861 -> 44.
-- Before: Parallel Seq Scan of all 304,469 ledger rows (4,671 pages) in 3
--   processes, hash joins with item and warehouse, 304,418 rows removed
--   only to keep 51, then a sort.
-- After: nested loop; for the one (item, warehouse) pair a Bitmap Index
--   Scan on sm_item_wh_time_idx finds the 51 row addresses, the Bitmap
--   Heap Scan reads only those 39 heap pages. The planner chose a bitmap
--   scan, not a plain index scan, because it estimated 1,238 rows (the
--   average per item and warehouse, the perf data moves other items); for
--   that many rows reading pages in physical order is cheaper. The final
--   sort of 51 rows costs nothing. No parallel workers are needed any more.

-- =====================================================================
-- Experiment 2 — foreign-key index (shipments of customer C-011's orders)
-- =====================================================================
\echo
\echo '=== Experiment 2 BEFORE (no sm_sales_order_idx) ==='
BEGIN;
DROP INDEX erp.sm_sales_order_idx;
EXPLAIN (ANALYZE, BUFFERS)
SELECT o.order_no, i.item_code, -m.quantity AS shipped_qty, m.moved_at
FROM erp.customer c
JOIN erp.sales_order o    ON o.customer_id = c.customer_id
JOIN erp.stock_movement m ON m.sales_order_id = o.order_id
JOIN erp.item i           ON i.item_id = m.item_id
WHERE c.customer_no = 'C-011'
ORDER BY m.moved_at;
ROLLBACK;

\echo '=== Experiment 2 AFTER (sm_sales_order_idx) ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT o.order_no, i.item_code, -m.quantity AS shipped_qty, m.moved_at
FROM erp.customer c
JOIN erp.sales_order o    ON o.customer_id = c.customer_id
JOIN erp.stock_movement m ON m.sales_order_id = o.order_id
JOIN erp.item i           ON i.item_id = m.item_id
WHERE c.customer_no = 'C-011'
ORDER BY m.moved_at;

-- Result: 9.30 ms -> 0.20 ms, buffers 4,813 -> 189.
-- Before: the join stock_movement.sales_order_id = order_id had no index,
--   so it became a Hash Join over a Parallel Seq Scan of the whole ledger
--   (the 23 orders of C-011 are the small, hashed side).
-- After: the join method changes to a Merge Join: the index returns the
--   ledger rows in sales_order_id order, the 23 orders are sorted by id,
--   and the merge stops as soon as the last order of C-011 is passed
--   (it read 1,224 index entries instead of 304,469 rows).

-- =====================================================================
-- Experiment 3 — partial index (Q18: production consumption in 2026)
-- =====================================================================
\echo
\echo '=== Experiment 3 BEFORE (no sm_production_out_idx) ==='
BEGIN;
DROP INDEX erp.sm_production_out_idx;
EXPLAIN (ANALYZE, BUFFERS)
SELECT m.item_id, -sum(m.quantity) AS consumed_qty
FROM erp.stock_movement m
WHERE m.movement_type = 'PRODUCTION_OUT'
  AND m.moved_at >= TIMESTAMPTZ '2026-01-01 00:00+03'
  AND m.moved_at <  TIMESTAMPTZ '2027-01-01 00:00+03'
GROUP BY m.item_id;
ROLLBACK;

\echo '=== Experiment 3 AFTER (sm_production_out_idx) ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT m.item_id, -sum(m.quantity) AS consumed_qty
FROM erp.stock_movement m
WHERE m.movement_type = 'PRODUCTION_OUT'
  AND m.moved_at >= TIMESTAMPTZ '2026-01-01 00:00+03'
  AND m.moved_at <  TIMESTAMPTZ '2027-01-01 00:00+03'
GROUP BY m.item_id;

-- Result: 7.79 ms -> 0.26 ms, buffers 4,743 -> 12.
-- Before: Parallel Seq Scan with a filter on type and date: 302,758 rows
--   read and thrown away to keep 1,711; then sort + group aggregate.
-- After: Index Only Scan on the partial index — the index holds only the
--   1,711 PRODUCTION_OUT rows and, thanks to INCLUDE, the item and the
--   quantity, so the heap is not read (Heap Fetches: 12, pages changed
--   after the last VACUUM). The planner can use the index because the
--   query's WHERE movement_type = 'PRODUCTION_OUT' implies the index
--   predicate. Grouping becomes a HashAggregate (no sort needed).

-- =====================================================================
-- Experiment 4 — expression index (all movements of 15 June 2026)
-- =====================================================================
\echo
\echo '=== Experiment 4 BEFORE (no sm_local_day_idx) ==='
BEGIN;
DROP INDEX erp.sm_local_day_idx;
EXPLAIN (ANALYZE, BUFFERS)
SELECT m.movement_type, count(*) AS movements, sum(abs(m.quantity)) AS units
FROM erp.stock_movement m
WHERE (m.moved_at AT TIME ZONE 'Europe/Istanbul')::date = DATE '2026-06-15'
GROUP BY m.movement_type;
ROLLBACK;

\echo '=== Experiment 4 AFTER (sm_local_day_idx) ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT m.movement_type, count(*) AS movements, sum(abs(m.quantity)) AS units
FROM erp.stock_movement m
WHERE (m.moved_at AT TIME ZONE 'Europe/Istanbul')::date = DATE '2026-06-15'
GROUP BY m.movement_type;

-- Result: 23.85 ms -> 0.24 ms, buffers 4,745 -> 231.
-- Before: the date expression is computed for every one of the 304,469
--   rows (that is why this scan is slower than the others: a time-zone
--   conversion per row), 899 rows kept.
-- After: Bitmap Index Scan on sm_local_day_idx (4 index pages) and a
--   Bitmap Heap Scan of 227 heap pages. The index is used only because
--   the WHERE clause contains exactly the indexed expression; a plain
--   index on moved_at would not match it. ANALYZE also collected
--   statistics for the expression, so the estimate (816) is close to the
--   real 899 rows.

-- =====================================================================
-- Experiment 5 — indexes PostgreSQL does NOT use
-- =====================================================================
\echo
\echo '=== Experiment 5a: lower(email) on customer — index exists, not used (table size) ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT customer_no, name FROM erp.customer
WHERE lower(email) = 'info@kadikoykahve.com.tr';

\echo '=== Experiment 5a with enable_seqscan = off (only to show the cost the planner rejected) ==='
SET enable_seqscan = off;
EXPLAIN
SELECT customer_no, name FROM erp.customer
WHERE lower(email) = 'info@kadikoykahve.com.tr';
RESET enable_seqscan;

\echo
\echo '=== Experiment 5b: sm_local_day_idx exists, not used for 11 months of days (selectivity) ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*), sum(m.quantity)
FROM erp.stock_movement m
WHERE (m.moved_at AT TIME ZONE 'Europe/Istanbul')::date BETWEEN DATE '2026-01-01' AND DATE '2026-11-30';

\echo '=== Experiment 5b with enable_seqscan = off (only to show the cost the planner rejected) ==='
SET enable_seqscan = off;
EXPLAIN
SELECT count(*), sum(m.quantity)
FROM erp.stock_movement m
WHERE (m.moved_at AT TIME ZONE 'Europe/Istanbul')::date BETWEEN DATE '2026-01-01' AND DATE '2026-11-30';
RESET enable_seqscan;

-- Result 5a (table size): customer has 67 rows in 2 pages (16 kB). A
--   Seq Scan reads the 2 pages and checks 67 rows: cost 3.00. The index
--   scan would read the index root/leaf and then the heap page: cost 8.16
--   (enable_seqscan = off shows it). For a table that fits in a page or
--   two, an index never pays off; the index is kept for the day the
--   customer list grows (thousands of B2C customers), when the planner
--   will switch to it on its own.
-- Result 5b (selectivity): the range Jan 1 – Nov 30 matches 279,491 of
--   304,469 rows (92 %). Through the index PostgreSQL would read the
--   index and still visit every heap page (estimated cost 13,012); the
--   sequential scan reads every page once, in order, without the index
--   (cost 9,423, 45 ms). Above a few percent of the rows a seq scan wins;
--   the planner knows the 92 % from the statistics of the expression
--   index (histogram of the local date), which is why ANALYZE matters.

\endif
