# Milestone 1 — Requirements Document

**Scenario:** S1 — Furniture ERP (Çınar Furniture Works) · **Schema:** `erp`
**Course:** CMPE351 Database Systems · Project 03 · Milestone 1 (29 November 2026)

---

## 1. The system in one paragraph

Çınar Furniture Works makes chairs, tables and cabinets in one factory and
keeps stock in three warehouses: Istanbul (`IST`), Ankara (`ANK`) and
Izmir (`IZM`). Products are built from materials according to a bill of
materials (BOM). Materials are bought from suppliers with purchase orders, and
goods may arrive in several partial deliveries. Customers (companies and
individuals) place sales orders, which a sales representative takes. Orders
are confirmed (stock is reserved), shipped, invoiced and paid. Work orders
turn materials into finished products. Every change of stock is a row in the
stock-movement ledger, so the stock level can always be explained. Employees
belong to departments and have a manager. Salaries are confidential.

The database replaces an old spreadsheet (`legacy_sales`, normalized in
Part B2) and must enforce the business rules BR1–BR12 below.

---

## 2. Actors and their main tasks

| # | Actor (DB role, later milestones) | Main tasks |
|---|---|---|
| A1 | **Sales clerk** (`sales_clerk`) | Maintain customers (contact data, city, assigned representative); create DRAFT sales orders and their lines; confirm orders (stock reservation + credit check); cancel DRAFT/CONFIRMED orders; look up stock availability, open orders and customer balances. |
| A2 | **Warehouse clerk** (`warehouse_clerk`) | Receive purchase-order deliveries (full or partial) into a warehouse; ship confirmed sales orders; transfer stock between warehouses; post stock adjustments after a stock count; view stock status and movement history. |
| A3 | **Production planner** (`production_planner`) | Maintain the bill of materials (net quantity and waste rate per material); create and schedule work orders; check material requirements and shortages for planned work orders; complete work orders (consume materials, add finished products). |
| A4 | **Purchasing officer** (part of `erp_admin` duties in v1; see assumption AS-14) | Maintain suppliers and their material offers (price, lead time, preferred flag); create purchase orders to a supplier for a warehouse; follow up late deliveries; react to materials below their reorder point. |
| A5 | **Accountant** (`accountant`) | Issue invoices for shipped orders (lines + 20 % VAT); record customer payments (one invoice may be paid in several payments); follow open balances, overdue invoices and monthly sales. |
| A6 | **HR officer** (`hr_officer`) | Maintain departments and employees (hire date, job title, manager, department); maintain salaries (confidential); view the employee directory. |
| A7 | **Administrator** (`erp_admin`) | Owns the schema; maintains warehouses, products, materials and list prices; manages roles and users; can read everything including salaries. |
| — | **Auditor** (`auditor`, not a business actor) | Reads every table, including the audit log, and changes nothing. |

> The scenario lists seven actors (A1–A7). The `auditor` role is added
> because Part I requires it. It is a reading role, not a business user.

### 2.1 Main use cases (task → data touched)

| Use case | Actor | Reads | Writes |
|---|---|---|---|
| UC1 Create sales order | Sales clerk | customer, product (list price), stock | sales_order (DRAFT), sales_order_line |
| UC2 Confirm sales order | Sales clerk | stock (on hand − reserved), customer open balance, credit limit | sales_order.status, stock.reserved |
| UC3 Cancel sales order | Sales clerk | sales_order | sales_order.status, stock.reserved (released) |
| UC4 Ship sales order | Warehouse clerk | sales_order, lines | stock_movement (ISSUE), stock, sales_order.status/shipped_at |
| UC5 Invoice order | Accountant | shipped order + lines | invoice, invoice_line, sales_order.status = INVOICED |
| UC6 Record payment | Accountant | invoice, earlier payments | payment |
| UC7 Create purchase order | Purchasing officer | supplier offers, stock | purchase_order, purchase_order_line |
| UC8 Receive delivery | Warehouse clerk | purchase_order_line (ordered, already received) | goods_receipt, stock_movement (RECEIPT), stock |
| UC9 Transfer stock | Warehouse clerk | stock | 2 × stock_movement (TRANSFER_OUT, TRANSFER_IN) |
| UC10 Stock adjustment | Warehouse clerk | stock | stock_movement (ADJUSTMENT) |
| UC11 Plan work order | Production planner | BOM, stock | work_order (PLANNED) |
| UC12 Complete work order | Production planner | BOM, stock | stock_movement (PRODUCTION_OUT per material, PRODUCTION_IN for product), work_order.status |
| UC13 Change list price | Administrator | product | product.list_price, audit_log |
| UC14 Maintain employee / salary | HR officer | employee | employee, audit_log (salary) |
| UC15 Reports | all (own area) | views | — |

