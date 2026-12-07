-- =====================================================================
-- 05_security.sql — roles, privileges and row-level security (Part I)
--
-- Seven NOLOGIN group roles (what a job may do) and two demo LOGIN users
-- that are members of the two clerk-like roles. Privileges are given to the
-- group roles only, never to users, and only what the job needs (least
-- privilege). The privilege matrix is in docs/REPORT.pdf; the tests are in
-- sql/21_security_tests.sql.
--
--   erp_admin           everything (IT / management)
--   sales_clerk         customers, DRAFT orders and their lines; confirms
--                       orders through confirm_sales_order; sees only the
--                       orders of the customers assigned to them (RLS bonus)
--   warehouse_clerk     reads stock and orders; ships and receives through
--                       the procedures; books adjustments and transfers
--   production_planner  BOMs, work orders, purchase orders; completes work
--                       orders through complete_work_order
--   accountant          invoices and payments, customer credit terms
--   hr_officer          employees and their salaries (BR12)
--   auditor             reads everything (the audit log included) except
--                       salaries (BR12), and changes nothing
--
-- Balance tables. erp.stock (on hand, reserved) and the status / total of
-- erp.sales_order are changed only by the triggers and the SECURITY DEFINER
-- procedures of 02/03 (BR6): no role except erp_admin has INSERT, UPDATE or
-- DELETE on erp.stock, and no clerk has UPDATE on sales_order.status.
-- Why the procedures fix search_path = erp, pg_temp: see 02_functions.sql.
-- =====================================================================
SET client_min_messages = warning;
SET search_path = erp, public;

-- ---------------------------------------------------------------------
-- Roles. Roles belong to the whole cluster, not to one database, so the
-- same roles may already exist when a second copy of the project is built
-- in another database of the cluster (e.g. cmpe351_perf next to
-- cmpe351_build). They are therefore created only when missing, and their
-- attributes and memberships are set every time.
-- ---------------------------------------------------------------------
DO $$
DECLARE
    r text;
BEGIN
    FOREACH r IN ARRAY ARRAY['erp_admin', 'sales_clerk', 'warehouse_clerk',
                             'production_planner', 'accountant', 'hr_officer', 'auditor',
                             'mert.kaya', 'emre.kurt']
    LOOP
        IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
            EXECUTE format('CREATE ROLE %I', r);
        END IF;
    END LOOP;
END $$;

-- the seven group roles cannot log in
ALTER ROLE erp_admin          NOLOGIN;
ALTER ROLE sales_clerk        NOLOGIN;
ALTER ROLE warehouse_clerk    NOLOGIN;
ALTER ROLE production_planner NOLOGIN;
ALTER ROLE accountant         NOLOGIN;
ALTER ROLE hr_officer         NOLOGIN;
ALTER ROLE auditor            NOLOGIN;

-- Demo login users. The login name is the local part of the employee's
-- e-mail, so erp.current_employee_id() knows who is working:
--   mert.kaya  = E-003 Mert Kaya, sales representative  -> sales_clerk
--   emre.kurt  = E-010 Emre Kurt, warehouse clerk (IST)  -> warehouse_clerk
-- No password is stored in the repository: on a local socket the default
-- pg_hba "trust"/"peer" rule lets them in; for a network login the
-- administrator sets one with \password "mert.kaya".
ALTER ROLE "mert.kaya" LOGIN;
ALTER ROLE "emre.kurt" LOGIN;
GRANT sales_clerk     TO "mert.kaya";
GRANT warehouse_clerk TO "emre.kurt";

-- ---------------------------------------------------------------------
-- Nothing for PUBLIC. By default every role may use a new schema's
-- functions (EXECUTE is granted to PUBLIC); this is taken away for the
-- objects that exist and for those created later.
-- ---------------------------------------------------------------------
REVOKE ALL ON SCHEMA erp FROM PUBLIC;
REVOKE ALL ON ALL TABLES    IN SCHEMA erp FROM PUBLIC;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA erp FROM PUBLIC;
REVOKE ALL ON ALL ROUTINES  IN SCHEMA erp FROM PUBLIC;
ALTER DEFAULT PRIVILEGES IN SCHEMA erp REVOKE ALL ON TABLES    FROM PUBLIC;
ALTER DEFAULT PRIVILEGES IN SCHEMA erp REVOKE ALL ON SEQUENCES FROM PUBLIC;
ALTER DEFAULT PRIVILEGES REVOKE EXECUTE ON ROUTINES FROM PUBLIC;

GRANT USAGE ON SCHEMA erp TO erp_admin, sales_clerk, warehouse_clerk, production_planner,
                             accountant, hr_officer, auditor;

-- ---------------------------------------------------------------------
-- erp_admin: all rights on the data (not the owner: it cannot drop tables)
-- ---------------------------------------------------------------------
GRANT ALL ON ALL TABLES    IN SCHEMA erp TO erp_admin;
GRANT ALL ON ALL SEQUENCES IN SCHEMA erp TO erp_admin;
GRANT EXECUTE ON ALL ROUTINES IN SCHEMA erp TO erp_admin;

