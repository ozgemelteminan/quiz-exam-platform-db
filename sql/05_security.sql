-- =====================================================================
-- CMPE351 Project 03 - S2 Quiz & Exam Platform (Pusula Academy)
-- 05_security.sql : roles, privileges, row-level security (Part I)
--
-- * The seven scenario roles are NOLOGIN group roles. Two demo LOGIN users
--   belong to the two clerk-like roles: registrar_office (registrar_clerk) and
--   "elif.sahin" (proctor; instructor 3, named like her e-mail address, A24).
--   They have no password; see README "Security" for logging in.
-- * Every role, login included, carries the project marker comment, so that
--   00_reset.sql drops only roles of this project.
-- * PUBLIC loses every default privilege on schema exam and its objects;
--   each role gets only what its tasks need (least privilege). The matrix is
--   in docs/privileges.md (generated from the catalog by
--   tests/privilege_matrix.sql).
-- * Balance tables (exam_session.free_seats, seat_movement, registration
--   status and grade, attempt, marking_pass, audit_log) have no INSERT or
--   UPDATE grant for any role: they change only through the SECURITY DEFINER
--   procedures and the triggers.
-- * Procedures are SECURITY DEFINER with SET search_path = exam, pg_temp
--   (02_functions.sql). The fixed search_path matters because the procedure
--   runs with its owner's rights: without it, a caller could put a table or
--   function with the same name (e.g. a temporary table "registration") in
--   front of exam in its own search_path, and the procedure would read or
--   write the caller's object with the owner's rights. pg_temp is listed
--   last on purpose: otherwise temporary objects are searched first.
-- * Trigger functions run as SECURITY DEFINER too (set below), so a role
--   that may insert a session or a payment does not need privileges on the
--   ledger or audit tables that the trigger writes.
-- * BR12: answer_key is readable only by lecturer and exam_admin. Everybody
--   else reads v_exam_paper (keys only for CLOSED exams and only for those two
--   roles). The auditor reads everything else and the audit log, but not the
--   key: audit_log's value columns are hidden from it, and v_audit_log masks
--   the values of answer-key rows (assumption A20, requirements.md).
-- * Row-level security: a student login (member of student_portal) sees and
--   writes only its own enrolments, registrations, attempts, answers, passes,
--   appeals and payments. Staff roles have a policy that shows every row.
-- =====================================================================

SET search_path = exam;

-- ---------------------------------------------------------------------
-- roles
-- ---------------------------------------------------------------------
CREATE ROLE exam_admin      NOLOGIN;
CREATE ROLE lecturer        NOLOGIN;
CREATE ROLE registrar_clerk NOLOGIN;
CREATE ROLE proctor         NOLOGIN;
CREATE ROLE accountant      NOLOGIN;
CREATE ROLE student_portal  NOLOGIN;
CREATE ROLE auditor         NOLOGIN;
CREATE ROLE registrar_office LOGIN IN ROLE registrar_clerk;   -- demo login (clerk)
CREATE ROLE "elif.sahin"     LOGIN IN ROLE proctor;           -- demo login (proctor, instructor 3)

DO $$
DECLARE
  r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['exam_admin', 'lecturer', 'registrar_clerk', 'proctor', 'accountant',
                           'student_portal', 'auditor', 'registrar_office', 'elif.sahin'] LOOP
    EXECUTE format('COMMENT ON ROLE %I IS %L', r, 'CMPE351 Project 03 (schema exam) project role');
  END LOOP;
END $$;

-- ---------------------------------------------------------------------
-- nothing for PUBLIC
-- ---------------------------------------------------------------------
REVOKE ALL ON SCHEMA exam FROM PUBLIC;
REVOKE ALL ON ALL TABLES    IN SCHEMA exam FROM PUBLIC;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA exam FROM PUBLIC;
REVOKE ALL ON ALL ROUTINES  IN SCHEMA exam FROM PUBLIC;
-- routines created later by the build user: PUBLIC's EXECUTE is a global
-- default, which a schema-level ALTER DEFAULT PRIVILEGES cannot take away, so
-- it is revoked globally for the build user in this (dedicated) database
ALTER DEFAULT PRIVILEGES REVOKE EXECUTE ON ROUTINES FROM PUBLIC;
REVOKE CREATE ON SCHEMA public FROM PUBLIC;          -- the PostgreSQL 15+ default, also on older servers

GRANT USAGE ON SCHEMA exam TO exam_admin, lecturer, registrar_clerk, proctor, accountant, student_portal, auditor;

-- trigger functions run with the owner's rights (see header)
DO $$
DECLARE
  f regprocedure;
BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
           WHERE n.nspname = 'exam' AND p.prorettype = 'trigger'::regtype AND NOT p.prosecdef LOOP
    EXECUTE format('ALTER FUNCTION %s SECURITY DEFINER', f);
  END LOOP;
END $$;

-- ---------------------------------------------------------------------
-- reference data and people
-- ---------------------------------------------------------------------
GRANT SELECT ON campus, room, department, course, topic, exam, exam_session
  TO exam_admin, lecturer, registrar_clerk, proctor, accountant, student_portal, auditor;
