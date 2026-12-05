# M2 — Relational Schema, Mapping and Constraints

**Scenario:** S1 — Furniture ERP · **Schema:** `erp` · **DDL:** [`sql/01_schema.sql`](../sql/01_schema.sql)

The schema has **23 tables** (at least 15 are required), all in schema `erp`. All twelve
required table names are used exactly: `erp.customer`, `erp.supplier`,
`erp.product`, `erp.material`, `erp.warehouse`, `erp.sales_order`,
`erp.sales_order_line`, `erp.purchase_order`, `erp.work_order`,
`erp.stock_movement`, `erp.employee`, `erp.audit_log`.

## 1. ER-to-relational mapping (Part B1)

| ER construct | Rule applied | Result |
|---|---|---|
| Strong entity types (DEPARTMENT, EMPLOYEE, WAREHOUSE, SUPPLIER, CUSTOMER, SALES_ORDER, PURCHASE_ORDER, GOODS_RECEIPT, WORK_ORDER, INVOICE, PAYMENT, STOCK_MOVEMENT, AUDIT_LOG) | One relation per entity; simple attributes become columns; the key becomes the PK. Where the business code (`order_no`, `customer_no`, …) is the natural key, a surrogate identity PK is added and the code is kept as `UNIQUE`. | `department`, `employee`, … |
| **Weak entity** SALES_ORDER_LINE (owner SALES_ORDER, partial key `line_no`) | Relation with the owner's PK as FK, **PK = owner key + partial key**, `ON DELETE CASCADE` from the owner. | `sales_order_line`, PK `(order_id, line_no)` |
| **Weak entity** INVOICE_LINE | Same rule. | `invoice_line`, PK `(invoice_id, line_no)` |
| **Weak entity** PURCHASE_ORDER_LINE | Same rule. The identifying key `(po_id, line_no)` is declared `UNIQUE`. A surrogate `po_line_id` is the PK, because the required procedure `erp.receive_purchase_order_line(po_line_id, quantity)` addresses a line by one id. | `purchase_order_line` |
| Multivalued attribute CUSTOMER.{phones} | Own relation, PK = owner key + value. | `customer_phone`, PK `(customer_id, phone)` |
| **M:N with attributes** BOM (PRODUCT–MATERIAL) | Relationship relation, PK = both FKs, attributes become columns. | `bom_line (product_id, material_id, net_quantity, waste_rate)` |
| **M:N with attributes** OFFERS (SUPPLIER–MATERIAL) | Same rule. | `supplier_offer (supplier_id, material_id, unit_price, lead_time_days, is_preferred)` |
| **M:N with attributes** STOCKED_IN (ITEM–WAREHOUSE) | Same rule. | `stock (item_id, warehouse_id, on_hand, reserved, reorder_point)` |
| 1:N relationships (WORKS_IN, PLACES, TAKES, SHIPS_FROM, ORDERED_FROM, DELIVER_TO, BUYS, SOLD_ITEM, ORDERED_ITEM, RECEIVED_IN, PRODUCES, PRODUCED_AT, PLANS, PAYS, MOVES, MOVED_AT, SHIPMENT, PRODUCTION) | FK on the N side. Total participation of the N side → `NOT NULL`. | e.g. `sales_order.customer_id NOT NULL` |
| 1:1 BILLED_BY (SALES_ORDER–INVOICE), BILLS_LINE, RECEIPT_POST | FK on the side with total participation, plus `UNIQUE` on that FK. | `invoice.order_id UNIQUE`, `invoice_line (order_id, order_line_no) UNIQUE`, `stock_movement.receipt_id UNIQUE` |
| **Recursive** MANAGES (EMPLOYEE 1 – N EMPLOYEE) | FK from the relation to itself on the N (subordinate) side; nullable because participation is partial. | `employee.manager_id → employee` |
| **Specialization** ITEM ISA {PRODUCT, MATERIAL} (disjoint, total) | "One relation per superclass and per subclass" (class-table inheritance). Each subtype's PK is also an FK to the supertype. **Disjoint:** a discriminator `item_type` in `item` plus a composite FK `(product_id, item_type) → item(item_id, item_type)` with `CHECK (item_type = 'PRODUCT')`. An item can therefore have only the subtype row that matches its type. **Total:** an item and its subtype row are created together by the seed/admin procedure. The alternative (separate stock structures for products and materials) was rejected, see `docs/M1_ER_notes.md` §5. | `item`, `product (product_id)`, `material (material_id)` |
| Derived attributes (/open_balance, /line_total, /amount_paid, /quantity_received) | `line_total` is a **generated column** (cannot drift). `quantity_received` is stored with a `CHECK` (BR8) and kept by the procedure. `open_balance` and `amount_paid` are computed by functions/views. | |

