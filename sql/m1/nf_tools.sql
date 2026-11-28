-- =====================================================================
-- Normalization helpers used by the M1 scripts (included with \ir).
--   fd(fd_no, lhs, rhs)          the functional dependencies F
--   rel_attr(rel, attr, pos)     the attributes of each relation analysed
--   closure(X)                   X+ under F
--   candidate_keys(rel)          all minimal superkeys (brute force over all subsets)
--   bcnf_violations(rel)         every X inside rel with X -> (something new in rel)
--                                where X is not a superkey of rel (uses F+, so
--                                projected FDs are covered too)
-- =====================================================================
CREATE TABLE fd (fd_no int PRIMARY KEY, lhs text[] NOT NULL, rhs text[] NOT NULL);
CREATE TABLE rel_attr (rel text, attr text, pos int, PRIMARY KEY (rel, attr));

-- X+ under the FD set (standard fixpoint algorithm)
CREATE FUNCTION closure(x text[]) RETURNS text[]
LANGUAGE plpgsql STABLE AS $$
DECLARE
    result  text[] := x;
    changed boolean := true;
    f       record;
BEGIN
    WHILE changed LOOP
        changed := false;
        FOR f IN SELECT lhs, rhs FROM erp_m1.fd LOOP
            IF f.lhs <@ result AND NOT f.rhs <@ result THEN
                result := ARRAY(SELECT DISTINCT unnest(result || f.rhs) ORDER BY 1);
                changed := true;
            END IF;
        END LOOP;
    END LOOP;
    RETURN ARRAY(SELECT unnest(result) ORDER BY 1);
END $$;

-- All candidate keys = minimal superkeys, found by brute force over all 2^15 subsets.
CREATE FUNCTION candidate_keys(p_rel text) RETURNS TABLE(candidate_key text[])
LANGUAGE sql STABLE AS $$
    WITH a AS (SELECT array_agg(attr ORDER BY pos) AS attrs, count(*)::int AS n
               FROM erp_m1.rel_attr WHERE rel = p_rel),
    subsets AS (
        SELECT ARRAY(SELECT a.attrs[i] FROM generate_subscripts(a.attrs, 1) i
                     WHERE (m >> (i - 1)) & 1 = 1 ORDER BY 1) AS s, a.attrs
        FROM a, generate_series(1, (1 << a.n) - 1) m),
    superkeys AS (SELECT s FROM subsets WHERE erp_m1.closure(s) @> attrs)
    SELECT s FROM superkeys k
    WHERE NOT EXISTS (SELECT 1 FROM superkeys k2 WHERE k2.s <@ k.s AND k2.s <> k.s)
$$;


CREATE FUNCTION bcnf_violations(p_rel text)
RETURNS TABLE(determinant text[], determines text[])
LANGUAGE sql STABLE AS $$
    WITH a AS (SELECT array_agg(attr ORDER BY pos) AS attrs, count(*)::int AS n
               FROM erp_m1.rel_attr WHERE rel = p_rel),
    subsets AS (
        SELECT ARRAY(SELECT a.attrs[i] FROM generate_subscripts(a.attrs, 1) i
                     WHERE (m >> (i - 1)) & 1 = 1 ORDER BY 1) AS x, a.attrs
        FROM a, generate_series(1, (1 << a.n) - 1) m),
    c AS (SELECT x, attrs,
                 ARRAY(SELECT unnest(erp_m1.closure(x)) INTERSECT SELECT unnest(attrs) ORDER BY 1) AS xplus
          FROM subsets)
    SELECT x, ARRAY(SELECT unnest(xplus) EXCEPT SELECT unnest(x) ORDER BY 1)
    FROM c
    WHERE NOT xplus <@ x          -- X determines something new inside the relation
      AND NOT xplus @> attrs      -- ... but X is not a superkey of the relation
$$;


-- 3NF test: a BCNF violation X -> A is still allowed in 3NF when every such A
-- is prime (belongs to some candidate key). Returns the violations of 3NF.
CREATE FUNCTION third_nf_violations(p_rel text)
RETURNS TABLE(determinant text[], non_prime_determined text[])
LANGUAGE sql STABLE AS $$
    WITH prime AS (SELECT DISTINCT unnest(candidate_key) AS attr
                   FROM erp_m1.candidate_keys(p_rel)),
    v AS (SELECT determinant, ARRAY(SELECT unnest(determines) EXCEPT SELECT attr FROM prime ORDER BY 1) AS np
          FROM erp_m1.bcnf_violations(p_rel))
    SELECT determinant, np FROM v WHERE cardinality(np) > 0
$$;
