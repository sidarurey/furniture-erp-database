-- =====================================================================
-- 02_functions.sql — functions and procedures of scenario S1 (Part H)
--
-- Functions (read only, STABLE):
--   erp.material_requirements(product_id, quantity)  table function (BR7)
--   erp.order_total(order_id)                         net total of an order (BR4, BR9)
--   erp.customer_open_balance(customer_id)            receivables (BR5)
--   erp.current_employee_id()                         employee of the logged-in user
-- Procedures (change data, SECURITY DEFINER):
--   erp.confirm_sales_order(order_id)                 BR2, BR3, BR5
--   erp.ship_sales_order(order_id)                    BR1, BR3, BR6, BR9
--   erp.receive_purchase_order_line(po_line_id, quantity)   BR6, BR8
--   erp.complete_work_order(work_order_id)            BR1, BR6, BR7
--
-- The functions raise a clear error for an id that does not exist, instead
-- of silently returning 0 or no rows.
-- =====================================================================
SET client_min_messages = warning;
SET search_path = erp, public;

-- ---------------------------------------------------------------------
-- material_requirements: the materials needed to make p_quantity units of
-- a product, using the BOM (BR7: net_quantity × (1 + waste_rate) × quantity,
-- rounded to the 3 decimals of a stock quantity), and how much of each is
-- available (on hand - reserved, summed over the warehouses). shortage > 0
-- means the work order cannot be completed yet.
--   SELECT * FROM erp.material_requirements(9, 40);   -- 40 walnut dining tables
-- ---------------------------------------------------------------------
CREATE FUNCTION erp.material_requirements(p_product_id integer, p_quantity numeric)
RETURNS TABLE (
    material_id        integer,
    material_code      varchar,
    material_name      varchar,
    unit               erp.unit_of_measure,
    required_quantity  numeric,
    available_quantity numeric,
    shortage           numeric
)
LANGUAGE plpgsql
STABLE
AS $$
BEGIN
    IF p_quantity IS NULL OR p_quantity <= 0 THEN
        RAISE EXCEPTION 'quantity must be positive, got %', p_quantity
            USING ERRCODE = 'invalid_parameter_value';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM erp.product p WHERE p.product_id = p_product_id) THEN
        RAISE EXCEPTION 'product % does not exist', p_product_id
            USING ERRCODE = 'no_data_found';
    END IF;

    RETURN QUERY
    SELECT b.material_id,
           i.item_code,
           i.name,
           i.unit,
           round(b.net_quantity * (1 + b.waste_rate) * p_quantity, 3)  AS required_quantity,
           coalesce(st.available, 0)                                   AS available_quantity,
           greatest(round(b.net_quantity * (1 + b.waste_rate) * p_quantity, 3)
                    - coalesce(st.available, 0), 0)                    AS shortage
    FROM erp.bom_line b
    JOIN erp.item i ON i.item_id = b.material_id
    LEFT JOIN (SELECT s.item_id, sum(s.on_hand - s.reserved) AS available
               FROM erp.stock s GROUP BY s.item_id) st ON st.item_id = b.material_id
    WHERE b.product_id = p_product_id
    ORDER BY i.item_code;
END;
$$;

COMMENT ON FUNCTION erp.material_requirements(integer, numeric) IS
    'Materials needed for a quantity of a product (BOM, waste included, BR7) with available stock and shortage.';

-- ---------------------------------------------------------------------
-- order_total: the net total of a sales order = sum of its line totals
-- (quantity × the unit price stored on the line, BR4). VAT is not
-- included; the invoice adds 20 % (BR9). Trigger 3 keeps
-- sales_order.total_amount equal to this value.
-- ---------------------------------------------------------------------
CREATE FUNCTION erp.order_total(p_order_id integer)
RETURNS numeric
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_total numeric;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM erp.sales_order o WHERE o.order_id = p_order_id) THEN
        RAISE EXCEPTION 'sales order % does not exist', p_order_id
            USING ERRCODE = 'no_data_found';
    END IF;
    SELECT coalesce(sum(l.line_total), 0) INTO v_total
    FROM erp.sales_order_line l
    WHERE l.order_id = p_order_id;
    RETURN v_total;
END;
$$;

