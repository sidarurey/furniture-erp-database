-- =====================================================================
-- 03_triggers.sql — triggers of scenario S1 (Part H)
--
-- The four required triggers:
--   1. trg_stock_movement_apply     after a stock_movement insert, update the
--                                   current stock table (BR1, BR6)
--   2. trg_sales_order_status       before a sales_order status update, reject
--                                   invalid transitions; cancelling a
--                                   CONFIRMED order releases its reservations (BR3)
--   3. trg_sales_order_line_price   on sales_order_line insert, fill the unit
--      trg_sales_order_line_total   price from the current list price if not
--                                   given (BR4), and keep the order total equal
--                                   to the sum of the lines
--   4. trg_product_audit            price and salary changes are written to
--      trg_employee_audit           audit_log as jsonb with current_user and now() (BR11)
-- Additional triggers for rules that a CHECK cannot express:
--   5. trg_stock_movement_immutable the ledger is append-only (BR6)
--   6. trg_sales_order_delete       only DRAFT orders can be deleted (BR10)
--   7. trg_payment_limit            payments never exceed the invoice total (BR9)
--   8. trg_audit_log_immutable      the audit log is append-only (BR11)
--
-- Trigger functions that change balance tables (stock, sales_order totals)
-- are SECURITY DEFINER with a fixed search_path: the clerk roles
-- have no UPDATE right on stock or INSERT right on audit_log (05_security),
-- yet their allowed actions must still update the balances. The fixed search_path (erp, pg_temp) stops a caller from
-- putting their own objects in front of ours (see 05_security.sql).
-- =====================================================================
SET client_min_messages = warning;
SET search_path = erp, public;

-- ---------------------------------------------------------------------
-- 1. Stock movement → current stock (BR1, BR6)
-- Every movement changes on_hand of its (item, warehouse) by its signed
-- quantity, in the same transaction, so stock = sum of the ledger always.
-- The row is locked by the UPDATE, so two concurrent movements on the same
-- stock row are applied one after the other (no lost update).
-- ---------------------------------------------------------------------
CREATE FUNCTION erp.tf_stock_movement_apply()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = erp, pg_temp
AS $$
DECLARE
    v_on_hand  numeric;
    v_reserved numeric;
BEGIN
    -- lock the stock row first: concurrent movements of the same item and
    -- warehouse wait here and then see the new balance (no lost update)
    SELECT on_hand, reserved INTO v_on_hand, v_reserved
    FROM erp.stock
    WHERE item_id = NEW.item_id AND warehouse_id = NEW.warehouse_id
    FOR UPDATE;

    IF NOT FOUND THEN            -- cannot happen because of sm_stock_fk, kept for clarity
        RAISE EXCEPTION 'no stock row for item % in warehouse %', NEW.item_id, NEW.warehouse_id;
    END IF;

    -- an outgoing movement may take only the available stock (on hand -
    -- reserved). Shipping a reserved order first releases its reservation
    -- (ship_sales_order) and then books the ISSUE.
    IF v_on_hand + NEW.quantity < v_reserved THEN
        RAISE EXCEPTION 'insufficient stock for % in %: need %, available %',
            (SELECT item_code FROM erp.item WHERE item_id = NEW.item_id),
            (SELECT code FROM erp.warehouse WHERE warehouse_id = NEW.warehouse_id),
            trim_scale(abs(NEW.quantity)), trim_scale(v_on_hand - v_reserved)
            USING ERRCODE = 'check_violation',
                  HINT = 'BR1: stock on hand is never negative and reserved stock stays for its order';
    END IF;

    UPDATE erp.stock
    SET on_hand = on_hand + NEW.quantity
    WHERE item_id = NEW.item_id AND warehouse_id = NEW.warehouse_id;
    RETURN NULL;   -- AFTER trigger: the return value is ignored
END;
$$;

