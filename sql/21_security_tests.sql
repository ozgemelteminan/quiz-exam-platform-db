-- =====================================================================
-- CMPE351 Project 03 - S2 Quiz & Exam Platform (Pusula Academy)
-- 21_security_tests.sql : allowed and denied actions per role (Part I)
--
-- Part A, with SET ROLE: for each of the seven roles at least one allowed
--   and one denied action ("permission denied" is the expected output).
-- Part B, as logins (SET SESSION AUTHORIZATION, which changes session_user
--   like a real login does; SET ROLE changes only current_user): the
--   identity rules of the procedures, row-level security, BR12, the audit
--   identity, direct writes to balance tables, and the search_path of the
--   SECURITY DEFINER procedures.
-- A denied test passes only if the error message contains the expected text
--   and, where given, the SQLSTATE matches (42501 = insufficient_privilege).
-- The test logins (three students, a lecturer, a role without grants) are
-- created inside the transaction and disappear with the rollback.
-- Modes: inside build.sh (SAVEPOINT) or standalone (BEGIN / ROLLBACK):
--   psql -X -v ON_ERROR_STOP=1 -d <db> -f sql/21_security_tests.sql
-- tests/login_demo.sh shows the two demo users through real logins.
-- =====================================================================

\set ON_ERROR_STOP on
\if :{?in_build}
SAVEPOINT security_tests;
\else
BEGIN;
\endif
SET LOCAL search_path = exam;
SET LOCAL client_min_messages = notice;

