-- =====================================================================
-- 20_tests.sql — tests that try to break the business rules (Final) and the
-- CHECK OPTION demonstration of 04_views.sql (M2). Every test prints PASS;
-- everything runs in one transaction that is rolled back.
-- =====================================================================
SET client_min_messages = notice;
SET search_path = erp, public;
BEGIN;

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