COMMENT ON FUNCTION erp.order_total(integer) IS
    'Net total of a sales order: sum of quantity × stored unit price of its lines (no VAT).';

-- ---------------------------------------------------------------------
-- customer_open_balance: what the customer still owes = the totals of its
-- invoices (VAT included) - the payments on them. Used by the credit check
-- of confirm_sales_order (BR5) and shown in v_customer_balance.
-- ---------------------------------------------------------------------
CREATE FUNCTION erp.customer_open_balance(p_customer_id integer)
RETURNS numeric
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_invoiced numeric;
    v_paid     numeric;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM erp.customer c WHERE c.customer_id = p_customer_id) THEN
        RAISE EXCEPTION 'customer % does not exist', p_customer_id
            USING ERRCODE = 'no_data_found';
    END IF;

    SELECT coalesce(sum(i.total), 0) INTO v_invoiced
    FROM erp.invoice i
    JOIN erp.sales_order o ON o.order_id = i.order_id
    WHERE o.customer_id = p_customer_id;

    SELECT coalesce(sum(p.amount), 0) INTO v_paid
    FROM erp.payment p
    JOIN erp.invoice i     ON i.invoice_id = p.invoice_id
    JOIN erp.sales_order o ON o.order_id = i.order_id
    WHERE o.customer_id = p_customer_id;

    RETURN v_invoiced - v_paid;
END;
$$;

COMMENT ON FUNCTION erp.customer_open_balance(integer) IS
    'Open balance of a customer: invoice totals (VAT included) minus payments (BR5).';

-- ---------------------------------------------------------------------
-- current_employee_id: the employee who is logged in. A login name is the
-- local part of the employee's e-mail (mert.kaya for
-- mert.kaya@cinarmobilya.com.tr). session_user is used, not current_user:
-- inside a SECURITY DEFINER procedure current_user is the owner of the
-- procedure, session_user is still the person who logged in. Returns NULL
-- for a login that is not an employee (e.g. the database owner).
-- Used by the procedures (who received / created) and by the row-level
-- security policy of 05_security.sql.
-- ---------------------------------------------------------------------
CREATE FUNCTION erp.current_employee_id()
RETURNS integer
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = erp, pg_temp
AS $$
    SELECT e.employee_id
    FROM erp.employee e
    WHERE split_part(e.email, '@', 1) = session_user::text
      AND e.is_active;
$$;

COMMENT ON FUNCTION erp.current_employee_id() IS
    'employee_id of the logged-in user (login = local part of the e-mail), NULL if none.';

-- =====================================================================
-- PROCEDURES
--
-- Atomicity (G1). A procedure is one unit of work: called on its own
-- (CALL ... in autocommit) it runs in its own transaction, called inside a
-- transaction it is part of that transaction. Either way, when any step
-- raises an exception nothing of the procedure stays: earlier movements,
-- reservations, receipts or status changes are undone with it. The
-- procedures do not COMMIT themselves, so a caller can combine several of
-- them in one transaction (sql/20_tests.sql shows the rollbacks).
--
-- Security. They are SECURITY DEFINER: the clerk roles have no UPDATE right
-- on erp.stock or erp.sales_order.status, so the only way they can change
-- stock and reservations is through these checked procedures (05_security).
-- SET search_path = erp, pg_temp fixes name lookup inside the procedure:
-- without it, a caller could create e.g. a table or function "stock" in a
-- schema of their own, put it first in their search_path and make the
-- procedure, running with the owner's rights, use their object. pg_temp is
-- listed last so temporary objects can never hide ours.
--
-- Ledger rows get created_by = session_user (the real user, see
-- current_employee_id above), not the default current_user, which inside
-- the procedure would be the owner.
--
-- Messages name the document, the item and the numbers, e.g.
--   insufficient stock for material M-014 in IST: need 12.5, available 8
-- =====================================================================

