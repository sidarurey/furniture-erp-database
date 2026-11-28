-- =====================================================================
-- CMPE351 Project 03 · Scenario S1 Furniture ERP · Milestone 1
-- Part B2 — Normalizing the legacy export  legacy_sales
--
-- Run:  psql -v ON_ERROR_STOP=1 -d <empty db> -f sql/m1/b2_legacy_sales.sql
--
-- Uses the scratch schema erp_m1 (NOT the project schema erp).
-- What the script does:
--   0. loads a sample of the old spreadsheet (legacy_sales)
--   1. shows the 1NF violation (customer_phones) and fixes it
--   2. computes attribute closures and ALL candidate keys from the FDs
--   3. checks that the FDs hold on the data, decomposes 2NF -> 3NF -> BCNF
--      and tests every final relation for BCNF (closure of every subset)
--   4. lossless join: EXCEPT ALL in both directions = 0 rows
--      dependency preservation: every FD fits inside one relation
-- Every check prints PASS or FAIL.
-- =====================================================================
\set ON_ERROR_STOP on
\pset pager off
SET client_min_messages = warning;

DROP SCHEMA IF EXISTS erp_m1 CASCADE;
CREATE SCHEMA erp_m1;
SET search_path = erp_m1;

-- ---------------------------------------------------------------------
-- 0. The legacy spreadsheet (one row per order and product)
-- ---------------------------------------------------------------------
CREATE TABLE legacy_sales (
    order_no        text,
    order_date      date,
    customer_no     text,
    customer_name   text,
    customer_city   text,
    customer_phones text,          -- e.g. '0212 555 10 10, 0532 555 20 20'  (NOT atomic)
    rep_id          text,
    rep_name        text,
    product_code    text,
    product_name    text,
    list_price      numeric(10,2), -- product's list price when the row was exported
    unit_price      numeric(10,2), -- price actually charged on this order line
    quantity        integer,
    warehouse_code  text,
    warehouse_city  text
);

INSERT INTO legacy_sales VALUES
-- order 1001: Kadıköy Kafe (2 phones), rep Elif, from IST
('SO-1001','2025-03-04','C-017','Kadıköy Kafe Ltd.','Istanbul','0216 555 10 10, 0532 555 20 20','R-03','Elif Yıldız','P-CH-001','Oak Dining Chair',2450.00,2300.00,12,'IST','Istanbul'),
('SO-1001','2025-03-04','C-017','Kadıköy Kafe Ltd.','Istanbul','0216 555 10 10, 0532 555 20 20','R-03','Elif Yıldız','P-TB-004','Walnut Dining Table 180',11800.00,11800.00,3,'IST','Istanbul'),
-- order 1002: individual customer, 1 phone, rep Mert, from ANK
('SO-1002','2025-03-06','C-041','Ayşe Demir','Ankara','0505 444 33 22','R-07','Mert Kaya','P-CB-002','Two-Door Wardrobe',16900.00,16900.00,1,'ANK','Ankara'),
('SO-1002','2025-03-06','C-041','Ayşe Demir','Ankara','0505 444 33 22','R-07','Mert Kaya','P-CH-001','Oak Dining Chair',2450.00,2450.00,4,'ANK','Ankara'),
-- order 1003: Ege Otel (3 phones), rep Elif, from IZM
('SO-1003','2025-03-10','C-022','Ege Otel A.Ş.','Izmir','0232 777 00 01, 0232 777 00 02, 0544 210 10 10','R-03','Elif Yıldız','P-CH-007','Stackable Banquet Chair',1350.00,1200.00,80,'IZM','Izmir'),
('SO-1003','2025-03-10','C-022','Ege Otel A.Ş.','Izmir','0232 777 00 01, 0232 777 00 02, 0544 210 10 10','R-03','Elif Yıldız','P-TB-009','Round Banquet Table',6400.00,6100.00,10,'IZM','Izmir'),
-- order 1004: Kadıköy Kafe again, but from ANK and a different rep (FDs allow it)
('SO-1004','2025-04-02','C-017','Kadıköy Kafe Ltd.','Istanbul','0216 555 10 10, 0532 555 20 20','R-07','Mert Kaya','P-CH-007','Stackable Banquet Chair',1350.00,1350.00,20,'ANK','Ankara'),
-- order 1005: negotiated discount on P-TB-004 (unit 11500 < list 11800)
('SO-1005','2025-05-15','C-041','Ayşe Demir','Ankara','0505 444 33 22','R-07','Mert Kaya','P-TB-004','Walnut Dining Table 180',11800.00,11500.00,1,'ANK','Ankara'),
('SO-1005','2025-05-15','C-041','Ayşe Demir','Ankara','0505 444 33 22','R-07','Mert Kaya','P-SH-003','Bookshelf 5 Tier',4200.00,4200.00,2,'ANK','Ankara');

