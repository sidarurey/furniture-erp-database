<p><br><br><br><br><br><br></p>
<h1 align="center">CMPE351 Database Systems<br>Project 03 — Final Report</h1>
<p align="center"><br><b>Scenario S1 — Furniture ERP: Çınar Furniture Works</b><br>PostgreSQL 16 · schema <font face="Liberation Mono">erp</font></p>
<p align="center"><br>Student: <b>Sidar Ürey</b> · 124200062<br>Istanbul Bilgi University<br>Repository: github.com/sidarurey/CMPE351-Project · tag <b>v1.0</b><br>December 2026</p>
<p><br><br></p>

**Contents**

1. Requirements and assumptions
2. ER diagram and ER-to-relational mapping
3. Normalization (Part B)
4. Business-rule enforcement
5. Routines, triggers and views
6. Design decisions
7. Query results
8. EXPLAIN analysis
9. Concurrency experiments (timelines, ACID and isolation)
10. Security and privilege matrix
11. Known limitations
12. Bonuses
13. Use of AI tools

Appendix A — ER diagram (final) · Appendix B — relational schema

<p style="page-break-before: always"></p>

## 1. Requirements and assumptions

Çınar Furniture Works makes chairs, tables and cabinets and keeps stock in three warehouses (Istanbul `IST`, Ankara `ANK`, Izmir `IZM`). Products are built from materials by a bill of materials (BOM). Materials are bought with purchase orders and may arrive in several partial deliveries. Customers place sales orders that are confirmed (stock is reserved and credit is checked), shipped, invoiced and paid. Work orders turn materials into products. Every stock change is a row in the stock-movement ledger, so the stock level can always be explained. Salaries are confidential.

**Actors** (one database role each): sales clerk, warehouse clerk, production planner, accountant, HR officer, administrator (`erp_admin`, also does purchasing) and auditor (reads everything, changes nothing). The full actor/use-case list (UC1–UC15) is in `docs/M1_requirements.md`.

**Main assumptions** (AS-1 … AS-15 in the requirements document):

- Amounts are TRY with 2 decimals; quantities are `numeric(12,3)` because materials are measured in m², kg and litres.
- Products and materials share one code space, **item**, because stock and the ledger treat both the same way.
- A sales order is fulfilled from one warehouse in one shipment and gets exactly one invoice with one line per order line; VAT is a flat 20 %.
- *Credit exposure* (BR5) = open balance (invoices − payments) + other CONFIRMED orders + this order, orders counted with VAT.
- A purchase order is for one supplier and one receiving warehouse; a PO line may be received in any number of goods receipts.
- A work order consumes its materials from the warehouse where it produces. A transfer is two ledger rows in one transaction.
- Master data that has been used is never deleted, only set `is_active = false` (BR10).
- The data covers 1 January – 31 December 2026, time zone Europe/Istanbul.

**Deliverables and how to run them.** `./build.sh <empty db>` builds everything with `psql -v ON_ERROR_STOP=1` (reset, schema, functions, triggers, views, security, seed, indexes, the 20 queries and both test files). On an empty database the build takes **under 1 second** (measured 0.8 s on 8 December 2026) and prints no error. The performance data, the concurrency experiments and the bonuses run separately (README, sections "Final" and "Bonuses").

## 2. ER diagram and ER-to-relational mapping

`docs/ER.pdf` page 1 is the final Chen-style ER diagram (19 entity types, 30 relationship types, a disjoint total specialization); page 2 is the relational schema, generated from the catalog of the built database (23 tables, 35 foreign keys, each with its ON DELETE rule). Changes since ER v1 (M1): business codes added as alternate keys (`department.code`, `employee.employee_no`), the ISA discriminator `item_type`, `transfer_ref` on the ledger, `cancelled_at`/`note` on sales orders, `vat_rate`, `payment.reference`, and the relationship RECEIVES (employee who books a goods receipt).

Both pages are attached at the end of this report as **Appendix A** (ER diagram) and **Appendix B** (relational schema).

**Mapping rules applied** (Part B1; details per table in `docs/M2_schema.md`):