## 2. Keys

- **Primary keys:** every table has one. Composite PKs are used where they are natural: `sales_order_line (order_id, line_no)`, `invoice_line (invoice_id, line_no)`, `bom_line (product_id, material_id)`, `supplier_offer (supplier_id, material_id)`, `stock (item_id, warehouse_id)` and `customer_phone (customer_id, phone)`.
- **Every other candidate key is `UNIQUE`:**

| Table | Alternate (candidate) keys declared UNIQUE |
|---|---|
| department | `code`, `name` |
| employee | `employee_no`, `email` |
| warehouse | `code`, `name` |
| item | `item_code`; `(item_id, item_type)` (FK target for the subtypes) |
| supplier | `supplier_no`, `tax_no` |
| customer | `customer_no`, `tax_no` (nullable for individuals) |
| sales_order | `order_no` |
| sales_order_line | `(order_id, product_id)`: one line per product |
| purchase_order | `po_no` |
| purchase_order_line | `(po_id, line_no)` (identifying key), `(po_id, material_id)` |
| work_order | `wo_no` |
| invoice | `invoice_no`, `order_id` (1:1), `(invoice_id, order_id)` (FK target) |
| invoice_line | `(order_id, order_line_no)` (each order line billed once) |
| payment | `reference` |
| stock_movement | `receipt_id` (1:1 with goods receipt), `(transfer_ref, movement_type)` (one leg per side) |
| supplier_offer | partial unique index `(material_id) WHERE is_preferred`: at most one preferred supplier per material |
| customer_phone | partial unique index `(customer_id) WHERE is_primary` |

## 3. Domains, enums and CHECK constraints

- **Domains:** `erp.money` (≥ 0), `erp.positive_price` (> 0: no prices of 0), `erp.quantity` (> 0), `erp.email_address`, `erp.phone_number` (Turkish format `0212 555 10 10`).
- **Enums:** `item_type`, `unit_of_measure`, `product_category`, `material_type`, `customer_type`, `sales_order_status`, `po_status`, `work_order_status`, `movement_type`, `payment_method`.
- **Ranges:** `waste_rate ∈ [0, 0.5)`, `lead_time_days ∈ [1, 120]`, `payment_terms_days ∈ [0, 120]`, `vat_rate = 0.20`.
- **Date order (nothing happens before the thing it depends on):** confirmation ≥ order date, shipment ≥ confirmation, PO expected ≥ PO date, WO end ≥ WO start, invoice due ≥ invoice date.
- **Status consistency:** the timestamps of a sales order must match its status (`so_status_timestamps`). A work order has `completed_at` exactly when it is COMPLETED.
- **Formats:** item codes `P-XX-000` / `M-000` depending on the item type, `SO-2026-0001`, `PO-…`, `WO-…`, `INV-…`, tax numbers with 10 (company) or 11 (individual) digits.
- **Ledger rules:** the sign of `stock_movement.quantity` follows its type; each type must reference exactly its own source document; an adjustment must have a note.

## 4. Referential actions (ON DELETE / ON UPDATE)

All surrogate keys are identity columns and are never updated, so every FK keeps the default
**ON UPDATE NO ACTION**. For ON DELETE, the default **NO ACTION** is used for references to
master data, and the explicit **RESTRICT** marks the references that BR10 names
(customer, supplier, product, material). Both block the delete. RESTRICT
fails immediately, without waiting for the end of the statement. The non-default actions are:

