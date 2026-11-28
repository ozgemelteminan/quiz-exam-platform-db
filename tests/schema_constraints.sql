-- =====================================================================
-- tests/schema_constraints.sql
-- Tests for every declarative constraint in sql/01_schema.sql:
--   * a positive fixture: valid, business-rule-consistent rows in all 25
--     tables (checked with tests/invariants.sql)
--   * negative tests: each must be rejected by the EXPECTED constraint
--     (SQLSTATE and constraint name both checked)
--   * generated tests for every PRIMARY KEY, FOREIGN KEY and NOT NULL column
--   * a coverage gate: every constraint in the catalog must have been hit
--
-- Must run on an EMPTY schema exam (it checks this first).
-- Modes:
--   * inside build.sh (psql -v in_build=1, one outer transaction):
--     runs between SAVEPOINT / ROLLBACK TO SAVEPOINT
--   * standalone: runs in its own BEGIN / ROLLBACK
-- Table rows are always rolled back. Identity sequences are NOT
-- transactional in PostgreSQL; they are reset to 1 at the end (the tables
-- are empty again by then), so later data files start from id 1.
-- =====================================================================

\set ON_ERROR_STOP on
\o /dev/null
SET client_min_messages = notice;
\if :{?in_build}
SAVEPOINT schema_constraints_tests;
\else
BEGIN;
\endif
SET LOCAL search_path = exam;

-- guard: the fixture uses fixed ids and needs an empty schema
DO $$
DECLARE r record; n bigint;
BEGIN
  FOR r IN SELECT table_name FROM information_schema.tables WHERE table_schema = 'exam' AND table_type = 'BASE TABLE' LOOP
    EXECUTE format('SELECT count(*) FROM exam.%I', r.table_name) INTO n;
    IF n > 0 THEN
      RAISE EXCEPTION 'schema_constraints.sql must run on an empty schema exam (table % has % rows)', r.table_name, n;
    END IF;
  END LOOP;
END $$;

CREATE TEMP TABLE hits (target text NOT NULL);

-- try_error: runs stmt in a subtransaction that is ALWAYS rolled back.
-- Returns NULL if the statement succeeded (its changes are undone by a
-- sentinel exception), otherwise '<SQLSTATE>|<target>|<message>'
-- (target = constraint name, or 'column:<table>.<column>' for NOT NULL).
CREATE FUNCTION pg_temp.try_error(stmt text)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE cname text; ctab text; ccol text;
BEGIN
  BEGIN
    EXECUTE stmt;
    RAISE EXCEPTION USING ERRCODE = 'ZZ001', MESSAGE = 'try_error: statement succeeded, rolling it back';
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE = 'ZZ001' THEN
      RETURN NULL;
    END IF;
    GET STACKED DIAGNOSTICS cname = CONSTRAINT_NAME, ctab = TABLE_NAME, ccol = COLUMN_NAME;
    RETURN SQLSTATE || '|' || CASE WHEN SQLSTATE = '23502' THEN 'column:' || ctab || '.' || ccol ELSE cname END
           || '|' || SQLERRM;
  END;
END $$;

