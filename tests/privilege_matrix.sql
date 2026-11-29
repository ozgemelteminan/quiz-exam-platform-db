-- =====================================================================
-- privilege_matrix.sql : the privilege matrix (role x table/view/routine)
-- read from the catalog of a built database, as Markdown table rows.
--   psql -X -At -d <db> -f tests/privilege_matrix.sql
-- docs/privileges.md holds its output.
-- Letters: S select, I insert, U update, D delete, X execute;
-- "(cols)" = only some columns (column privileges); RLS = row-level security.
-- =====================================================================
WITH roles(r, ord) AS (
  VALUES ('exam_admin', 1), ('lecturer', 2), ('registrar_clerk', 3), ('proctor', 4),
         ('accountant', 5), ('student_portal', 6), ('auditor', 7)),
objs AS (
  SELECT c.oid, c.relname AS name,
         CASE c.relkind WHEN 'v' THEN 'view' ELSE 'table' END AS kind,
         c.relacl AS acl, c.relrowsecurity AS rls
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'exam' AND c.relkind IN ('r', 'v')
),
tab AS (
  SELECT o.name, o.kind, o.rls, ro.r, ro.ord,
         concat_ws('',
           CASE WHEN has_table_privilege(ro.r, o.oid, 'SELECT') THEN 'S'
                WHEN has_any_column_privilege(ro.r, o.oid, 'SELECT') THEN 'S(cols)' END,
           CASE WHEN has_table_privilege(ro.r, o.oid, 'INSERT') THEN 'I'
                WHEN has_any_column_privilege(ro.r, o.oid, 'INSERT') THEN 'I(cols)' END,
           CASE WHEN has_table_privilege(ro.r, o.oid, 'UPDATE') THEN 'U'
                WHEN has_any_column_privilege(ro.r, o.oid, 'UPDATE') THEN 'U(cols)' END,
           CASE WHEN has_table_privilege(ro.r, o.oid, 'DELETE') THEN 'D' END) AS p
  FROM objs o CROSS JOIN roles ro
),
rout AS (
  SELECT p.oid::regprocedure::text AS name,
         CASE p.prokind WHEN 'p' THEN 'procedure' ELSE 'function' END AS kind,
         ro.r, ro.ord,
         CASE WHEN has_function_privilege(ro.r, p.oid, 'EXECUTE') THEN 'X' ELSE '' END AS p
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace CROSS JOIN roles ro
  WHERE n.nspname = 'exam' AND p.prorettype <> 'trigger'::regtype
),
lines AS (
  SELECT 1 AS sec, kind, name || CASE WHEN bool_or(rls) THEN ' (RLS)' ELSE '' END AS name,
         string_agg(coalesce(nullif(p, ''), '-'), ' | ' ORDER BY ord) AS cells
  FROM tab GROUP BY kind, name, rls
  UNION ALL
  SELECT 2, kind, name, string_agg(coalesce(nullif(p, ''), '-'), ' | ' ORDER BY ord)
  FROM rout GROUP BY kind, name
)
SELECT '| object | kind | exam_admin | lecturer | registrar_clerk | proctor | accountant | student_portal | auditor |'
UNION ALL SELECT '|---|---|---|---|---|---|---|---|---|'
UNION ALL
SELECT line FROM (
  SELECT '| `' || name || '` | ' || kind || ' | ' || cells || ' |' AS line, sec, kind, name
  FROM lines ORDER BY sec, kind DESC, name) x;