\echo
\echo '=== 0. legacy_sales sample ==='
SELECT order_no, customer_no, customer_phones, product_code, list_price, unit_price, quantity
FROM legacy_sales ORDER BY order_no, product_code;

-- ---------------------------------------------------------------------
-- 1. First normal form
-- ---------------------------------------------------------------------
\echo '=== 1. 1NF: customer_phones is not atomic (rows holding more than one phone) ==='
SELECT DISTINCT customer_no, customer_phones,
       cardinality(string_to_array(customer_phones, ', ')) AS phones_in_one_cell
FROM legacy_sales
WHERE customer_phones LIKE '%,%'
ORDER BY customer_no;

-- Fix: move the repeating group into its own relation (one row per phone).
-- R1 = legacy_sales without customer_phones; CUSTOMER_PHONE(customer_no, phone).
CREATE TABLE legacy_sales_1nf AS
SELECT order_no, order_date, customer_no, customer_name, customer_city,
       rep_id, rep_name, product_code, product_name, list_price,
       unit_price, quantity, warehouse_code, warehouse_city
FROM legacy_sales;

CREATE TABLE customer_phone AS
SELECT DISTINCT customer_no, trim(p) AS phone
FROM legacy_sales, regexp_split_to_table(customer_phones, ',') AS p;
ALTER TABLE customer_phone ADD PRIMARY KEY (customer_no, phone);

\echo '=== 1. customer_phone (1NF fix) ==='
TABLE customer_phone ORDER BY customer_no, phone;

-- ---------------------------------------------------------------------
-- 2. FDs, attribute closure, candidate keys
-- ---------------------------------------------------------------------
\ir nf_tools.sql

INSERT INTO fd VALUES
 (1, '{order_no}',              '{order_date,customer_no,rep_id,warehouse_code}'),
 (2, '{customer_no}',           '{customer_name,customer_city,customer_phones}'),
 (3, '{rep_id}',                '{rep_name}'),
 (4, '{product_code}',          '{product_name,list_price}'),
 (5, '{warehouse_code}',        '{warehouse_city}'),
 (6, '{order_no,product_code}', '{unit_price,quantity}');

-- attributes of the relation under analysis
INSERT INTO rel_attr
SELECT 'legacy_sales', a, p FROM unnest(ARRAY[
 'order_no','order_date','customer_no','customer_name','customer_city','customer_phones',
 'rep_id','rep_name','product_code','product_name','list_price','unit_price','quantity',
 'warehouse_code','warehouse_city']) WITH ORDINALITY AS t(a, p);

\echo '=== 2. Closures of single attributes and of the key candidate ==='
SELECT x AS "X", closure(x) AS "X+",
       closure(x) @> (SELECT array_agg(attr) FROM rel_attr WHERE rel='legacy_sales') AS is_superkey
FROM (VALUES (ARRAY['order_no']), (ARRAY['product_code']), (ARRAY['customer_no']),
             (ARRAY['order_no','product_code'])) v(x);

\echo '=== 2. All candidate keys of legacy_sales (minimal superkeys over all subsets) ==='
SELECT candidate_key FROM candidate_keys('legacy_sales');

\echo '=== 2. Prime attributes appear on no right-hand side -> must be in every key ==='
SELECT attr AS never_on_rhs
FROM rel_attr r WHERE rel = 'legacy_sales'
  AND NOT EXISTS (SELECT 1 FROM fd WHERE r.attr = ANY (fd.rhs))