-- expected_target: the constraint name that must reject the statement,
-- or 'column:<table>.<column>' for NOT NULL violations. A matching SQLSTATE
-- raised by a different constraint is a FAIL.
CREATE FUNCTION pg_temp.expect_error(label text, expected_state text, expected_target text, stmt text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE res text;
BEGIN
  res := pg_temp.try_error(stmt);
  IF res IS NULL THEN
    RAISE EXCEPTION 'FAIL  % : statement succeeded but should have been rejected', label;
  END IF;
  IF split_part(res, '|', 1) = expected_state AND split_part(res, '|', 2) = expected_target THEN
    INSERT INTO hits VALUES (expected_target);
    RAISE NOTICE 'PASS  % [%]', label, expected_target;
    RETURN;
  END IF;
  RAISE EXCEPTION 'FAIL  % : expected % on %, got % on % (%)', label, expected_state, expected_target,
    split_part(res, '|', 1), split_part(res, '|', 2), split_part(res, '|', 3);
END $$;

-- =====================================================================
-- Positive fixture (a small but consistent history)
--   exam 1  MIDTERM  CLOSED     session 1 (FINALIZED): Ayşe graded, an
--                               accepted appeal with an extra pass; Mehmet
--                               cancelled, re-registered, absent
--   exam 2  RETAKE   DRAFT      no sessions (used for the BR10 cascade)
--   exam 3  RETAKE   PUBLISHED  session 2 (SCHEDULED): Ayşe registered,
--                               fee paid in two payments
-- =====================================================================
INSERT INTO campus (campus_id, name, city, district) VALUES (1, 'Kadıköy Campus', 'İstanbul', 'Kadıköy');
INSERT INTO room (room_id, campus_id, room_code, building, seat_count) VALUES (1, 1, 'KDK-A101', 'A Block', 40);

-- department / instructor cycle: deferred FKs, checked below
INSERT INTO department (department_id, name, head_instructor_id) VALUES (1, 'Accounting', 1);
INSERT INTO instructor (instructor_id, department_id, coordinator_id, first_name, last_name, email, hired_on)
VALUES (1, 1, NULL, 'Elif', 'Şahin', 'elif.sahin@pusula.example', '2019-09-01'),
       (2, 1, 1,    'Can',  'Aksoy', 'can.aksoy@pusula.example',  '2021-02-15');
SET CONSTRAINTS ALL IMMEDIATE;
SET CONSTRAINTS ALL DEFERRED;

INSERT INTO student (student_id, student_no, first_name, last_name, home_city)
VALUES (1, '2026001', 'Ayşe', 'Kaya', 'İzmir'), (2, '2026002', 'Mehmet', 'Demir', 'Ankara');
INSERT INTO student_email VALUES ('ayse.kaya@pusula.example', 1), ('ayse.k@mail.example', 1),
                                 ('mehmet.demir@pusula.example', 2);
INSERT INTO course (course_id, course_code, title, department_id, instructor_id) VALUES (1, 'ACC101', 'Financial Accounting', 1, 1);
INSERT INTO enrolment VALUES (1, 1, 'ACTIVE', '2026-02-10 10:00+03'), (2, 1, 'ACTIVE', '2026-02-11 10:00+03');

INSERT INTO topic (topic_id, topic_code, name) VALUES (1, 'ACC-BS', 'Balance Sheet');
INSERT INTO question (question_id, question_code, topic_id, author_id, question_type, difficulty, default_points, created_at)
VALUES (1, 'Q-ACC-001', 1, 1, 'MULTIPLE_CHOICE', 'EASY',    5, '2026-01-10 09:00+03'),
       (2, 'Q-ACC-002', 1, 1, 'NUMERIC',         'MEDIUM',  5, '2026-01-10 09:00+03'),
       (3, 'Q-ACC-003', 1, 2, 'OPEN_ENDED',      'HARD',   10, '2026-01-10 09:00+03'),
       (4, 'Q-ACC-004', 1, 2, 'TRUE_FALSE',      'EASY',    5, '2026-01-10 09:00+03');
INSERT INTO question_version VALUES
  (1, 1, 'Which item is an asset?',                NULL,  NULL, 1, '2026-01-10 09:00+03'),
  (2, 1, 'Compute equity (assets 2500, liabilities 1000).', 'TRY', NULL, 1, '2026-01-10 09:00+03'),
  (3, 1, 'Explain the accrual principle.',         NULL,  200,  2, '2026-01-10 09:00+03'),
  (4, 1, 'Depreciation reduces cash. True or false?', NULL, NULL, 2, '2026-01-10 09:00+03');
INSERT INTO question_option VALUES (1, 1, 'A', 'Cash'), (1, 1, 'B', 'Loan payable'), (1, 1, 'C', 'Share capital'),
                                   (4, 1, 'A', 'True'), (4, 1, 'B', 'False');
INSERT INTO answer_key VALUES
  (1, 1, 'A',  NULL, NULL, NULL),
  (2, 1, NULL, 1500, 0.5,  NULL),
  (3, 1, NULL, NULL, NULL, 'Revenue and expenses are recorded when earned or incurred, not when cash moves.'),
  (4, 1, 'B',  NULL, NULL, NULL);

INSERT INTO exam (exam_id, exam_code, course_id, exam_type, title, duration_minutes, pass_mark, total_points, fee, status, created_at)
VALUES (1, 'ACC101-MID-2026', 1, 'MIDTERM', 'Financial Accounting Midterm', 90, 10, 20, NULL, 'CLOSED',    '2026-03-01 09:00+03'),
       (2, 'ACC101-RET-DRAFT', 1, 'RETAKE', 'Financial Accounting Retake (draft)', 90, 3, 5, 750, 'DRAFT', '2026-05-10 09:00+03'),
       (3, 'ACC101-RET-2026', 1, 'RETAKE',  'Financial Accounting Retake', 60, 8, 15, 750, 'PUBLISHED', '2026-05-20 09:00+03');
INSERT INTO exam_question VALUES (1, 1, 1, 1, 5), (1, 2, 2, 1, 5), (1, 3, 3, 1, 10),
                                 (2, 1, 1, 1, 5),
                                 (3, 1, 4, 1, 5), (3, 2, 3, 1, 10);

-- free_seats: session 1 = 40 - 1 (Ayşe) - 1 + 1 (Mehmet cancelled) - 1 (Mehmet again) = 38; session 2 = 20 - 1 = 19
INSERT INTO exam_session (session_id, exam_id, room_id, starts_at, capacity, free_seats, status, finalized_at)
VALUES (1, 1, 1, '2026-04-14 10:00+03', 40, 38, 'FINALIZED', '2026-04-14 18:00+03'),
       (2, 3, 1, '2026-06-20 10:00+03', 20, 19, 'SCHEDULED', NULL);
INSERT INTO proctor_assignment VALUES
  (1, 1, 'CHIEF',     'ASSIGNED', '2026-04-01 09:00+03', NULL),
  (1, 2, 'ASSISTANT', 'ASSIGNED', '2026-04-01 09:00+03', NULL),
  (2, 2, 'CHIEF',     'ASSIGNED', '2026-06-01 09:00+03', NULL);

INSERT INTO registration (registration_id, student_id, session_id, status, fee_amount, registered_at, cancelled_at, final_score, graded_at)
VALUES (1, 1, 1, 'GRADED',     0,   '2026-04-02 12:00+03', NULL, 18, '2026-04-14 18:00+03'),
       (2, 2, 1, 'CANCELLED',  0,   '2026-04-02 12:30+03', '2026-04-05 12:00+03', NULL, NULL),
       (3, 2, 1, 'ABSENT',     0,   '2026-04-06 12:00+03', NULL, NULL, NULL),
       (4, 1, 2, 'REGISTERED', 750, '2026-06-01 12:00+03', NULL, NULL, NULL);
INSERT INTO payment (payment_id, registration_id, amount, method, paid_at)
VALUES (1, 4, 500, 'CARD',          '2026-06-05 10:00+03'),
       (2, 4, 250, 'BANK_TRANSFER', '2026-06-15 10:00+03');
INSERT INTO seat_movement (movement_id, session_id, registration_id, movement_type, delta, created_at) VALUES
  (1, 1,    NULL, 'OPEN',     40, '2026-03-20 09:00+03'),
  (2, NULL, 1,    'REGISTER', -1, '2026-04-02 12:00+03'),
  (3, NULL, 2,    'REGISTER', -1, '2026-04-02 12:30+03'),
  (4, NULL, 2,    'CANCEL',    1, '2026-04-05 12:00+03'),
  (5, NULL, 3,    'REGISTER', -1, '2026-04-06 12:00+03'),
  (6, 2,    NULL, 'OPEN',     20, '2026-06-01 08:00+03'),
  (7, NULL, 4,    'REGISTER', -1, '2026-06-01 12:00+03');

INSERT INTO attempt (attempt_id, registration_id, checked_in_at, submitted_at)
VALUES (1, 1, '2026-04-14 09:55+03', '2026-04-14 11:20+03');
INSERT INTO answer (answer_id, attempt_id, position, selected_label, numeric_response, text_response, answered_at) VALUES
  (1, 1, 1, 'A',  NULL,   NULL, '2026-04-14 10:05+03'),
  (2, 1, 2, NULL, 1500.2, NULL, '2026-04-14 10:20+03'),
  (3, 1, 3, NULL, NULL,   'Revenue is recorded when earned...', '2026-04-14 11:10+03');
INSERT INTO appeal (appeal_id, answer_id, reason, submitted_at, status, decided_by, decided_at) VALUES
  (1, 3, 'Part b of my answer was not considered.', '2026-04-16 10:00+03', 'ACCEPTED', 1, '2026-04-18 10:00+03'),
  (2, 2, 'Please confirm the rounding rule.',       '2026-04-17 10:00+03', 'PENDING',  NULL, NULL);
-- awarded: 5 + 5 + (6 + 2 after the accepted appeal) = 18 = final_score
INSERT INTO marking_pass (answer_id, pass_no, marker_id, points, marked_at, appeal_id) VALUES
  (1, 1, NULL, 5, '2026-04-14 11:30+03', NULL),
  (2, 1, NULL, 5, '2026-04-14 11:30+03', NULL),
  (3, 1, 2,    6, '2026-04-14 16:00+03', NULL),
  (3, 2, 2,    2, '2026-04-18 11:00+03', 1);
INSERT INTO audit_log (log_id, table_name, record_key, column_name, old_value, new_value, changed_by, changed_at) VALUES
  (1, 'marking_pass', 'answer 3',       'awarded_total', '6',  '8',  'lecturer_demo',  '2026-04-18 11:00+03'),
  (2, 'registration', 'registration 1', 'final_score',   '16', '18', 'lecturer_demo',  '2026-04-18 11:00+03');

SET CONSTRAINTS ALL IMMEDIATE;
SET CONSTRAINTS ALL DEFERRED;
DO $$
DECLARE r record; n bigint; empty text := '';
BEGIN
  FOR r IN SELECT table_name FROM information_schema.tables WHERE table_schema = 'exam' AND table_type = 'BASE TABLE' LOOP
    EXECUTE format('SELECT count(*) FROM exam.%I', r.table_name) INTO n;
    IF n = 0 THEN empty := empty || ' ' || r.table_name; END IF;
  END LOOP;
  IF empty <> '' THEN RAISE EXCEPTION 'FAIL  positive fixture: tables without rows:%', empty; END IF;
  RAISE NOTICE 'PASS  positive fixture: valid rows accepted in all % tables',
    (SELECT count(*) FROM information_schema.tables WHERE table_schema = 'exam' AND table_type = 'BASE TABLE');
END $$;

-- the fixture must also satisfy the cross-table business rules
\ir invariants.sql

-- Explicit ids do not advance identity sequences: move each one past the
-- highest id, so inserts without an id below do not clash with the fixture.
DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT table_name, column_name FROM information_schema.columns
           WHERE table_schema = 'exam' AND is_identity = 'YES' LOOP
    EXECUTE format('SELECT setval(pg_get_serial_sequence(%L, %L), coalesce((SELECT max(%I) FROM exam.%I), 0) + 1, false)',
                   'exam.' || r.table_name, r.column_name, r.column_name, r.table_name);
  END LOOP;
END $$;

-- =====================================================================
-- Negative tests: CHECK constraints
-- =====================================================================
SELECT pg_temp.expect_error('instructor.email format (domain email_address)', '23514', 'email_address_format',
  $$UPDATE instructor SET email = 'can.aksoy.pusula.example' WHERE instructor_id = 1$$);
SELECT pg_temp.expect_error('student_email.email format (domain email_address)', '23514', 'email_address_format',
  $$INSERT INTO student_email VALUES ('ayse kaya@mail.example', 1)$$);
SELECT pg_temp.expect_error('room.seat_count > 0', '23514', 'room_seat_count_check',
  $$INSERT INTO room (campus_id, room_code, building, seat_count) VALUES (1, 'KDK-X', 'A Block', 0)$$);
SELECT pg_temp.expect_error('instructor cannot coordinate himself', '23514', 'instructor_not_own_coordinator',
  $$UPDATE instructor SET coordinator_id = 2 WHERE instructor_id = 2$$);
SELECT pg_temp.expect_error('enrolment.status domain', '23514', 'enrolment_status_check',
  $$UPDATE enrolment SET status = 'PENDING' WHERE student_id = 2$$);
SELECT pg_temp.expect_error('question.question_type domain', '23514', 'question_question_type_check',
  $$UPDATE question SET question_type = 'ESSAY' WHERE question_id = 3$$);
SELECT pg_temp.expect_error('question.difficulty domain', '23514', 'question_difficulty_check',
  $$UPDATE question SET difficulty = 'EXTREME' WHERE question_id = 1$$);
SELECT pg_temp.expect_error('question.default_points > 0', '23514', 'question_default_points_check',
  $$UPDATE question SET default_points = 0 WHERE question_id = 1$$);
SELECT pg_temp.expect_error('question.status domain', '23514', 'question_status_check',
  $$UPDATE question SET status = 'DRAFT' WHERE question_id = 1$$);
SELECT pg_temp.expect_error('RETIRED question needs retired_at', '23514', 'question_retired_at',
  $$UPDATE question SET status = 'RETIRED' WHERE question_id = 1$$);
SELECT pg_temp.expect_error('question_version.version_no >= 1', '23514', 'question_version_version_no_check',
  $$INSERT INTO question_version VALUES (1, 0, 'x', NULL, NULL, 1, now())$$);
SELECT pg_temp.expect_error('question_version.max_words > 0', '23514', 'question_version_max_words_check',
  $$UPDATE question_version SET max_words = 0 WHERE question_id = 3$$);
SELECT pg_temp.expect_error('question_option.label is one capital letter', '23514', 'question_option_label_check',
  $$INSERT INTO question_option VALUES (1, 1, 'a', 'x')$$);
SELECT pg_temp.expect_error('answer_key: exactly one key form', '23514', 'answer_key_one_form',
  $$UPDATE answer_key SET model_answer = 'x' WHERE question_id = 1$$);
SELECT pg_temp.expect_error('answer_key: no key form at all', '23514', 'answer_key_one_form',
  $$UPDATE answer_key SET correct_label = NULL WHERE question_id = 1$$);
SELECT pg_temp.expect_error('answer_key: numeric key needs a tolerance (A18)', '23514', 'answer_key_tolerance',
  $$UPDATE answer_key SET tolerance = NULL WHERE question_id = 2$$);
SELECT pg_temp.expect_error('answer_key: tolerance >= 0', '23514', 'answer_key_tolerance_check',
  $$UPDATE answer_key SET tolerance = -1 WHERE question_id = 2$$);
SELECT pg_temp.expect_error('exam.exam_type domain', '23514', 'exam_exam_type_check',
  $$UPDATE exam SET exam_type = 'QUIZ' WHERE exam_id = 1$$);
SELECT pg_temp.expect_error('exam.duration_minutes > 0', '23514', 'exam_duration_minutes_check',
  $$UPDATE exam SET duration_minutes = 0 WHERE exam_id = 1$$);
SELECT pg_temp.expect_error('exam.pass_mark >= 0', '23514', 'exam_pass_mark_check',
  $$UPDATE exam SET pass_mark = -1 WHERE exam_id = 1$$);
SELECT pg_temp.expect_error('exam.total_points >= 0', '23514', 'exam_total_points_check',
  $$UPDATE exam SET total_points = -1 WHERE exam_id = 1$$);
SELECT pg_temp.expect_error('exam.fee >= 0', '23514', 'exam_fee_check',
  $$UPDATE exam SET fee = -1 WHERE exam_id = 3$$);
SELECT pg_temp.expect_error('exam.status domain', '23514', 'exam_status_check',
  $$UPDATE exam SET status = 'ARCHIVED' WHERE exam_id = 1$$);
SELECT pg_temp.expect_error('MIDTERM exam cannot have a fee (A10)', '23514', 'exam_fee_only_paid_types',
  $$UPDATE exam SET fee = 100 WHERE exam_id = 1$$);
SELECT pg_temp.expect_error('RETAKE exam must have a fee (A10)', '23514', 'exam_fee_only_paid_types',
  $$UPDATE exam SET fee = NULL WHERE exam_id = 3$$);
SELECT pg_temp.expect_error('exam_question.position >= 1', '23514', 'exam_question_position_check',
  $$UPDATE exam_question SET position = 0 WHERE exam_id = 2$$);
SELECT pg_temp.expect_error('exam_question.points > 0', '23514', 'exam_question_points_check',
  $$UPDATE exam_question SET points = 0 WHERE exam_id = 2$$);
SELECT pg_temp.expect_error('exam_session.capacity > 0', '23514', 'exam_session_capacity_check',
  $$INSERT INTO exam_session (exam_id, room_id, starts_at, capacity) VALUES (2, 1, '2026-09-01 10:00+03', 0)$$);
SELECT pg_temp.expect_error('BR1: free_seats cannot be negative', '23514', 'exam_session_free_seats',
  $$UPDATE exam_session SET free_seats = -1 WHERE session_id = 1$$);
SELECT pg_temp.expect_error('BR1: free_seats cannot exceed capacity', '23514', 'exam_session_free_seats',
  $$UPDATE exam_session SET free_seats = 41 WHERE session_id = 1$$);
SELECT pg_temp.expect_error('exam_session.status domain', '23514', 'exam_session_status_check',
  $$UPDATE exam_session SET status = 'OPEN' WHERE session_id = 2$$);
SELECT pg_temp.expect_error('FINALIZED session needs finalized_at', '23514', 'exam_session_finalized_at',
  $$UPDATE exam_session SET status = 'FINALIZED' WHERE session_id = 2$$);
SELECT pg_temp.expect_error('proctor_assignment.role domain', '23514', 'proctor_assignment_role_check',
  $$UPDATE proctor_assignment SET role = 'OBSERVER' WHERE session_id = 1 AND instructor_id = 2$$);
SELECT pg_temp.expect_error('proctor_assignment.status domain', '23514', 'proctor_assignment_status_check',
  $$UPDATE proctor_assignment SET status = 'BUSY' WHERE session_id = 1 AND instructor_id = 2$$);
SELECT pg_temp.expect_error('WITHDRAWN proctor needs withdrawn_at', '23514', 'proctor_withdrawn_at',
  $$UPDATE proctor_assignment SET status = 'WITHDRAWN' WHERE session_id = 1 AND instructor_id = 2$$);
SELECT pg_temp.expect_error('registration.status domain', '23514', 'registration_status_check',
  $$UPDATE registration SET status = 'WAITING' WHERE registration_id = 4$$);
SELECT pg_temp.expect_error('registration.fee_amount >= 0', '23514', 'registration_fee_amount_check',
  $$UPDATE registration SET fee_amount = -1 WHERE registration_id = 4$$);
SELECT pg_temp.expect_error('registration.final_score >= 0', '23514', 'registration_final_score_check',
  $$UPDATE registration SET final_score = -1 WHERE registration_id = 1$$);
SELECT pg_temp.expect_error('CANCELLED needs cancelled_at', '23514', 'registration_cancelled_at',
  $$UPDATE registration SET status = 'CANCELLED' WHERE registration_id = 4$$);
SELECT pg_temp.expect_error('GRADED needs final_score', '23514', 'registration_graded_score',
  $$UPDATE registration SET status = 'GRADED', graded_at = now() WHERE registration_id = 4$$);
SELECT pg_temp.expect_error('GRADED needs graded_at', '23514', 'registration_graded_at',
  $$UPDATE registration SET status = 'GRADED', final_score = 12 WHERE registration_id = 4$$);
SELECT pg_temp.expect_error('non-GRADED row cannot carry a half-filled grade', '23514', 'registration_graded_score',
  $$UPDATE registration SET final_score = 7 WHERE registration_id = 3$$);
SELECT pg_temp.expect_error('payment.amount > 0', '23514', 'payment_amount_check',
  $$INSERT INTO payment (registration_id, amount, method, paid_at) VALUES (4, 0, 'CARD', now())$$);
SELECT pg_temp.expect_error('payment.method domain', '23514', 'payment_method_check',
  $$INSERT INTO payment (registration_id, amount, method, paid_at) VALUES (4, 10, 'CRYPTO', now())$$);
SELECT pg_temp.expect_error('seat_movement.movement_type domain (part of the anchor CHECK)', '23514', 'seat_movement_anchor',
  $$INSERT INTO seat_movement (session_id, movement_type, delta, created_at) VALUES (1, 'ADJUST', 1, now())$$);
SELECT pg_temp.expect_error('BR6: OPEN row cannot reference a registration', '23514', 'seat_movement_anchor',
  $$INSERT INTO seat_movement (session_id, registration_id, movement_type, delta, created_at) VALUES (1, 3, 'OPEN', 40, now())$$);
SELECT pg_temp.expect_error('BR6: REGISTER row has delta -1', '23514', 'seat_movement_anchor',
  $$INSERT INTO seat_movement (registration_id, movement_type, delta, created_at) VALUES (4, 'CANCEL', -2, now())$$);
SELECT pg_temp.expect_error('BR6: REGISTER row cannot also name a session', '23514', 'seat_movement_anchor',
  $$INSERT INTO seat_movement (session_id, registration_id, movement_type, delta, created_at) VALUES (2, 4, 'CANCEL', 1, now())$$);
SELECT pg_temp.expect_error('attempt cannot be submitted before check-in', '23514', 'attempt_submitted_after_check_in',
  $$UPDATE attempt SET submitted_at = '2026-04-14 09:00+03' WHERE attempt_id = 1$$);
SELECT pg_temp.expect_error('answer.position >= 1', '23514', 'answer_position_check',
  $$UPDATE answer SET position = 0 WHERE answer_id = 1$$);
SELECT pg_temp.expect_error('answer: at most one response column', '23514', 'answer_at_most_one_response',
  $$UPDATE answer SET text_response = 'x' WHERE answer_id = 1$$);
SELECT pg_temp.expect_error('appeal.status domain', '23514', 'appeal_status_check',
  $$UPDATE appeal SET status = 'OPEN' WHERE appeal_id = 1$$);
SELECT pg_temp.expect_error('decided appeal needs decided_at', '23514', 'appeal_decided_at',
  $$UPDATE appeal SET status = 'ACCEPTED', decided_by = 2 WHERE appeal_id = 2$$);
SELECT pg_temp.expect_error('decided appeal needs decided_by', '23514', 'appeal_decided_by',
  $$UPDATE appeal SET status = 'ACCEPTED', decided_at = now() WHERE appeal_id = 2$$);
SELECT pg_temp.expect_error('marking_pass.pass_no >= 1', '23514', 'marking_pass_pass_no_check',
  $$INSERT INTO marking_pass (answer_id, pass_no, points, marked_at) VALUES (1, 0, 1, now())$$);

-- =====================================================================
-- Negative tests: UNIQUE constraints and partial unique indexes
-- =====================================================================
SELECT pg_temp.expect_error('campus.name unique', '23505', 'campus_name_key',
  $$INSERT INTO campus (name, city, district) VALUES ('Kadıköy Campus', 'İstanbul', 'Moda')$$);
SELECT pg_temp.expect_error('room.room_code unique', '23505', 'room_room_code_key',
  $$INSERT INTO room (campus_id, room_code, building, seat_count) VALUES (1, 'KDK-A101', 'B Block', 10)$$);
SELECT pg_temp.expect_error('department.name unique', '23505', 'department_name_key',
  $$INSERT INTO department (name, head_instructor_id) VALUES ('Accounting', 2)$$);
SELECT pg_temp.expect_error('an instructor heads at most one department', '23505', 'department_head_instructor_id_key',
  $$INSERT INTO department (name, head_instructor_id) VALUES ('Web Programming', 1)$$);
SELECT pg_temp.expect_error('instructor.email unique', '23505', 'instructor_email_key',
  $$INSERT INTO instructor (department_id, coordinator_id, first_name, last_name, email, hired_on) VALUES (1, 1, 'X', 'Y', 'can.aksoy@pusula.example', '2022-01-01')$$);
SELECT pg_temp.expect_error('student.student_no unique', '23505', 'student_student_no_key',
  $$INSERT INTO student (student_no, first_name, last_name, home_city) VALUES ('2026001', 'X', 'Y', 'Bursa')$$);
SELECT pg_temp.expect_error('student_email: an e-mail belongs to one student (A3)', '23505', 'student_email_pkey',
  $$INSERT INTO student_email VALUES ('ayse.k@mail.example', 2)$$);
SELECT pg_temp.expect_error('course.course_code unique', '23505', 'course_course_code_key',
  $$INSERT INTO course (course_code, title, department_id, instructor_id) VALUES ('ACC101', 'Duplicate', 1, 2)$$);
SELECT pg_temp.expect_error('topic.topic_code unique', '23505', 'topic_topic_code_key',
  $$INSERT INTO topic (topic_code, name) VALUES ('ACC-BS', 'Duplicate')$$);
SELECT pg_temp.expect_error('question.question_code unique', '23505', 'question_question_code_key',
  $$INSERT INTO question (question_code, topic_id, author_id, question_type, difficulty, default_points, created_at) VALUES ('Q-ACC-001', 1, 1, 'NUMERIC', 'EASY', 5, now())$$);
SELECT pg_temp.expect_error('exam.exam_code unique', '23505', 'exam_exam_code_key',
  $$INSERT INTO exam (exam_code, course_id, exam_type, title, duration_minutes, pass_mark, created_at) VALUES ('ACC101-MID-2026', 1, 'FINAL', 'x', 60, 5, now())$$);
SELECT pg_temp.expect_error('exam_question: a question at most once per exam (A8)', '23505', 'exam_question_once',
  $$INSERT INTO exam_question VALUES (2, 2, 1, 1, 5)$$);
SELECT pg_temp.expect_error('room cannot host two sessions at the same time', '23505', 'exam_session_room_time',
  $$INSERT INTO exam_session (exam_id, room_id, starts_at, capacity) VALUES (2, 1, '2026-04-14 10:00+03', 10)$$);
SELECT pg_temp.expect_error('at most one ASSIGNED CHIEF per session', '23505', 'proctor_one_assigned_chief',
  $$UPDATE proctor_assignment SET role = 'CHIEF' WHERE session_id = 1 AND instructor_id = 2$$);
SELECT pg_temp.expect_error('A11: two active registrations for the same session', '23505', 'registration_one_active_per_session',
  $$INSERT INTO registration (student_id, session_id, registered_at) VALUES (1, 2, '2026-06-02 12:00+03')$$);
SELECT pg_temp.expect_error('BR6: one OPEN row per session', '23505', 'seat_movement_one_open_per_session',
  $$INSERT INTO seat_movement (session_id, movement_type, delta, created_at) VALUES (1, 'OPEN', 40, now())$$);
SELECT pg_temp.expect_error('BR6: one REGISTER row per registration', '23505', 'seat_movement_one_per_registration_and_type',
  $$INSERT INTO seat_movement (registration_id, movement_type, delta, created_at) VALUES (1, 'REGISTER', -1, now())$$);
SELECT pg_temp.expect_error('one attempt per registration', '23505', 'attempt_registration_id_key',
  $$INSERT INTO attempt (registration_id, checked_in_at) VALUES (1, now())$$);
SELECT pg_temp.expect_error('answer.answer_id unique (alternate key)', '23505', 'answer_answer_id_key',
  $$INSERT INTO answer (answer_id, attempt_id, position) VALUES (1, 1, 9)$$);
SELECT pg_temp.expect_error('appeal: at most one per answer (A16)', '23505', 'appeal_answer_id_key',
  $$INSERT INTO appeal (answer_id, reason, submitted_at) VALUES (3, 'again', now())$$);
SELECT pg_temp.expect_error('marking_pass: at most one pass per appeal (A16)', '23505', 'marking_pass_appeal_id_key',
  $$INSERT INTO marking_pass (answer_id, pass_no, marker_id, points, marked_at, appeal_id) VALUES (3, 3, 2, 1, now(), 1)$$);

-- =====================================================================
-- Negative tests: foreign keys with a business meaning
-- =====================================================================
SELECT pg_temp.expect_error('department head belongs to the department (deferred composite FK)', '23503', 'department_head_fk',
  $$WITH d AS (INSERT INTO department (department_id, name, head_instructor_id) VALUES (9, 'Web', 2) RETURNING 1)
    SELECT 1 FROM d; SET CONSTRAINTS ALL IMMEDIATE$$);
SET CONSTRAINTS ALL DEFERRED;
SELECT pg_temp.expect_error('answer_key: correct_label must be an option of the version', '23503', 'answer_key_question_id_version_no_correct_label_fkey',
  $$UPDATE answer_key SET correct_label = 'D' WHERE question_id = 1$$);
SELECT pg_temp.expect_error('exam_question references a version, not just a question (BR4)', '23503', 'exam_question_question_id_version_no_fkey',
  $$INSERT INTO exam_question VALUES (2, 2, 2, 7, 5)$$);
SELECT pg_temp.expect_error('marking_pass: appeal must belong to the same answer', '23503', 'marking_pass_appeal_id_answer_id_fkey',
  $$INSERT INTO marking_pass (answer_id, pass_no, marker_id, points, marked_at, appeal_id) VALUES (1, 2, 2, 1, now(), 2)$$);
SELECT pg_temp.expect_error('BR10: exam with sessions cannot be deleted', '23503', 'exam_session_exam_id_fkey',
  $$DELETE FROM exam WHERE exam_id = 3$$);
SELECT pg_temp.expect_error('BR10: room with sessions cannot be deleted', '23503', 'exam_session_room_id_fkey',
  $$DELETE FROM room WHERE room_id = 1$$);
SELECT pg_temp.expect_error('BR10: referenced question cannot be deleted', '23503', 'question_version_question_id_fkey',
  $$DELETE FROM question WHERE question_id = 4$$);

-- =====================================================================
-- Generated tests (from the catalog)
--   PRIMARY KEY : insert a copy of an existing row
--   FOREIGN KEY : point one FK column of an existing row to a missing parent
--   NOT NULL    : set the column of an existing row to NULL
-- =====================================================================
DO $$
DECLARE
  r record; stmt text; col text; val text; res text; rowref text;
BEGIN
  -- primary keys
  FOR r IN SELECT c.conname, c.conrelid::regclass AS tbl FROM pg_constraint c
           WHERE c.connamespace = 'exam'::regnamespace AND c.contype = 'p' ORDER BY 1 LOOP
    PERFORM pg_temp.expect_error('PK ' || r.conname, '23505', r.conname,
      format('INSERT INTO %s SELECT * FROM %s LIMIT 1', r.tbl, r.tbl));
  END LOOP;

  -- foreign keys: change a column that belongs to this FK only, on a row where the FK is set
  FOR r IN SELECT c.conname, c.conrelid, c.conrelid::regclass AS tbl, c.conkey, c.condeferrable
           FROM pg_constraint c
           WHERE c.connamespace = 'exam'::regnamespace AND c.contype = 'f' ORDER BY 1 LOOP
    SELECT a.attname,
           CASE WHEN a.atttypid IN ('int4'::regtype, 'int8'::regtype) THEN '-999999'
                WHEN a.atttypid = 'bpchar'::regtype THEN quote_literal('Z')
                ELSE quote_literal('missing') END
      INTO col, val
    FROM unnest(r.conkey) WITH ORDINALITY k(attnum, ord)
    JOIN pg_attribute a ON a.attrelid = r.conrelid AND a.attnum = k.attnum
    ORDER BY (SELECT count(*) FROM pg_constraint o
              WHERE o.conrelid = r.conrelid AND o.contype = 'f' AND o.conname <> r.conname
                AND k.attnum = ANY (o.conkey)), k.ord
    LIMIT 1;
    -- try rows one by one: a row that is itself the parent of another FK would be
    -- rejected by that other FK first; the first row rejected by THIS FK counts
    res := NULL;
    FOR rowref IN EXECUTE format('SELECT ctid::text FROM %s WHERE %s ORDER BY ctid', r.tbl,
                   (SELECT string_agg(format('%I IS NOT NULL', a.attname), ' AND ')
                    FROM pg_attribute a WHERE a.attrelid = r.conrelid AND a.attnum = ANY (r.conkey))) LOOP
      stmt := format('UPDATE %s SET %I = %s WHERE ctid = %L::tid', r.tbl, col, val, rowref);
      IF r.condeferrable THEN stmt := stmt || '; SET CONSTRAINTS ALL IMMEDIATE'; END IF;
      res := pg_temp.try_error(stmt);
      SET CONSTRAINTS ALL DEFERRED;
      EXIT WHEN split_part(res, '|', 2) = r.conname;
    END LOOP;
    -- fallback when every row is also a parent of another FK: insert a copy of a
    -- row with the FK column pointing to a missing parent (identity columns omitted)
    IF split_part(coalesce(res, ''), '|', 2) IS DISTINCT FROM r.conname THEN
      SELECT format('INSERT INTO %s (%s) SELECT %s FROM %s LIMIT 1', r.tbl,
                    string_agg(format('%I', a.attname), ', ' ORDER BY a.attnum),
                    string_agg(CASE WHEN a.attname = col THEN val ELSE format('%I', a.attname) END, ', ' ORDER BY a.attnum),
                    r.tbl)
        INTO stmt
      FROM pg_attribute a
      WHERE a.attrelid = r.conrelid AND a.attnum > 0 AND NOT a.attisdropped AND a.attidentity = '';
      IF r.condeferrable THEN stmt := stmt || '; SET CONSTRAINTS ALL IMMEDIATE'; END IF;
    END IF;
    PERFORM pg_temp.expect_error('FK ' || r.conname, '23503', r.conname, stmt);
    SET CONSTRAINTS ALL DEFERRED;
  END LOOP;

  -- NOT NULL columns
  FOR r IN SELECT c.relname AS tbl, a.attname AS col FROM pg_attribute a
           JOIN pg_class c ON c.oid = a.attrelid
           WHERE c.relnamespace = 'exam'::regnamespace AND c.relkind = 'r'
             AND a.attnum > 0 AND NOT a.attisdropped AND a.attnotnull
           ORDER BY 1, 2 LOOP
    PERFORM pg_temp.expect_error('NOT NULL ' || r.tbl || '.' || r.col, '23502', 'column:' || r.tbl || '.' || r.col,
      format('UPDATE exam.%I SET %I = NULL WHERE ctid = (SELECT ctid FROM exam.%I LIMIT 1)', r.tbl, r.col, r.tbl));
  END LOOP;
END $$;

-- =====================================================================
-- BR10 cascade (positive): an exam without sessions takes its exam_question rows with it
-- =====================================================================
DELETE FROM exam WHERE exam_id = 2;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM exam.exam_question WHERE exam_id = 2) THEN
    RAISE EXCEPTION 'FAIL  BR10 cascade: exam_question rows of the deleted exam remain';
  END IF;
  RAISE NOTICE 'PASS  BR10: deleting an exam without sessions cascades to exam_question';
