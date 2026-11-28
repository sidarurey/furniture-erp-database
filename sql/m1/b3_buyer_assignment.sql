-- =====================================================================
-- CMPE351 Project 03 · Scenario S1 Furniture ERP · Milestone 1
-- Part B3 — A 3NF-but-not-BCNF case: buyer_assignment(material_code, supplier_no, buyer_id)
--
--   "for a given material and supplier there is exactly one buyer,
--    and each buyer works with exactly one supplier"
--
-- Run:  psql -v ON_ERROR_STOP=1 -d <empty db> -f sql/m1/b3_buyer_assignment.sql
-- Uses the scratch schema erp_m1 and drops it at the end. Prints PASS/FAIL.
-- =====================================================================
\set ON_ERROR_STOP on
\pset pager off
SET client_min_messages = warning;

DROP SCHEMA IF EXISTS erp_m1 CASCADE;
CREATE SCHEMA erp_m1;
SET search_path = erp_m1;
\ir nf_tools.sql

-- ---------------------------------------------------------------------
-- 1. FDs and candidate keys
-- ---------------------------------------------------------------------
INSERT INTO fd VALUES
 (1, '{material_code,supplier_no}', '{buyer_id}'),   -- one buyer per (material, supplier)
 (2, '{buyer_id}',                  '{supplier_no}'); -- a buyer works with one supplier

INSERT INTO rel_attr VALUES
 ('buyer_assignment','material_code',1),
 ('buyer_assignment','supplier_no',2),
 ('buyer_assignment','buyer_id',3);

\echo
\echo '=== 1. Closures ==='
SELECT x AS "X", closure(x) AS "X+",
       closure(x) @> '{material_code,supplier_no,buyer_id}' AS is_superkey
FROM (VALUES ('{material_code}'::text[]), ('{supplier_no}'), ('{buyer_id}'),
             ('{material_code,supplier_no}'), ('{material_code,buyer_id}'),
             ('{supplier_no,buyer_id}')) v(x);

\echo '=== 1. Candidate keys ==='
SELECT candidate_key FROM candidate_keys('buyer_assignment');

\echo '=== 1. 3NF test (no violations expected) and BCNF test (buyer_id -> supplier_no expected) ==='
SELECT '3NF' AS normal_form, count(*) AS violations,
       CASE WHEN count(*) = 0 THEN 'PASS: in 3NF' ELSE 'FAIL' END AS result
FROM third_nf_violations('buyer_assignment')
UNION ALL
SELECT 'BCNF', count(*),
       CASE WHEN count(*) > 0 THEN 'PASS: NOT in BCNF (as expected)' ELSE 'FAIL' END
FROM bcnf_violations('buyer_assignment');

SELECT determinant, determines AS "determines (not a superkey!)"
FROM bcnf_violations('buyer_assignment');

-- ---------------------------------------------------------------------
-- 2. The 3NF table with sample data and its anomalies
-- ---------------------------------------------------------------------
CREATE TABLE buyer_assignment (
    material_code text,
    supplier_no   text,
    buyer_id      text NOT NULL,
    PRIMARY KEY (material_code, supplier_no),   -- key {material, supplier}
    UNIQUE (material_code, buyer_id)            -- key {material, buyer}
);
INSERT INTO buyer_assignment VALUES
 ('M-001 Oak board 18mm',     'SUP-01 Kaya Kereste',  'B-01 Hakan'),
 ('M-002 Walnut veneer',      'SUP-01 Kaya Kereste',  'B-01 Hakan'),
 ('M-014 Beech dowel 8mm',    'SUP-01 Kaya Kereste',  'B-02 Seda'),
 ('M-001 Oak board 18mm',     'SUP-04 Anadolu Orman', 'B-03 Murat'),
 ('M-014 Beech dowel 8mm',    'SUP-04 Anadolu Orman', 'B-03 Murat'),
 ('M-030 Wood screw 4x40',    'SUP-07 Bağlantı Metal','B-04 Deniz'),
 ('M-031 Hinge 35mm',         'SUP-07 Bağlantı Metal','B-04 Deniz');