| FK | ON DELETE | Justification |
|---|---|---|
| `sales_order_line.order_id → sales_order` | **CASCADE** | BR10: "deleting a DRAFT order deletes its lines". Lines are a weak entity. Non-DRAFT orders are protected by a trigger (03_triggers.sql) and, once invoiced, by `invoice.order_id … RESTRICT`. |
| `invoice_line (invoice_id, order_id) → invoice` | **CASCADE** | Weak entity: the lines are part of the invoice. |
| `purchase_order_line.po_id → purchase_order` | **CASCADE** | Weak entity. A received line cannot disappear, because `goods_receipt → purchase_order_line` is RESTRICT. |
| `customer_phone.customer_id → customer` | **CASCADE** | The multivalued attribute belongs to its customer. A referenced customer cannot be deleted anyway (BR10). |
| `bom_line.product_id → product` | **CASCADE** | The BOM describes the product only. A product used in documents cannot be deleted anyway. |
| `product/material (id, item_type) → item` | **CASCADE** | The subtype row is part of the item (specialization). |
| `employee.manager_id → employee` | **SET NULL** | A manager leaving must not delete or block the whole team. HR assigns a new manager. |
| everything referencing customer, supplier, product, material, item, warehouse, employee, documents | **RESTRICT** / NO ACTION | BR10: master data and documents that are referenced by business documents cannot be deleted. Use `is_active = false` instead. |

## 5. Where each business rule is enforced (status at M2)

| Rule | Declarative part (in 01_schema.sql now) | Procedural part (Final) |
|---|---|---|
| BR1 stock ≥ 0 | `stock_on_hand_not_negative` | trigger 1 applies movements; procedures check first for clear messages |
| BR2 availability, reservation | `stock_reserved_within_on_hand` | `confirm_sales_order` |
| BR3 status flow | enum `sales_order_status`, `so_status_timestamps` | trigger 2 (transitions) |
| BR4 price at sale | `sales_order_line.unit_price NOT NULL` (positive_price) | trigger 3 (copy list price, keep total) |
| BR5 credit limit | `credit_limit` (money) | `confirm_sales_order` + `customer_open_balance` |
| BR6 ledger = stock | `sm_stock_fk`, sign/document checks, no UPDATE/DELETE grants | trigger 1 |
| BR7 work order all-or-nothing | `bom_line` checks, `wo_completed_iff_status` | `complete_work_order` |
| BR8 partial receipts ≤ ordered | `pol_received_within_ordered`, `goods_receipt.quantity > 0` | `receive_purchase_order_line` |
| BR9 VAT and payments | `inv_vat_is_20_percent`, `inv_total_is_subtotal_plus_vat` | payment check (trigger/procedure) |
| BR10 no delete of referenced data | RESTRICT FKs + CASCADE for DRAFT lines | trigger: only DRAFT orders deletable |
| BR11 audit | `audit_log` table | trigger 4 |
| BR12 salary confidential | `employee.salary` (commented) | privileges + `v_employee_directory` |

**Definitions used by BR5 (and by the sample data).**
*Open balance* of a customer = sum of its invoice totals − sum of the payments
on those invoices (`customer_open_balance`). When an order is confirmed, the
customer's *credit exposure* is the open balance + the totals of its other
CONFIRMED (not yet invoiced) orders + this order's total, with orders counted
with 20 % VAT (`round(total_amount * 1.2, 2)`), because that is the amount
the customer will owe. Confirmation is rejected if the exposure would exceed
`credit_limit`. Counting the other CONFIRMED orders is what makes concurrency
experiment 4 (write skew) possible.

## 6. Part B4 — four of our own tables are in BCNF

For each table, the FDs come from the table's keys. A table is in BCNF if the
determinant of every non-trivial FD is a superkey.

**`sales_order_line(order_id, line_no, product_id, quantity, unit_price, line_total)`** (the line table named by the scenario)

- FD1: `order_id, line_no → product_id, quantity, unit_price, line_total` (PK)
- FD2: `order_id, product_id → line_no, quantity, unit_price, line_total` (UNIQUE: one line per product)
- FD3: `quantity, unit_price → line_total` (generated column)