CREATE TRIGGER trg_stock_movement_apply
AFTER INSERT ON erp.stock_movement
FOR EACH ROW EXECUTE FUNCTION erp.tf_stock_movement_apply();

-- ---------------------------------------------------------------------
-- 2. Sales order status flow (BR3)
--   DRAFT → CONFIRMED → SHIPPED → INVOICED, and DRAFT/CONFIRMED → CANCELLED.
-- The matching timestamp is filled in when the caller did not set it.
-- Cancelling a CONFIRMED order releases the stock it reserved.
-- (The checks of BR2/BR5 at confirmation are in confirm_sales_order.)
-- ---------------------------------------------------------------------
CREATE FUNCTION erp.tf_sales_order_status()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = erp, pg_temp
AS $$
BEGIN
    IF NOT ((OLD.status = 'DRAFT'     AND NEW.status IN ('CONFIRMED', 'CANCELLED'))
         OR (OLD.status = 'CONFIRMED' AND NEW.status IN ('SHIPPED', 'CANCELLED'))
         OR (OLD.status = 'SHIPPED'   AND NEW.status = 'INVOICED')) THEN
        RAISE EXCEPTION 'invalid status change of sales order %: % -> %', OLD.order_no, OLD.status, NEW.status
            USING ERRCODE = 'check_violation',
                  HINT = 'BR3: DRAFT -> CONFIRMED -> SHIPPED -> INVOICED; CANCELLED only from DRAFT or CONFIRMED';
    END IF;

    CASE NEW.status
        WHEN 'CONFIRMED' THEN NEW.confirmed_at := coalesce(NEW.confirmed_at, now());
        WHEN 'SHIPPED'   THEN NEW.shipped_at   := coalesce(NEW.shipped_at, now());
        WHEN 'CANCELLED' THEN NEW.cancelled_at := coalesce(NEW.cancelled_at, now());
        ELSE NULL;
    END CASE;

    IF OLD.status = 'CONFIRMED' AND NEW.status = 'CANCELLED' THEN
        -- release the reservations of the order's lines (BR3)
        UPDATE erp.stock s
        SET reserved = s.reserved - l.quantity
        FROM erp.sales_order_line l
        WHERE l.order_id = OLD.order_id
          AND s.item_id = l.product_id
          AND s.warehouse_id = OLD.warehouse_id;
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_sales_order_status
BEFORE UPDATE OF status ON erp.sales_order
FOR EACH ROW
WHEN (OLD.status IS DISTINCT FROM NEW.status)
EXECUTE FUNCTION erp.tf_sales_order_status();

-- ---------------------------------------------------------------------
-- 3a. Unit price of a new order line (BR4)
-- If the line comes without a unit price, it gets the product's current
-- list price. The price is then stored on the line, so a later change of
-- the list price never changes this order.
-- ---------------------------------------------------------------------
CREATE FUNCTION erp.tf_sales_order_line_price()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = erp, pg_temp
AS $$
BEGIN
    IF NEW.unit_price IS NULL THEN
        SELECT p.list_price INTO NEW.unit_price
        FROM erp.product p
        WHERE p.product_id = NEW.product_id;
        -- an unknown product stays NULL here and is rejected by the FK / NOT NULL
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_sales_order_line_price
BEFORE INSERT ON erp.sales_order_line
FOR EACH ROW EXECUTE FUNCTION erp.tf_sales_order_line_price();

-- ---------------------------------------------------------------------
-- 3b. Order total = sum of the lines
-- After any change of the lines, the order's total_amount is recomputed
-- from scratch (not incremented), so it can never drift (query 8).
-- Statement-level with transition tables: one UPDATE per affected order,
-- even when many lines are inserted at once (the seed inserts ~1,500).
-- ---------------------------------------------------------------------
-- A statement trigger with transition tables needs one trigger per event.
CREATE FUNCTION erp.tf_sales_order_line_total_ins()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = erp, pg_temp AS $$
BEGIN
    UPDATE erp.sales_order o
    SET total_amount = (SELECT coalesce(sum(l.line_total), 0) FROM erp.sales_order_line l WHERE l.order_id = o.order_id)
    WHERE o.order_id IN (SELECT DISTINCT order_id FROM new_lines);
    RETURN NULL;