ORDER BY pos;

-- ---------------------------------------------------------------------
-- 3. The FDs hold on the sample data (no LHS value maps to two RHS values)
-- ---------------------------------------------------------------------
\echo '=== 3. FDs hold on the data ==='
SELECT 'FD1 order_no -> order_date, customer_no, rep_id, warehouse_code' AS fd,
       CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS result FROM (
  SELECT order_no FROM legacy_sales GROUP BY order_no
  HAVING count(DISTINCT (order_date, customer_no, rep_id, warehouse_code)) > 1) x
UNION ALL
SELECT 'FD2 customer_no -> customer_name, customer_city, customer_phones',
       CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END FROM (
  SELECT customer_no FROM legacy_sales GROUP BY customer_no
  HAVING count(DISTINCT (customer_name, customer_city, customer_phones)) > 1) x
UNION ALL
SELECT 'FD3 rep_id -> rep_name',
       CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END FROM (
  SELECT rep_id FROM legacy_sales GROUP BY rep_id HAVING count(DISTINCT rep_name) > 1) x
UNION ALL
SELECT 'FD4 product_code -> product_name, list_price',
       CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END FROM (
  SELECT product_code FROM legacy_sales GROUP BY product_code
  HAVING count(DISTINCT (product_name, list_price)) > 1) x
UNION ALL
SELECT 'FD5 warehouse_code -> warehouse_city',
       CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END FROM (
  SELECT warehouse_code FROM legacy_sales GROUP BY warehouse_code
  HAVING count(DISTINCT warehouse_city) > 1) x
UNION ALL
SELECT 'FD6 order_no, product_code -> unit_price, quantity',
       CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END FROM (
  SELECT order_no, product_code FROM legacy_sales GROUP BY order_no, product_code
  HAVING count(DISTINCT (unit_price, quantity)) > 1) x;

-- ---------------------------------------------------------------------
-- 3a. 2NF: remove partial dependencies on the key {order_no, product_code}
--     FD1 (order_no -> ...) and FD4 (product_code -> ...) violate 2NF.
-- ---------------------------------------------------------------------
CREATE TABLE nf2_order AS                       -- key: order_no
SELECT DISTINCT order_no, order_date, customer_no, customer_name, customer_city,
       rep_id, rep_name, warehouse_code, warehouse_city
FROM legacy_sales_1nf;
ALTER TABLE nf2_order ADD PRIMARY KEY (order_no);

CREATE TABLE nf2_product AS                     -- key: product_code
SELECT DISTINCT product_code, product_name, list_price FROM legacy_sales_1nf;
ALTER TABLE nf2_product ADD PRIMARY KEY (product_code);

CREATE TABLE nf2_order_line AS                  -- key: (order_no, product_code)
SELECT order_no, product_code, unit_price, quantity FROM legacy_sales_1nf;
ALTER TABLE nf2_order_line ADD PRIMARY KEY (order_no, product_code);

-- ---------------------------------------------------------------------
-- 3b. 3NF: remove transitive dependencies inside nf2_order
--     order_no -> customer_no -> customer_name, customer_city   (FD2)
--     order_no -> rep_id -> rep_name                             (FD3)
--     order_no -> warehouse_code -> warehouse_city               (FD5)
-- ---------------------------------------------------------------------
CREATE TABLE customer AS
SELECT DISTINCT customer_no, customer_name, customer_city FROM nf2_order;
ALTER TABLE customer ADD PRIMARY KEY (customer_no);

CREATE TABLE sales_rep AS
SELECT DISTINCT rep_id, rep_name FROM nf2_order;
ALTER TABLE sales_rep ADD PRIMARY KEY (rep_id);

CREATE TABLE warehouse AS
SELECT DISTINCT warehouse_code, warehouse_city FROM nf2_order;
ALTER TABLE warehouse ADD PRIMARY KEY (warehouse_code);