Candidate keys: `{order_id, line_no}` and `{order_id, product_id}`. FD1 and FD2 have
keys on the left. **FD3 looks like a violation** because `{quantity, unit_price}` is no
key. But `line_total` is a *generated* column: PostgreSQL computes it from the
same row and it cannot be updated independently, so there is no update anomaly.
Logically it is a derived attribute, and the stored relation without it is in BCNF.
`unit_price` does **not** depend on `product_id` alone (B2.5: the same product
has different prices on different orders), so there is no partial dependency.
→ **BCNF** (with `line_total` treated as a derived, system-maintained value).

**`customer(customer_id, customer_no, customer_type, name, tax_no, city, address, email, credit_limit, payment_terms_days, sales_rep_id, created_at, is_active)`**

- `customer_id → all`, `customer_no → all`, `tax_no → all` (when not null).
- Candidate keys: `{customer_id}`, `{customer_no}`, `{tax_no}`. City does not determine anything (many customers per city), and the phones were moved out (1NF, B2).

Every determinant is a candidate key → **BCNF**.

**`supplier_offer(supplier_id, material_id, unit_price, lead_time_days, is_preferred)`**

- `supplier_id, material_id → unit_price, lead_time_days, is_preferred` (PK).
- No attribute subset other than the key determines anything: price and lead time differ per supplier *and* material, and `is_preferred` is a fact about the pair. "At most one preferred per material" is a constraint, not an FD: `material_id` does not determine `is_preferred`.

→ **BCNF**.

**`stock(item_id, warehouse_id, on_hand, reserved, reorder_point)`**

- `item_id, warehouse_id → on_hand, reserved, reorder_point` (PK). `reorder_point` is kept per item **and** warehouse (assumption AS-12), so it does not depend on `item_id` alone. This avoids the partial dependency that a per-item reorder point would create.

→ **BCNF**.

## 7. Sample data (`sql/06_seed.sql`)

`sql/06_seed.sql` is generated by [`seed/generate_seed.py`](../seed/generate_seed.py)
and committed, so `build.sh` needs only `psql`. The generator is deterministic
(fixed random seed 351): running it again gives the same file byte for byte.
It simulates the 2026 business year of Çınar Furniture Works day by day, from
1 January to 31 December 2026, so the data is consistent by construction:

| Step each working day | Data it creates |
|---|---|
| goods receipts of purchase-order lines, sometimes in two parts | `goods_receipt`, `RECEIPT` movements, `quantity_received` (BR8) |
| transfers Istanbul → Ankara/Izmir arrive | `TRANSFER_IN` movements (pairs share a `transfer_ref`) |
| work orders are released and completed when the materials are there | `PRODUCTION_OUT` per BOM line = net × (1 + waste) × qty, `PRODUCTION_IN` (BR7) |
| payments received (on time, late, in two parts) | `payment` (never more than the invoice total, BR9) |
| DRAFT orders are confirmed if stock is available (BR2) and the credit check passes (BR5); otherwise they wait, or are cancelled with a note | `confirmed_at`, reservations, `cancelled_at` + note |
| confirmed orders are shipped and invoiced the same day | `ISSUE` movements, `invoice` + `invoice_line` with 20 % VAT |
| new orders (seasonal; prices = list price of the order date less the customer discount, BR4) | `sales_order`, `sales_order_line` |
| replenishment, production planning, MRP purchasing (Mondays and Thursdays) | transfers, `work_order`, `purchase_order` + lines |
| month-end cycle counts | `ADJUSTMENT` movements with a note |

Other history: the opening stock of 1 January (adjustments), the list-price
change and salary raises of 1 July and two promotions (rows in `audit_log`,
BR11), three products that stopped selling in summer (query 7), two new
customers without orders (query 3), and a hotel project planned in late December whose work
orders are PLANNED (start in January 2027) and wait for materials (query 9).

[`seed/check_seed.sql`](../seed/check_seed.sql) checks the loaded data: the
minimum volumes of the assignment and the consistency rules (ledger = stock,
reservations, order and invoice totals, BOM consumption, receipts, payments,
transfer pairs). Every row prints `PASS`.
