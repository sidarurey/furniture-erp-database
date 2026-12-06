-- =====================================================================
-- 00_reset.sql — drops ONLY this project's schema and roles
-- Scenario S1 Furniture ERP · schema erp
--
-- Safe to run on an empty database (everything is IF EXISTS).
-- Roles are cluster-wide objects, so their privileges/ownerships in the
-- current database are removed with DROP OWNED before DROP ROLE. If another
-- database of the cluster still holds a copy of the project (e.g.
-- cmpe351_perf), the role cannot be dropped; it is then kept and
-- 05_security.sql reuses it.
-- =====================================================================
SET client_min_messages = warning;

DROP SCHEMA IF EXISTS erp CASCADE;

DO $$
DECLARE
    r text;
BEGIN
    FOREACH r IN ARRAY ARRAY[
        -- demo login users (members of the clerk-like roles); a login is the
        -- local part of the employee's e-mail (E-003 Mert Kaya, E-010 Emre Kurt)
        'mert.kaya', 'emre.kurt',
        -- the seven group roles of the scenario
        'erp_admin', 'sales_clerk', 'warehouse_clerk', 'production_planner',
        'accountant', 'hr_officer', 'auditor']
    LOOP
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
            EXECUTE format('DROP OWNED BY %I', r);
            BEGIN
                EXECUTE format('DROP ROLE %I', r);
            EXCEPTION WHEN dependent_objects_still_exist THEN
                RAISE NOTICE 'role % kept: another database of the cluster still uses it', r;
            END;
        END IF;
    END LOOP;
END $$;