END;
$$;

CREATE FUNCTION erp.tf_sales_order_line_total_upd()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = erp, pg_temp AS $$
BEGIN
    UPDATE erp.sales_order o
    SET total_amount = (SELECT coalesce(sum(l.line_total), 0) FROM erp.sales_order_line l WHERE l.order_id = o.order_id)
    WHERE o.order_id IN (SELECT order_id FROM new_lines UNION SELECT order_id FROM old_lines);
    RETURN NULL;
END;
$$;

CREATE FUNCTION erp.tf_sales_order_line_total_del()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = erp, pg_temp AS $$
BEGIN
    UPDATE erp.sales_order o
    SET total_amount = (SELECT coalesce(sum(l.line_total), 0) FROM erp.sales_order_line l WHERE l.order_id = o.order_id)
    WHERE o.order_id IN (SELECT DISTINCT order_id FROM old_lines);
    RETURN NULL;
END;
$$;

CREATE TRIGGER trg_sales_order_line_total
AFTER INSERT ON erp.sales_order_line
REFERENCING NEW TABLE AS new_lines
FOR EACH STATEMENT EXECUTE FUNCTION erp.tf_sales_order_line_total_ins();

CREATE TRIGGER trg_sales_order_line_total_upd
AFTER UPDATE ON erp.sales_order_line
REFERENCING OLD TABLE AS old_lines NEW TABLE AS new_lines
FOR EACH STATEMENT EXECUTE FUNCTION erp.tf_sales_order_line_total_upd();

CREATE TRIGGER trg_sales_order_line_total_del
AFTER DELETE ON erp.sales_order_line
REFERENCING OLD TABLE AS old_lines
FOR EACH STATEMENT EXECUTE FUNCTION erp.tf_sales_order_line_total_del();

-- ---------------------------------------------------------------------
-- 4. Audit trail of list prices and salaries (BR11)
-- One generic function: TG_ARGV[0] is the key column, TG_ARGV[1] the
-- audited column. It writes the old and new value as jsonb, current_user
-- and now(). It is deliberately SECURITY INVOKER: inside a SECURITY DEFINER
-- function current_user would be the function owner, not the person who
-- changed the price. The roles that may change prices or salaries
-- (erp_admin, hr_officer) therefore get INSERT on audit_log, and nobody
-- gets UPDATE or DELETE on it (trigger 8 and 05_security.sql).
-- ---------------------------------------------------------------------
CREATE FUNCTION erp.tf_audit_column()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = erp, pg_temp
AS $$
DECLARE
    v_key_col text  := TG_ARGV[0];
    v_col     text  := TG_ARGV[1];
    v_old     jsonb := to_jsonb(OLD) -> v_col;
    v_new     jsonb := to_jsonb(NEW) -> v_col;
BEGIN
    IF v_old IS DISTINCT FROM v_new THEN
        INSERT INTO erp.audit_log (table_name, row_key, operation, column_name,
                                   old_value, new_value, changed_by, changed_at)
        VALUES (TG_TABLE_NAME, jsonb_build_object(v_key_col, to_jsonb(NEW) -> v_key_col), 'U', v_col,
                v_old, v_new, current_user, now());
    END IF;
    RETURN NULL;
END;
$$;

CREATE TRIGGER trg_product_audit
AFTER UPDATE OF list_price ON erp.product
FOR EACH ROW EXECUTE FUNCTION erp.tf_audit_column('product_id', 'list_price');

CREATE TRIGGER trg_employee_audit
AFTER UPDATE OF salary ON erp.employee
FOR EACH ROW EXECUTE FUNCTION erp.tf_audit_column('employee_id', 'salary');