END $$;

-- =====================================================================
-- Expected constraint inventory (independent of the catalog).
-- Every target listed here must be hit by a test above; every constraint
-- in the catalog must be listed here. If the schema changes, update this
-- list on purpose. superkey = true: a UNIQUE superset of the primary key
-- that exists only as the target of a composite FK; it cannot be violated
-- on its own, so it only has to exist (removing it drops the FK, which is
-- then reported as missing).
-- =====================================================================
CREATE TEMP TABLE expected_targets (target text PRIMARY KEY, superkey boolean NOT NULL);
INSERT INTO expected_targets VALUES
  ('answer_answer_id_key', false),
  ('answer_at_most_one_response', false),
  ('answer_attempt_id_fkey', false),
  ('answer_key_one_form', false),
  ('answer_key_pkey', false),
  ('answer_key_question_id_version_no_correct_label_fkey', false),
  ('answer_key_question_id_version_no_fkey', false),
  ('answer_key_tolerance', false),
  ('answer_key_tolerance_check', false),
  ('answer_pkey', false),
  ('answer_position_check', false),
  ('appeal_answer_id_fkey', false),
  ('appeal_answer_id_key', false),
  ('appeal_decided_at', false),
  ('appeal_decided_by', false),
  ('appeal_decided_by_fkey', false),
  ('appeal_id_answer_uk', true),
  ('appeal_pkey', false),
  ('appeal_status_check', false),
  ('attempt_pkey', false),
  ('attempt_registration_id_fkey', false),
  ('attempt_registration_id_key', false),
  ('attempt_submitted_after_check_in', false),
  ('audit_log_pkey', false),
  ('campus_name_key', false),
  ('campus_pkey', false),
  ('column:answer.answer_id', false),
  ('column:answer.attempt_id', false),
  ('column:answer.position', false),
  ('column:answer_key.question_id', false),
  ('column:answer_key.version_no', false),
  ('column:appeal.answer_id', false),
  ('column:appeal.appeal_id', false),
  ('column:appeal.reason', false),
  ('column:appeal.status', false),
  ('column:appeal.submitted_at', false),
  ('column:attempt.attempt_id', false),
  ('column:attempt.checked_in_at', false),
  ('column:attempt.registration_id', false),
  ('column:audit_log.changed_at', false),
  ('column:audit_log.changed_by', false),
  ('column:audit_log.column_name', false),
  ('column:audit_log.log_id', false),
  ('column:audit_log.record_key', false),
  ('column:audit_log.table_name', false),
  ('column:campus.campus_id', false),
  ('column:campus.city', false),
  ('column:campus.district', false),
  ('column:campus.name', false),
  ('column:course.course_code', false),
  ('column:course.course_id', false),
  ('column:course.department_id', false),
  ('column:course.instructor_id', false),
  ('column:course.title', false),
  ('column:department.department_id', false),
  ('column:department.head_instructor_id', false),
  ('column:department.name', false),
  ('column:enrolment.course_id', false),
  ('column:enrolment.enrolled_at', false),
  ('column:enrolment.status', false),
  ('column:enrolment.student_id', false),
  ('column:exam.course_id', false),
  ('column:exam.created_at', false),
  ('column:exam.duration_minutes', false),
  ('column:exam.exam_code', false),
  ('column:exam.exam_id', false),
  ('column:exam.exam_type', false),
  ('column:exam.pass_mark', false),
  ('column:exam.status', false),
  ('column:exam.title', false),
  ('column:exam.total_points', false),
  ('column:exam_question.exam_id', false),
  ('column:exam_question.points', false),
  ('column:exam_question.position', false),
  ('column:exam_question.question_id', false),
  ('column:exam_question.version_no', false),
  ('column:exam_session.capacity', false),
  ('column:exam_session.exam_id', false),
  ('column:exam_session.free_seats', false),
  ('column:exam_session.room_id', false),
  ('column:exam_session.session_id', false),
  ('column:exam_session.starts_at', false),
  ('column:exam_session.status', false),
  ('column:instructor.department_id', false),
  ('column:instructor.email', false),
  ('column:instructor.first_name', false),
  ('column:instructor.hired_on', false),
  ('column:instructor.instructor_id', false),
  ('column:instructor.last_name', false),
  ('column:marking_pass.answer_id', false),
  ('column:marking_pass.marked_at', false),
  ('column:marking_pass.pass_no', false),
  ('column:marking_pass.points', false),
  ('column:payment.amount', false),
  ('column:payment.method', false),
  ('column:payment.paid_at', false),
  ('column:payment.payment_id', false),
  ('column:payment.registration_id', false),
  ('column:proctor_assignment.assigned_at', false),
  ('column:proctor_assignment.instructor_id', false),
  ('column:proctor_assignment.role', false),
  ('column:proctor_assignment.session_id', false),
  ('column:proctor_assignment.status', false),
  ('column:question.author_id', false),
  ('column:question.created_at', false),
  ('column:question.default_points', false),
  ('column:question.difficulty', false),
  ('column:question.question_code', false),
  ('column:question.question_id', false),
  ('column:question.question_type', false),
  ('column:question.status', false),
  ('column:question.topic_id', false),
  ('column:question_option.label', false),
  ('column:question_option.option_text', false),
  ('column:question_option.question_id', false),
  ('column:question_option.version_no', false),
  ('column:question_version.created_at', false),
  ('column:question_version.created_by', false),
  ('column:question_version.question_id', false),
  ('column:question_version.stem', false),
  ('column:question_version.version_no', false),
  ('column:registration.fee_amount', false),
  ('column:registration.registered_at', false),
  ('column:registration.registration_id', false),
  ('column:registration.session_id', false),
  ('column:registration.status', false),
  ('column:registration.student_id', false),
  ('column:room.building', false),
  ('column:room.campus_id', false),
  ('column:room.room_code', false),
  ('column:room.room_id', false),
  ('column:room.seat_count', false),
  ('column:seat_movement.created_at', false),
  ('column:seat_movement.delta', false),
  ('column:seat_movement.movement_id', false),
  ('column:seat_movement.movement_type', false),
  ('column:student.first_name', false),
  ('column:student.home_city', false),
  ('column:student.last_name', false),
  ('column:student.student_id', false),
  ('column:student.student_no', false),
  ('column:student_email.email', false),
  ('column:student_email.student_id', false),
  ('column:topic.name', false),
  ('column:topic.topic_code', false),
  ('column:topic.topic_id', false),
  ('course_course_code_key', false),
  ('course_department_id_fkey', false),
  ('course_instructor_id_fkey', false),
  ('course_pkey', false),
  ('department_head_fk', false),
  ('department_head_instructor_id_key', false),
  ('department_name_key', false),
  ('department_pkey', false),
  ('email_address_format', false),
  ('enrolment_course_id_fkey', false),
  ('enrolment_pkey', false),
  ('enrolment_status_check', false),
  ('enrolment_student_id_fkey', false),
  ('exam_course_id_fkey', false),
  ('exam_duration_minutes_check', false),
  ('exam_exam_code_key', false),
  ('exam_exam_type_check', false),
  ('exam_fee_check', false),
  ('exam_fee_only_paid_types', false),
  ('exam_pass_mark_check', false),
  ('exam_pkey', false),
  ('exam_question_exam_id_fkey', false),
  ('exam_question_once', false),
  ('exam_question_pkey', false),
  ('exam_question_points_check', false),
  ('exam_question_position_check', false),
  ('exam_question_question_id_version_no_fkey', false),
  ('exam_session_capacity_check', false),
  ('exam_session_exam_id_fkey', false),
  ('exam_session_finalized_at', false),
  ('exam_session_free_seats', false),
  ('exam_session_pkey', false),
  ('exam_session_room_id_fkey', false),
  ('exam_session_room_time', false),
  ('exam_session_status_check', false),
  ('exam_status_check', false),
  ('exam_total_points_check', false),
  ('instructor_coordinator_id_fkey', false),
  ('instructor_department_id_fkey', false),
  ('instructor_email_key', false),
  ('instructor_id_department_uk', true),
  ('instructor_not_own_coordinator', false),
  ('instructor_pkey', false),
  ('marking_pass_answer_id_fkey', false),
  ('marking_pass_appeal_id_answer_id_fkey', false),
  ('marking_pass_appeal_id_key', false),
  ('marking_pass_marker_id_fkey', false),
  ('marking_pass_pass_no_check', false),
  ('marking_pass_pkey', false),
  ('payment_amount_check', false),
  ('payment_method_check', false),
  ('payment_pkey', false),
  ('payment_registration_id_fkey', false),
  ('proctor_assignment_instructor_id_fkey', false),
  ('proctor_assignment_pkey', false),
  ('proctor_assignment_role_check', false),
  ('proctor_assignment_session_id_fkey', false),
  ('proctor_assignment_status_check', false),
  ('proctor_one_assigned_chief', false),
  ('proctor_withdrawn_at', false),
  ('question_author_id_fkey', false),
  ('question_default_points_check', false),
  ('question_difficulty_check', false),
  ('question_option_label_check', false),
  ('question_option_pkey', false),
  ('question_option_question_id_version_no_fkey', false),
  ('question_pkey', false),
  ('question_question_code_key', false),
  ('question_question_type_check', false),
  ('question_retired_at', false),
  ('question_status_check', false),
  ('question_topic_id_fkey', false),
  ('question_version_created_by_fkey', false),
  ('question_version_max_words_check', false),
  ('question_version_pkey', false),
  ('question_version_question_id_fkey', false),
  ('question_version_version_no_check', false),
  ('registration_cancelled_at', false),
  ('registration_fee_amount_check', false),
  ('registration_final_score_check', false),
  ('registration_graded_at', false),
  ('registration_graded_score', false),
  ('registration_one_active_per_session', false),
  ('registration_pkey', false),
  ('registration_session_id_fkey', false),
  ('registration_status_check', false),
  ('registration_student_id_fkey', false),
  ('room_campus_id_fkey', false),
  ('room_pkey', false),
  ('room_room_code_key', false),
  ('room_seat_count_check', false),
  ('seat_movement_anchor', false),
  ('seat_movement_one_open_per_session', false),
  ('seat_movement_one_per_registration_and_type', false),
  ('seat_movement_pkey', false),
  ('seat_movement_registration_id_fkey', false),
  ('seat_movement_session_id_fkey', false),
  ('student_email_pkey', false),
  ('student_email_student_id_fkey', false),
  ('student_pkey', false),
  ('student_student_no_key', false),
  ('topic_pkey', false),
  ('topic_topic_code_key', false);