GRANT SELECT ON instructor TO exam_admin, lecturer, registrar_clerk, proctor, auditor;
GRANT SELECT ON student, student_email, enrolment TO exam_admin, registrar_clerk, proctor, auditor;
GRANT SELECT ON student TO lecturer, accountant;
GRANT SELECT ON enrolment TO student_portal;                          -- own rows (RLS)

GRANT INSERT, UPDATE, DELETE ON campus, room, department, course, topic TO exam_admin;
-- student_no and the instructor e-mail address name the person's login (A24):
-- no role may change them (only the database owner, as a controlled change)
GRANT INSERT, UPDATE (department_id, coordinator_id, first_name, last_name, hired_on) ON instructor TO exam_admin;
GRANT INSERT, UPDATE (first_name, last_name, home_city) ON student TO registrar_clerk, exam_admin;
GRANT INSERT, UPDATE ON enrolment TO registrar_clerk, exam_admin;
GRANT INSERT, UPDATE, DELETE ON student_email TO registrar_clerk, exam_admin;

-- ---------------------------------------------------------------------
-- question bank (BR12: answer_key only for lecturer and exam_admin)
-- ---------------------------------------------------------------------
GRANT SELECT ON question, question_version, question_option TO exam_admin, lecturer, auditor;
GRANT SELECT ON answer_key TO exam_admin, lecturer;
GRANT INSERT ON question, question_version, question_option TO lecturer;
GRANT UPDATE (topic_id, difficulty, default_points, status, retired_at) ON question TO lecturer;
GRANT INSERT, DELETE ON answer_key TO lecturer;                       -- DELETE: only unused keys (trigger)
GRANT UPDATE (correct_label, expected_value, tolerance, model_answer) ON answer_key TO lecturer;  -- corrections, audited
-- the view runs with its owner's rights, so its UPDATE grant must be as narrow
-- as the grant on question: only the columns a lecturer may change there
GRANT SELECT, UPDATE (difficulty, default_points) ON v_active_questions TO lecturer;

-- ---------------------------------------------------------------------
-- exams and sessions (no grant on total_points, free_seats, status of a session, finalized_at)
-- ---------------------------------------------------------------------
GRANT SELECT ON exam_question TO exam_admin, lecturer, auditor;
GRANT INSERT (exam_code, course_id, exam_type, title, duration_minutes, pass_mark, fee, created_at),
      UPDATE (exam_code, exam_type, title, duration_minutes, pass_mark, fee, status),
      DELETE ON exam TO lecturer;
GRANT INSERT (exam_id, position, question_id, version_no, points),
      UPDATE (position, question_id, version_no, points),
      DELETE ON exam_question TO lecturer;
GRANT INSERT (exam_id, room_id, starts_at, capacity), UPDATE (room_id, starts_at) ON exam_session
  TO registrar_clerk, exam_admin;
GRANT SELECT ON proctor_assignment TO exam_admin, registrar_clerk, proctor, auditor;
GRANT INSERT (session_id, instructor_id, role, assigned_at), UPDATE (role, status, withdrawn_at)
  ON proctor_assignment TO exam_admin;                                -- no DELETE: withdraw instead (BR5)

-- ---------------------------------------------------------------------
-- registrations, attempts, answers, marking, appeals, payments
-- (registration, attempt, marking_pass and seat_movement: SELECT only;
--  they change through the procedures)
-- ---------------------------------------------------------------------
GRANT SELECT ON registration TO exam_admin, lecturer, registrar_clerk, proctor, accountant, student_portal, auditor;
GRANT SELECT ON attempt, answer TO exam_admin, lecturer, proctor, student_portal, auditor;
GRANT SELECT ON marking_pass TO exam_admin, lecturer, student_portal, auditor;
GRANT SELECT ON seat_movement TO exam_admin, registrar_clerk, auditor;
GRANT INSERT (attempt_id, position, selected_label, numeric_response, text_response, answered_at),
      UPDATE (selected_label, numeric_response, text_response, answered_at)
  ON answer TO student_portal;                                        -- own attempt, while checked in
GRANT SELECT ON appeal TO exam_admin, lecturer, student_portal, auditor;
GRANT INSERT (answer_id, reason, submitted_at) ON appeal TO student_portal;
GRANT UPDATE (status, decided_by, decided_at) ON appeal TO lecturer;
GRANT SELECT ON payment TO exam_admin, accountant, student_portal, auditor;
GRANT INSERT (registration_id, amount, method, paid_at) ON payment TO accountant;

-- ---------------------------------------------------------------------
-- audit log (BR11, BR12): read by exam_admin; the auditor reads every column
-- except the values, and the values through the masking view v_audit_log
-- ---------------------------------------------------------------------
GRANT SELECT ON audit_log TO exam_admin;
GRANT SELECT (log_id, table_name, record_key, column_name, changed_by, changed_at) ON audit_log TO auditor;