-- ---------------------------------------------------------------------
-- 5. The ledger is append-only (BR6)
-- A wrong movement is corrected with a new ADJUSTMENT, never by editing
-- or deleting history; otherwise stock could no longer be explained.
-- ---------------------------------------------------------------------
CREATE FUNCTION erp.tf_stock_movement_immutable()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION 'stock movement % cannot be %d: the ledger is append-only, book an ADJUSTMENT instead',
        OLD.movement_id, lower(TG_OP)
        USING ERRCODE = 'restrict_violation', HINT = 'BR6';
END;
$$;

CREATE TRIGGER trg_stock_movement_immutable
BEFORE UPDATE OR DELETE ON erp.stock_movement
FOR EACH ROW EXECUTE FUNCTION erp.tf_stock_movement_immutable();

-- ---------------------------------------------------------------------
-- 6. Only DRAFT orders can be deleted (BR10)
-- Deleting a DRAFT order deletes its lines (ON DELETE CASCADE); a
-- confirmed, shipped, invoiced or cancelled order is a business document
-- and stays.
-- ---------------------------------------------------------------------
CREATE FUNCTION erp.tf_sales_order_delete()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.status <> 'DRAFT' THEN
        RAISE EXCEPTION 'sales order % is % and cannot be deleted; only DRAFT orders can be deleted',
            OLD.order_no, OLD.status
            USING ERRCODE = 'restrict_violation', HINT = 'BR10: cancel the order instead';
    END IF;
    RETURN OLD;
END;
$$;

CREATE TRIGGER trg_sales_order_delete
BEFORE DELETE ON erp.sales_order
FOR EACH ROW EXECUTE FUNCTION erp.tf_sales_order_delete();

-- ---------------------------------------------------------------------
-- 7. Payments never exceed the invoice total (BR9)
-- The invoice row is locked (FOR UPDATE) before the sum is read, so two
-- concurrent payments of the same invoice are checked one after the other
-- and cannot together exceed the total.
-- ---------------------------------------------------------------------
CREATE FUNCTION erp.tf_payment_limit()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = erp, pg_temp
AS $$
DECLARE
    v_invoice_no varchar;
    v_total      numeric;
    v_paid       numeric;
BEGIN
    SELECT invoice_no, total INTO v_invoice_no, v_total
    FROM erp.invoice WHERE invoice_id = NEW.invoice_id
    FOR UPDATE;

    SELECT coalesce(sum(amount), 0) INTO v_paid
    FROM erp.payment
    WHERE invoice_id = NEW.invoice_id
      AND payment_id IS DISTINCT FROM (CASE WHEN TG_OP = 'UPDATE' THEN OLD.payment_id END);

    IF v_paid + NEW.amount > v_total THEN
        RAISE EXCEPTION 'payment of % would exceed invoice %: total %, already paid %, open %',
            NEW.amount, v_invoice_no, v_total, v_paid, v_total - v_paid
            USING ERRCODE = 'check_violation', HINT = 'BR9';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_payment_limit
BEFORE INSERT OR UPDATE OF amount, invoice_id ON erp.payment
FOR EACH ROW EXECUTE FUNCTION erp.tf_payment_limit();

-- ---------------------------------------------------------------------
-- 8. The audit log is append-only (BR11)
-- Even the owner cannot rewrite history through normal DML.
-- ---------------------------------------------------------------------
CREATE FUNCTION erp.tf_audit_log_immutable()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION 'audit_log row % cannot be %d: the audit log is append-only', OLD.audit_id, lower(TG_OP)
        USING ERRCODE = 'restrict_violation', HINT = 'BR11';
END;
$$;

CREATE TRIGGER trg_audit_log_immutable
BEFORE UPDATE OR DELETE ON erp.audit_log
FOR EACH ROW EXECUTE FUNCTION erp.tf_audit_log_immutable();
