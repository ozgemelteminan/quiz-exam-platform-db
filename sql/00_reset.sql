-- =====================================================================
-- CMPE351 Project 03 - S2 Quiz & Exam Platform (Pusula Academy)
-- 00_reset.sql : drop only schema exam and the project roles
--
-- Run through build.sh, as the first step of the build transaction.
--
-- * DROP SCHEMA ... CASCADE also removes objects in OTHER schemas that
--   depend on schema exam (for example a view elsewhere that selects from
--   exam.student). Use a database dedicated to this project.
-- * Roles belong to the whole PostgreSQL cluster, not to one database, so a
--   dedicated database does not protect roles of other projects with the
--   same generic names (lecturer, auditor, ...). This file therefore drops
--   a role only if it is marked as a role of this project: 05_security.sql
--   creates each project role with the comment below.
--   The check runs first, before anything is dropped: if a role with one of
--   these names exists without that comment, the reset stops and changes
--   nothing; build in a dedicated cluster then.
-- * Run on its own (not through build.sh) the file opens its own
--   transaction, so it also drops either everything or nothing.
-- * DROP OWNED BY removes a project role's objects and privileges in THIS
--   database only; if the role still has privileges in another database
--   of the cluster, DROP ROLE fails and the build stops with that message.
-- * The list holds the seven group roles and the two demo login users
--   (registrar_office, "elif.sahin") of 05_security.sql.
-- =====================================================================

\if :{?in_build}
\else
BEGIN;                    -- standalone: all or nothing, like inside build.sh
\endif
SET client_min_messages = warning;

-- preflight, before anything is dropped: every existing role with a project
-- role name must carry this project's marker
DO $$
DECLARE
  marker constant text := 'CMPE351 Project 03 (schema exam) project role';
  r record;
BEGIN
  FOR r IN SELECT rolname, oid FROM pg_roles
           WHERE rolname IN ('exam_admin', 'lecturer', 'registrar_clerk', 'proctor',
                             'accountant', 'student_portal', 'auditor',
                             'registrar_office', 'elif.sahin') LOOP
    IF shobj_description(r.oid, 'pg_authid') IS DISTINCT FROM marker THEN
      RAISE EXCEPTION 'role "%" exists but is not marked as a role of this project; refusing to reset', r.rolname
        USING HINT = 'Roles are shared by all databases of the cluster. Build in a dedicated PostgreSQL cluster, '
                     'or drop or rename that role yourself if it is a leftover of this project. Nothing was dropped.';
    END IF;
  END LOOP;
END $$;

DROP SCHEMA IF EXISTS exam CASCADE;

DO $$
DECLARE
  r text;
BEGIN
  FOR r IN SELECT rolname FROM pg_roles
           WHERE rolname IN ('exam_admin', 'lecturer', 'registrar_clerk', 'proctor',
                             'accountant', 'student_portal', 'auditor',
                             'registrar_office', 'elif.sahin') LOOP
    EXECUTE format('DROP OWNED BY %I', r);
    EXECUTE format('DROP ROLE %I', r);
  END LOOP;
END $$;

RESET client_min_messages;
\if :{?in_build}
\else
COMMIT;
\endif