-- =====================================================================
-- Coverage gate (two directions)
-- =====================================================================
DO $$
DECLARE not_hit text; not_listed text; absent_superkey text; n int;
BEGIN
  WITH catalog AS (
    SELECT conname AS target FROM pg_constraint
    WHERE connamespace = 'exam'::regnamespace AND contype IN ('c', 'u', 'p', 'f')
    UNION
    SELECT c.relname FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid
    WHERE c.relnamespace = 'exam'::regnamespace AND i.indpred IS NOT NULL
    UNION
    SELECT 'column:' || c.relname || '.' || a.attname FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid
    WHERE c.relnamespace = 'exam'::regnamespace AND c.relkind = 'r' AND a.attnum > 0 AND NOT a.attisdropped AND a.attnotnull)
  SELECT (SELECT string_agg(e.target, ', ' ORDER BY e.target) FROM expected_targets e
          WHERE NOT e.superkey AND NOT EXISTS (SELECT 1 FROM hits h WHERE h.target = e.target)),
         (SELECT string_agg(c.target, ', ' ORDER BY c.target) FROM catalog c
          WHERE NOT EXISTS (SELECT 1 FROM expected_targets e WHERE e.target = c.target)),
         (SELECT string_agg(e.target, ', ' ORDER BY e.target) FROM expected_targets e
          WHERE e.superkey AND NOT EXISTS (SELECT 1 FROM catalog c WHERE c.target = e.target))
    INTO not_hit, not_listed, absent_superkey;
  IF not_hit IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL  coverage: expected constraints that rejected nothing (missing from the schema or untested): %', not_hit;
  END IF;
  IF absent_superkey IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL  coverage: expected FK-target superkeys missing from the schema: %', absent_superkey;
  END IF;
  IF not_listed IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL  coverage: constraints in the schema but not in expected_targets: %', not_listed;
  END IF;
  SELECT count(*) INTO n FROM expected_targets;
  RAISE NOTICE 'PASS  coverage: all % expected constraints present; % rejected a violating row, % are FK-target superkeys',
    n, (SELECT count(*) FROM expected_targets WHERE NOT superkey), (SELECT count(*) FROM expected_targets WHERE superkey);
END $$;

DO $$ BEGIN RAISE NOTICE 'schema_constraints: all tests passed'; END $$;

\if :{?in_build}
ROLLBACK TO SAVEPOINT schema_constraints_tests;
RELEASE SAVEPOINT schema_constraints_tests;
\else
ROLLBACK;
\endif

-- Sequences are not transactional: the rollback emptied the tables but kept
-- the advanced sequence values. Reset them so the next data file starts at 1.
DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT table_name, column_name FROM information_schema.columns
           WHERE table_schema = 'exam' AND is_identity = 'YES' LOOP
    EXECUTE format('SELECT setval(pg_get_serial_sequence(%L, %L), coalesce((SELECT max(%I) FROM exam.%I), 0) + 1, false)',
                   'exam.' || r.table_name, r.column_name, r.column_name, r.table_name);
  END LOOP;
END $$;
\o