CREATE TABLE sales_order AS
SELECT order_no, order_date, customer_no, rep_id, warehouse_code FROM nf2_order;
ALTER TABLE sales_order ADD PRIMARY KEY (order_no),
  ADD FOREIGN KEY (customer_no)    REFERENCES customer,
  ADD FOREIGN KEY (rep_id)         REFERENCES sales_rep,
  ADD FOREIGN KEY (warehouse_code) REFERENCES warehouse;

CREATE TABLE product AS TABLE nf2_product;
ALTER TABLE product ADD PRIMARY KEY (product_code);

CREATE TABLE sales_order_line AS TABLE nf2_order_line;
ALTER TABLE sales_order_line ADD PRIMARY KEY (order_no, product_code),
  ADD FOREIGN KEY (order_no)     REFERENCES sales_order,
  ADD FOREIGN KEY (product_code) REFERENCES product;

ALTER TABLE customer_phone ADD FOREIGN KEY (customer_no) REFERENCES customer;

-- ---------------------------------------------------------------------
-- 3c. BCNF test of every final relation:
--     for every subset X of the relation's attributes, if X+ (restricted to the
--     relation) adds an attribute, then X must be a superkey of the relation.
--     This uses the closure under ALL FDs, so it also covers projected FDs.
-- ---------------------------------------------------------------------
INSERT INTO rel_attr VALUES
 ('customer','customer_no',1),('customer','customer_name',2),('customer','customer_city',3),
 ('customer_phone','customer_no',1),('customer_phone','phone',2),
 ('sales_rep','rep_id',1),('sales_rep','rep_name',2),
 ('warehouse','warehouse_code',1),('warehouse','warehouse_city',2),
 ('product','product_code',1),('product','product_name',2),('product','list_price',3),
 ('sales_order','order_no',1),('sales_order','order_date',2),('sales_order','customer_no',3),
 ('sales_order','rep_id',4),('sales_order','warehouse_code',5),
 ('sales_order_line','order_no',1),('sales_order_line','product_code',2),
 ('sales_order_line','unit_price',3),('sales_order_line','quantity',4);

\echo '=== 3. 2NF relation nf2_order is NOT in 3NF/BCNF (transitive dependencies) ==='
INSERT INTO rel_attr VALUES
 ('nf2_order','order_no',1),('nf2_order','order_date',2),('nf2_order','customer_no',3),
 ('nf2_order','customer_name',4),('nf2_order','customer_city',5),('nf2_order','rep_id',6),
 ('nf2_order','rep_name',7),('nf2_order','warehouse_code',8),('nf2_order','warehouse_city',9);
SELECT determinant, determines FROM bcnf_violations('nf2_order')
WHERE cardinality(determinant) = 1;

\echo '=== 3. Final relations: BCNF test (0 violations = PASS) ==='
SELECT r.rel AS relation,
       (SELECT string_agg(attr, ', ' ORDER BY pos) FROM rel_attr WHERE rel = r.rel) AS attributes,
       (SELECT count(*) FROM bcnf_violations(r.rel)) AS violations,
       CASE WHEN (SELECT count(*) FROM bcnf_violations(r.rel)) = 0 THEN 'PASS' ELSE 'FAIL' END AS bcnf
FROM (VALUES ('customer'),('customer_phone'),('sales_rep'),('warehouse'),
             ('product'),('sales_order'),('sales_order_line')) r(rel);

-- ---------------------------------------------------------------------
-- 4. Lossless join: natural join of all fragments = original, both directions
-- ---------------------------------------------------------------------
CREATE VIEW rejoined AS
SELECT so.order_no, so.order_date, c.customer_no, c.customer_name, c.customer_city,
       (SELECT string_agg(cp.phone, ', ' ORDER BY cp.phone)
          FROM customer_phone cp WHERE cp.customer_no = c.customer_no) AS customer_phones,
       r.rep_id, r.rep_name, p.product_code, p.product_name, p.list_price,
       l.unit_price, l.quantity, w.warehouse_code, w.warehouse_city
FROM sales_order_line l
JOIN sales_order so USING (order_no)
JOIN customer   c  ON c.customer_no    = so.customer_no
JOIN sales_rep  r  ON r.rep_id         = so.rep_id
JOIN warehouse  w  ON w.warehouse_code = so.warehouse_code
JOIN product    p  ON p.product_code   = l.product_code;