-- ---------------------------------------------------------------------
-- confirm_sales_order (BR2, BR3, BR5)
--   1. the order must exist, be DRAFT and have lines
--   2. credit check (BR5): open balance + the customer's other CONFIRMED or
--      SHIPPED (not yet invoiced) orders + this order, orders counted with
--      20 % VAT, must not exceed the credit limit. The customer row is
--      locked first (FOR UPDATE): two confirmations for the same customer
--      are checked one after the other, otherwise both could pass
--      (write skew, concurrency experiment 4).
--   3. every line must be available (on hand - reserved) in the order's
--      warehouse; the stock rows are locked in product_id order, so two
--      confirmations never lock the same rows in opposite order (deadlock,
--      experiment 3). The available quantity is reserved.
--   4. status DRAFT -> CONFIRMED (trigger 2 sets confirmed_at).
--
-- Nested BEGIN ... EXCEPTION: step 3 runs in an inner block, i.e. a
-- subtransaction (an implicit SAVEPOINT). If line 3 of an order fails, the
-- reservations already made for lines 1 and 2 are rolled back to that
-- savepoint, and the handler raises ONE clear message that names the
-- order, the product and the numbers, together with the original error.
-- ---------------------------------------------------------------------
CREATE PROCEDURE erp.confirm_sales_order(p_order_id integer)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = erp, pg_temp
AS $$
DECLARE
    v_order     erp.sales_order%ROWTYPE;
    v_customer  erp.customer%ROWTYPE;
    v_wh_code   text;
    v_open      numeric;
    v_committed numeric;
    v_this      numeric;
    v_line      record;
    v_stock     erp.stock%ROWTYPE;
    v_msg       text;
    v_detail    text;
BEGIN
    SELECT * INTO v_order FROM erp.sales_order WHERE order_id = p_order_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'sales order % does not exist', p_order_id USING ERRCODE = 'no_data_found';
    END IF;
    IF v_order.status <> 'DRAFT' THEN
        RAISE EXCEPTION 'sales order % is % and cannot be confirmed; only DRAFT orders can be confirmed',
            v_order.order_no, v_order.status
            USING ERRCODE = 'check_violation', HINT = 'BR3';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM erp.sales_order_line WHERE order_id = p_order_id) THEN
        RAISE EXCEPTION 'sales order % has no lines and cannot be confirmed', v_order.order_no
            USING ERRCODE = 'check_violation';
    END IF;
    -- A sales clerk confirms only orders of the customers assigned to them.
    -- Row-level security (05_security.sql) does not protect this: the
    -- procedure runs as its owner, who bypasses RLS, so the check is
    -- repeated here for a login that is a member of sales_clerk.
    IF EXISTS (SELECT 1 FROM pg_auth_members m
               JOIN pg_roles r ON r.oid = m.roleid
               JOIN pg_roles u ON u.oid = m.member
               WHERE r.rolname = 'sales_clerk' AND u.rolname = session_user)
       AND (SELECT c.sales_rep_id FROM erp.customer c WHERE c.customer_id = v_order.customer_id)
           IS DISTINCT FROM erp.current_employee_id() THEN
        RAISE EXCEPTION 'sales order % belongs to a customer of another sales representative; % cannot confirm it',
            v_order.order_no, session_user
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- BR5: credit check, customer locked
    SELECT * INTO v_customer FROM erp.customer WHERE customer_id = v_order.customer_id FOR UPDATE;
    IF NOT v_customer.is_active THEN
        RAISE EXCEPTION 'customer % (%) is inactive; its orders cannot be confirmed',
            v_customer.customer_no, v_customer.name USING ERRCODE = 'check_violation';
    END IF;
    v_open := erp.customer_open_balance(v_customer.customer_id);
    SELECT coalesce(sum(round(o.total_amount * 1.2, 2)), 0) INTO v_committed
    FROM erp.sales_order o
    WHERE o.customer_id = v_customer.customer_id
      AND o.status IN ('CONFIRMED', 'SHIPPED')
      AND o.order_id <> p_order_id;
    v_this := round(v_order.total_amount * 1.2, 2);
    IF v_open + v_committed + v_this > v_customer.credit_limit THEN
        RAISE EXCEPTION 'credit limit of customer % (%) exceeded by order %: open balance % + confirmed orders % + this order % = %, credit limit %',
            v_customer.customer_no, v_customer.name, v_order.order_no,
            v_open, v_committed, v_this, v_open + v_committed + v_this, v_customer.credit_limit
            USING ERRCODE = 'check_violation', HINT = 'BR5: amounts include 20 % VAT';
    END IF;

    -- BR2: availability and reservation, all lines or none
    SELECT code INTO v_wh_code FROM erp.warehouse WHERE warehouse_id = v_order.warehouse_id;
    BEGIN
        FOR v_line IN
            SELECT l.line_no, l.product_id, l.quantity, i.item_code
            FROM erp.sales_order_line l JOIN erp.item i ON i.item_id = l.product_id
            WHERE l.order_id = p_order_id
            ORDER BY l.product_id
        LOOP
            SELECT * INTO v_stock FROM erp.stock
            WHERE item_id = v_line.product_id AND warehouse_id = v_order.warehouse_id
            FOR UPDATE;
            IF NOT FOUND OR v_stock.on_hand - v_stock.reserved < v_line.quantity THEN
                RAISE EXCEPTION 'insufficient stock for product % in %: need %, available %',
                    v_line.item_code, v_wh_code, trim_scale(v_line.quantity),
                    trim_scale(coalesce(v_stock.on_hand - v_stock.reserved, 0))
                    USING ERRCODE = 'check_violation';
            END IF;
            UPDATE erp.stock SET reserved = reserved + v_line.quantity
            WHERE item_id = v_line.product_id AND warehouse_id = v_order.warehouse_id;
        END LOOP;
    EXCEPTION WHEN check_violation THEN
        -- the inner block's savepoint has undone the reservations of the
        -- earlier lines; report the failure for the whole order
        GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT, v_detail = PG_EXCEPTION_DETAIL;
        RAISE EXCEPTION 'sales order % cannot be confirmed: %', v_order.order_no, v_msg
            USING ERRCODE = 'check_violation', DETAIL = v_detail,
                  HINT = 'BR2: no line was reserved; the order stays DRAFT';
    END;

    UPDATE erp.sales_order SET status = 'CONFIRMED' WHERE order_id = p_order_id;
    RAISE NOTICE 'sales order % confirmed: % reserved in %, total with VAT %',
        v_order.order_no,
        (SELECT count(*) || ' line(s)' FROM erp.sales_order_line WHERE order_id = p_order_id),
        v_wh_code, v_this;