-- ---------------------------------------------------------------------
-- auditor: reads every table and view and the audit log; no INSERT,
-- UPDATE, DELETE and no procedure. Salaries are the one exception: S1 opens
-- them only to hr_officer and erp_admin (BR12), so the auditor gets every
-- column of employee except salary, and the salary rows of the audit log
-- are hidden from it by row-level security (see the end of this file).
-- ---------------------------------------------------------------------
GRANT SELECT ON ALL TABLES IN SCHEMA erp TO auditor;
REVOKE SELECT ON erp.employee FROM auditor;
GRANT SELECT (employee_id, employee_no, first_name, last_name, email, phone, department_id,
              manager_id, job_title, hire_date, is_active) ON erp.employee TO auditor;
GRANT EXECUTE ON FUNCTION erp.material_requirements(integer, numeric),
                          erp.order_total(integer),
                          erp.customer_open_balance(integer),
                          erp.current_employee_id()
      TO auditor;

-- ---------------------------------------------------------------------
-- Everybody (except PUBLIC): the reference data every job looks at and the
-- employee directory WITHOUT salary (BR12). current_employee_id is used by
-- the row-level-security policy, which runs as the querying user.
-- ---------------------------------------------------------------------
GRANT SELECT ON erp.item, erp.product, erp.material, erp.warehouse, erp.department,
                erp.v_employee_directory, erp.v_stock_status
      TO sales_clerk, warehouse_clerk, production_planner, accountant, hr_officer;
GRANT EXECUTE ON FUNCTION erp.current_employee_id()
      TO sales_clerk, warehouse_clerk, production_planner, accountant, hr_officer;

-- v_open_sales_orders runs with the rights of the user who reads it
-- (security_invoker), so the row-level security of sales_order applies to
-- it: a sales clerk sees only their own customers' open orders. A normal
-- view would run with the owner's rights and show every order. Its readers
-- therefore need SELECT on the columns it uses, and on erp.employee only
-- the name columns, never salary.
ALTER VIEW erp.v_open_sales_orders SET (security_invoker = true);
GRANT SELECT ON erp.v_open_sales_orders TO sales_clerk, warehouse_clerk, accountant;
GRANT SELECT (employee_id, first_name, last_name) ON erp.employee
      TO sales_clerk, warehouse_clerk, accountant;

-- ---------------------------------------------------------------------
-- sales_clerk
-- ---------------------------------------------------------------------
GRANT SELECT ON erp.customer, erp.customer_phone, erp.v_customer_balance, erp.v_active_customers
      TO sales_clerk;