\echo '=== 2. buyer_assignment (3NF, not BCNF) ==='
TABLE buyer_assignment ORDER BY supplier_no, buyer_id, material_code;

\echo '=== 2. Redundancy: the fact "buyer works with supplier" is stored once per material ==='
SELECT buyer_id, supplier_no, count(*) AS times_stored
FROM buyer_assignment GROUP BY buyer_id, supplier_no ORDER BY buyer_id;

\echo '=== 2. The 3NF table cannot stop a buyer from getting a second supplier (violates FD2) ==='
BEGIN;
INSERT INTO buyer_assignment VALUES ('M-031 Hinge 35mm', 'SUP-01 Kaya Kereste', 'B-03 Murat');
SELECT 'FD2 buyer_id -> supplier_no can be broken in the 3NF table' AS check_name,
       CASE WHEN EXISTS (SELECT 1 FROM buyer_assignment GROUP BY buyer_id
                         HAVING count(DISTINCT supplier_no) > 1)
            THEN 'PASS (anomaly shown: B-03 now has two suppliers)' ELSE 'FAIL' END AS result;
ROLLBACK;

-- ---------------------------------------------------------------------
-- 3. BCNF decomposition on the violating FD  buyer_id -> supplier_no
--    R1 = buyer(buyer_id, supplier_no)            key buyer_id
--    R2 = buyer_material(material_code, buyer_id) key (material_code, buyer_id)
-- ---------------------------------------------------------------------
CREATE TABLE buyer AS
SELECT DISTINCT buyer_id, supplier_no FROM buyer_assignment;
ALTER TABLE buyer ADD PRIMARY KEY (buyer_id);

CREATE TABLE buyer_material AS
SELECT material_code, buyer_id FROM buyer_assignment;
ALTER TABLE buyer_material ADD PRIMARY KEY (material_code, buyer_id),
  ADD FOREIGN KEY (buyer_id) REFERENCES buyer;

INSERT INTO rel_attr VALUES
 ('buyer','buyer_id',1),('buyer','supplier_no',2),
 ('buyer_material','material_code',1),('buyer_material','buyer_id',2);

\echo '=== 3. BCNF test of the fragments ==='
SELECT rel AS relation,
       (SELECT array_agg(candidate_key) FROM candidate_keys(rel)) AS candidate_keys,
       (SELECT count(*) FROM bcnf_violations(rel)) AS violations,
       CASE WHEN (SELECT count(*) FROM bcnf_violations(rel)) = 0 THEN 'PASS' ELSE 'FAIL' END AS bcnf
FROM (VALUES ('buyer'), ('buyer_material')) r(rel);

\echo '=== 3. Lossless join (EXCEPT ALL in both directions) ==='
SELECT 'original EXCEPT ALL rejoined' AS check_name, count(*) AS rows,
       CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS result
FROM (SELECT material_code, supplier_no, buyer_id FROM buyer_assignment
      EXCEPT ALL
      SELECT bm.material_code, b.supplier_no, bm.buyer_id
      FROM buyer_material bm JOIN buyer b USING (buyer_id)) d
UNION ALL
SELECT 'rejoined EXCEPT ALL original', count(*),
       CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (SELECT bm.material_code, b.supplier_no, bm.buyer_id
      FROM buyer_material bm JOIN buyer b USING (buyer_id)
      EXCEPT ALL
      SELECT material_code, supplier_no, buyer_id FROM buyer_assignment) d;

\echo '=== 3. Dependency preservation: FD1 {material_code, supplier_no} -> buyer_id fits in no fragment ==='
SELECT fd_no, lhs, rhs,
       COALESCE((SELECT string_agg(rel, ', ') FROM (
           SELECT rel FROM rel_attr WHERE rel IN ('buyer','buyer_material')
           GROUP BY rel HAVING array_agg(attr) @> (lhs || rhs)) z), '-- none --') AS enforced_in
FROM fd ORDER BY fd_no;