END;
$$;

COMMENT ON PROCEDURE erp.confirm_sales_order(integer) IS
    'DRAFT -> CONFIRMED: credit check (BR5), availability and reservation of every line (BR2).';

-- ---------------------------------------------------------------------
-- ship_sales_order (BR1, BR3, BR6, BR9)
--   1. the order must be CONFIRMED (its stock is reserved)
--   2. for every line: release the reservation and book an ISSUE movement
--      (trigger 1 lowers on_hand; BR1 can never fail for reserved stock,
--      but if it does, e.g. after a wrong adjustment, everything is undone)
--   3. status CONFIRMED -> SHIPPED (trigger 2 sets shipped_at)
--   4. every shipped order is invoiced on the shipping day: invoice with
--      one line per order line, subtotal = order total, VAT 20 % (BR9),
--      due date = today + the customer's payment terms; status -> INVOICED
-- ---------------------------------------------------------------------
CREATE PROCEDURE erp.ship_sales_order(p_order_id integer)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = erp, pg_temp
AS $$
DECLARE
    v_order      erp.sales_order%ROWTYPE;
    v_wh_code    text;
    v_line       record;
    v_stock      erp.stock%ROWTYPE;
    v_terms      smallint;
    v_invoice_no text;
    v_invoice_id integer;
    v_subtotal   numeric;
