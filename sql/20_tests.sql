-- =====================================================================
-- 20_tests.sql — tests that try to break the business rules (Part H)
--
-- For every business rule BR1–BR12 at least one test tries to break it and
-- prints PASS when the database rejects the change; valid operations
-- (confirm, ship, receive, complete, cancel, delete a DRAFT order) are
-- tested too, and G1 shows that a procedure / a multi-step operation is
-- rolled back completely when one step fails.
--
-- Every test is a DO block. A rejected change is caught by a nested
-- BEGIN ... EXCEPTION block: the block is a subtransaction, so its changes
-- are undone and the next test starts from the same data. A test that
-- finds a rule NOT enforced raises 'FAIL ...', which stops the build
-- (ON_ERROR_STOP). Everything runs in ONE transaction that is rolled back
-- at the end: the database is unchanged after the tests.
--
-- The tests create their own documents (order numbers SO-2026-9xxx,
-- WO-2026-9xxx) dated today, so they do not depend on the date the build
-- runs on.
-- =====================================================================
SET client_min_messages = notice;
SET search_path = erp, public;
BEGIN;

-- ---------------------------------------------------------------------
-- Test documents
--   9001  C-002 (large free credit), IST: 10 × P-CH-003, 5 × P-CH-002, no
--         prices given (trigger 3 copies the list prices)
--   9002  C-002, IST: 5 × P-CH-003 and 60 × P-TB-003 (41 available: second line short)
--   9003  C-009 (almost no free credit), IST: 40 × P-CH-003
--   9004  C-002, IST: 2 × P-CH-007 (the G1 / issue #3 flow uses it)
--   WO-2026-9001 / 9002: RELEASED work orders for 10 × P-CH-003 in IST
-- ---------------------------------------------------------------------
INSERT INTO erp.sales_order (order_no, customer_id, sales_rep_id, warehouse_id, order_date)
SELECT v.no, c.customer_id, c.sales_rep_id, w.warehouse_id, current_date
FROM (VALUES ('SO-2026-9001', 'C-002'), ('SO-2026-9002', 'C-002'),
             ('SO-2026-9003', 'C-009'), ('SO-2026-9004', 'C-002')) AS v(no, cust)
JOIN erp.customer c ON c.customer_no = v.cust
JOIN erp.warehouse w ON w.code = 'IST';

INSERT INTO erp.sales_order_line (order_id, line_no, product_id, quantity)
SELECT o.order_id, v.line_no, i.item_id, v.qty
FROM (VALUES ('SO-2026-9001', 1, 'P-CH-003', 10), ('SO-2026-9001', 2, 'P-CH-002', 5),
             ('SO-2026-9002', 1, 'P-CH-003', 5),  ('SO-2026-9002', 2, 'P-TB-003', 60),
             ('SO-2026-9003', 1, 'P-CH-003', 40)) AS v(no, line_no, code, qty)
JOIN erp.sales_order o ON o.order_no = v.no
JOIN erp.item i ON i.item_code = v.code;

INSERT INTO erp.work_order (wo_no, product_id, warehouse_id, planner_id, quantity, status,
                            planned_start, planned_end)
SELECT v.no, i.item_id, w.warehouse_id,
       (SELECT planner_id FROM erp.work_order ORDER BY work_order_id LIMIT 1),
       10, 'RELEASED', current_date, current_date + 2
FROM (VALUES ('WO-2026-9001'), ('WO-2026-9002')) AS v(no)
JOIN erp.item i ON i.item_code = 'P-CH-003'
JOIN erp.warehouse w ON w.code = 'IST';

-- ---------------------------------------------------------------------
-- BR1 — stock on hand is never negative
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_item integer; v_wh integer; v_on_hand numeric;
BEGIN
    SELECT s.item_id, s.warehouse_id, s.on_hand INTO v_item, v_wh, v_on_hand
    FROM erp.stock s JOIN erp.item i USING (item_id) JOIN erp.warehouse w USING (warehouse_id)
    WHERE i.item_code = 'M-014' AND w.code = 'IST';
    BEGIN
        INSERT INTO erp.stock_movement (item_id, warehouse_id, movement_type, quantity, note)
        VALUES (v_item, v_wh, 'ADJUSTMENT', -(v_on_hand + 1), 'test: write off more than on hand');
        RAISE EXCEPTION 'FAIL BR1: a movement made on hand negative';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'PASS BR1: write-off of % from M-014 in IST rejected: %', v_on_hand + 1, SQLERRM;
    END;
    -- also a direct UPDATE (as the owner) is stopped by the CHECK constraint
    BEGIN
        UPDATE erp.stock SET on_hand = -1 WHERE item_id = v_item AND warehouse_id = v_wh;
        RAISE EXCEPTION 'FAIL BR1: on_hand = -1 accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'PASS BR1: on_hand = -1 rejected by %', 'stock_on_hand_not_negative';
    END;
END $$;

-- ---------------------------------------------------------------------
-- BR2 — confirmation needs available stock for every line, all lines or none
-- (also shows the nested BEGIN ... EXCEPTION block of confirm_sales_order:
-- line 1 of SO-2026-9002 could be reserved, line 2 cannot; the reservation
-- of line 1 must be undone)
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_order integer; v_res_before numeric; v_res_after numeric; v_status erp.sales_order_status;
BEGIN
    SELECT order_id INTO v_order FROM erp.sales_order WHERE order_no = 'SO-2026-9002';
    SELECT reserved INTO v_res_before FROM erp.v_stock_status WHERE item_code = 'P-CH-003' AND warehouse_code = 'IST';
    BEGIN
        CALL erp.confirm_sales_order(v_order);
        RAISE EXCEPTION 'FAIL BR2: SO-2026-9002 confirmed although P-TB-003 is short';
    EXCEPTION WHEN check_violation THEN
        IF SQLERRM NOT LIKE '%insufficient stock for product P-TB-003%' THEN
            RAISE EXCEPTION 'FAIL BR2: rejected for another reason: %', SQLERRM;
        END IF;
        RAISE NOTICE 'PASS BR2: %', SQLERRM;
    END;
    SELECT reserved INTO v_res_after FROM erp.v_stock_status WHERE item_code = 'P-CH-003' AND warehouse_code = 'IST';
    SELECT status INTO v_status FROM erp.sales_order WHERE order_id = v_order;
    IF v_res_after <> v_res_before OR v_status <> 'DRAFT' THEN
        RAISE EXCEPTION 'FAIL BR2: partial reservation left behind (% -> %), status %', v_res_before, v_res_after, v_status;
    END IF;
    RAISE NOTICE 'PASS BR2: reservation of line 1 (P-CH-003) undone, still % reserved; order stays DRAFT', v_res_after;
END $$;

-- valid operation: confirm SO-2026-9001 reserves both lines
DO $$
DECLARE
    v_order integer; v_before numeric; v_after numeric;
BEGIN
    SELECT order_id INTO v_order FROM erp.sales_order WHERE order_no = 'SO-2026-9001';
    SELECT reserved INTO v_before FROM erp.v_stock_status WHERE item_code = 'P-CH-003' AND warehouse_code = 'IST';
    CALL erp.confirm_sales_order(v_order);
    SELECT reserved INTO v_after FROM erp.v_stock_status WHERE item_code = 'P-CH-003' AND warehouse_code = 'IST';
    IF v_after - v_before <> 10 OR (SELECT status FROM erp.sales_order WHERE order_id = v_order) <> 'CONFIRMED' THEN
        RAISE EXCEPTION 'FAIL valid confirm: reserved % -> %', v_before, v_after;
    END IF;
    RAISE NOTICE 'PASS valid: SO-2026-9001 confirmed, P-CH-003 reserved % -> %', v_before, v_after;
END $$;

-- ---------------------------------------------------------------------
-- BR3 — status flow DRAFT -> CONFIRMED -> SHIPPED -> INVOICED,
-- CANCELLED only from DRAFT or CONFIRMED, cancelling releases reservations
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_order integer;
BEGIN
    SELECT order_id INTO v_order FROM erp.sales_order WHERE status = 'INVOICED' ORDER BY order_id LIMIT 1;
    BEGIN
        UPDATE erp.sales_order SET status = 'DRAFT' WHERE order_id = v_order;
        RAISE EXCEPTION 'FAIL BR3: INVOICED -> DRAFT accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'PASS BR3: %', SQLERRM;
    END;
    BEGIN
        UPDATE erp.sales_order SET status = 'CANCELLED' WHERE order_id = v_order;
        RAISE EXCEPTION 'FAIL BR3: INVOICED -> CANCELLED accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'PASS BR3: %', SQLERRM;
    END;
    -- skipping a step: DRAFT -> SHIPPED
    SELECT order_id INTO v_order FROM erp.sales_order WHERE order_no = 'SO-2026-9003';
    BEGIN
        UPDATE erp.sales_order SET status = 'SHIPPED' WHERE order_id = v_order;
        RAISE EXCEPTION 'FAIL BR3: DRAFT -> SHIPPED accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'PASS BR3: %', SQLERRM;
    END;
    -- shipping an order that is not confirmed, through the procedure
    BEGIN
        CALL erp.ship_sales_order(v_order);
        RAISE EXCEPTION 'FAIL BR3: a DRAFT order was shipped';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'PASS BR3: %', SQLERRM;
    END;
END $$;

-- valid operation: cancelling the CONFIRMED order SO-2026-9001 releases its
-- reservations (trigger 2). A subtransaction keeps the order CONFIRMED for
-- the later tests.
DO $$
DECLARE
    v_order integer; v_before numeric; v_after numeric;
BEGIN
    SELECT order_id INTO v_order FROM erp.sales_order WHERE order_no = 'SO-2026-9001';
    SELECT reserved INTO v_before FROM erp.v_stock_status WHERE item_code = 'P-CH-003' AND warehouse_code = 'IST';
    BEGIN
        UPDATE erp.sales_order SET status = 'CANCELLED' WHERE order_id = v_order;
        SELECT reserved INTO v_after FROM erp.v_stock_status WHERE item_code = 'P-CH-003' AND warehouse_code = 'IST';
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'undo';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM <> 'undo' THEN RAISE; END IF;   -- the cancellation is undone, SO-2026-9001 is CONFIRMED again
    END;
    IF v_before - v_after <> 10 THEN
        RAISE EXCEPTION 'FAIL BR3: cancel released % instead of 10', v_before - v_after;
    END IF;
    RAISE NOTICE 'PASS valid: cancelling SO-2026-9001 released its reservation (P-CH-003 reserved % -> %)', v_before, v_after;
END $$;

-- ---------------------------------------------------------------------
-- BR4 — the line keeps the price at the time of sale
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_list numeric; v_line_price numeric; v_after numeric; v_total numeric;
BEGIN
    SELECT p.list_price INTO v_list FROM erp.product p JOIN erp.item i ON i.item_id = p.product_id WHERE i.item_code = 'P-CH-003';
    SELECT l.unit_price INTO v_line_price
    FROM erp.sales_order_line l JOIN erp.sales_order o USING (order_id)
    WHERE o.order_no = 'SO-2026-9001' AND l.line_no = 1;
    IF v_line_price <> v_list THEN
        RAISE EXCEPTION 'FAIL BR4: line price % is not the list price %', v_line_price, v_list;
    END IF;
    RAISE NOTICE 'PASS BR4: line without a price got the list price % (trigger 3)', v_list;

    UPDATE erp.product SET list_price = list_price * 1.10
    WHERE product_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003');
    SELECT l.unit_price INTO v_after
    FROM erp.sales_order_line l JOIN erp.sales_order o USING (order_id)
    WHERE o.order_no = 'SO-2026-9001' AND l.line_no = 1;
    IF v_after <> v_line_price THEN
        RAISE EXCEPTION 'FAIL BR4: the old order line changed with the list price';
    END IF;
    RAISE NOTICE 'PASS BR4: list price raised by 10 %%, the line of SO-2026-9001 still has %', v_after;

    -- the order total is the sum of the lines (trigger 3)
    SELECT total_amount INTO v_total FROM erp.sales_order WHERE order_no = 'SO-2026-9001';
    IF v_total <> erp.order_total((SELECT order_id FROM erp.sales_order WHERE order_no = 'SO-2026-9001')) THEN
        RAISE EXCEPTION 'FAIL BR4: stored total % differs from the lines', v_total;
    END IF;
    RAISE NOTICE 'PASS BR4: total_amount of SO-2026-9001 = sum of its lines = %', v_total;

    BEGIN
        INSERT INTO erp.sales_order_line (order_id, line_no, product_id, quantity, unit_price)
        SELECT order_id, 9, (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-005'), 1, 0
        FROM erp.sales_order WHERE order_no = 'SO-2026-9003';
        RAISE EXCEPTION 'FAIL BR4: a line with unit price 0 was accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'PASS BR4: unit price 0 rejected: %', SQLERRM;
    END;
END $$;

-- ---------------------------------------------------------------------
-- BR5 — credit limit
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_order integer;
BEGIN
    SELECT order_id INTO v_order FROM erp.sales_order WHERE order_no = 'SO-2026-9003';
    BEGIN
        CALL erp.confirm_sales_order(v_order);
        RAISE EXCEPTION 'FAIL BR5: SO-2026-9003 confirmed above the credit limit of C-009';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'PASS BR5: %', SQLERRM;
    END;
    IF (SELECT status FROM erp.sales_order WHERE order_id = v_order) <> 'DRAFT' THEN
        RAISE EXCEPTION 'FAIL BR5: order changed status';
    END IF;
END $$;

-- ---------------------------------------------------------------------
-- BR6 — the ledger is append-only and stock = sum of the ledger
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_id bigint; v_diff integer;
BEGIN
    SELECT min(movement_id) INTO v_id FROM erp.stock_movement;
    BEGIN
        UPDATE erp.stock_movement SET quantity = quantity + 1 WHERE movement_id = v_id;
        RAISE EXCEPTION 'FAIL BR6: a movement was updated';
    EXCEPTION WHEN restrict_violation THEN
        RAISE NOTICE 'PASS BR6: %', SQLERRM;
    END;
    BEGIN
        DELETE FROM erp.stock_movement WHERE movement_id = v_id;
        RAISE EXCEPTION 'FAIL BR6: a movement was deleted';
    EXCEPTION WHEN restrict_violation THEN
        RAISE NOTICE 'PASS BR6: %', SQLERRM;
    END;
    BEGIN   -- a movement for a stock row that does not exist
        INSERT INTO erp.stock_movement (item_id, warehouse_id, movement_type, quantity, note)
        VALUES (-1, -1, 'ADJUSTMENT', 1, 'test');
        RAISE EXCEPTION 'FAIL BR6: movement without stock row accepted';
    EXCEPTION WHEN foreign_key_violation THEN
        RAISE NOTICE 'PASS BR6: movement for an unknown stock row rejected (sm_stock_fk)';
    END;
    BEGIN   -- an adjustment must say why
        INSERT INTO erp.stock_movement (item_id, warehouse_id, movement_type, quantity)
        SELECT item_id, warehouse_id, 'ADJUSTMENT', 1 FROM erp.stock LIMIT 1;
        RAISE EXCEPTION 'FAIL BR6: adjustment without a note accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'PASS BR6: adjustment without a note rejected (sm_document_matches_type)';
    END;
END $$;

-- ---------------------------------------------------------------------
-- BR7 — completing a work order is all or nothing  (G1, rollback 1)
-- WO-2026-9002 needs 10 materials; the last one in item_code order is
-- written off first, so the procedure books PRODUCTION_OUT rows for the
-- earlier materials and then fails. Nothing of it may remain.
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_wo integer; v_last_mat integer; v_first_mat integer; v_ist integer;
    v_moves_before bigint; v_moves_after bigint;
    v_first_before numeric; v_first_after numeric;
BEGIN
    SELECT work_order_id INTO v_wo FROM erp.work_order WHERE wo_no = 'WO-2026-9002';
    SELECT warehouse_id INTO v_ist FROM erp.warehouse WHERE code = 'IST';
    SELECT b.material_id INTO v_last_mat FROM erp.bom_line b JOIN erp.item i ON i.item_id = b.material_id
    WHERE b.product_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003') ORDER BY i.item_code DESC LIMIT 1;
    SELECT b.material_id INTO v_first_mat FROM erp.bom_line b JOIN erp.item i ON i.item_id = b.material_id
    WHERE b.product_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003') ORDER BY i.item_code LIMIT 1;

    -- the last material is lost (a valid adjustment with a note). The outer
    -- block is undone at the end, so the write-off does not stay either.
    BEGIN
        INSERT INTO erp.stock_movement (item_id, warehouse_id, movement_type, quantity, note)
        SELECT item_id, warehouse_id, 'ADJUSTMENT', -(on_hand - reserved), 'test: water damage, written off'
        FROM erp.stock WHERE item_id = v_last_mat AND warehouse_id = v_ist AND on_hand - reserved > 0;

        SELECT count(*) INTO v_moves_before FROM erp.stock_movement;
        SELECT on_hand INTO v_first_before FROM erp.stock WHERE item_id = v_first_mat AND warehouse_id = v_ist;
        BEGIN
            CALL erp.complete_work_order(v_wo);
            RAISE EXCEPTION 'FAIL BR7: WO-2026-9002 completed without its last material';
        EXCEPTION WHEN check_violation THEN
            RAISE NOTICE 'PASS BR7: %', SQLERRM;
        END;
        SELECT count(*) INTO v_moves_after FROM erp.stock_movement;
        SELECT on_hand INTO v_first_after FROM erp.stock WHERE item_id = v_first_mat AND warehouse_id = v_ist;
        IF v_moves_after <> v_moves_before OR v_first_after <> v_first_before
           OR (SELECT status FROM erp.work_order WHERE work_order_id = v_wo) <> 'RELEASED' THEN
            RAISE EXCEPTION 'FAIL G1: partial consumption left behind';
        END IF;
        RAISE NOTICE 'PASS G1 rollback 1: complete_work_order failed on its last material; no movement kept (% before and after), first material still % on hand, WO still RELEASED',
            v_moves_before, trim_scale(v_first_after);
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'undo the write-off';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM LIKE 'FAIL%' THEN RAISE; END IF;
    END;
END $$;

-- valid operation: WO-2026-9001 is completed
DO $$
DECLARE
    v_wo integer; v_n_bom integer; v_moves integer; v_prod_before numeric; v_prod_after numeric;
BEGIN
    SELECT work_order_id INTO v_wo FROM erp.work_order WHERE wo_no = 'WO-2026-9001';
    SELECT count(*) INTO v_n_bom FROM erp.bom_line WHERE product_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003');
    SELECT on_hand INTO v_prod_before FROM erp.v_stock_status WHERE item_code = 'P-CH-003' AND warehouse_code = 'IST';
    CALL erp.complete_work_order(v_wo);
    SELECT count(*) INTO v_moves FROM erp.stock_movement WHERE work_order_id = v_wo;
    SELECT on_hand INTO v_prod_after FROM erp.v_stock_status WHERE item_code = 'P-CH-003' AND warehouse_code = 'IST';
    IF v_moves <> v_n_bom + 1 OR v_prod_after - v_prod_before <> 10 THEN
        RAISE EXCEPTION 'FAIL BR7: % movements, product % -> %', v_moves, v_prod_before, v_prod_after;
    END IF;
    RAISE NOTICE 'PASS valid: WO-2026-9001 completed with % PRODUCTION_OUT + 1 PRODUCTION_IN; P-CH-003 in IST % -> %',
        v_n_bom, trim_scale(v_prod_before), trim_scale(v_prod_after);
END $$;

-- ---------------------------------------------------------------------
-- BR8 — receipts never exceed the ordered quantity
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_line integer; v_open numeric; v_po text; v_receiver integer;
BEGIN
    SELECT l.po_line_id, l.quantity_ordered - l.quantity_received, p.po_no INTO v_line, v_open, v_po
    FROM erp.purchase_order_line l JOIN erp.purchase_order p USING (po_id)
    WHERE p.status IN ('ORDERED', 'PARTIALLY_RECEIVED') AND l.quantity_received < l.quantity_ordered
    ORDER BY l.po_line_id LIMIT 1;
    SELECT employee_id INTO v_receiver FROM erp.employee WHERE employee_no = 'E-010';
    BEGIN
        CALL erp.receive_purchase_order_line(v_line, v_open + 1, v_receiver);
        RAISE EXCEPTION 'FAIL BR8: receipt above the ordered quantity accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'PASS BR8: %', SQLERRM;
    END;
    BEGIN   -- also the CHECK on the line itself
        UPDATE erp.purchase_order_line SET quantity_received = quantity_ordered + 1 WHERE po_line_id = v_line;
        RAISE EXCEPTION 'FAIL BR8: quantity_received > quantity_ordered accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'PASS BR8: quantity_received above ordered rejected (pol_received_within_ordered)';
    END;

    -- valid: a partial receipt, then the rest; the PO becomes RECEIVED only
    -- when every line is complete
    CALL erp.receive_purchase_order_line(v_line, round(v_open / 2, 3), v_receiver);
    CALL erp.receive_purchase_order_line(v_line, v_open - round(v_open / 2, 3), v_receiver);
    IF (SELECT quantity_received = quantity_ordered FROM erp.purchase_order_line WHERE po_line_id = v_line) IS NOT TRUE THEN
        RAISE EXCEPTION 'FAIL BR8: two partial receipts do not add up';
    END IF;
    RAISE NOTICE 'PASS valid: % line received in two parts, % in total; PO status %',
        v_po, trim_scale(v_open), (SELECT status FROM erp.purchase_order WHERE po_no = v_po);
END $$;

-- ---------------------------------------------------------------------
-- BR9 — invoice = lines + 20 % VAT; payments never exceed the invoice
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_inv erp.invoice%ROWTYPE; v_paid numeric;
BEGIN
    SELECT * INTO v_inv FROM erp.invoice ORDER BY invoice_id LIMIT 1;
    SELECT coalesce(sum(amount), 0) INTO v_paid FROM erp.payment WHERE invoice_id = v_inv.invoice_id;
    BEGIN
        INSERT INTO erp.payment (invoice_id, payment_date, amount, method, reference)
        VALUES (v_inv.invoice_id, current_date, v_inv.total - v_paid + 0.01, 'BANK_TRANSFER', 'TEST-BR9-1');
        RAISE EXCEPTION 'FAIL BR9: overpayment accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'PASS BR9: %', SQLERRM;
    END;
    BEGIN
        UPDATE erp.invoice SET vat_amount = vat_amount + 1, total = total + 1 WHERE invoice_id = v_inv.invoice_id;
        RAISE EXCEPTION 'FAIL BR9: VAT different from 20 %% accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'PASS BR9: VAT that is not 20 %% of the subtotal rejected (inv_vat_is_20_percent)';
    END;
    BEGIN
        UPDATE erp.invoice SET total = total + 1 WHERE invoice_id = v_inv.invoice_id;
        RAISE EXCEPTION 'FAIL BR9: total <> subtotal + VAT accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'PASS BR9: total different from subtotal + VAT rejected (inv_total_is_subtotal_plus_vat)';
    END;
END $$;

-- valid operation: ship SO-2026-9001 (ISSUE movements + invoice)
DO $$
DECLARE
    v_order integer; v_inv erp.invoice%ROWTYPE; v_issues integer;
BEGIN
    SELECT order_id INTO v_order FROM erp.sales_order WHERE order_no = 'SO-2026-9001';
    CALL erp.ship_sales_order(v_order);
    SELECT * INTO v_inv FROM erp.invoice WHERE order_id = v_order;
    SELECT count(*) INTO v_issues FROM erp.stock_movement WHERE sales_order_id = v_order AND movement_type = 'ISSUE';
    IF v_inv.subtotal <> erp.order_total(v_order) OR v_inv.total <> round(v_inv.subtotal * 1.2, 2) OR v_issues <> 2
       OR (SELECT status FROM erp.sales_order WHERE order_id = v_order) <> 'INVOICED' THEN
        RAISE EXCEPTION 'FAIL valid ship: invoice % / % issues', v_inv.invoice_no, v_issues;
    END IF;
    RAISE NOTICE 'PASS valid: SO-2026-9001 shipped (2 ISSUE movements) and invoiced as % = % + VAT % = %',
        v_inv.invoice_no, v_inv.subtotal, v_inv.vat_amount, v_inv.total;
END $$;

-- ---------------------------------------------------------------------
-- BR10 — referenced data cannot be deleted; DRAFT orders can
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_lines_before integer; v_lines_after integer;
BEGIN
    BEGIN
        DELETE FROM erp.customer WHERE customer_no = 'C-001';
        RAISE EXCEPTION 'FAIL BR10: a customer with orders was deleted';
    EXCEPTION WHEN foreign_key_violation THEN
        RAISE NOTICE 'PASS BR10: deleting customer C-001 rejected: %', SQLERRM;
    END;
    BEGIN
        DELETE FROM erp.item WHERE item_code = 'M-014';
        RAISE EXCEPTION 'FAIL BR10: a material in use was deleted';
    EXCEPTION WHEN foreign_key_violation THEN
        RAISE NOTICE 'PASS BR10: deleting material M-014 rejected (it is in BOMs, offers and stock)';
    END;
    BEGIN
        DELETE FROM erp.sales_order WHERE order_no = 'SO-2026-9001';
        RAISE EXCEPTION 'FAIL BR10: an INVOICED order was deleted';
    EXCEPTION WHEN restrict_violation THEN
        RAISE NOTICE 'PASS BR10: %', SQLERRM;
    END;

    -- valid: a DRAFT order is deleted with its lines
    SELECT count(*) INTO v_lines_before FROM erp.sales_order_line l JOIN erp.sales_order o USING (order_id)
    WHERE o.order_no = 'SO-2026-9002';
    DELETE FROM erp.sales_order WHERE order_no = 'SO-2026-9002';
    SELECT count(*) INTO v_lines_after FROM erp.sales_order_line l
    WHERE NOT EXISTS (SELECT 1 FROM erp.sales_order o WHERE o.order_id = l.order_id);
    IF v_lines_after <> 0 THEN
        RAISE EXCEPTION 'FAIL BR10: orphan lines left';
    END IF;
    RAISE NOTICE 'PASS valid: DRAFT order SO-2026-9002 deleted together with its % lines', v_lines_before;
END $$;

-- ---------------------------------------------------------------------
-- BR11 — price and salary changes are audited; the audit log is append-only
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_emp integer; v_row erp.audit_log%ROWTYPE;
BEGIN
    SELECT employee_id INTO v_emp FROM erp.employee WHERE employee_no = 'E-010';
    UPDATE erp.employee SET salary = salary + 1000 WHERE employee_id = v_emp;
    SELECT * INTO v_row FROM erp.audit_log ORDER BY audit_id DESC LIMIT 1;
    IF v_row.table_name <> 'employee' OR v_row.row_key <> jsonb_build_object('employee_id', v_emp)
       OR (v_row.new_value::numeric - v_row.old_value::numeric) <> 1000
       OR v_row.changed_by <> current_user::text OR v_row.changed_at <> now() THEN
        RAISE EXCEPTION 'FAIL BR11: audit row %', row_to_json(v_row);
    END IF;
    RAISE NOTICE 'PASS BR11: salary change audited: % % -> % by % at %',
        v_row.row_key, v_row.old_value, v_row.new_value, v_row.changed_by, v_row.changed_at;

    BEGIN
        UPDATE erp.audit_log SET new_value = '0' WHERE audit_id = v_row.audit_id;
        RAISE EXCEPTION 'FAIL BR11: an audit row was changed';
    EXCEPTION WHEN restrict_violation THEN
        RAISE NOTICE 'PASS BR11: %', SQLERRM;
    END;
    BEGIN
        DELETE FROM erp.audit_log WHERE audit_id = v_row.audit_id;
        RAISE EXCEPTION 'FAIL BR11: an audit row was deleted';
    EXCEPTION WHEN restrict_violation THEN
        RAISE NOTICE 'PASS BR11: %', SQLERRM;
    END;
END $$;

-- ---------------------------------------------------------------------
-- BR12 — salary is confidential. The privilege tests (SET ROLE) are in
-- 21_security_tests.sql; here: the directory view has no salary column.
-- ---------------------------------------------------------------------
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM information_schema.columns
               WHERE table_schema = 'erp' AND table_name = 'v_employee_directory' AND column_name = 'salary') THEN
        RAISE EXCEPTION 'FAIL BR12: v_employee_directory shows the salary';
    END IF;
    RAISE NOTICE 'PASS BR12: v_employee_directory has no salary column (privileges: 21_security_tests.sql)';
END $$;

-- ---------------------------------------------------------------------
-- G1, rollback 2 — a multi-step order flow whose LAST step is rejected
-- (lecturer's review, issue #3). One unit of work:
--   1. the list price of P-CH-007 is raised          -> audit_log row (BR11)
--   2. SO-2026-9004 gets a line at the new price     -> order total (trigger 3)
--   3. the order is confirmed                        -> reservation (BR2)
--   4. the order is shipped and invoiced             -> ISSUE movement, invoice
--   5. a payment above the invoice total is booked   -> REJECTED (BR9)
-- Step 5 fails, so the whole block is rolled back. Afterwards each effect
-- is checked separately: movements and stock, order total and lines,
-- audit log and list price, reservation, invoice.
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_order integer; v_prod integer; v_ist integer;
    v_price_before numeric;  v_price_after numeric;
    v_audit_before bigint;   v_audit_after bigint;   v_audit_inside bigint;
    v_moves_before bigint;   v_moves_after bigint;   v_moves_inside bigint;
    v_on_hand_before numeric; v_on_hand_after numeric;
    v_res_before numeric;    v_res_after numeric;
    v_total_inside numeric;  v_total_after numeric;  v_lines_after integer;
    v_inv_inside text;       v_inv_after integer;
    v_inv erp.invoice%ROWTYPE;
BEGIN
    SELECT order_id INTO v_order FROM erp.sales_order WHERE order_no = 'SO-2026-9004';
    SELECT item_id INTO v_prod FROM erp.item WHERE item_code = 'P-CH-007';
    SELECT warehouse_id INTO v_ist FROM erp.warehouse WHERE code = 'IST';

    SELECT list_price INTO v_price_before FROM erp.product WHERE product_id = v_prod;
    SELECT count(*) INTO v_audit_before FROM erp.audit_log;
    SELECT count(*) INTO v_moves_before FROM erp.stock_movement;
    SELECT on_hand, reserved INTO v_on_hand_before, v_res_before FROM erp.stock
    WHERE item_id = v_prod AND warehouse_id = v_ist;

    BEGIN
        UPDATE erp.product SET list_price = list_price + 250 WHERE product_id = v_prod;          -- 1
        INSERT INTO erp.sales_order_line (order_id, line_no, product_id, quantity)                -- 2
        VALUES (v_order, 1, v_prod, 2);
        CALL erp.confirm_sales_order(v_order);                                                     -- 3
        CALL erp.ship_sales_order(v_order);                                                        -- 4
        SELECT * INTO v_inv FROM erp.invoice WHERE order_id = v_order;
        -- what the steps did, seen inside the unit of work
        SELECT total_amount INTO v_total_inside FROM erp.sales_order WHERE order_id = v_order;
        SELECT count(*) INTO v_audit_inside FROM erp.audit_log;
        SELECT count(*) INTO v_moves_inside FROM erp.stock_movement;
        v_inv_inside := v_inv.invoice_no;
        INSERT INTO erp.payment (invoice_id, payment_date, amount, method, reference)              -- 5
        VALUES (v_inv.invoice_id, current_date, v_inv.total + 100, 'BANK_TRANSFER', 'TEST-G1-2');
        RAISE EXCEPTION 'FAIL G1: payment above the invoice total accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'PASS G1 rollback 2: last step rejected: %', SQLERRM;
        RAISE NOTICE '      inside the unit of work: order total %, % new audit row(s), % new movement(s), invoice %',
            v_total_inside, v_audit_inside - v_audit_before, v_moves_inside - v_moves_before, v_inv_inside;
    END;

    -- (a) stock movements and stock
    SELECT count(*) INTO v_moves_after FROM erp.stock_movement;
    SELECT on_hand, reserved INTO v_on_hand_after, v_res_after FROM erp.stock
    WHERE item_id = v_prod AND warehouse_id = v_ist;
    IF v_moves_after <> v_moves_before OR v_on_hand_after <> v_on_hand_before
       OR EXISTS (SELECT 1 FROM erp.stock_movement WHERE sales_order_id = v_order) THEN
        RAISE EXCEPTION 'FAIL G1 (a): movements % -> %, on hand % -> %', v_moves_before, v_moves_after, v_on_hand_before, v_on_hand_after;
    END IF;
    RAISE NOTICE 'PASS G1 (a) movements: no ISSUE row for SO-2026-9004, % movements before and after, P-CH-007 on hand still %',
        v_moves_after, trim_scale(v_on_hand_after);

    -- (b) order total and lines
    SELECT total_amount INTO v_total_after FROM erp.sales_order WHERE order_id = v_order;
    SELECT count(*) INTO v_lines_after FROM erp.sales_order_line WHERE order_id = v_order;
    IF v_total_after <> 0 OR v_lines_after <> 0
       OR (SELECT status FROM erp.sales_order WHERE order_id = v_order) <> 'DRAFT' THEN
        RAISE EXCEPTION 'FAIL G1 (b): total %, % lines', v_total_after, v_lines_after;
    END IF;
    RAISE NOTICE 'PASS G1 (b) order total: SO-2026-9004 is DRAFT again with 0 lines and total % (was % inside)',
        v_total_after, v_total_inside;

    -- (c) audit log and list price
    SELECT count(*) INTO v_audit_after FROM erp.audit_log;
    SELECT list_price INTO v_price_after FROM erp.product WHERE product_id = v_prod;
    IF v_audit_after <> v_audit_before OR v_price_after <> v_price_before THEN
        RAISE EXCEPTION 'FAIL G1 (c): audit % -> %, price % -> %', v_audit_before, v_audit_after, v_price_before, v_price_after;
    END IF;
    RAISE NOTICE 'PASS G1 (c) audit: the price-change audit row is gone (% rows before and after), list price still %',
        v_audit_after, v_price_after;

    -- (d) reservation and invoice
    SELECT count(*) INTO v_inv_after FROM erp.invoice WHERE order_id = v_order;
    IF v_res_after <> v_res_before OR v_inv_after <> 0 THEN
        RAISE EXCEPTION 'FAIL G1 (d): reserved % -> %, % invoice(s)', v_res_before, v_res_after, v_inv_after;
    END IF;
    RAISE NOTICE 'PASS G1 (d) reservation and invoice: P-CH-007 reserved still %, no invoice for SO-2026-9004',
        trim_scale(v_res_after);
END $$;

-- ---------------------------------------------------------------------
-- After all valid operations: stock = sum of the ledger (BR6)
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_bad integer;
BEGIN
    SELECT count(*) INTO v_bad
    FROM erp.stock s
    LEFT JOIN (SELECT item_id, warehouse_id, sum(quantity) AS q FROM erp.stock_movement GROUP BY 1, 2) m
           USING (item_id, warehouse_id)
    WHERE s.on_hand <> coalesce(m.q, 0);
    IF v_bad <> 0 THEN
        RAISE EXCEPTION 'FAIL BR6: % stock rows differ from the ledger', v_bad;
    END IF;
    RAISE NOTICE 'PASS BR6: every stock row equals the sum of its movements';
END $$;

-- ---------------------------------------------------------------------
-- View v_active_customers WITH CHECK OPTION (Part F)
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_email text;
BEGIN
    -- allowed: the row stays visible in the view
    UPDATE erp.v_active_customers SET email = 'muhasebe@kadikoykahve.com.tr'
    WHERE customer_no = 'C-001'
    RETURNING email INTO v_email;
    IF v_email IS NULL THEN
        RAISE EXCEPTION 'FAIL v_active_customers: C-001 not found';
    END IF;
    RAISE NOTICE 'PASS view: update of C-001 e-mail through v_active_customers allowed (%)', v_email;

    -- rejected: after the update the row would no longer satisfy WHERE is_active
    BEGIN
        UPDATE erp.v_active_customers SET is_active = false WHERE customer_no = 'C-001';
        RAISE EXCEPTION 'FAIL v_active_customers: deactivating through the view was accepted';
    EXCEPTION WHEN with_check_option_violation THEN
        RAISE NOTICE 'PASS view: deactivating C-001 through v_active_customers rejected: %', SQLERRM;
    END;
END $$;

ROLLBACK;