\echo '=== 3. Consequence: the BCNF tables accept a row that breaks FD1 ==='
BEGIN;
-- Seda (B-02) also works with SUP-01; give her M-001, which Hakan (B-01) already buys from SUP-01
INSERT INTO buyer_material VALUES ('M-001 Oak board 18mm', 'B-02 Seda');
SELECT 'FD1 broken after join (M-001, SUP-01) has two buyers' AS check_name,
       CASE WHEN EXISTS (SELECT 1 FROM buyer_material bm JOIN buyer b USING (buyer_id)
                         GROUP BY bm.material_code, b.supplier_no HAVING count(*) > 1)
            THEN 'PASS (anomaly shown)' ELSE 'FAIL' END AS result;
ROLLBACK;

-- ---------------------------------------------------------------------
-- 4. What we do about it: keep BCNF for the buyer facts and enforce FD1
--    declaratively by carrying supplier_no into buyer_material, guarded by a
--    composite FK to buyer(buyer_id, supplier_no). The copy can never
--    disagree with buyer (FK + ON UPDATE CASCADE), and FD1 becomes a plain
--    UNIQUE (material_code, supplier_no).
-- ---------------------------------------------------------------------
ALTER TABLE buyer ADD UNIQUE (buyer_id, supplier_no);
CREATE TABLE buyer_material_v2 (
    material_code text NOT NULL,
    buyer_id      text NOT NULL,
    supplier_no   text NOT NULL,
    PRIMARY KEY (material_code, buyer_id),
    UNIQUE (material_code, supplier_no),                  -- FD1
    FOREIGN KEY (buyer_id, supplier_no)
        REFERENCES buyer (buyer_id, supplier_no) ON UPDATE CASCADE   -- FD2 stays in buyer
);
INSERT INTO buyer_material_v2
SELECT bm.material_code, bm.buyer_id, b.supplier_no
FROM buyer_material bm JOIN buyer b USING (buyer_id);

\echo '=== 4. Enforcement tests ==='
SET client_min_messages = notice;
DO $$
BEGIN
    -- FD1: second buyer for (M-001, SUP-01) must be rejected
    BEGIN
        INSERT INTO erp_m1.buyer_material_v2 VALUES ('M-001 Oak board 18mm', 'B-02 Seda', 'SUP-01 Kaya Kereste');
        RAISE NOTICE 'FAIL: FD1 violation accepted';
    EXCEPTION WHEN unique_violation THEN
        RAISE NOTICE 'PASS: FD1 enforced (%).', SQLERRM;
    END;
    -- FD2: a row claiming that B-03 buys from SUP-01 must be rejected
    BEGIN
        INSERT INTO erp_m1.buyer_material_v2 VALUES ('M-031 Hinge 35mm', 'B-03 Murat', 'SUP-01 Kaya Kereste');
        RAISE NOTICE 'FAIL: FD2 violation accepted';
    EXCEPTION WHEN foreign_key_violation THEN
        RAISE NOTICE 'PASS: FD2 enforced (%).', SQLERRM;
    END;
    -- valid operation: a new material for Seda with her supplier
    INSERT INTO erp_m1.buyer_material_v2 VALUES ('M-040 Pine slat', 'B-02 Seda', 'SUP-01 Kaya Kereste');
    RAISE NOTICE 'PASS: valid assignment accepted.';
    -- moving a buyer to another supplier is ONE update in buyer; the copies follow (cascade)
    UPDATE erp_m1.buyer SET supplier_no = 'SUP-04 Anadolu Orman' WHERE buyer_id = 'B-04 Deniz';
    IF (SELECT bool_and(supplier_no = 'SUP-04 Anadolu Orman') FROM erp_m1.buyer_material_v2
        WHERE buyer_id = 'B-04 Deniz') THEN
        RAISE NOTICE 'PASS: supplier change of B-04 cascaded to all of the buyer''s materials.';
    ELSE
        RAISE NOTICE 'FAIL: copies out of sync';
    END IF;
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'rollback test changes';
EXCEPTION WHEN SQLSTATE 'P0001' THEN
    NULL;   -- all test changes are undone
END $$;

SET client_min_messages = warning;
DROP SCHEMA erp_m1 CASCADE;
\echo 'B3 done.'