---

## 3. Assumptions (added to the scenario)

| # | Assumption |
|---|---|
| AS-1 | All amounts are in Turkish lira (TRY) with 2 decimals. Quantities are `numeric(12,3)` because materials are measured in m², kg, litres, etc. Finished products are counted in whole pieces (`pcs`). |
| AS-2 | Materials and products share one code space, **item** (`M-014`, `P-CH-001`), because stock, the stock table and the movement ledger treat both the same way (see the specialization decision in the ER notes). |
| AS-3 | A sales order is fulfilled from **one** warehouse (the order's warehouse) and shipped **in one shipment**. Partial shipping is out of scope. |
| AS-4 | Each shipped sales order gets **exactly one invoice**, and the invoice has one line per order line. VAT is a flat 20 % on the invoice subtotal. |
| AS-5 | An invoice is due 30 days after its date unless the customer has other payment terms (`payment_terms_days`, default 30). |
| AS-6 | **Open balance** of a customer = (total of their invoices − payments) + (total of their CONFIRMED and SHIPPED but not yet invoiced orders, incl. VAT). BR5 uses this value. |
| AS-7 | A purchase order is for one supplier and one receiving warehouse. A purchase-order line can be received in any number of goods receipts (BR8). Line prices come from the supplier's offer, but can be negotiated. |
| AS-8 | A work order produces one product in one warehouse and consumes the materials **from that same warehouse**. |
| AS-9 | A stock transfer is two ledger rows (out of the source, into the target) written in one transaction. |
| AS-10 | Every employee belongs to exactly one department. Every employee except the general manager has exactly one manager, who is also an employee. |
| AS-11 | A sales representative is an employee of the Sales department. Every customer is assigned to one representative, who usually takes their orders (this is also used by the RLS bonus). |
| AS-12 | Reorder points are kept per material **per warehouse** (on the stock row), because the three warehouses have different demand. |
| AS-13 | Customers, suppliers, products and materials are never physically deleted once used. They get `is_active = false` (BR10). |
| AS-14 | There is no separate DB role for the purchasing officer in the scenario's role list. Purchasing tasks are done by `erp_admin` (or a later extra role). This does not change the schema. |
| AS-15 | Data covers the calendar year 2026 (1 January – 31 December 2026), time zone Europe/Istanbul. |

---

## 4. Business rules and where they will be enforced

The schema (M2) and the routines (Final) are not written yet. The table
below is the **enforcement plan** that the ER diagram was designed for. It
will be completed into the report's business-rule enforcement table.

| Rule | Statement (short) | Planned enforcement |
|---|---|---|
| **BR1** | Stock on hand of an item in a warehouse is never negative. | `CHECK (on_hand >= 0)` and `CHECK (reserved BETWEEN 0 AND on_hand)` on `erp.stock`. The stock row is changed only by the trigger on `stock_movement` (trigger 1), so a movement that would make it negative fails. Procedures check first so they can give a clear message (`insufficient stock for material M-014 in IST: need 12.5, available 8`). |
| **BR2** | Confirming a sales order needs every line's quantity available (on hand − reserved) in the order's warehouse; confirmation reserves the stock. | Procedure `erp.confirm_sales_order(order_id)`: locks the stock rows (`SELECT … FOR UPDATE`, in item order to avoid deadlocks), checks availability and increases `stock.reserved`. |
| **BR3** | Status moves only DRAFT → CONFIRMED → SHIPPED → INVOICED; CANCELLED only from DRAFT or CONFIRMED, and it releases reservations. | Enum type `erp.sales_order_status`; `BEFORE UPDATE OF status` trigger on `sales_order` (trigger 2) rejects invalid transitions. Cancellation through a procedure that releases `reserved`. |
| **BR4** | An order line stores the unit price at the time of sale. Later list-price changes never change old orders. | Column `sales_order_line.unit_price NOT NULL CHECK (> 0)`, copied from `product.list_price` by a `BEFORE INSERT` trigger when not given (trigger 3). There is no FK or view that reads the current list price for old lines. |
| **BR5** | Confirmation is rejected if customer open balance + order total > credit limit. | Function `erp.customer_open_balance(customer_id)` + check in `confirm_sales_order`, which first locks the customer row (`FOR UPDATE`) so two confirmations for one customer are serialized (write-skew experiment G2-4). |
| **BR6** | Every stock change is a row in the stock-movement ledger; current stock = sum of movements. | `erp.stock_movement` is insert-only (no UPDATE/DELETE privilege for any role). `AFTER INSERT` trigger (trigger 1) applies the signed quantity to `erp.stock`. Clerks have no write privilege on `erp.stock`. Consistency check query. |
| **BR7** | Completing a work order consumes net_quantity × (1 + waste_rate) × quantity of every BOM material and adds the products — all or nothing. | Procedure `erp.complete_work_order(work_order_id)`: one transaction writes one PRODUCTION_OUT movement per BOM line and one PRODUCTION_IN movement. Any failure (BR1) rolls back all of it. |
| **BR8** | A PO line can be received in parts; total received ≤ quantity ordered. | `goods_receipt` rows per delivery (`CHECK quantity > 0`); procedure `erp.receive_purchase_order_line(po_line_id, quantity)` locks the PO line and checks `received + quantity <= quantity_ordered`; a running `quantity_received` column with `CHECK (quantity_received <= quantity_ordered)`. |
| **BR9** | Invoice total = sum of lines + 20 % VAT; sum of payments ≤ invoice total. | `invoice.subtotal`, `vat_amount`, `total` with `CHECK (total = subtotal + vat_amount)` and `CHECK (vat_amount = round(subtotal * 0.20, 2))`; subtotal kept equal to the lines by the invoicing procedure (and verified by a consistency query). A trigger on `payment` (or the payment procedure, with the invoice row locked) rejects a payment that would make paid > total. |
| **BR10** | A referenced customer, supplier, product or material cannot be deleted; deleting a DRAFT order deletes its lines. | FKs from documents to master data with `ON DELETE RESTRICT`; `sales_order_line → sales_order ON DELETE CASCADE`, plus a `BEFORE DELETE` check that only DRAFT orders can be deleted. |
| **BR11** | Changes to list prices and salaries are written to an audit log (old, new, user, time). | `AFTER UPDATE OF list_price` on `product` and `AFTER UPDATE OF salary` on `employee` → audit trigger (trigger 4) inserting into `erp.audit_log(old_value jsonb, new_value jsonb, changed_by = current_user, changed_at = now())`. |
| **BR12** | Only HR and administrators can read salaries. | Privileges: `SELECT` on `employee` only for `hr_officer` and `erp_admin` (or a column-level grant without `salary`); all other roles use `erp.v_employee_directory`, which has no salary column. |

---

## 5. Data that must be stored (summary)

| Area | Data |
|---|---|
| Organisation | departments; employees (name, email, phone, hire date, job title, **salary**, department, manager) |
| Locations | warehouses (code, name, city, address) |
| Items | item supertype (code, name, unit, active flag); products (category, list price); materials (material type); BOM lines (product, material, net quantity, waste rate) |
| Stock | current stock per item × warehouse (on hand, reserved, reorder point); stock-movement ledger (type, signed quantity, time, user, source document) |
| Purchasing | suppliers; supplier–material offers (price, lead time, preferred); purchase orders and lines; goods receipts |
| Sales | customers (type, city, phones, credit limit, payment terms, assigned rep); sales orders and lines (unit price at time of sale) |
| Production | work orders (product, warehouse, quantity, status, planned and completion dates) |
| Finance | invoices and invoice lines; payments |
| Control | audit log |

Minimum volumes for M2 (from the scenario): 3 warehouses, 6 departments,
25 employees, 50 customers in ≥ 8 cities, 12 suppliers, 20 products,
60 materials, a BOM for every product, 120 offers, 400 sales orders /
1,200 lines, 100 purchase orders, 60 work orders, every shipped order
invoiced, 250 payments, and +300,000 historic `stock_movement` rows for
the performance experiments.

---

## 6. Required object names (fixed by the scenario)

- **Tables:** `erp.customer`, `erp.supplier`, `erp.product`, `erp.material`, `erp.warehouse`, `erp.sales_order`, `erp.sales_order_line`, `erp.purchase_order`, `erp.work_order`, `erp.stock_movement`, `erp.employee`, `erp.audit_log`
- **Views:** `erp.v_stock_status`, `erp.v_open_sales_orders`, `erp.v_monthly_sales`, `erp.v_customer_balance`, `erp.v_employee_directory`
- **Functions:** `erp.material_requirements(product_id, quantity)` (table function), `erp.order_total(order_id)`, `erp.customer_open_balance(customer_id)`
- **Procedures:** `erp.confirm_sales_order(order_id)`, `erp.ship_sales_order(order_id)`, `erp.receive_purchase_order_line(po_line_id, quantity)`, `erp.complete_work_order(work_order_id)`
- **Roles:** `erp_admin`, `sales_clerk`, `warehouse_clerk`, `production_planner`, `accountant`, `hr_officer`, `auditor`

The ER diagram v1 uses these names for its entities wherever a name is fixed.