-- ---------------------------------------------------------------------
-- helpers
-- ---------------------------------------------------------------------
CREATE FUNCTION pg_temp.become(how text, who text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
  IF how = 'role' THEN
    EXECUTE format('SET ROLE %I', who);
  ELSE
    EXECUTE format('SET SESSION AUTHORIZATION %I', who);
  END IF;
  SET search_path = exam;
END $f$;

CREATE FUNCTION pg_temp.back() RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
  RESET ROLE;
  RESET SESSION AUTHORIZATION;
  SET search_path = exam;
END $f$;

-- denied: as `who`, `stmt` must fail with a message containing `expected`
-- (and with SQLSTATE `state` when given); the failed block restores the identity
CREATE FUNCTION pg_temp.denied(how text, who text, label text, stmt text, expected text, state text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql AS $f$
DECLARE
  msg text;
  st text;
BEGIN
  BEGIN
    PERFORM pg_temp.become(how, who);
    EXECUTE stmt;
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS msg = MESSAGE_TEXT, st = RETURNED_SQLSTATE;
    IF position(expected IN msg) = 0 OR (state IS NOT NULL AND st <> state) THEN
      RAISE EXCEPTION 'FAIL  [%] %: denied, but with an unexpected error (SQLSTATE %): %', who, label, st, msg;
    END IF;
    RAISE NOTICE 'PASS  [%] % -> denied (SQLSTATE %): %', who, label, st, msg;
    RETURN;
  END;
  PERFORM pg_temp.back();
  RAISE EXCEPTION 'FAIL  [%] %: the action was allowed', who, label;
END $f$;

-- allowed: as `who`, `stmt` must succeed and `check_sql` (also run as `who`) must be true
CREATE FUNCTION pg_temp.allowed(how text, who text, label text, stmt text, check_sql text DEFAULT 'SELECT true')
RETURNS void LANGUAGE plpgsql AS $f$
DECLARE
  ok boolean;
BEGIN
  PERFORM pg_temp.become(how, who);
  EXECUTE stmt;
  EXECUTE check_sql INTO ok;
  PERFORM pg_temp.back();
  IF ok IS NOT TRUE THEN
    RAISE EXCEPTION 'FAIL  [%] %: allowed, but the check failed: %', who, label, check_sql;
  END IF;
  RAISE NOTICE 'PASS  [%] % -> allowed', who, label;
END $f$;

-- check: a condition checked by the build user (superuser) after an action
CREATE FUNCTION pg_temp.check(label text, check_sql text) RETURNS void LANGUAGE plpgsql AS $f$
DECLARE
  ok boolean;
BEGIN
  EXECUTE check_sql INTO ok;
  IF ok IS NOT TRUE THEN
    RAISE EXCEPTION 'FAIL  %: %', label, check_sql;
  END IF;
  RAISE NOTICE 'PASS  %', label;
END $f$;

-- ---------------------------------------------------------------------
-- fixture: exam HRM101-FIN-2027 (PUBLISHED, no fee), two new sessions 500
-- days ahead in room KDK-C301: S1 proctored by elif.sahin (instructor 3),
-- S2 by instructor 1 only. Students A, B, C, D: ACTIVE in HRM101, not yet
-- registered for the exam. Logins for A and B ("s" + student number), for
-- the lecturer mehmet.demir (instructor 2), and a role without any grant.
-- ---------------------------------------------------------------------
CREATE TEMP TABLE ctx (k text PRIMARY KEY, v int) ON COMMIT DROP;
GRANT SELECT ON ctx TO PUBLIC;
CREATE FUNCTION pg_temp.v(key text) RETURNS int LANGUAGE sql STABLE AS $f$ SELECT v FROM ctx WHERE k = key $f$;
CREATE FUNCTION pg_temp.local_at(days int, hhmm text) RETURNS timestamptz LANGUAGE sql STABLE AS $f$
  SELECT ((now() AT TIME ZONE 'Europe/Istanbul')::date + days + hhmm::time) AT TIME ZONE 'Europe/Istanbul' $f$;
-- 05_security.sql takes PUBLIC's EXECUTE away from new routines of the build user;
-- the helpers that run under a test identity need it back
GRANT EXECUTE ON FUNCTION pg_temp.become(text, text), pg_temp.back(), pg_temp.v(text), pg_temp.local_at(int, text) TO PUBLIC;

INSERT INTO ctx SELECT 'exam', exam_id FROM exam WHERE exam_code = 'HRM101-FIN-2027';
INSERT INTO ctx
SELECT (ARRAY['A', 'B', 'C', 'D'])[rn], student_id
FROM (SELECT en.student_id, row_number() OVER (ORDER BY en.student_id) AS rn
      FROM enrolment en JOIN exam e ON e.course_id = en.course_id
      WHERE e.exam_id = pg_temp.v('exam') AND en.status = 'ACTIVE'
        AND NOT EXISTS (SELECT 1 FROM registration g JOIN exam_session s USING (session_id)
                        WHERE g.student_id = en.student_id AND s.exam_id = e.exam_id
                          AND g.status IN ('REGISTERED', 'CHECKED_IN', 'SUBMITTED', 'GRADED'))) x
WHERE rn <= 4;
WITH s AS (
  INSERT INTO exam_session (exam_id, room_id, starts_at, capacity)
  SELECT pg_temp.v('exam'), room_id, x.t, 10
  FROM room, (VALUES (pg_temp.local_at(500, '09:30')), (pg_temp.local_at(500, '13:30'))) x(t)
  WHERE room_code = 'KDK-C301' RETURNING session_id, starts_at)
INSERT INTO ctx SELECT CASE WHEN extract(hour FROM starts_at AT TIME ZONE 'Europe/Istanbul') = 9 THEN 'S1' ELSE 'S2' END, session_id FROM s;
INSERT INTO proctor_assignment (session_id, instructor_id, role, assigned_at)
VALUES (pg_temp.v('S1'), 3, 'CHIEF', now()), (pg_temp.v('S2'), 1, 'CHIEF', now());
INSERT INTO ctx
SELECT CASE q.question_type WHEN 'OPEN_ENDED' THEN 'pos_open' ELSE 'pos_mc' END, min(eq.position)
FROM exam_question eq JOIN question q USING (question_id)
WHERE eq.exam_id = pg_temp.v('exam') AND q.question_type IN ('OPEN_ENDED', 'MULTIPLE_CHOICE')
GROUP BY q.question_type;

SELECT 's' || student_no AS login_a FROM student WHERE student_id = pg_temp.v('A') \gset
SELECT 's' || student_no AS login_b FROM student WHERE student_id = pg_temp.v('B') \gset
SELECT 's' || student_no AS login_c FROM student WHERE student_id = pg_temp.v('C') \gset
CREATE ROLE :"login_a" NOLOGIN IN ROLE student_portal;
CREATE ROLE :"login_b" NOLOGIN IN ROLE student_portal;
CREATE ROLE :"login_c" NOLOGIN IN ROLE student_portal;
CREATE ROLE "mehmet.demir" NOLOGIN IN ROLE lecturer;
CREATE ROLE security_test_nobody NOLOGIN;
\set A '\'' :login_a '\''
\set B '\'' :login_b '\''
\set C '\'' :login_c '\''
-- X: a student of the sample data with an open fee (for student_open_fees)
INSERT INTO ctx SELECT 'X', min(student_id) FROM v_student_fees
WHERE open_amount > 0 AND student_id NOT IN (pg_temp.v('A'), pg_temp.v('B'), pg_temp.v('C'));

-- =====================================================================
-- Part A: each role, with SET ROLE
-- =====================================================================
SELECT pg_temp.allowed('role', 'exam_admin', 'exam_admin reads the answer keys and the audit log',
  $$SELECT 1$$, $$SELECT (SELECT count(*) FROM answer_key) > 0 AND (SELECT count(*) FROM audit_log) > 0$$);
SELECT pg_temp.denied('role', 'exam_admin', 'exam_admin cannot set free seats directly (BR6)',
  $$UPDATE exam_session SET free_seats = 0 WHERE session_id = pg_temp.v('S1')$$,
  'permission denied for table exam_session', '42501');

SELECT pg_temp.allowed('role', 'lecturer', 'lecturer reads the answer keys (BR12)',
  $$SELECT 1$$, $$SELECT count(*) > 0 FROM answer_key$$);
SELECT pg_temp.denied('role', 'lecturer', 'lecturer cannot insert a marking pass directly (only mark_answer)',
  $$INSERT INTO marking_pass (answer_id, pass_no, points, marked_at) VALUES (1, 9, 0, now())$$,
  'permission denied for table marking_pass', '42501');
SELECT pg_temp.denied('role', 'lecturer', 'lecturer cannot change a grade directly',
  $$UPDATE registration SET final_score = 0 WHERE registration_id = 1$$,
  'permission denied for table registration', '42501');

SELECT pg_temp.allowed('role', 'lecturer', 'lecturer changes difficulty and default points through v_active_questions',
  $$UPDATE v_active_questions SET difficulty = difficulty, default_points = default_points
    WHERE question_id = (SELECT min(question_id) FROM v_active_questions)$$);
SELECT pg_temp.denied('role', 'lecturer', 'lecturer cannot change the type of a question through v_active_questions (A4)',
  $$UPDATE v_active_questions SET question_type = 'NUMERIC' WHERE question_id = (SELECT min(question_id) FROM v_active_questions)$$,
  'permission denied for view v_active_questions', '42501');
SELECT pg_temp.denied('role', 'lecturer', 'lecturer cannot change the author of a question through v_active_questions',
  $$UPDATE v_active_questions SET author_id = 1 WHERE question_id = (SELECT min(question_id) FROM v_active_questions)$$,
  'permission denied for view v_active_questions', '42501');
SELECT pg_temp.denied('role', 'lecturer', 'lecturer cannot change the type of a question directly (A4)',
  $$UPDATE question SET question_type = 'NUMERIC' WHERE question_id = 1$$,
  'permission denied for table question', '42501');

SELECT pg_temp.allowed('role', 'registrar_clerk', 'registrar_clerk reads session occupancy',
  $$SELECT 1$$, $$SELECT count(*) > 0 FROM v_session_occupancy$$);
SELECT pg_temp.denied('role', 'registrar_clerk', 'registrar_clerk cannot finalize a session by UPDATE (only finalize_session)',
  $$UPDATE exam_session SET status = 'FINALIZED', finalized_at = now() WHERE session_id = pg_temp.v('S1')$$,
  'permission denied for table exam_session', '42501');
SELECT pg_temp.denied('role', 'registrar_clerk', 'registrar_clerk cannot write the seat ledger (BR6)',
  $$INSERT INTO seat_movement (session_id, movement_type, delta, created_at) VALUES (pg_temp.v('S1'), 'OPEN', 5, now())$$,
  'permission denied for table seat_movement', '42501');
SELECT pg_temp.denied('role', 'registrar_clerk', 'registrar_clerk cannot insert a registration directly (only register_for_session)',
  $$INSERT INTO registration (student_id, session_id, registered_at) VALUES (pg_temp.v('A'), pg_temp.v('S1'), now())$$,
  'permission denied for table registration', '42501');
SELECT pg_temp.denied('role', 'registrar_clerk', 'registrar_clerk cannot read answer keys (BR12)',
  $$SELECT * FROM answer_key$$, 'permission denied for table answer_key', '42501');

SELECT pg_temp.allowed('role', 'proctor', 'proctor reads the exam paper, without keys for an exam that is not CLOSED',
  $$SELECT 1$$,
  $$SELECT count(*) > 0 AND bool_and(correct_label IS NULL AND expected_value IS NULL AND model_answer IS NULL)
    FROM v_exam_paper WHERE exam_id = pg_temp.v('exam')$$);
SELECT pg_temp.denied('role', 'proctor', 'proctor cannot run finalize_session',
  $$CALL finalize_session(pg_temp.v('S1'))$$, 'permission denied for procedure finalize_session', '42501');

SELECT pg_temp.allowed('role', 'accountant', 'accountant reads the fee overview and records a payment',
  $$INSERT INTO payment (registration_id, amount, method, paid_at)
    SELECT g.registration_id, 1, 'CASH', now() FROM registration g
    WHERE g.status <> 'CANCELLED'
      AND g.fee_amount > (SELECT coalesce(sum(p.amount), 0) FROM payment p WHERE p.registration_id = g.registration_id)
    ORDER BY g.registration_id LIMIT 1$$,
  $$SELECT count(*) > 0 FROM v_student_fees$$);
SELECT pg_temp.denied('role', 'accountant', 'accountant has no access to answers',
  $$SELECT * FROM answer$$, 'permission denied for table answer', '42501');

SELECT pg_temp.allowed('role', 'student_portal', 'student_portal reads the upcoming sessions',
  $$SELECT 1$$, $$SELECT count(*) > 0 FROM v_upcoming_sessions$$);
SELECT pg_temp.denied('role', 'student_portal', 'student_portal cannot read answer keys (BR12)',
  $$SELECT * FROM answer_key$$, 'permission denied for table answer_key', '42501');
SELECT pg_temp.denied('role', 'student_portal', 'student_portal cannot run finalize_session',
  $$CALL finalize_session(pg_temp.v('S1'))$$, 'permission denied for procedure finalize_session', '42501');

SELECT pg_temp.allowed('role', 'auditor', 'auditor reads the audit log (who, when, what) and the masked values',
  $$SELECT 1$$,
  $$SELECT (SELECT count(*) FROM (SELECT changed_by, changed_at, table_name FROM audit_log) l) > 0
       AND (SELECT bool_and(old_value IS NULL AND new_value IS NULL) FROM v_audit_log WHERE table_name = 'answer_key')
       AND (SELECT count(*) FROM v_audit_log WHERE table_name = 'registration' AND new_value IS NOT NULL) > 0$$);
SELECT pg_temp.denied('role', 'auditor', 'auditor cannot read the values in audit_log (answer keys, BR12)',
  $$SELECT old_value, new_value FROM audit_log WHERE table_name = 'answer_key'$$,
  'permission denied for table audit_log', '42501');
SELECT pg_temp.denied('role', 'auditor', 'auditor cannot read answer keys (BR12)',
  $$SELECT * FROM answer_key$$, 'permission denied for table answer_key', '42501');
SELECT pg_temp.denied('role', 'auditor', 'auditor changes nothing',
  $$UPDATE course SET title = title WHERE course_id = 1$$, 'permission denied for table course', '42501');

SELECT pg_temp.denied('role', 'security_test_nobody', 'a role without grants (PUBLIC) cannot use schema exam',
  $$SELECT * FROM exam.course$$, 'permission denied for schema exam', '42501');
SELECT pg_temp.check('PUBLIC has no privilege on any table, view, sequence or routine of schema exam',
  $$SELECT NOT EXISTS (SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace,
                                    aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
                       WHERE n.nspname = 'exam' AND a.grantee = 0)
       AND NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace,
                                    aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
                       WHERE n.nspname = 'exam' AND a.grantee = 0)$$);
CREATE FUNCTION exam.security_probe() RETURNS int LANGUAGE sql AS $f$ SELECT 1 $f$;
SELECT pg_temp.check('a routine created after 05_security.sql has no EXECUTE for PUBLIC (default privileges)',
  $$SELECT NOT EXISTS (SELECT 1 FROM pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
                       WHERE p.oid = 'exam.security_probe()'::regprocedure AND a.grantee = 0)
       AND NOT has_function_privilege('security_test_nobody', 'exam.security_probe()', 'EXECUTE')$$);
DROP FUNCTION exam.security_probe();

-- =====================================================================
-- Part B: logins
-- =====================================================================
-- registering: the clerk for anybody, a student only for itself
SELECT pg_temp.allowed('login', 'registrar_office', 'the clerk registers student A in S1',
  $$CALL register_for_session(pg_temp.v('A'), pg_temp.v('S1'))$$);
SELECT pg_temp.allowed('login', :B, 'student B registers itself in S1',
  $$CALL register_for_session(pg_temp.v('B'), pg_temp.v('S1'))$$,
  $$SELECT count(*) = 1 FROM registration WHERE session_id = pg_temp.v('S1')$$);  -- RLS: B sees only its own row
SELECT pg_temp.denied('login', :B, 'student B cannot register student C',
  $$CALL register_for_session(pg_temp.v('C'), pg_temp.v('S1'))$$,
  'may register only for its own student record', '42501');
INSERT INTO ctx SELECT CASE student_id WHEN pg_temp.v('A') THEN 'reg_A' ELSE 'reg_B' END, registration_id
FROM registration WHERE session_id = pg_temp.v('S1');
SELECT pg_temp.denied('login', :B, 'student B cannot cancel the registration of student A (by its id)',
  $$CALL cancel_registration(pg_temp.v('reg_A'))$$,
  'may cancel a registration only for its own student record', '42501');
SELECT pg_temp.allowed('login', :B, 'RLS: student B sees only its own registrations, attempts and payments',
  $$SELECT 1$$,
  $$SELECT NOT EXISTS (SELECT 1 FROM registration WHERE student_id <> pg_temp.v('B'))
       AND (SELECT count(*) FROM registration) >= 1
       AND NOT EXISTS (SELECT 1 FROM payment p WHERE p.registration_id NOT IN (SELECT registration_id FROM registration))$$);
SELECT pg_temp.check('(student X has open fees, seen by the accountant''s function)',
  $$SELECT count(*) > 0 FROM student_open_fees(pg_temp.v('X'))$$);
SELECT pg_temp.allowed('login', :B, 'student B gets no rows from student_open_fees for another student (RLS)',
  $$SELECT 1$$, $$SELECT count(*) = 0 FROM student_open_fees(pg_temp.v('X'))$$);
SELECT pg_temp.denied('login', :B, 'student B cannot read answer keys (BR12)',
  $$SELECT * FROM answer_key$$, 'permission denied for table answer_key', '42501');
SELECT pg_temp.allowed('login', :B, 'BR12: student B sees a CLOSED exam''s paper without keys',
  $$SELECT 1$$,
  $$SELECT count(*) > 0 AND bool_and(correct_label IS NULL AND expected_value IS NULL AND model_answer IS NULL)
    FROM v_exam_paper WHERE exam_status = 'CLOSED'$$);
SELECT pg_temp.allowed('login', 'mehmet.demir', 'BR12: the lecturer sees the keys of a CLOSED exam',
  $$SELECT 1$$,
  $$SELECT bool_and(num_nonnulls(correct_label, expected_value, model_answer) = 1)
    FROM v_exam_paper WHERE exam_status = 'CLOSED'$$);

-- check-in and submission: only an ASSIGNED proctor of the session
SELECT pg_temp.allowed('login', 'registrar_office', 'the clerk registers student D in S2 (proctored by instructor 1)',
  $$CALL register_for_session(pg_temp.v('D'), pg_temp.v('S2'))$$);
INSERT INTO ctx SELECT 'reg_D', registration_id FROM registration WHERE session_id = pg_temp.v('S2');
SELECT pg_temp.denied('login', 'elif.sahin', 'proctor elif.sahin cannot check in a student of S2',
  $$CALL check_in(pg_temp.v('reg_D'))$$, 'is not an ASSIGNED proctor of session', '42501');
SELECT pg_temp.allowed('login', 'elif.sahin', 'proctor elif.sahin checks in students A and B in S1',
  $$CALL check_in(pg_temp.v('reg_A')); CALL check_in(pg_temp.v('reg_B'))$$,
  $$SELECT count(*) = 2 FROM registration WHERE session_id = pg_temp.v('S1') AND status = 'CHECKED_IN'$$);
INSERT INTO ctx SELECT CASE registration_id WHEN pg_temp.v('reg_A') THEN 'att_A' ELSE 'att_B' END, attempt_id
FROM attempt WHERE registration_id IN (pg_temp.v('reg_A'), pg_temp.v('reg_B'));

-- answers: a student writes only into its own attempt (RLS WITH CHECK)
SELECT pg_temp.allowed('login', :A, 'student A answers the open-ended question of its own attempt',
  $$INSERT INTO answer (attempt_id, position, text_response, answered_at)
    VALUES (pg_temp.v('att_A'), pg_temp.v('pos_open'), 'Job analysis comes before recruitment.', now())$$,
  $$SELECT count(*) = 1 FROM answer WHERE attempt_id = pg_temp.v('att_A')$$);
SELECT pg_temp.denied('login', :B, 'student B cannot write into the attempt of student A',
  $$INSERT INTO answer (attempt_id, position, selected_label, answered_at)
    VALUES (pg_temp.v('att_A'), pg_temp.v('pos_mc'), 'A', now())$$,
  'new row violates row-level security policy for table "answer"', '42501');
SELECT pg_temp.denied('login', :B, 'student B cannot change the answer of student A (no visible row, nothing changes)',
  $q$DO $d$ BEGIN
      UPDATE exam.answer SET text_response = 'changed' WHERE attempt_id = pg_temp.v('att_A');
      IF NOT FOUND THEN RAISE EXCEPTION 'no row of student A is visible to student B (RLS)'; END IF;
    END $d$$q$,
  'no row of student A is visible to student B (RLS)');
SELECT pg_temp.denied('login', :A, 'student A cannot submit its own attempt (the proctor does)',
  $$CALL submit_attempt(pg_temp.v('att_A'))$$, 'permission denied for procedure submit_attempt', '42501');
CALL check_in(pg_temp.v('reg_D'));                       -- by the build user (an administrator)
INSERT INTO ctx SELECT 'att_D', attempt_id FROM attempt WHERE registration_id = pg_temp.v('reg_D');
SELECT pg_temp.denied('login', 'elif.sahin', 'proctor elif.sahin cannot submit an attempt of S2',
  $$CALL submit_attempt(pg_temp.v('att_D'))$$, 'is not an ASSIGNED proctor of session', '42501');
SELECT pg_temp.allowed('login', 'elif.sahin', 'proctor elif.sahin submits the attempts of A and B',
  $$CALL submit_attempt(pg_temp.v('att_A')); CALL submit_attempt(pg_temp.v('att_B'))$$);
INSERT INTO ctx SELECT 'ans_A_open', answer_id FROM answer WHERE attempt_id = pg_temp.v('att_A') AND position = pg_temp.v('pos_open');

-- marking: the marker is the login; no marking as somebody else
SELECT pg_temp.denied('login', 'mehmet.demir', 'the lecturer cannot mark as another instructor (p_marker_id)',
  $$CALL mark_answer(pg_temp.v('ans_A_open'), 2, 5)$$, 'cannot mark answer', '42501');
SELECT pg_temp.allowed('login', 'mehmet.demir', 'the lecturer marks as itself; a setting does not change the marker',
  $$SELECT set_config('exam.instructor_id', '5', false);
    CALL mark_answer(pg_temp.v('ans_A_open'), 2)$$,
  $$SELECT marker_id = 2 FROM marking_pass WHERE answer_id = pg_temp.v('ans_A_open') ORDER BY pass_no DESC LIMIT 1$$);
SELECT pg_temp.check('BR11: the audit row of that pass names the login mehmet.demir',
  $$SELECT changed_by = 'mehmet.demir' FROM audit_log
    WHERE table_name = 'marking_pass' AND record_key = 'answer ' || pg_temp.v('ans_A_open') ORDER BY log_id DESC LIMIT 1$$);
SELECT pg_temp.denied('login', :A, 'a student cannot mark',
  $$CALL mark_answer(pg_temp.v('ans_A_open'), 2)$$, 'permission denied for procedure mark_answer', '42501');

-- appeals: a lecturer decides only in its own name
SELECT pg_temp.denied('login', 'mehmet.demir', 'the lecturer cannot decide an appeal as another instructor',
  $$UPDATE appeal SET status = 'REJECTED', decided_by = 5, decided_at = now() WHERE status = 'PENDING'$$,
  'cannot decide appeal', '42501');
SELECT pg_temp.allowed('login', 'mehmet.demir', 'the lecturer decides the pending appeal in its own name',
  $$UPDATE appeal SET status = 'REJECTED', decided_by = 2, decided_at = now() WHERE status = 'PENDING'$$,
  $$SELECT NOT EXISTS (SELECT 1 FROM appeal WHERE status = 'PENDING')$$);

-- answer keys: a used key cannot be deleted; corrections are audited with the login
SELECT pg_temp.denied('login', 'mehmet.demir', 'the lecturer cannot delete the key of a version that an exam uses',
  $$DELETE FROM answer_key k USING exam_question eq
    WHERE k.question_id = eq.question_id AND k.version_no = eq.version_no AND eq.exam_id = pg_temp.v('exam')$$,
  'it can be corrected, not deleted');
SELECT pg_temp.allowed('login', 'mehmet.demir', 'the lecturer corrects a model answer',
  $$UPDATE answer_key k SET model_answer = model_answer || ' (corrected)'
    FROM exam_question eq
    WHERE eq.exam_id = pg_temp.v('exam') AND eq.position = pg_temp.v('pos_open')
      AND k.question_id = eq.question_id AND k.version_no = eq.version_no$$);
SELECT pg_temp.allowed('role', 'auditor', 'the auditor sees who corrected the key, but not the key (v_audit_log)',
  $$SELECT 1$$,
  $$SELECT changed_by = 'mehmet.demir' AND old_value IS NULL AND new_value IS NULL
    FROM v_audit_log WHERE table_name = 'answer_key' ORDER BY log_id DESC LIMIT 1$$);

-- finalization only through the procedure, by the clerk
SELECT pg_temp.allowed('login', 'registrar_office', 'the clerk finalizes S1 (A and B GRADED)',
  $$CALL finalize_session(pg_temp.v('S1'))$$,
  $$SELECT count(*) = 2 FROM registration WHERE session_id = pg_temp.v('S1') AND status = 'GRADED'$$);
INSERT INTO ctx SELECT 'score_A_x100', (100 * sum(p.points))::int
FROM answer x JOIN marking_pass p USING (answer_id) WHERE x.attempt_id = pg_temp.v('att_A');
SELECT pg_temp.allowed('login', 'registrar_office', 'the clerk gets the score of an attempt from attempt_score',
  $$SELECT 1$$, $$SELECT 100 * attempt_score(pg_temp.v('att_A')) = pg_temp.v('score_A_x100')$$);
SELECT pg_temp.denied('login', 'registrar_office', 'the clerk cannot read the marking passes themselves',
  $$SELECT * FROM marking_pass$$, 'permission denied for table marking_pass', '42501');
SELECT pg_temp.denied('login', :B, 'student B cannot appeal an answer of student A',
  $$INSERT INTO appeal (answer_id, reason, submitted_at) VALUES (pg_temp.v('ans_A_open'), 'Please re-check.', now())$$,
  'new row violates row-level security policy for table "appeal"', '42501');
SELECT pg_temp.allowed('login', :B, 'student B appeals its own open-ended answer',
  $$INSERT INTO appeal (answer_id, reason, submitted_at)
    SELECT x.answer_id, 'I wrote the answer on paper.', now() FROM answer x
    WHERE x.attempt_id = pg_temp.v('att_B') AND x.position = pg_temp.v('pos_open')$$,
  $$SELECT count(*) = 1 FROM appeal a JOIN answer x USING (answer_id) WHERE x.attempt_id = pg_temp.v('att_B')$$);
SELECT pg_temp.denied('login', 'registrar_office', 'the clerk cannot change a grade directly',
  $$UPDATE registration SET final_score = 99 WHERE session_id = pg_temp.v('S1')$$,
  'permission denied for table registration', '42501');

-- search_path: the caller's own objects cannot capture a SECURITY DEFINER procedure
SELECT pg_temp.allowed('login', 'registrar_office',
  'search_path: a temporary table "registration" in front of the path does not capture register_for_session',
  $$CREATE TEMP TABLE registration (student_id int, session_id int, registered_at timestamptz);
    SET search_path = pg_temp, public;
    CALL exam.register_for_session(pg_temp.v('C'), pg_temp.v('S2'))$$,
  $$SELECT (SELECT count(*) FROM pg_temp.registration) = 0
       AND (SELECT count(*) FROM exam.registration WHERE student_id = pg_temp.v('C') AND session_id = pg_temp.v('S2')) = 1$$);

DROP TABLE pg_temp.registration;                       -- the caller's temporary table of the test above
INSERT INTO ctx SELECT 'reg_C', registration_id FROM registration
WHERE student_id = pg_temp.v('C') AND session_id = pg_temp.v('S2');
SELECT pg_temp.allowed('login', :C, 'student C cancels its own registration',
  $$CALL cancel_registration(pg_temp.v('reg_C'))$$,
  $$SELECT status = 'CANCELLED' FROM registration WHERE registration_id = pg_temp.v('reg_C')$$);

DO $$ BEGIN RAISE NOTICE 'PASS  security tests: every allowed action ran and every denied action was refused with the expected error'; END $$;

\if :{?in_build}
ROLLBACK TO SAVEPOINT security_tests;
RELEASE SAVEPOINT security_tests;
\else
ROLLBACK;
\endif