BEGIN
    SELECT * INTO v_order FROM erp.sales_order WHERE order_id = p_order_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'sales order % does not exist', p_order_id USING ERRCODE = 'no_data_found';
    END IF;
    IF v_order.status <> 'CONFIRMED' THEN
        RAISE EXCEPTION 'sales order % is % and cannot be shipped; only CONFIRMED orders can be shipped',
            v_order.order_no, v_order.status
            USING ERRCODE = 'check_violation', HINT = 'BR3';
    END IF;
    SELECT code INTO v_wh_code FROM erp.warehouse WHERE warehouse_id = v_order.warehouse_id;

    FOR v_line IN
        SELECT l.line_no, l.product_id, l.quantity, i.item_code
        FROM erp.sales_order_line l JOIN erp.item i ON i.item_id = l.product_id
        WHERE l.order_id = p_order_id
        ORDER BY l.product_id
    LOOP
        SELECT * INTO v_stock FROM erp.stock
        WHERE item_id = v_line.product_id AND warehouse_id = v_order.warehouse_id
        FOR UPDATE;
        IF v_stock.reserved < v_line.quantity OR v_stock.on_hand < v_line.quantity THEN
            RAISE EXCEPTION 'insufficient stock for product % in %: need %, on hand %, reserved %',
                v_line.item_code, v_wh_code, trim_scale(v_line.quantity),
                trim_scale(v_stock.on_hand), trim_scale(v_stock.reserved)
                USING ERRCODE = 'check_violation', HINT = 'BR1/BR2: the order''s reservation is missing';
        END IF;
        -- release the reservation first, then take the stock out (trigger 1)
        UPDATE erp.stock SET reserved = reserved - v_line.quantity
        WHERE item_id = v_line.product_id AND warehouse_id = v_order.warehouse_id;
        INSERT INTO erp.stock_movement (item_id, warehouse_id, movement_type, quantity,
                                        sales_order_id, created_by, note)
        VALUES (v_line.product_id, v_order.warehouse_id, 'ISSUE', -v_line.quantity,
                p_order_id, session_user, 'Shipment of ' || v_order.order_no || ' line ' || v_line.line_no);
    END LOOP;

    UPDATE erp.sales_order SET status = 'SHIPPED' WHERE order_id = p_order_id;

    -- invoice (BR9). The number continues the series of the current year.
    SELECT c.payment_terms_days INTO v_terms FROM erp.customer c WHERE c.customer_id = v_order.customer_id;
    SELECT 'INV-' || to_char(current_date, 'YYYY') || '-' ||
           lpad((coalesce(max(split_part(invoice_no, '-', 3)::integer), 0) + 1)::text, 4, '0')
    INTO v_invoice_no
    FROM erp.invoice
    WHERE invoice_no LIKE 'INV-' || to_char(current_date, 'YYYY') || '-%';

    v_subtotal := erp.order_total(p_order_id);
    INSERT INTO erp.invoice (invoice_no, order_id, invoice_date, due_date, subtotal, vat_amount, total)
    VALUES (v_invoice_no, p_order_id, current_date, current_date + v_terms,
            v_subtotal, round(v_subtotal * 0.2, 2), v_subtotal + round(v_subtotal * 0.2, 2))
    RETURNING invoice_id INTO v_invoice_id;

    INSERT INTO erp.invoice_line (invoice_id, line_no, order_id, order_line_no, quantity, unit_price)
    SELECT v_invoice_id, l.line_no, l.order_id, l.line_no, l.quantity, l.unit_price
    FROM erp.sales_order_line l
    WHERE l.order_id = p_order_id;

    UPDATE erp.sales_order SET status = 'INVOICED' WHERE order_id = p_order_id;
    RAISE NOTICE 'sales order % shipped from % and invoiced as % (total % incl. VAT)',
        v_order.order_no, v_wh_code, v_invoice_no, v_subtotal + round(v_subtotal * 0.2, 2);
END;
$$;

COMMENT ON PROCEDURE erp.ship_sales_order(integer) IS
    'CONFIRMED -> SHIPPED -> INVOICED: releases reservations, books ISSUE movements, creates the invoice (BR9).';

-- ---------------------------------------------------------------------
-- receive_purchase_order_line (BR6, BR8)
--   A delivery of p_quantity for one PO line. The line is locked
--   (FOR UPDATE), so two receipts of the same line are checked one after
--   the other: received + quantity <= ordered (BR8). It writes the goods
--   receipt, a RECEIPT movement (trigger 1 raises on_hand) and the running
--   quantity_received, then sets the PO to PARTIALLY_RECEIVED or RECEIVED.
--   received_by is the logged-in employee; p_received_by can name one
--   explicitly (e.g. when the administrator books a receipt for a clerk).
-- ---------------------------------------------------------------------
CREATE PROCEDURE erp.receive_purchase_order_line(p_po_line_id integer, p_quantity numeric,
                                                 p_received_by integer DEFAULT NULL)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = erp, pg_temp