-- ---------------------------------------------------------------------
-- views (they run with the owner's rights; v_exam_paper and v_audit_log mask BR12 data)
-- ---------------------------------------------------------------------
GRANT SELECT ON v_upcoming_sessions, v_exam_paper
  TO exam_admin, lecturer, registrar_clerk, proctor, accountant, student_portal, auditor;
GRANT SELECT ON v_session_occupancy TO exam_admin, registrar_clerk, proctor, auditor;
GRANT SELECT ON v_monthly_results TO exam_admin, lecturer, registrar_clerk, auditor;
GRANT SELECT ON v_student_fees TO exam_admin, accountant, auditor;
GRANT SELECT ON v_audit_log TO exam_admin, auditor;
GRANT SELECT ON v_active_questions TO exam_admin, auditor;

-- ---------------------------------------------------------------------
-- functions and procedures (no blanket EXECUTE; internal helpers get none)
-- ---------------------------------------------------------------------
GRANT EXECUTE ON FUNCTION exam_item_analysis(int) TO lecturer, exam_admin, auditor;
GRANT EXECUTE ON FUNCTION attempt_score(int) TO lecturer, registrar_clerk, exam_admin, auditor;
GRANT EXECUTE ON FUNCTION student_open_fees(int) TO accountant, student_portal, exam_admin, auditor;
GRANT EXECUTE ON FUNCTION session_label(int) TO accountant, student_portal, exam_admin, auditor;  -- used by student_open_fees
GRANT EXECUTE ON FUNCTION caller_student_id() TO student_portal;                                 -- used by the RLS policies

GRANT EXECUTE ON PROCEDURE register_for_session(int, int), cancel_registration(int)
  TO registrar_clerk, student_portal, exam_admin;
GRANT EXECUTE ON PROCEDURE check_in(int), submit_attempt(int) TO proctor, exam_admin;
GRANT EXECUTE ON PROCEDURE mark_answer(int, numeric, int) TO lecturer, exam_admin;
GRANT EXECUTE ON PROCEDURE finalize_session(int) TO registrar_clerk, exam_admin;

-- ---------------------------------------------------------------------
-- row-level security: a student login sees only its own rows.
-- Staff roles see every row. The table owner (and so every SECURITY DEFINER
-- procedure and trigger) is not subject to these policies.
-- (SELECT caller_student_id()) is evaluated once per statement.
-- ---------------------------------------------------------------------
ALTER TABLE enrolment    ENABLE ROW LEVEL SECURITY;
ALTER TABLE registration ENABLE ROW LEVEL SECURITY;
ALTER TABLE attempt      ENABLE ROW LEVEL SECURITY;
ALTER TABLE answer       ENABLE ROW LEVEL SECURITY;
ALTER TABLE marking_pass ENABLE ROW LEVEL SECURITY;
ALTER TABLE appeal       ENABLE ROW LEVEL SECURITY;
ALTER TABLE payment      ENABLE ROW LEVEL SECURITY;

DO $$
DECLARE
  t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['enrolment', 'registration', 'attempt', 'answer', 'marking_pass', 'appeal', 'payment'] LOOP
    EXECUTE format('CREATE POLICY staff_all_rows ON %I TO exam_admin, lecturer, registrar_clerk, proctor, accountant, auditor '
                   'USING (true) WITH CHECK (true)', t);
  END LOOP;
END $$;

CREATE POLICY student_own_rows ON enrolment TO student_portal
  USING (student_id = (SELECT caller_student_id()));
CREATE POLICY student_own_rows ON registration TO student_portal
  USING (student_id = (SELECT caller_student_id()));
CREATE POLICY student_own_rows ON attempt TO student_portal
  USING (registration_id IN (SELECT registration_id FROM registration WHERE student_id = (SELECT caller_student_id())));
CREATE POLICY student_own_rows ON answer TO student_portal
  USING (attempt_id IN (SELECT a.attempt_id FROM attempt a JOIN registration g USING (registration_id)
                        WHERE g.student_id = (SELECT caller_student_id())))
  WITH CHECK (attempt_id IN (SELECT a.attempt_id FROM attempt a JOIN registration g USING (registration_id)
                             WHERE g.student_id = (SELECT caller_student_id())));
CREATE POLICY student_own_rows ON marking_pass TO student_portal
  USING (answer_id IN (SELECT x.answer_id FROM answer x JOIN attempt a USING (attempt_id)
                       JOIN registration g USING (registration_id) WHERE g.student_id = (SELECT caller_student_id())));
CREATE POLICY student_own_rows ON appeal TO student_portal
  USING (answer_id IN (SELECT x.answer_id FROM answer x JOIN attempt a USING (attempt_id)
                       JOIN registration g USING (registration_id) WHERE g.student_id = (SELECT caller_student_id())))
  WITH CHECK (answer_id IN (SELECT x.answer_id FROM answer x JOIN attempt a USING (attempt_id)
                            JOIN registration g USING (registration_id) WHERE g.student_id = (SELECT caller_student_id())));
CREATE POLICY student_own_rows ON payment TO student_portal
  USING (registration_id IN (SELECT registration_id FROM registration WHERE student_id = (SELECT caller_student_id())));
