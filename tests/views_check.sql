-- =====================================================================
-- tests/views_check.sql
-- Checks of sql/04_views.sql on the sample data:
--   * each view against its definition on the base tables
--   * v_upcoming_sessions: a future session of a DRAFT exam is not listed
--   * v_exam_paper (BR12): with two probe roles created for the test, a
--     member of lecturer sees the keys of CLOSED exams only, a role that is
--     not a member sees no keys at all
--   * the updatable view v_active_questions (WITH CHECK OPTION) accepts a
--     valid update and rejects an update that would move the row out of it
-- All changes (rows, roles, grants) are rolled back. Creating the probe
-- roles needs the CREATEROLE privilege, like sql/00_reset.sql.
-- Modes: inside build.sh (psql -v in_build=1) it runs between SAVEPOINT and
-- ROLLBACK TO SAVEPOINT; standalone it runs in its own BEGIN / ROLLBACK.
-- =====================================================================

\set ON_ERROR_STOP on
\if :{?in_build}
SAVEPOINT views_check;
\else
BEGIN;
\endif

DO $$
DECLARE
  n bigint;
  failures text := '';
  qid int;
  sid int;
  state text;
  msg text;
  closed_rows bigint;
BEGIN
  -- v_session_occupancy: one row per session; free seats = ledger = capacity - registered; nobody understaffed
  IF (SELECT count(*) FROM exam.v_session_occupancy) <> (SELECT count(*) FROM exam.exam_session) THEN
    failures := failures || E'\n  v_session_occupancy: not one row per session';
  END IF;
  SELECT count(*) INTO n FROM exam.v_session_occupancy
  WHERE free_seats <> ledger_balance OR free_seats <> capacity - registered OR understaffed;
  IF n > 0 THEN failures := failures || format(E'\n  v_session_occupancy: inconsistent or understaffed rows: %s', n); END IF;

  -- v_upcoming_sessions: exactly the scheduled future sessions of PUBLISHED exams
  IF EXISTS (SELECT session_id FROM exam.v_upcoming_sessions
             EXCEPT
             SELECT s.session_id FROM exam.exam_session s JOIN exam.exam e USING (exam_id)
             WHERE e.status = 'PUBLISHED' AND s.status = 'SCHEDULED' AND s.starts_at > now())
     OR EXISTS (SELECT s.session_id FROM exam.exam_session s JOIN exam.exam e USING (exam_id)
                WHERE e.status = 'PUBLISHED' AND s.status = 'SCHEDULED' AND s.starts_at > now()
                EXCEPT
                SELECT session_id FROM exam.v_upcoming_sessions) THEN
    failures := failures || E'\n  v_upcoming_sessions: wrong set of sessions';
  END IF;

  -- v_monthly_results: every graded registration counted once
  IF (SELECT sum(graded) FROM exam.v_monthly_results) <> (SELECT count(*) FROM exam.registration WHERE status = 'GRADED') THEN
    failures := failures || E'\n  v_monthly_results: graded registrations not counted once';
  END IF;

  -- v_student_fees: open = fee - paid, never negative; totals match the registrations
  SELECT count(*) INTO n FROM exam.v_student_fees WHERE open_amount <> fee - paid OR open_amount < 0 OR overdue_amount > open_amount;
  IF n > 0 THEN failures := failures || format(E'\n  v_student_fees: inconsistent rows: %s', n); END IF;
  IF (SELECT sum(fee) FROM exam.v_student_fees)
     <> (SELECT sum(fee_amount) FROM exam.registration WHERE fee_amount > 0 AND status <> 'CANCELLED') THEN
    failures := failures || E'\n  v_student_fees: fee total does not match the registrations';
  END IF;

  -- v_exam_paper: one row per exam question (key masking: see the role test below)
  IF (SELECT count(*) FROM exam.v_exam_paper) <> (SELECT count(*) FROM exam.exam_question) THEN
    failures := failures || E'\n  v_exam_paper: not one row per exam question';
  END IF;
  IF (SELECT count(*) FROM exam.v_exam_paper WHERE exam_status <> 'CLOSED') = 0
     OR (SELECT count(*) FROM exam.v_exam_paper WHERE exam_status = 'CLOSED') = 0 THEN
    failures := failures || E'\n  v_exam_paper: the data needs both CLOSED and other exams to exercise the masking';
  END IF;

  -- v_audit_log: same rows as audit_log, answer-key values hidden
  IF (SELECT count(*) FROM exam.v_audit_log) <> (SELECT count(*) FROM exam.audit_log) THEN
    failures := failures || E'\n  v_audit_log: row count differs from audit_log';
  END IF;
  SELECT count(*) INTO n FROM exam.v_audit_log WHERE table_name = 'answer_key' AND num_nonnulls(old_value, new_value) > 0;
  IF n > 0 THEN failures := failures || format(E'\n  v_audit_log: answer-key values visible: %s', n); END IF;

  IF failures <> '' THEN
    RAISE EXCEPTION 'views check FAILED:%', failures;
  END IF;
  RAISE NOTICE 'PASS  views: v_session_occupancy, v_upcoming_sessions, v_monthly_results, v_student_fees, v_exam_paper, v_audit_log';

  -- v_upcoming_sessions, negative case: a future SCHEDULED session of a DRAFT exam is not listed
  INSERT INTO exam.exam_session (exam_id, room_id, starts_at, capacity)
  SELECT e.exam_id, 1, '2027-02-15 09:30+03', 20 FROM exam.exam e WHERE e.status = 'DRAFT' ORDER BY e.exam_id LIMIT 1
  RETURNING session_id INTO sid;
  IF sid IS NULL THEN
    RAISE EXCEPTION 'FAIL  v_upcoming_sessions: the data has no DRAFT exam for the negative test';
  END IF;
  IF EXISTS (SELECT 1 FROM exam.v_upcoming_sessions WHERE session_id = sid) THEN
    RAISE EXCEPTION 'FAIL  v_upcoming_sessions: lists a session of a DRAFT exam';
  END IF;
  RAISE NOTICE 'PASS  v_upcoming_sessions: a future session of a DRAFT exam is not listed';

  -- v_exam_paper (BR12): who sees the answer keys
  SELECT count(*) INTO closed_rows FROM exam.v_exam_paper WHERE exam_status = 'CLOSED';
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'lecturer') THEN
    CREATE ROLE lecturer NOLOGIN;
  END IF;
  CREATE ROLE views_check_lecturer NOLOGIN IN ROLE lecturer;
  CREATE ROLE views_check_other NOLOGIN;
  GRANT USAGE ON SCHEMA exam TO views_check_lecturer, views_check_other;
  GRANT SELECT ON exam.v_exam_paper TO views_check_lecturer, views_check_other;

  EXECUTE 'SET LOCAL ROLE views_check_lecturer';
  SELECT count(*) INTO n FROM exam.v_exam_paper
  WHERE exam_status = 'CLOSED' AND num_nonnulls(correct_label, expected_value, model_answer) = 1;
  IF n <> closed_rows THEN
    RAISE EXCEPTION 'FAIL  v_exam_paper: a lecturer sees % of % keys of CLOSED exams', n, closed_rows;
  END IF;
  SELECT count(*) INTO n FROM exam.v_exam_paper
  WHERE exam_status <> 'CLOSED' AND num_nonnulls(correct_label, expected_value, tolerance, model_answer) > 0;
  IF n > 0 THEN
    RAISE EXCEPTION 'FAIL  v_exam_paper: a lecturer sees % keys of exams that are not CLOSED', n;
  END IF;
  EXECUTE 'RESET ROLE';
  RAISE NOTICE 'PASS  v_exam_paper: a member of lecturer sees the keys of all % CLOSED exam questions and of no other exam', closed_rows;

  EXECUTE 'SET LOCAL ROLE views_check_other';
  SELECT count(*) INTO n FROM exam.v_exam_paper
  WHERE num_nonnulls(correct_label, expected_value, tolerance, model_answer) > 0;
  EXECUTE 'RESET ROLE';
  IF n > 0 THEN
    RAISE EXCEPTION 'FAIL  v_exam_paper: a role that is neither lecturer nor exam_admin sees % keys', n;
  END IF;
  RAISE NOTICE 'PASS  v_exam_paper: a role that is neither lecturer nor exam_admin sees no keys (CLOSED exams included)';

  -- WITH CHECK OPTION demonstration on v_active_questions
  SELECT question_id INTO qid FROM exam.v_active_questions ORDER BY question_id LIMIT 1;

  -- 1. a valid update through the view (A7: default points may change) is accepted
  UPDATE exam.v_active_questions SET default_points = default_points + 1 WHERE question_id = qid;
  GET DIAGNOSTICS n = ROW_COUNT;
  IF n <> 1 THEN
    RAISE EXCEPTION 'FAIL  v_active_questions: valid update changed % rows', n;
  END IF;
  RAISE NOTICE 'PASS  v_active_questions: valid update of default_points accepted (question %)', qid;

  -- 2. an update that would take the row out of the view is rejected
  BEGIN
    UPDATE exam.v_active_questions SET status = 'RETIRED', retired_at = now() WHERE question_id = qid;
    RAISE EXCEPTION 'FAIL  v_active_questions: retiring a question through the view was accepted';
  EXCEPTION WHEN with_check_option_violation THEN
    GET STACKED DIAGNOSTICS state = RETURNED_SQLSTATE, msg = MESSAGE_TEXT;
    RAISE NOTICE 'PASS  v_active_questions: retiring through the view rejected (SQLSTATE %: %)', state, msg;
  END;
END $$;

\if :{?in_build}
ROLLBACK TO SAVEPOINT views_check;
RELEASE SAVEPOINT views_check;
\else
ROLLBACK;
\endif
