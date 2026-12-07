-- =====================================================================
-- bonus/b4_fingerprint.sql — a fingerprint of the erp schema, used by
-- b4_backup_restore.sh to prove that a restored copy is identical.
--
-- One line per object, "kind | name | value", sorted, so the outputs of
-- two databases can be compared with diff:
--   table     | erp.<table>     | <rows> rows, md5 of all rows (sorted)
--   sequence  | erp.<sequence>  | last_value, is_called
--   function  | erp.<name(args)>| md5 of pg_get_functiondef
--   trigger   | <table>.<name>  | md5 of pg_get_triggerdef
--   constraint| <table>.<name>  | md5 of pg_get_constraintdef
--   index     | erp.<index>     | md5 of pg_get_indexdef
--   view      | erp.<view>      | md5 of pg_get_viewdef
--   policy    | <table>.<name>  | md5 of roles, command, USING, WITH CHECK
--   acl       | erp.<relation>  | the grants (relacl)
-- Materialized views are compared by content like tables.
-- =====================================================================
\pset pager off
\pset tuples_only on
\pset format unaligned
\pset fieldsep ' | '
SET search_path = pg_catalog;          -- so every name is printed schema-qualified

CREATE TEMP TABLE fp (kind text, name text, value text);

DO $$
DECLARE
    r record;
    v_rows bigint;
    v_md5 text;
BEGIN
    -- data: every ordinary/partitioned table and materialized view of erp
    -- (a partition is counted through its parent, so rows are not counted twice)
    FOR r IN
        SELECT c.oid::regclass AS rel
        FROM pg_class c
        WHERE c.relnamespace = 'erp'::regnamespace
          AND c.relkind IN ('r', 'p', 'm')
          AND NOT c.relispartition
        ORDER BY 1::text
    LOOP
        EXECUTE format('SELECT count(*), md5(coalesce(string_agg(t::text, E''\n'' ORDER BY t::text), '''')) FROM %s t', r.rel)
        INTO v_rows, v_md5;
        INSERT INTO fp VALUES ('table', r.rel::text, v_rows || ' rows, md5 ' || v_md5);
    END LOOP;

    FOR r IN SELECT c.oid::regclass AS rel FROM pg_class c
             WHERE c.relnamespace = 'erp'::regnamespace AND c.relkind = 'S' LOOP
        EXECUTE format('SELECT last_value || '', called='' || is_called FROM %s', r.rel) INTO v_md5;
        INSERT INTO fp VALUES ('sequence', r.rel::text, v_md5);
    END LOOP;
END $$;

INSERT INTO fp
SELECT 'function', p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid))
FROM pg_proc p WHERE p.pronamespace = 'erp'::regnamespace;

INSERT INTO fp
SELECT 'trigger', t.tgrelid::regclass || '.' || t.tgname, md5(pg_get_triggerdef(t.oid))
FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
WHERE c.relnamespace = 'erp'::regnamespace AND NOT t.tgisinternal AND NOT c.relispartition;

INSERT INTO fp
SELECT 'constraint', k.conrelid::regclass || '.' || k.conname, md5(pg_get_constraintdef(k.oid))
FROM pg_constraint k JOIN pg_class c ON c.oid = k.conrelid
WHERE c.relnamespace = 'erp'::regnamespace AND NOT c.relispartition;

INSERT INTO fp
SELECT 'index', i.indexrelid::regclass::text, md5(pg_get_indexdef(i.indexrelid))
FROM pg_index i JOIN pg_class c ON c.oid = i.indrelid
WHERE c.relnamespace = 'erp'::regnamespace AND NOT c.relispartition;

INSERT INTO fp
SELECT 'view', c.oid::regclass::text, md5(pg_get_viewdef(c.oid))
FROM pg_class c WHERE c.relnamespace = 'erp'::regnamespace AND c.relkind IN ('v', 'm');

INSERT INTO fp
SELECT 'policy', p.schemaname || '.' || p.tablename || '.' || p.policyname,
       md5(concat_ws('/', p.permissive, p.roles::text, p.cmd, p.qual, p.with_check))
FROM pg_policies p WHERE p.schemaname = 'erp';

INSERT INTO fp
SELECT 'acl', c.oid::regclass::text, coalesce(c.relacl::text, '(default)')
FROM pg_class c
WHERE c.relnamespace = 'erp'::regnamespace AND c.relkind IN ('r', 'p', 'v', 'm', 'S') AND NOT c.relispartition;

SELECT kind, name, value FROM fp ORDER BY kind, name;