-- the phone list is a set: compare it in a canonical (sorted) form
CREATE VIEW original_canonical AS
SELECT order_no, order_date, customer_no, customer_name, customer_city,
       (SELECT string_agg(trim(p), ', ' ORDER BY trim(p))
          FROM regexp_split_to_table(customer_phones, ',') p) AS customer_phones,
       rep_id, rep_name, product_code, product_name, list_price,
       unit_price, quantity, warehouse_code, warehouse_city
FROM legacy_sales;

\echo '=== 4. Lossless join (EXCEPT ALL in both directions) ==='
SELECT 'original EXCEPT ALL rejoined' AS check_name, count(*) AS rows,
       CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS result
FROM (SELECT * FROM original_canonical EXCEPT ALL SELECT * FROM rejoined) d
UNION ALL
SELECT 'rejoined EXCEPT ALL original', count(*),
       CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (SELECT * FROM rejoined EXCEPT ALL SELECT * FROM original_canonical) d
UNION ALL
SELECT 'row counts equal (' || (SELECT count(*) FROM legacy_sales) || ' = '
       || (SELECT count(*) FROM rejoined) || ')', 0,
       CASE WHEN (SELECT count(*) FROM legacy_sales) = (SELECT count(*) FROM rejoined)
            THEN 'PASS' ELSE 'FAIL' END;

-- ---------------------------------------------------------------------
-- 4b. Dependency preservation: every FD of F (with customer_phones replaced by
--     the customer_phone relation) lies completely inside one final relation.
-- ---------------------------------------------------------------------
\echo '=== 4. Dependency preservation (each FD inside one relation) ==='
SELECT fd.fd_no, fd.lhs, fd.rhs_kept AS rhs,
       (SELECT string_agg(rel, ', ') FROM (
           SELECT rel FROM rel_attr
           WHERE rel IN ('customer','customer_phone','sales_rep','warehouse','product','sales_order','sales_order_line')
           GROUP BY rel HAVING array_agg(attr) @> (fd.lhs || fd.rhs_kept)) z) AS enforced_in,
       CASE WHEN EXISTS (
           SELECT 1 FROM rel_attr
           WHERE rel IN ('customer','customer_phone','sales_rep','warehouse','product','sales_order','sales_order_line')
           GROUP BY rel HAVING array_agg(attr) @> (fd.lhs || fd.rhs_kept))
            THEN 'PASS' ELSE 'FAIL' END AS preserved
FROM (SELECT fd_no, lhs, array_remove(rhs, 'customer_phones') AS rhs_kept FROM fd) fd
ORDER BY fd.fd_no;

-- ---------------------------------------------------------------------
-- 5. Extra question (BR4): list_price and unit_price are different facts
-- ---------------------------------------------------------------------
\echo '=== 5. Same product, different unit_price on different orders (list_price is per product) ==='
SELECT p.product_code, p.list_price, l.order_no, l.unit_price,
       l.unit_price - p.list_price AS difference
FROM sales_order_line l JOIN product p USING (product_code)
WHERE p.product_code IN ('P-CH-007','P-TB-004')
ORDER BY 1, 3;

\echo '=== 5. A later list-price change touches ONE product row and no order line ==='
BEGIN;
UPDATE product SET list_price = 12900.00 WHERE product_code = 'P-TB-004';
SELECT 'old order lines keep their price' AS check_name,
       CASE WHEN (SELECT array_agg(unit_price ORDER BY order_no) FROM sales_order_line
                  WHERE product_code = 'P-TB-004') = '{11800.00,11500.00}'
            THEN 'PASS' ELSE 'FAIL' END AS result;
ROLLBACK;

\echo '=== 6. Update anomaly in the legacy table (why we normalize) ==='
SELECT customer_no, count(*) AS rows_to_update_for_one_phone_change
FROM legacy_sales GROUP BY customer_no ORDER BY customer_no;

-- clean up the scratch schema (comment out to inspect the tables)
DROP SCHEMA erp_m1 CASCADE;
\echo 'B2 done.'