| ER construct | Rule | Result |
|---|---|---|
| Strong entities (13) | One relation each; surrogate identity PK; the business code stays as `UNIQUE` | `customer`, `sales_order`, `work_order`, … |
| Weak entities SALES_ORDER_LINE, INVOICE_LINE (partial key `line_no`) | Owner PK + partial key = PK; FK to owner `ON DELETE CASCADE` | `sales_order_line (order_id, line_no)`, `invoice_line (invoice_id, line_no)` |
| Weak entity PURCHASE_ORDER_LINE | Same rule; identifying key `(po_id, line_no)` is `UNIQUE`, surrogate `po_line_id` is the PK because the required procedure addresses a line by one id | `purchase_order_line` |
| Multivalued attribute CUSTOMER.{phones} | Own relation, PK = owner key + value | `customer_phone (customer_id, phone)` |
| M:N with attributes: BOM, OFFERS, STOCKED_IN | Relationship relation, PK = both FKs | `bom_line`, `supplier_offer`, `stock` |
| 1:N (18 relationships) | FK on the N side; total participation → `NOT NULL` | e.g. `sales_order.customer_id NOT NULL` |
| 1:1 BILLED_BY, BILLS_LINE, RECEIPT_POST | FK on the total side + `UNIQUE` | `invoice.order_id UNIQUE`, … |
| Recursive MANAGES | Self-FK on the subordinate side, nullable, `ON DELETE SET NULL` | `employee.manager_id` |
| Specialization ITEM ISA {PRODUCT, MATERIAL}, disjoint, total | Class-table mapping: one relation per superclass and subclass; subclass PK is also FK. Disjoint: discriminator `item_type` + composite FK `(product_id, item_type) → item(item_id, item_type)` with `CHECK (item_type = 'PRODUCT')` | `item`, `product`, `material` |
| Derived attributes | `line_total` generated column; `open_balance`, `amount_paid` computed by function/view | |

**Keys and constraints.** Every table has a PK and every other candidate key is `UNIQUE` (e.g. `customer.tax_no`, `sales_order_line (order_id, product_id)`, partial unique index "one preferred supplier per material"). Domains `money`, `positive_price`, `quantity`, `email_address`, `phone_number` and 10 enum types are used. CHECK constraints cover ranges (`waste_rate ∈ [0, 0.5)`), date order (shipment ≥ confirmation ≥ order date), status/timestamp consistency, VAT = 20 % of subtotal and total = subtotal + VAT. **ON DELETE:** `CASCADE` only for parts of a whole (order lines, invoice lines, PO lines, phones, BOM lines of a product), `SET NULL` for `employee.manager_id`, and `RESTRICT` everywhere else (two references to master data, `employee.department_id` and `customer.sales_rep_id`, keep the default `NO ACTION`, which also blocks the delete, only at the end of the statement), because BR10 forbids deleting referenced master data and documents. **ON UPDATE** stays the default `NO ACTION` for every FK: all keys are identity surrogates that are never updated, so there is nothing to cascade.

## 3. Normalization (Part B)

**B2 — legacy sales export.** `legacy_sales(order_no, order_date, customer_no, customer_name, customer_city, customer_phones, rep_id, rep_name, product_code, product_name, list_price, unit_price, quantity, warehouse_code, warehouse_city)` with FD1 O → D, C, R, W; FD2 C → CN, CC, PH; FD3 R → RN; FD4 P → PN, LP; FD5 W → WC; FD6 O, P → UP, Q. It is not in 1NF (`customer_phones` is a list), so phones move to their own relation. The only candidate key is {order_no, product_code} (closure computed in the M1 document). 2NF removes the partial dependencies FD1–FD4 (on O or on P alone), 3NF removes the transitive ones (C → CN, CC; R → RN; W → WC), and the result is in BCNF:

| Relation | Key | FDs |
|---|---|---|
| CUSTOMER (customer_no, customer_name, customer_city) | customer_no | FD2 without PH |
| CUSTOMER_PHONE (customer_no, phone) | both | trivial only |
| SALES_REP (rep_id, rep_name) · WAREHOUSE (warehouse_code, warehouse_city) · PRODUCT (product_code, product_name, list_price) | first column | FD3 · FD5 · FD4 |
| SALES_ORDER (order_no, order_date, customer_no, rep_id, warehouse_code) | order_no | FD1 |
| SALES_ORDER_LINE (order_no, product_code, unit_price, quantity) | {order_no, product_code} | FD6 |

The decomposition is lossless (every split shares a key of one side, Heath) and dependency preserving; `sql/m1/b2_legacy_sales.sql` checks both on the data (`EXCEPT ALL` in both directions = 0 rows). `list_price` and `unit_price` are different attributes (BR4): the list price is a fact about the product today, the unit price a fact about one order line.