GRANT INSERT ON erp.customer, erp.customer_phone TO sales_clerk;
GRANT UPDATE, DELETE ON erp.customer_phone TO sales_clerk;
-- contact data only, through the CHECK OPTION view (credit limit and
-- deactivation are not a clerk's decision)
GRANT UPDATE (address, city, email) ON erp.v_active_customers TO sales_clerk;
-- orders: create DRAFT orders, change their lines, delete DRAFT orders
-- (trigger 6), write a note; the status only through confirm_sales_order
GRANT SELECT, INSERT, DELETE ON erp.sales_order TO sales_clerk;
GRANT UPDATE (note, warehouse_id) ON erp.sales_order TO sales_clerk;
GRANT SELECT, INSERT, UPDATE, DELETE ON erp.sales_order_line TO sales_clerk;
GRANT EXECUTE ON PROCEDURE erp.confirm_sales_order(integer) TO sales_clerk;
GRANT EXECUTE ON FUNCTION erp.order_total(integer) TO sales_clerk;

-- ---------------------------------------------------------------------
-- warehouse_clerk
-- ---------------------------------------------------------------------
GRANT SELECT ON erp.stock, erp.stock_movement, erp.sales_order, erp.sales_order_line,
                erp.purchase_order, erp.purchase_order_line, erp.goods_receipt, erp.supplier
      TO warehouse_clerk;
GRANT SELECT (customer_id, customer_no, name, city, address) ON erp.customer TO warehouse_clerk;
-- adjustments (with a note) and transfers are new ledger rows; trigger 1
-- applies them to erp.stock. Shipments and receipts only through the
-- procedures, which also write their documents.
GRANT INSERT ON erp.stock_movement TO warehouse_clerk;
GRANT EXECUTE ON PROCEDURE erp.ship_sales_order(integer),
                           erp.receive_purchase_order_line(integer, numeric, integer)
      TO warehouse_clerk;

-- ---------------------------------------------------------------------
-- production_planner (production planning and purchasing)
-- ---------------------------------------------------------------------
GRANT SELECT ON erp.stock, erp.bom_line, erp.supplier, erp.supplier_offer,
                erp.purchase_order, erp.purchase_order_line, erp.goods_receipt, erp.work_order
      TO production_planner;
GRANT INSERT, UPDATE, DELETE ON erp.bom_line TO production_planner;
GRANT INSERT, UPDATE ON erp.supplier_offer, erp.purchase_order, erp.purchase_order_line
      TO production_planner;
-- plan and release work orders; COMPLETED only through complete_work_order
GRANT INSERT ON erp.work_order TO production_planner;
GRANT UPDATE (quantity, planned_start, planned_end, status) ON erp.work_order TO production_planner;
GRANT EXECUTE ON FUNCTION erp.material_requirements(integer, numeric) TO production_planner;
GRANT EXECUTE ON PROCEDURE erp.complete_work_order(integer) TO production_planner;

-- ---------------------------------------------------------------------
-- accountant
-- ---------------------------------------------------------------------
GRANT SELECT ON erp.customer, erp.sales_order, erp.sales_order_line, erp.invoice, erp.invoice_line,
                erp.payment, erp.supplier, erp.purchase_order, erp.purchase_order_line,
                erp.v_customer_balance, erp.v_monthly_sales
      TO accountant;
GRANT INSERT ON erp.payment TO accountant;                  -- trigger 7 checks BR9
GRANT UPDATE (credit_limit, payment_terms_days, is_active) ON erp.customer TO accountant;
GRANT EXECUTE ON FUNCTION erp.order_total(integer), erp.customer_open_balance(integer) TO accountant;

-- ---------------------------------------------------------------------
-- hr_officer: the only role besides erp_admin that reads salaries (BR12).
-- INSERT on audit_log because the audit trigger runs with the rights of
-- the user (so that changed_by is the real user, see 03_triggers.sql).
-- ---------------------------------------------------------------------
GRANT SELECT, INSERT, UPDATE ON erp.employee TO hr_officer;
GRANT INSERT, UPDATE ON erp.department TO hr_officer;
-- Known limitation: with INSERT, an HR officer could also add an audit row
-- by hand. A SECURITY DEFINER audit function would avoid that, but then
-- current_user (required by the assignment) would be the owner, not the
-- person; rows can never be changed or deleted afterwards (trigger 8).
GRANT INSERT ON erp.audit_log TO hr_officer;
GRANT SELECT ON erp.audit_log TO hr_officer;

-- =====================================================================
-- Row-level security (scenario bonus): a sales clerk sees and edits only
-- the orders of the customers assigned to them (customer.sales_rep_id =
-- the logged-in employee). Every other role that may read orders sees all
-- of them. Once RLS is enabled, a role without a policy sees no rows, so
-- each reading role is named. The table owner (the build user) is not
-- subject to RLS; the SECURITY DEFINER procedures and triggers run as the
-- owner, which is why confirm_sales_order repeats the check itself.
-- =====================================================================
ALTER TABLE erp.sales_order      ENABLE ROW LEVEL SECURITY;
ALTER TABLE erp.sales_order_line ENABLE ROW LEVEL SECURITY;

CREATE POLICY so_own_customers ON erp.sales_order
    FOR ALL TO sales_clerk
    USING (customer_id IN (SELECT c.customer_id FROM erp.customer c
                           WHERE c.sales_rep_id = erp.current_employee_id()))
    WITH CHECK (customer_id IN (SELECT c.customer_id FROM erp.customer c
                                WHERE c.sales_rep_id = erp.current_employee_id())
                AND status = 'DRAFT');

CREATE POLICY so_all_rows ON erp.sales_order
    FOR ALL TO erp_admin, warehouse_clerk, production_planner, accountant, auditor
    USING (true) WITH CHECK (true);

-- a line is visible when its order is visible (the subquery is itself
-- filtered by the policy above)
CREATE POLICY sol_own_orders ON erp.sales_order_line
    FOR ALL TO sales_clerk
    USING (order_id IN (SELECT o.order_id FROM erp.sales_order o))
    WITH CHECK (order_id IN (SELECT o.order_id FROM erp.sales_order o WHERE o.status = 'DRAFT'));

CREATE POLICY sol_all_rows ON erp.sales_order_line
    FOR ALL TO erp_admin, warehouse_clerk, production_planner, accountant, auditor
    USING (true) WITH CHECK (true);

-- ---------------------------------------------------------------------
-- BR12 in the audit log: a salary change is written to audit_log with the
-- old and the new salary (BR11), so reading the audit log would reveal
-- salaries. RLS hides those rows from the auditor; erp_admin and
-- hr_officer (the roles that write audit rows through the trigger, which
-- runs as the user) see and insert all rows.
-- ---------------------------------------------------------------------
ALTER TABLE erp.audit_log ENABLE ROW LEVEL SECURITY;

CREATE POLICY audit_all_rows ON erp.audit_log
    FOR ALL TO erp_admin, hr_officer
    USING (true) WITH CHECK (true);

CREATE POLICY audit_no_salary ON erp.audit_log
    FOR SELECT TO auditor
    USING (NOT (table_name = 'employee' AND column_name = 'salary'));
