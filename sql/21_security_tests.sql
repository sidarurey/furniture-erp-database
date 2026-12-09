-- =====================================================================
-- 21_security_tests.sql — what each role may and may not do (Part I)
--
-- For every role: at least one allowed action (PASS ... allowed) and at
-- least one denied action. A denied action is caught and its real error
-- is printed ("permission denied for ...", "new row violates row-level
-- security policy ..."). An action that should be denied but succeeds
-- raises FAIL and stops the build.
--
-- SET ROLE <group role> tests a group role. The two demo login users are
-- tested with SET SESSION AUTHORIZATION, which also changes session_user:
-- erp.current_employee_id() and the row-level security of sales_order
-- need to know which employee is logged in. Both need the superuser who
-- runs build.sh.
--
-- Everything runs in one transaction that is rolled back.
-- =====================================================================
SET client_min_messages = notice;
SET search_path = erp, public;
BEGIN;

-- PUBLIC (any other login of the cluster) cannot even see the schema
DO $$
BEGIN
    IF has_schema_privilege('public', 'erp', 'USAGE')
       OR has_function_privilege('public', 'erp.order_total(integer)', 'EXECUTE') THEN
        RAISE EXCEPTION 'FAIL PUBLIC: still has rights on schema erp';
    END IF;
    RAISE NOTICE 'PASS PUBLIC: no USAGE on schema erp and no EXECUTE on its routines';
END $$;

-- ---------------------------------------------------------------------
-- erp_admin
-- ---------------------------------------------------------------------
SET ROLE erp_admin;
DO $$
DECLARE v numeric;
BEGIN
    SELECT sum(salary) INTO v FROM erp.employee;
    UPDATE erp.product SET list_price = list_price + 100
    WHERE product_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-TB-001');
    RAISE NOTICE 'PASS erp_admin allowed: reads salaries (total %) and changes a list price (audited as %)',
        v, (SELECT changed_by FROM erp.audit_log ORDER BY audit_id DESC LIMIT 1);
    BEGIN
        DROP TABLE erp.stock_movement;
        RAISE EXCEPTION 'FAIL erp_admin: dropped a table';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS erp_admin denied: DROP TABLE: %', SQLERRM;
    END;
END $$;
RESET ROLE;

-- ---------------------------------------------------------------------
-- sales_clerk (the group role) and its demo user mert.kaya
-- ---------------------------------------------------------------------
SET ROLE sales_clerk;
DO $$
DECLARE n integer;
BEGIN
    SELECT count(*) INTO n FROM erp.v_employee_directory;
    RAISE NOTICE 'PASS sales_clerk allowed: v_employee_directory, % employees (no salary column)', n;
    BEGIN
        SELECT sum(salary) INTO n FROM erp.employee;
        RAISE EXCEPTION 'FAIL sales_clerk: read salaries';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS sales_clerk denied: salary (BR12): %', SQLERRM;
    END;
    BEGIN
        UPDATE erp.stock SET reserved = reserved + 1;
        RAISE EXCEPTION 'FAIL sales_clerk: changed erp.stock directly';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS sales_clerk denied: direct update of the balance table: %', SQLERRM;
    END;
    -- without a login that is an employee, RLS shows no order at all
    SELECT count(*) INTO n FROM erp.sales_order;
    IF n <> 0 THEN RAISE EXCEPTION 'FAIL RLS: the bare role sees % orders', n; END IF;
    RAISE NOTICE 'PASS sales_clerk RLS: the role itself (not an employee) sees 0 orders';
END $$;
RESET ROLE;

SET SESSION AUTHORIZATION "mert.kaya";
DO $$
DECLARE
    n_visible integer; n_own integer; v_cust integer; v_order integer; v_other integer; v_status text;
BEGIN
    -- RLS bonus: only the orders of Mert Kaya's own customers
    SELECT count(*) INTO n_visible FROM erp.sales_order;
    SELECT count(*) INTO n_own FROM erp.sales_order o JOIN erp.customer c USING (customer_id)
    WHERE c.sales_rep_id = erp.current_employee_id();
    IF n_visible <> n_own OR n_visible = 0
       OR EXISTS (SELECT 1 FROM erp.v_open_sales_orders v
                  JOIN erp.customer c ON c.customer_no = v.customer_no
                  WHERE c.sales_rep_id <> erp.current_employee_id()) THEN
        RAISE EXCEPTION 'FAIL RLS: mert.kaya sees % orders, owns %', n_visible, n_own;
    END IF;
    RAISE NOTICE 'PASS mert.kaya RLS: sees % orders, exactly those of his own customers; v_open_sales_orders is filtered too',
        n_visible;

    -- allowed: a new DRAFT order for his own customer, then confirm it
    SELECT c.customer_id INTO v_cust FROM erp.v_customer_balance b JOIN erp.customer c USING (customer_id)
    WHERE c.sales_rep_id = erp.current_employee_id() ORDER BY b.available_credit DESC LIMIT 1;
    INSERT INTO erp.sales_order (order_no, customer_id, sales_rep_id, warehouse_id)
    VALUES ('SO-2026-9101', v_cust, erp.current_employee_id(), (SELECT warehouse_id FROM erp.warehouse WHERE code = 'IST'))
    RETURNING order_id INTO v_order;
    INSERT INTO erp.sales_order_line (order_id, line_no, product_id, quantity)
    VALUES (v_order, 1, (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-003'), 4);
    CALL erp.confirm_sales_order(v_order);
    SELECT status INTO v_status FROM erp.sales_order WHERE order_id = v_order;
    RAISE NOTICE 'PASS mert.kaya allowed: created SO-2026-9101 for his customer and confirmed it (status %)', v_status;

    -- denied: change the status himself
    BEGIN
        UPDATE erp.sales_order SET status = 'SHIPPED' WHERE order_id = v_order;
        RAISE EXCEPTION 'FAIL mert.kaya: changed the status directly';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS mert.kaya denied: status update: %', SQLERRM;
    END;
    -- denied: an order for another representative's customer (RLS WITH CHECK)
    SELECT customer_id INTO v_other FROM erp.v_active_customers
    WHERE sales_rep_id <> erp.current_employee_id() ORDER BY customer_id LIMIT 1;
    BEGIN
        INSERT INTO erp.sales_order (order_no, customer_id, sales_rep_id, warehouse_id)
        VALUES ('SO-2026-9102', v_other, erp.current_employee_id(), 1);
        RAISE EXCEPTION 'FAIL mert.kaya: created an order for another rep''s customer';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS mert.kaya denied: order for a customer of another rep: %', SQLERRM;
    END;
    -- denied: shipping is a warehouse job
    BEGIN
        CALL erp.ship_sales_order(v_order);
        RAISE EXCEPTION 'FAIL mert.kaya: shipped an order';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS mert.kaya denied: ship_sales_order: %', SQLERRM;
    END;
END $$;
RESET SESSION AUTHORIZATION;

-- the procedure itself stops a clerk who passes the id of another rep's
-- order (the procedure runs as the owner, so RLS alone would not)
DO $$
DECLARE v_order integer;
BEGIN
    INSERT INTO erp.sales_order (order_no, customer_id, sales_rep_id, warehouse_id)
    SELECT 'SO-2026-9103', c.customer_id, c.sales_rep_id, w.warehouse_id
    FROM erp.customer c, erp.warehouse w
    WHERE c.customer_no = 'C-002' AND w.code = 'IST'
    RETURNING order_id INTO v_order;
    INSERT INTO erp.sales_order_line (order_id, line_no, product_id, quantity)
    VALUES (v_order, 1, (SELECT item_id FROM erp.item WHERE item_code = 'P-CH-002'), 1);
    IF (SELECT employee_no FROM erp.employee e JOIN erp.customer c ON c.sales_rep_id = e.employee_id
        WHERE c.customer_no = 'C-002') = 'E-003' THEN
        RAISE EXCEPTION 'FAIL setup: C-002 is a customer of mert.kaya';
    END IF;
    -- the id is handed to the next block (mert.kaya cannot look it up: RLS)
    PERFORM set_config('sectest.order_id', v_order::text, true);
END $$;
SET SESSION AUTHORIZATION "mert.kaya";
DO $$
DECLARE v_order integer := current_setting('sectest.order_id')::integer;
BEGIN
    IF EXISTS (SELECT 1 FROM erp.sales_order WHERE order_id = v_order) THEN
        RAISE EXCEPTION 'FAIL RLS: mert.kaya sees SO-2026-9103';
    END IF;
    CALL erp.confirm_sales_order(v_order);
    RAISE EXCEPTION 'FAIL mert.kaya: confirmed an order of another rep''s customer';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'PASS mert.kaya denied: SO-2026-9103 is invisible to him (RLS) and confirm_sales_order refuses it: %', SQLERRM;
END $$;
RESET SESSION AUTHORIZATION;

-- ---------------------------------------------------------------------
-- warehouse_clerk and its demo user emre.kurt
-- ---------------------------------------------------------------------
SET SESSION AUTHORIZATION "emre.kurt";
DO $$
DECLARE
    v_line integer; v_open numeric; v_by text;
BEGIN
    SELECT l.po_line_id, l.quantity_ordered - l.quantity_received INTO v_line, v_open
    FROM erp.purchase_order_line l JOIN erp.purchase_order p USING (po_id)
    WHERE p.status IN ('ORDERED', 'PARTIALLY_RECEIVED') AND l.quantity_received < l.quantity_ordered
    ORDER BY l.po_line_id LIMIT 1;
    CALL erp.receive_purchase_order_line(v_line, v_open);
    SELECT e.employee_no || ' / ' || m.created_by INTO v_by
    FROM erp.goods_receipt g JOIN erp.v_employee_directory e ON e.employee_id = g.received_by
    JOIN erp.stock_movement m ON m.receipt_id = g.receipt_id
    ORDER BY g.receipt_id DESC LIMIT 1;
    RAISE NOTICE 'PASS emre.kurt allowed: received PO line % through the procedure (received_by / created_by = %)', v_line, v_by;

    INSERT INTO erp.stock_movement (item_id, warehouse_id, movement_type, quantity, note)
    SELECT item_id, warehouse_id, 'ADJUSTMENT', -1, 'security test: 1 pc damaged'
    FROM erp.v_stock_status WHERE item_code = 'P-CH-003' AND warehouse_code = 'IST';
    RAISE NOTICE 'PASS emre.kurt allowed: adjustment with a note booked in the ledger';

    BEGIN
        UPDATE erp.stock SET on_hand = on_hand + 100;
        RAISE EXCEPTION 'FAIL emre.kurt: changed erp.stock directly';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS emre.kurt denied: direct update of the balance table: %', SQLERRM;
    END;
    BEGIN
        CALL erp.confirm_sales_order(1);
        RAISE EXCEPTION 'FAIL emre.kurt: confirmed an order';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS emre.kurt denied: confirm_sales_order: %', SQLERRM;
    END;
    BEGIN
        UPDATE erp.stock_movement SET quantity = 1 WHERE movement_id = 1;
        RAISE EXCEPTION 'FAIL emre.kurt: changed the ledger';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS emre.kurt denied: update of the ledger: %', SQLERRM;
    END;
END $$;
RESET SESSION AUTHORIZATION;

-- ---------------------------------------------------------------------
-- production_planner
-- ---------------------------------------------------------------------
SET ROLE production_planner;
DO $$
DECLARE n integer;
BEGIN
    SELECT count(*) INTO n FROM erp.material_requirements(
        (SELECT item_id FROM erp.item WHERE item_code = 'P-TB-002'), 40) WHERE shortage > 0;
    RAISE NOTICE 'PASS production_planner allowed: material_requirements(P-TB-002, 40): % material(s) short', n;
    BEGIN
        SELECT count(*) INTO n FROM erp.invoice;
        RAISE EXCEPTION 'FAIL production_planner: read invoices';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS production_planner denied: invoices: %', SQLERRM;
    END;
    BEGIN
        UPDATE erp.work_order SET completed_at = now(), status = 'COMPLETED'
        WHERE status = 'PLANNED';
        RAISE EXCEPTION 'FAIL production_planner: completed a work order without the procedure';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS production_planner denied: completed_at (only complete_work_order): %', SQLERRM;
    END;
END $$;
RESET ROLE;

-- ---------------------------------------------------------------------
-- accountant
-- ---------------------------------------------------------------------
SET ROLE accountant;
DO $$
DECLARE v_inv integer; v_open numeric; v_no text;
BEGIN
    SELECT i.invoice_id, i.invoice_no, i.total - coalesce(sum(p.amount), 0) INTO v_inv, v_no, v_open
    FROM erp.invoice i LEFT JOIN erp.payment p USING (invoice_id)
    GROUP BY i.invoice_id HAVING i.total - coalesce(sum(p.amount), 0) > 100
    ORDER BY i.invoice_id LIMIT 1;
    INSERT INTO erp.payment (invoice_id, payment_date, amount, method, reference)
    VALUES (v_inv, current_date, 100, 'BANK_TRANSFER', 'SECTEST-0001');
    RAISE NOTICE 'PASS accountant allowed: payment of 100 on % (open was %)', v_no, v_open;
    BEGIN
        PERFORM salary FROM erp.employee LIMIT 1;
        RAISE EXCEPTION 'FAIL accountant: read salaries';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS accountant denied: salary (BR12): %', SQLERRM;
    END;
    BEGIN
        UPDATE erp.invoice SET due_date = due_date + 30 WHERE invoice_id = v_inv;
        RAISE EXCEPTION 'FAIL accountant: changed an invoice';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS accountant denied: changing an issued invoice: %', SQLERRM;
    END;
END $$;
RESET ROLE;

-- ---------------------------------------------------------------------
-- hr_officer
-- ---------------------------------------------------------------------
SET ROLE hr_officer;
DO $$
DECLARE v_row erp.audit_log%ROWTYPE;
BEGIN
    UPDATE erp.employee SET salary = salary + 500 WHERE employee_no = 'E-030';
    SELECT * INTO v_row FROM erp.audit_log ORDER BY audit_id DESC LIMIT 1;
    RAISE NOTICE 'PASS hr_officer allowed: salary of E-030 changed, audit row % -> % by %',
        v_row.old_value, v_row.new_value, v_row.changed_by;
    BEGIN
        PERFORM 1 FROM erp.invoice LIMIT 1;
        RAISE EXCEPTION 'FAIL hr_officer: read invoices';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS hr_officer denied: invoices: %', SQLERRM;
    END;
    BEGIN
        UPDATE erp.audit_log SET new_value = '3' WHERE audit_id = v_row.audit_id;
        RAISE EXCEPTION 'FAIL hr_officer: rewrote the audit log';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS hr_officer denied: changing an audit row: %', SQLERRM;
    END;
END $$;
RESET ROLE;

-- ---------------------------------------------------------------------
-- BR12 with two fresh audit rows (lecturer issue #5): erp_admin changes a
-- salary and a list price in the same test; the auditor must see the
-- list-price row and must not see the salary row. The two audit_ids are
-- passed on in transaction-local settings.
-- ---------------------------------------------------------------------
SET ROLE erp_admin;
DO $$
DECLARE v_before bigint; v_salary_id bigint; v_price_id bigint;
BEGIN
    SELECT coalesce(max(audit_id), 0) INTO v_before FROM erp.audit_log;
    UPDATE erp.employee SET salary = salary + 250 WHERE employee_no = 'E-029';
    SELECT max(audit_id) INTO v_salary_id FROM erp.audit_log
    WHERE audit_id > v_before AND column_name = 'salary';
    UPDATE erp.product SET list_price = list_price + 10
    WHERE product_id = (SELECT item_id FROM erp.item WHERE item_code = 'P-TB-001');
    SELECT max(audit_id) INTO v_price_id FROM erp.audit_log
    WHERE audit_id > v_before AND column_name = 'list_price';
    IF v_salary_id IS NULL OR v_price_id IS NULL THEN
        RAISE EXCEPTION 'FAIL erp_admin: expected one new salary and one new list-price audit row (got %, %)',
            v_salary_id, v_price_id;
    END IF;
    PERFORM set_config('erp_test.salary_audit_id', v_salary_id::text, true);
    PERFORM set_config('erp_test.price_audit_id', v_price_id::text, true);
    RAISE NOTICE 'PASS erp_admin allowed: salary change (audit row %) and list-price change (audit row %) written',
        v_salary_id, v_price_id;
END $$;
RESET ROLE;

SET ROLE auditor;
DO $$
DECLARE
    v_salary_id bigint := current_setting('erp_test.salary_audit_id')::bigint;
    v_price_id  bigint := current_setting('erp_test.price_audit_id')::bigint;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM erp.audit_log WHERE audit_id = v_price_id) THEN
        RAISE EXCEPTION 'FAIL auditor: cannot see the list-price audit row %', v_price_id;
    END IF;
    IF EXISTS (SELECT 1 FROM erp.audit_log WHERE audit_id = v_salary_id) THEN
        RAISE EXCEPTION 'FAIL auditor: sees the salary audit row %', v_salary_id;
    END IF;
    RAISE NOTICE 'PASS auditor (BR12): sees the new list-price audit row %, not the new salary audit row %',
        v_price_id, v_salary_id;
END $$;
RESET ROLE;

-- ---------------------------------------------------------------------
-- auditor: reads everything except salaries (BR12), changes nothing
-- ---------------------------------------------------------------------
SET ROLE auditor;
DO $$
DECLARE n_audit integer; n_salary_rows integer; n_emp integer; n_orders integer;
BEGIN
    SELECT count(*), count(*) FILTER (WHERE column_name = 'salary') INTO n_audit, n_salary_rows FROM erp.audit_log;
    SELECT count(*) INTO n_emp FROM erp.employee WHERE job_title IS NOT NULL;
    SELECT count(*) INTO n_orders FROM erp.sales_order;
    IF n_salary_rows <> 0 THEN
        RAISE EXCEPTION 'FAIL auditor: sees % salary rows of the audit log', n_salary_rows;
    END IF;
    RAISE NOTICE 'PASS auditor allowed: reads audit_log (% rows, 0 salary rows), % employees without salary and all % orders', n_audit, n_emp, n_orders;
    BEGIN
        PERFORM sum(salary) FROM erp.employee;
        RAISE EXCEPTION 'FAIL auditor: read salaries';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS auditor denied: salary (BR12): %', SQLERRM;
    END;
    BEGIN
        UPDATE erp.customer SET credit_limit = 0 WHERE customer_no = 'C-001';
        RAISE EXCEPTION 'FAIL auditor: changed a customer';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS auditor denied: UPDATE: %', SQLERRM;
    END;
    BEGIN
        INSERT INTO erp.payment (invoice_id, payment_date, amount, method) VALUES (1, current_date, 1, 'CASH');
        RAISE EXCEPTION 'FAIL auditor: inserted a payment';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS auditor denied: INSERT: %', SQLERRM;
    END;
    BEGIN
        CALL erp.ship_sales_order(1);
        RAISE EXCEPTION 'FAIL auditor: ran a procedure';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS auditor denied: procedures: %', SQLERRM;
    END;
END $$;
RESET ROLE;

ROLLBACK;