AS $$
DECLARE
    v_line      erp.purchase_order_line%ROWTYPE;
    v_po        erp.purchase_order%ROWTYPE;
    v_code      text;
    v_wh_code   text;
    v_by        integer;
    v_receipt   integer;
    v_open      numeric;
BEGIN
    IF p_quantity IS NULL OR p_quantity <= 0 THEN
        RAISE EXCEPTION 'received quantity must be positive, got %', p_quantity
            USING ERRCODE = 'invalid_parameter_value', HINT = 'BR8';
    END IF;
    SELECT * INTO v_line FROM erp.purchase_order_line WHERE po_line_id = p_po_line_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'purchase order line % does not exist', p_po_line_id USING ERRCODE = 'no_data_found';
    END IF;
    SELECT * INTO v_po FROM erp.purchase_order WHERE po_id = v_line.po_id FOR UPDATE;
    SELECT item_code INTO v_code FROM erp.item WHERE item_id = v_line.material_id;
    SELECT code INTO v_wh_code FROM erp.warehouse WHERE warehouse_id = v_po.warehouse_id;

    IF v_po.status NOT IN ('ORDERED', 'PARTIALLY_RECEIVED') THEN
        RAISE EXCEPTION 'purchase order % is % and cannot be received; only ORDERED or PARTIALLY_RECEIVED orders can',
            v_po.po_no, v_po.status USING ERRCODE = 'check_violation';
    END IF;
    v_open := v_line.quantity_ordered - v_line.quantity_received;
    IF p_quantity > v_open THEN
        RAISE EXCEPTION 'receipt of % for % line % (material %) exceeds the order: ordered %, already received %, open %',
            trim_scale(p_quantity), v_po.po_no, v_line.line_no, v_code,
            trim_scale(v_line.quantity_ordered), trim_scale(v_line.quantity_received), trim_scale(v_open)
            USING ERRCODE = 'check_violation', HINT = 'BR8';
    END IF;

    v_by := coalesce(p_received_by, erp.current_employee_id());
    IF v_by IS NULL THEN
        RAISE EXCEPTION 'login % is not an employee; pass p_received_by', session_user
            USING ERRCODE = 'invalid_parameter_value';
    END IF;

    -- a material received into a warehouse for the first time gets its stock row
    INSERT INTO erp.stock (item_id, warehouse_id) VALUES (v_line.material_id, v_po.warehouse_id)
    ON CONFLICT DO NOTHING;

    INSERT INTO erp.goods_receipt (po_line_id, quantity, received_by)
    VALUES (p_po_line_id, p_quantity, v_by)
    RETURNING receipt_id INTO v_receipt;

    INSERT INTO erp.stock_movement (item_id, warehouse_id, movement_type, quantity, receipt_id, created_by, note)
    VALUES (v_line.material_id, v_po.warehouse_id, 'RECEIPT', p_quantity, v_receipt, session_user,
            'Receipt of ' || v_po.po_no || ' line ' || v_line.line_no);

    UPDATE erp.purchase_order_line SET quantity_received = quantity_received + p_quantity
    WHERE po_line_id = p_po_line_id;

    UPDATE erp.purchase_order
    SET status = CASE WHEN EXISTS (SELECT 1 FROM erp.purchase_order_line l
                                   WHERE l.po_id = v_po.po_id AND l.quantity_received < l.quantity_ordered)
                      THEN 'PARTIALLY_RECEIVED' ELSE 'RECEIVED' END::erp.po_status
    WHERE po_id = v_po.po_id;

    RAISE NOTICE 'received % of material % for % line % into %: % of % received',
        trim_scale(p_quantity), v_code, v_po.po_no, v_line.line_no, v_wh_code,
        trim_scale(v_line.quantity_received + p_quantity), trim_scale(v_line.quantity_ordered);
END;
$$;

COMMENT ON PROCEDURE erp.receive_purchase_order_line(integer, numeric, integer) IS
    'Partial or full receipt of a PO line (BR8): goods receipt + RECEIPT movement + PO status.';