**B3 — 3NF but not BCNF.** `buyer_assignment(material_code, supplier_no, buyer_id)` with FD1 M, S → B and FD2 B → S. Keys {M, S} and {M, B}; every attribute is prime, so it is in 3NF, but B → S has a non-superkey determinant, so it is not in BCNF. The BCNF split BUYER(buyer_id, supplier_no) + BUYER_MATERIAL(material_code, buyer_id) is lossless but loses FD1, which no single fragment can enforce any more (shown by the script).

**B4 — four of our own tables are in BCNF.** `sales_order_line` (keys {order_id, line_no} and {order_id, product_id}; `line_total` is a generated column, so the apparent FD quantity, unit_price → line_total cannot cause an update anomaly; `unit_price` does not depend on `product_id` alone), `customer` (keys customer_id, customer_no, tax_no; city determines nothing), `supplier_offer` (only the pair determines price, lead time and the preferred flag) and `stock` (the reorder point is per item *and* warehouse, AS-12, so there is no partial dependency). In all four, every determinant is a candidate key.

## 4. Business-rule enforcement

| Rule | Declarative (01_schema.sql) | Procedural (02/03) | Tested in 20_tests.sql |
|---|---|---|---|
| BR1 stock ≥ 0 | `CHECK (on_hand >= 0)`, `CHECK (reserved BETWEEN 0 AND on_hand)` | ledger trigger applies every movement; procedures check first for a clear message | issue more than on hand → rejected |
| BR2 availability + reservation | reserved ≤ on hand | `confirm_sales_order`: locks stock rows in product order, all lines or none (nested block) | "need 40, available 32" |
| BR3 status flow | enum, status/timestamp CHECK | trigger `trg_sales_order_status` (only legal transitions, sets timestamps) | SHIPPED → DRAFT rejected |
| BR4 price at time of sale | `unit_price NOT NULL` positive | trigger copies the list price when the line is inserted; old lines never change | list-price change leaves old lines |
| BR5 credit limit | `credit_limit` money | `confirm_sales_order` locks the customer row, then checks exposure | rejected with all four numbers |
| BR6 ledger = stock | FK to `stock`, sign/document CHECKs, ledger insert-only | `trg_stock_movement_apply`; `trg_stock_movement_immutable` | ledger sum = stock for every pair |
| BR7 work order all or nothing | BOM CHECKs | `complete_work_order` (one transaction) | G1 rollback 1 |
| BR8 receipts ≤ ordered | `CHECK (quantity_received <= quantity_ordered)` | `receive_purchase_order_line` locks the PO line | over-receipt rejected |
| BR9 VAT and payments | VAT and total CHECKs | `trg_payment_limit` locks the invoice | overpayment rejected (G1 rollback 2) |
| BR10 no delete of referenced data | RESTRICT FKs; CASCADE for DRAFT lines | `trg_sales_order_delete` (only DRAFT) | delete of used customer/CONFIRMED order rejected |
| BR11 audit | `audit_log`, insert-only | `trg_product_audit`, `trg_employee_audit` (old, new, user, time) | price change writes old/new/user |
| BR12 salary confidential | — | column grants without `salary` + `v_employee_directory`; RLS hides the salary rows of `audit_log` from the auditor | 21_security_tests.sql (issue #5: auditor sees a new price row, not a new salary row) |

**Atomicity (Part G1).** Two tests break an operation in the middle and show that nothing partial remains: (1) `complete_work_order` fails on its *last* material, after earlier PRODUCTION_OUT rows were written — afterwards the number of movements, the first material's stock and the work-order status are exactly as before; (2) a multi-step order flow (create, confirm, ship, invoice, pay) whose last step (a payment above the invoice total) is rejected inside one transaction — the movement, the order total and the audit rows are checked separately and none is left (lecturer issue #3). The build ends with **45 PASS / 0 FAIL** in `20_tests.sql` and **34 PASS / 0 FAIL** in `21_security_tests.sql`.

## 5. Routines, triggers and views

**Functions** (02_functions.sql): `material_requirements(product_id, quantity)` is a **table function** that returns one row per BOM material (required quantity = net × (1 + waste) × quantity, available quantity, shortage); `order_total(order_id)` returns the sum of the lines; `customer_open_balance(customer_id)` returns invoices − payments. A helper `current_employee_id()` maps the login to an employee (RLS).

**Procedures** (all `SECURITY DEFINER`, `SET search_path = erp, pg_temp`, every BR checked first with a message that names the object and the numbers):

| Procedure | What it does | Rules |
|---|---|---|
| `confirm_sales_order(order_id)` | locks the customer row, checks the credit exposure, locks the stock rows in product order, reserves every line (nested block = savepoint), sets CONFIRMED | BR2, BR3, BR5 |
| `ship_sales_order(order_id)` | releases the reservation, writes one ISSUE movement per line (the trigger lowers stock), sets SHIPPED, creates the invoice and its lines with 20 % VAT, sets INVOICED | BR1, BR3, BR6, BR9 |
| `receive_purchase_order_line(po_line_id, quantity)` | locks the PO line, checks received + quantity ≤ ordered, writes the goods receipt and the RECEIPT movement, updates the PO status | BR8, BR6 |
| `complete_work_order(work_order_id)` | one PRODUCTION_OUT per BOM material (net × (1 + waste) × qty) and one PRODUCTION_IN, all or nothing | BR7, BR1 |

**Triggers** (03_triggers.sql; the four S1 triggers first):

| Trigger | Table, timing | Purpose |
|---|---|---|
| `trg_stock_movement_apply` | stock_movement, AFTER INSERT | applies the signed quantity to `stock` (BR6, BR1) |
| `trg_sales_order_status` | sales_order, BEFORE UPDATE OF status | allows only legal transitions, sets the timestamps (BR3) |
| `trg_sales_order_line_price` + `…_total` (ins/upd/del) | sales_order_line | copies the list price into a line without a price (BR4); keeps `total_amount` = sum of lines |
| `trg_product_audit`, `trg_employee_audit` | product, employee, AFTER UPDATE OF list_price / salary | writes old value, new value, `current_user`, `now()` to `audit_log` (BR11) |
| `trg_payment_limit` | payment, BEFORE INSERT | locks the invoice; paid ≤ total (BR9) |
| `trg_sales_order_delete` | sales_order, BEFORE DELETE | only DRAFT orders can be deleted (BR10) |
| `trg_stock_movement_immutable`, `trg_audit_log_immutable` | BEFORE UPDATE OR DELETE | ledger and audit log are append-only |

**Views** (04_views.sql): `v_stock_status` (on hand, reserved, available, below-reorder flag), `v_open_sales_orders` (security_invoker, so RLS applies), `v_monthly_sales`, `v_customer_balance`, `v_employee_directory` (no salary column) and the updatable `v_active_customers … WITH CHECK OPTION`: changing a customer's e-mail through it works, deactivating a customer through it is rejected (`new row violates check option for view "v_active_customers"`).

**Examples of the error messages** (real output of `20_tests.sql`):

```
BR1  insufficient stock for M-014 in IST: need 310.688, available 309.688
BR2  sales order SO-2026-9002 cannot be confirmed: insufficient stock for product P-TB-003 in IST: need 60, available 41
     (reservation of line 1 undone, order stays DRAFT)
BR3  invalid status change of sales order SO-2026-0001: INVOICED -> DRAFT
BR5  credit limit of customer C-009 (...) exceeded by order SO-2026-9003: open balance 1190262.60
     + confirmed orders 0 + this order 187200.00 = 1377462.60, credit limit 1200000.00
BR6  stock movement 1 cannot be updated: the ledger is append-only, book an ADJUSTMENT instead
BR8  receipt of 66.863 for PO-2026-0119 line 1 (material M-013) exceeds the order: ordered 260,
     already received 194.137, open 65.863
BR9  payment of 0.01 would exceed invoice INV-2026-0001: total 167184.00, already paid 167184.00, open 0.00
BR10 sales order SO-2026-9001 is INVOICED and cannot be deleted; only DRAFT orders can be deleted
```

## 6. Design decisions

- **Ledger as the single source of truth.** `stock` is a balance table maintained only by the AFTER INSERT trigger on `stock_movement`; the ledger is insert-only (immutability trigger, no UPDATE/DELETE grants). A wrong movement is corrected with a new ADJUSTMENT row, never by editing history.
- **Procedures are SECURITY DEFINER with `SET search_path = erp, pg_temp`**, so clerks can change balances only through them, and a user cannot hijack name resolution with their own objects.
- **SAVEPOINT / nested block.** In `confirm_sales_order` the reservation loop runs inside `BEGIN … EXCEPTION`, i.e. a subtransaction. If line 3 of an order is not available, the reservations of lines 1–2 are rolled back to that implicit savepoint and one message names the order, product, warehouse and numbers, e.g. `sales order SO-2026-9901 cannot be confirmed: insufficient stock for product P-CH-001 in IST: need 40, available 32`.
- **Deadlock avoidance by lock order.** All code that locks several stock rows locks them in `product_id` order (experiment G2.3).
- **Write skew prevented by materialising the conflict.** `confirm_sales_order` locks the *customer* row `FOR UPDATE` before reading the exposure, so two confirmations of one customer serialise even under READ COMMITTED (experiment G2.4).
- **Item supertype** instead of separate product/material stock structures: one `stock` table, one ledger, one FK — at the cost of a composite FK for disjointness.
- **Deterministic seed.** `sql/06_seed.sql` is generated by a day-by-day simulation of 2026 (fixed seed 351) and committed, so the build needs only psql; `seed/check_seed.sql` checks volumes and consistency (all PASS). Volumes: 505 sales orders / 1,526 lines, 451 invoices, 466 payments, 4,469 ledger rows, 67 customers, 30 employees, 42 audit rows.

## 7. Query results (sql/10_queries.sql)

Each of the 20 queries is one SELECT with the business question and the expected row count in a comment; the counts below are what the build data returns.

| Q | Question (short) | Rows | Q | Question (short) | Rows |
|---|---|---:|---|---|---:|
| 1 | Products with BOM size and material cost | 24 | 11 | Employees with manager and department | 30 |
| 2 | Materials below reorder point | 1 | 12 | Customers above 80 % of credit limit | 3 |
| 3a/3b | Customers without orders (LEFT JOIN / NOT EXISTS) | 2 / 2 | 13 | Days order → shipment per warehouse and quarter | 12 |
| 4 | Net sales per month 2026 | 12 | 14 | Suppliers that supply all materials of a product (division) | 1 |
| 5 | Top 3 customers per city (window) | 32 | 15 | Cities with customers but no warehouse, and the reverse | 12 |
| 6 | Reps above the average rep's sales | 2 | 16 | Inventory value per warehouse (ROLLUP) | 8 |
| 7 | Products not sold in the last 90 days | 3 | 17 | % of orders shipped within 7 days per month | 12 |
| 8 | Orders whose total ≠ sum of lines | 0 | 18 | ABC classification of materials | 57 |
| 9 | Material shortage for PLANNED work orders | 2 | 19 | Ledger history of M-002 in IST with running balance | 51 |
| 10 | Cheapest supplier per material | 60 | 20 | Late payments, days late, customer total | 218 |

Q8 returning 0 rows is the expected result: it is a consistency check. Q18 finds 11 A, 14 B and 32 C materials; Q14 finds the wholesaler S-015.

## 8. EXPLAIN analysis (sql/07_indexes.sql, perf/explain_results.txt)

`perf/generate_perf_data.sql` adds 300,000 historic ledger rows (75,000 transfer round trips, so stock does not change), giving 304,469 rows (36 MB, ~4,700 pages). Each experiment runs "before" inside a transaction that drops the index (`DROP INDEX` is transactional, ROLLBACK restores it), after `ANALYZE` and a cache warm-up.

| # | Index (type) | Query | Before | After |
|---|---|---|---|---|
| 1 | `sm_item_wh_time_idx (item_id, warehouse_id, moved_at)` composite | Q19: history of one material in one warehouse | Parallel Seq Scan of 304k rows, 4,861 buffers, **8.57 ms** | Bitmap Index Scan, 51 rows, 44 buffers, **0.07 ms** |
| 2 | `sm_sales_order_idx (sales_order_id)` foreign key | shipments of one customer's orders (join) | Parallel Seq Scan + hash join, 4,813 buffers, **9.30 ms** | Index Scan in nested loop, 189 buffers, **0.20 ms** |
| 3 | `sm_production_out_idx … WHERE movement_type = 'PRODUCTION_OUT'` partial, INCLUDE | Q18 consumption | Parallel Seq Scan, **7.79 ms** | Index Only Scan on 0.6 % of the rows, **0.26 ms** |
| 4 | `sm_local_day_idx ((moved_at AT TIME ZONE 'Europe/Istanbul')::date)` expression | all movements of one local day | Parallel Seq Scan, **23.85 ms** | Bitmap Index Scan, 899 rows, **0.24 ms** |

**Column order of the composite index.** The two equality columns come first (`item_id`, the most selective, then `warehouse_id`), then the range/sort column `moved_at`: the index jumps to one (item, warehouse) part of the tree and returns it already ordered by time, so the running-balance window needs no sort. It also covers the FK `(item_id, warehouse_id) → stock`.

**Indexes PostgreSQL does not use.** (5a) `customer_lower_email_idx` exists, but `customer` has 67 rows on one page; a sequential scan (0.02 ms) is cheaper than any index access, and with `enable_seqscan = off` the planner's index plan costs 8.16 vs 3.00. (5b) `sm_local_day_idx` is not used for a range of 11 months: the filter keeps ~92 % of the rows, so reading the table sequentially is cheaper than 280k random heap visits (forced bitmap plan: cost 13,012 vs 9,423). An index helps only when it is selective.

## 9. Concurrency experiments (concurrency/, real outputs in concurrency/output/)

Each experiment has two psql scripts (Session A / Session B) started together by `concurrency/run.sh N` on a lab copy of the database; `pg_sleep_until` keeps the timeline, and every important line prints its time `t` in seconds.

**G2.1 Lost update (READ COMMITTED) and two fixes** — P-CH-003 in IST, on hand 100; A takes 10, B takes 5.

| t | Session A | Session B |
|---|---|---|
| 0.0 | BEGIN; read on_hand = 100 | |
| 0.5 | | BEGIN; read on_hand = 100 |
| 1.0 | UPDATE on_hand = 100 − 10; COMMIT | |
| 2.0 | | UPDATE on_hand = 100 − 5; COMMIT (overwrites A) |
| 3.0 | result **95** (should be 85: A's update lost) | |
| 4.0–5.5 | fix 1: `SELECT … FOR UPDATE` reads 100, writes 90, COMMIT at 5.5 | 4.5: `FOR UPDATE` **waits**; at 5.5 reads **90**, writes 85 |
| 8.0–9.5 | fix 2: `UPDATE … SET on_hand = on_hand − 10 WHERE on_hand − 10 >= reserved`, COMMIT at 9.5 | 8.5: same UPDATE (−5) waits, re-evaluates on the new row → **85** |
| 11.0 | taking 95 more: condition false, 0 rows changed (no negative stock) | |

**G2.2 Same race under REPEATABLE READ.**

| t | Session A | Session B |
|---|---|---|
| 0.0 | BEGIN ISOLATION LEVEL REPEATABLE READ; read 100 | |
| 0.5 | | BEGIN REPEATABLE READ; read 100 (snapshot) |
| 1.0 | UPDATE to 90 (row locked) | |
| 1.5 | | UPDATE to 95 → waits for A |
| 2.5 | COMMIT | `ERROR: could not serialize access due to concurrent update`; ROLLBACK |
| 3.5 | | retry with a new snapshot: reads 90, writes 85, COMMIT |
| 5.0 | result **85**: nothing lost | |

Under REPEATABLE READ PostgreSQL refuses to update a row that changed after the snapshot; the application must retry the transaction.

**G2.3 Deadlock and the fix.**

| t | Session A | Session B |
|---|---|---|
| 0 | reserve P-CH-003 (row lock) | |
| 0.5 | | reserve P-CH-002 (row lock) |
| 1 | reserve P-CH-002 → waits for B | |
| 1.5 | | reserve P-CH-003 → waits for A (cycle) |
| 2.1 | `ERROR: deadlock detected` (A aborted after deadlock_timeout 1 s); ROLLBACK | gets the lock, continues; ROLLBACK |
| 4 | records start values: reserved = 0 / 0 | |
| 5 | `SELECT … ORDER BY item_id FOR UPDATE` locks both, reserves both | |
| 5.5 | | same statement, same order → **waits** (no cycle possible) |
| 6.5 | COMMIT | 6.5: gets both locks, reserves both; 7.0 COMMIT |
| 8 | check: final = start + 2 for both products → **PASS**, PASS | |

**G2.4 Write skew (BR5) under READ COMMITTED, REPEATABLE READ, SERIALIZABLE.** Customer C-011: limit 700,000.00, open balance 351,006.00; two orders of 200,160.00 (with VAT) each. One fits (551,166), both do not (751,326).

| t | Session A (SO-2026-9701) | Session B (SO-2026-9702) |
|---|---|---|
| 0.0 / 0.5 | READ COMMITTED: exposure 551,166 ≤ 700,000 → ok | same check → ok |
| 1.0 / 2.0 | set CONFIRMED, COMMIT | set CONFIRMED, COMMIT |
| 3.0 | result: both CONFIRMED, exposure 751,326 → **BR5 broken** | |
| 5.0–8.0 | REPEATABLE READ: same steps → both commit, **BR5 broken** | same |
| 10.0–11.0 | SERIALIZABLE: check ok, confirm, COMMIT | 10.5 check ok; 12.0 confirm → `ERROR: could not serialize access due to read/write dependencies among transactions` |
| 13.0 | only 9701 CONFIRMED → BR5 holds | |
| 15.0–16.5 | `CALL erp.confirm_sales_order` (locks customer row), COMMIT | 15.5 CALL waits for the customer lock; then `credit limit of customer C-011 … exceeded … 751326.00, credit limit 700000.00` |

REPEATABLE READ is not enough: each transaction reads the same rows but writes a *different* row (its own order), so there is no write–write conflict for the snapshot check to catch. SERIALIZABLE (SSI) tracks the read/write dependencies and aborts one transaction; the procedure avoids the problem under READ COMMITTED by turning it into a write–write conflict on one row (the customer).

**ACID and isolation summary.**

| Experiment | Anomaly | ACID property at risk | Level / mechanism that prevents it |
|---|---|---|---|
| G2.1 | lost update | **I** (and **C**: stock no longer equals the ledger) | row lock `FOR UPDATE` or atomic conditional UPDATE under READ COMMITTED; REPEATABLE READ |
| G2.2 | lost update detected | **I** | REPEATABLE READ (serialization error + retry) |
| G2.3 | deadlock | **A** (the aborted transaction is rolled back completely) | consistent lock order; any level |
| G2.4 | write skew | **C** (BR5 broken) and **I** | SERIALIZABLE, or explicit lock on the shared row (procedure) |

**D** (durability) is shown by every COMMIT: the committed values are read back by the other session and survive the end of both sessions; the final check of G2.3 runs after both commits.

## 10. Security and privilege matrix (sql/05_security.sql)

Seven NOLOGIN group roles; demo logins `mert.kaya` (member of `sales_clerk`) and `emre.kurt` (`warehouse_clerk`) — the login name is the local part of the employee's e-mail, so `erp.current_employee_id()` maps a login to an employee. `REVOKE ALL … FROM PUBLIC` on the schema, its tables and routines; every grant below is explicit. The matrix is produced from the catalog with `has_table_privilege` / `has_function_privilege`.

S = SELECT, I = INSERT, U = UPDATE, u = UPDATE on some columns only, D = DELETE, s = SELECT on some columns only, X = EXECUTE, – = nothing. `erp_admin` has all privileges on everything.

| Table / view | sales_clerk | warehouse_clerk | production_planner | accountant | hr_officer | auditor |
|---|---|---|---|---|---|---|
| customer | SI | s | – | Su (credit terms) | – | S |
| customer_phone | SIUD | – | – | – | – | S |
| sales_order | SIuD (RLS) | S | – | S | – | S |
| sales_order_line | SIUD (RLS) | S | – | S | – | S |
| stock | – | S | S | – | – | S |
| stock_movement | – | SI | – | – | – | S |
| goods_receipt | – | S | S | – | – | S |
| purchase_order, purchase_order_line | – | S | SIU | S | – | S |
| work_order | – | – | SIu | – | – | S |
| bom_line | – | – | SIUD | – | – | S |
| supplier · supplier_offer | – · – | S · – | S · SIU | S · – | – | S |
| invoice, invoice_line | – | – | – | S | – | S |
| payment | – | – | – | SI | – | S |
| employee | s (no salary) | s (no salary) | – | s (no salary) | SIU | s (no salary) |
| department | S | S | S | S | SIU | S |
| item, product, material, warehouse | S | S | S | S | S | S |
| audit_log | – | – | – | – | SI | S (RLS: no salary rows) |
| v_stock_status, v_employee_directory | S | S | S | S | S | S |
| v_open_sales_orders | S | S | – | S | – | S |
| v_customer_balance | S | – | – | S | – | S |
| v_monthly_sales | – | – | – | S | – | S |
| v_active_customers (WITH CHECK OPTION) | Su | – | – | – | – | S |
| confirm_sales_order | X | – | – | – | – | – |
| ship_sales_order, receive_purchase_order_line | – | X | – | – | – | – |
| complete_work_order | – | – | X | – | – | – |
| customer_open_balance · order_total · material_requirements | – · X · – | – | – · – · X | X · X · – | – | X · X · X |

**Least privilege.** No clerk has INSERT/UPDATE/DELETE on `stock` or UPDATE on `sales_order.status`/`total_amount`: balances change only through the SECURITY DEFINER procedures and the triggers. Salary (BR12) is readable only by `hr_officer` and `erp_admin`, as S1 requires; every other role, the auditor included, gets a column grant without `salary` and the view `v_employee_directory`. Because a salary change is also written to `audit_log` (BR11, old and new value), RLS on `audit_log` hides the salary rows from the auditor; one test lets `erp_admin` write a salary change and a list-price change and checks that the auditor sees only the second row (lecturer issue #5). **Row-level security (bonus):** policies on `sales_order` and `sales_order_line` let a sales clerk see and edit only orders of customers assigned to them (`sales_rep_id = current_employee_id()`), and insert lines only into their own DRAFT orders. `21_security_tests.sql` runs every allowed and denied action with `SET ROLE` / `SET SESSION AUTHORIZATION` (34 PASS).

## 11. Known limitations

- `hr_officer` has INSERT on `audit_log` because the audit trigger runs as the invoking user (SECURITY INVOKER, so `changed_by = current_user` is the real user). An HR officer could therefore insert a fake audit row directly; rows can never be changed or deleted (immutability trigger). A SECURITY DEFINER logging function with `session_user` would close this.
- A sales order ships in one shipment from one warehouse; partial shipments and multi-warehouse orders are out of scope (AS-3). VAT is a single 20 % rate.
- Purchasing has no own role; `erp_admin` does it (AS-14).
- Credit exposure counts confirmed orders with VAT at confirmation time; price changes between confirmation and invoicing are not modelled (prices are frozen per line anyway, BR4).
- With the partitioning bonus applied, uniqueness of `receipt_id` and of a transfer leg can no longer be a UNIQUE constraint (it would have to contain the partition key); it is enforced by a trigger with an advisory lock instead.
- Lost-update and deadlock experiments write `stock` directly to show the anomaly; in the real system only the trigger and the procedures do this.

## 12. Bonuses (bonus/, outputs in bonus/output/)

| Bonus | What was done | Evidence |
|---|---|---|
| S1: RLS for the sales clerk (+3) | policies above; clerk sees only own customers' orders | `21_security_tests.sql`, client demo step 4 |
| Partitioning (+3) | `stock_movement` converted in place to 15 monthly range partitions + default (Europe/Istanbul month starts); data, identity, indexes, triggers, grants carried over; tests 45/34 PASS on the partitioned copy | EXPLAIN: one month reads 1 partition; prepared generic plan shows "Subplans Removed: 15"; an expression on the key is not pruned |
| S1: monthly sales materialized view (+2) | `mv_monthly_sales` (month × category) with unique index; `refresh_monthly_sales()` uses `REFRESH … CONCURRENTLY` (readers not blocked), logs each refresh; staleness function; strategy: nightly + on demand, no trigger refresh | equals `v_monthly_sales`; stale → refresh → fresh demo |
| S1: MoM growth + 3-month moving average (+1) | `LAG` and `AVG … ROWS 2 PRECEDING` over the matview, company and per category, month grid with `generate_series` | checked against a self-join: PASS |
| Backup / restore (+2) | `pg_dump -Fc` → `pg_restore` into a new database; fingerprint of rows (count + md5 per table), sequences, routines, triggers, constraints, indexes, policies, grants | identical (324 lines); a deliberate change is detected; tests pass on the copy |
| Client program (+2) | C program with libpq `PQexecParams`: values travel separately from the SQL text; calls the procedures as the demo logins | errors with SQLSTATE; injection input returns 0 rows parameterised vs 67 rows concatenated |

## 13. Use of AI tools

This project was developed with an AI coding assistant: **Claude (Anthropic), used through Claude Code**. The AI wrote most of the SQL (schema, routines, triggers, views, security, tests), the seed-data generator, the concurrency and bonus scripts, the C client, the diagrams' generators and the text of the documentation and of this report. I directed the work step by step, set the requirements from the assignment and the lecturer's review issues, ran the build, tests and experiments on my machine, reviewed the outputs and the documents, and submitted the result. All numbers in this report come from real runs of the scripts in the repository.

**Appendix A** — ER diagram (final), **Appendix B** — relational schema: the two following pages (= `docs/ER.pdf`).