-- ---------------------------------------------------------------------
-- complete_work_order (BR1, BR6, BR7)
--   All or nothing: for every BOM material one PRODUCTION_OUT movement of
--   round(net_quantity * (1 + waste_rate) * quantity, 3) from the work
--   order's warehouse, then one PRODUCTION_IN movement of the product.
--   Materials are taken in item_code order (a fixed lock order). If any
--   material is short, the exception undoes the movements already written
--   for the earlier materials: the work order stays RELEASED and no stock
--   changes (sql/20_tests.sql, G1).
-- ---------------------------------------------------------------------
CREATE PROCEDURE erp.complete_work_order(p_work_order_id integer)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = erp, pg_temp
AS $$
DECLARE
    v_wo      erp.work_order%ROWTYPE;
    v_wh_code text;
    v_mat     record;
    v_stock   erp.stock%ROWTYPE;
    v_n       integer := 0;
BEGIN
    SELECT * INTO v_wo FROM erp.work_order WHERE work_order_id = p_work_order_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'work order % does not exist', p_work_order_id USING ERRCODE = 'no_data_found';
    END IF;
    IF v_wo.status <> 'RELEASED' THEN
        RAISE EXCEPTION 'work order % is % and cannot be completed; only RELEASED work orders can be completed',
            v_wo.wo_no, v_wo.status USING ERRCODE = 'check_violation';
    END IF;
    IF current_date < v_wo.planned_start THEN
        RAISE EXCEPTION 'work order % starts on % and cannot be completed before that', v_wo.wo_no, v_wo.planned_start
            USING ERRCODE = 'check_violation';
    END IF;
    SELECT code INTO v_wh_code FROM erp.warehouse WHERE warehouse_id = v_wo.warehouse_id;

    FOR v_mat IN
        SELECT b.material_id, i.item_code,
               round(b.net_quantity * (1 + b.waste_rate) * v_wo.quantity, 3) AS need
        FROM erp.bom_line b JOIN erp.item i ON i.item_id = b.material_id
        WHERE b.product_id = v_wo.product_id
        ORDER BY i.item_code
    LOOP
        SELECT * INTO v_stock FROM erp.stock
        WHERE item_id = v_mat.material_id AND warehouse_id = v_wo.warehouse_id
        FOR UPDATE;
        IF NOT FOUND OR v_stock.on_hand - v_stock.reserved < v_mat.need THEN
            RAISE EXCEPTION 'insufficient stock for material % in %: need %, available %',
                v_mat.item_code, v_wh_code, trim_scale(v_mat.need),
                trim_scale(coalesce(v_stock.on_hand - v_stock.reserved, 0))
                USING ERRCODE = 'check_violation',
                      HINT = format('BR7: work order %s is not completed, no material was consumed', v_wo.wo_no);
        END IF;
        INSERT INTO erp.stock_movement (item_id, warehouse_id, movement_type, quantity, work_order_id, created_by, note)
        VALUES (v_mat.material_id, v_wo.warehouse_id, 'PRODUCTION_OUT', -v_mat.need, p_work_order_id, session_user,
                'Consumption of ' || v_wo.wo_no);
        v_n := v_n + 1;
    END LOOP;

    IF v_n = 0 THEN
        RAISE EXCEPTION 'product of work order % has no bill of materials', v_wo.wo_no
            USING ERRCODE = 'check_violation';
    END IF;

    INSERT INTO erp.stock (item_id, warehouse_id) VALUES (v_wo.product_id, v_wo.warehouse_id)
    ON CONFLICT DO NOTHING;
    INSERT INTO erp.stock_movement (item_id, warehouse_id, movement_type, quantity, work_order_id, created_by, note)
    VALUES (v_wo.product_id, v_wo.warehouse_id, 'PRODUCTION_IN', v_wo.quantity, p_work_order_id, session_user,
            'Output of ' || v_wo.wo_no);

    UPDATE erp.work_order SET status = 'COMPLETED', completed_at = now() WHERE work_order_id = p_work_order_id;
    RAISE NOTICE 'work order % completed: % materials consumed, % pcs of % added in %',
        v_wo.wo_no, v_n, trim_scale(v_wo.quantity),
        (SELECT item_code FROM erp.item WHERE item_id = v_wo.product_id), v_wh_code;
END;
$$;

COMMENT ON PROCEDURE erp.complete_work_order(integer) IS
    'RELEASED -> COMPLETED: PRODUCTION_OUT of every BOM material and PRODUCTION_IN of the product, all or nothing (BR7).';
