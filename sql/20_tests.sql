-- =====================================================================
-- CMPE351 Project 03 - S2 Quiz & Exam Platform (Pusula Academy)
-- 20_tests.sql : business-rule tests (Part H)
--
-- For every business rule: statements that try to break it and show that
-- the database refuses (the error is caught and PASS is printed with the
-- database's message), and at least one valid operation that succeeds.
-- Runs on the sample data; every change is rolled back at the end.
-- Modes: inside build.sh (psql -v in_build=1) between SAVEPOINT and
-- ROLLBACK TO SAVEPOINT; standalone in its own BEGIN / ROLLBACK:
--   psql -X -v ON_ERROR_STOP=1 -d <db> -f sql/20_tests.sql
--
-- Part 1: sessions, questions and exams (BR1, BR4, BR6, BR9, BR10, A4, A5,
-- A8, A9, A12, A18, A22). Part 2: registration to appeal, end to end (BR1,
-- BR2, BR3, BR5, BR6, BR7, BR8, BR11, A10, A11, A13, A15, A16, A17, A18, A22),
-- on sessions dated relative to the current time. Part 3: the procedures and
-- functions of 02_functions.sql, and G1 (a procedure that fails in the middle
-- leaves no partial change). A21 (READ COMMITTED only) needs its own
-- transaction and is shown in the concurrency experiments.
-- =====================================================================

\set ON_ERROR_STOP on
\if :{?in_build}
SAVEPOINT business_rule_tests;
\else
BEGIN;
\endif
SET LOCAL search_path = exam;
SET LOCAL client_min_messages = notice;

-- refused: the statement must fail with an error whose message contains `expected`
CREATE FUNCTION pg_temp.refused(label text, stmt text, expected text) RETURNS void
LANGUAGE plpgsql AS $f$
DECLARE
  msg text;
BEGIN
  BEGIN
    EXECUTE stmt;
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS msg = MESSAGE_TEXT;
    IF position(expected IN msg) = 0 THEN
      RAISE EXCEPTION 'FAIL  %: refused, but with an unexpected error: %', label, msg;
    END IF;
    RAISE NOTICE 'PASS  % -> refused: %', label, msg;
    RETURN;
  END;
  RAISE EXCEPTION 'FAIL  %: the database accepted it', label;
END $f$;

-- accepted: the statement must succeed; `check_sql` (a boolean query) must then be true
CREATE FUNCTION pg_temp.accepted(label text, stmt text, check_sql text DEFAULT 'SELECT true') RETURNS void
LANGUAGE plpgsql AS $f$
DECLARE
  ok boolean;
BEGIN
  EXECUTE stmt;
  EXECUTE check_sql INTO ok;
  IF ok IS NOT TRUE THEN
    RAISE EXCEPTION 'FAIL  %: accepted, but the check failed: %', label, check_sql;
  END IF;
  RAISE NOTICE 'PASS  % -> accepted', label;
END $f$;

-- =====================================================================
-- BR1 / BR6 / A12: sessions, capacity and the seat ledger
-- =====================================================================
-- valid: a new session of the DRAFT exam FIN201-RET-2027 in room KDK-C301 (60 seats)
SELECT pg_temp.accepted('BR6 a new session gets its OPEN ledger row and free seats = capacity',
  $$INSERT INTO exam_session (exam_id, room_id, starts_at, capacity)
    SELECT e.exam_id, r.room_id, '2027-02-15 09:30+03', 60
    FROM exam e, room r WHERE e.exam_code = 'FIN201-RET-2027' AND r.room_code = 'KDK-C301'$$,
  $$SELECT s.free_seats = 60
       AND (SELECT count(*) FROM seat_movement m WHERE m.session_id = s.session_id AND m.movement_type = 'OPEN' AND m.delta = 60) = 1
       AND (SELECT free_seats = ledger_balance FROM v_session_occupancy o WHERE o.session_id = s.session_id)
    FROM exam_session s JOIN room r USING (room_id)
    WHERE r.room_code = 'KDK-C301' AND s.starts_at = '2027-02-15 09:30+03'$$);

SELECT pg_temp.refused('BR1 a session larger than its room',
  $$INSERT INTO exam_session (exam_id, room_id, starts_at, capacity)
    SELECT e.exam_id, r.room_id, '2027-02-16 09:30+03', 61
    FROM exam e, room r WHERE e.exam_code = 'FIN201-RET-2027' AND r.room_code = 'KDK-C301'$$,
  'exceeds the 60 seats of room KDK-C301');

SELECT pg_temp.refused('BR1 shrinking a room below a scheduled session',
  $$UPDATE room SET seat_count = 50 WHERE room_code = 'KDK-C301'$$,
  'cannot shrink to 50 seats');

SELECT pg_temp.accepted('BR1/A12 shrinking a room that has only finalized sessions (they keep their history)',
  $$UPDATE room SET seat_count = seat_count - 4
    WHERE room_id = (SELECT min(r.room_id) FROM room r
                     WHERE NOT EXISTS (SELECT 1 FROM exam_session s WHERE s.room_id = r.room_id AND s.status = 'SCHEDULED'))$$);

SELECT pg_temp.refused('A12 changing the capacity of an opened session',
  $$UPDATE exam_session SET capacity = 50
    WHERE starts_at = '2027-02-15 09:30+03' AND room_id = (SELECT room_id FROM room WHERE room_code = 'KDK-C301')$$,
  'is fixed at 60');

SELECT pg_temp.refused('BR1/A12 moving a session to a room that is too small',
  $$UPDATE exam_session SET room_id = (SELECT room_id FROM room WHERE room_code = 'KDK-A101')
    WHERE starts_at = '2027-02-15 09:30+03' AND room_id = (SELECT room_id FROM room WHERE room_code = 'KDK-C301')$$,
  'seats of room KDK-A101 (BR1)');

SELECT pg_temp.accepted('A12 moving a session without registrations to a room that is big enough',
  $$UPDATE exam_session SET room_id = (SELECT room_id FROM room WHERE room_code = 'CNK-B201')
    WHERE starts_at = '2027-02-15 09:30+03' AND room_id = (SELECT room_id FROM room WHERE room_code = 'KDK-C301')$$,
  $$SELECT EXISTS (SELECT 1 FROM exam_session s JOIN room r USING (room_id)
                   WHERE r.room_code = 'CNK-B201' AND s.starts_at = '2027-02-15 09:30+03')$$);

SELECT pg_temp.refused('A12 moving a session that has active registrations',
  $$UPDATE exam_session SET starts_at = starts_at + interval '1 day'
    WHERE session_id = (SELECT min(s.session_id) FROM exam_session s JOIN exam e USING (exam_id)
                        WHERE e.exam_code = 'FIN201-FIN-2027')$$,
  'active registration(s): its room and start time are fixed');

SELECT pg_temp.refused('A12 moving a finalized session',
  $$UPDATE exam_session SET starts_at = starts_at + interval '1 hour'
    WHERE session_id = (SELECT min(session_id) FROM exam_session WHERE status = 'FINALIZED')$$,
  'its room and start time are history');

SELECT pg_temp.refused('A9 adding a session to a CLOSED exam',
  $$INSERT INTO exam_session (exam_id, room_id, starts_at, capacity)
    SELECT e.exam_id, r.room_id, '2027-02-17 09:30+03', 20
    FROM exam e, room r WHERE e.exam_code = 'ACC101-MID-2026' AND r.room_code = 'KDK-A101'$$,
  'exam ACC101-MID-2026 is CLOSED: no session can be added');

SELECT pg_temp.refused('BR6 setting free seats directly',
  $$UPDATE exam_session SET free_seats = free_seats - 1
    WHERE session_id = (SELECT min(session_id) FROM exam_session WHERE status = 'SCHEDULED')$$,
  'follow the seat ledger and cannot be set directly');

SELECT pg_temp.refused('BR6 changing a ledger row',
  $$UPDATE seat_movement SET delta = delta WHERE movement_id = (SELECT min(movement_id) FROM seat_movement)$$,
  'seat_movement is append-only');

SELECT pg_temp.refused('BR6 deleting a ledger row',
  $$DELETE FROM seat_movement WHERE movement_id = (SELECT max(movement_id) FROM seat_movement)$$,
  'seat_movement is append-only');

-- registering (REGISTER row, BR6) and a full session (BR1) are tested in part 2,
-- on sessions dated relative to the current time

-- =====================================================================
-- A5 / A4 / BR4: question versions, options and keys
-- =====================================================================
SELECT pg_temp.refused('A5 changing the stem of a question version',
  $$UPDATE question_version SET stem = stem || ' (edited)'
    WHERE (question_id, version_no) = (SELECT question_id, version_no FROM question_version ORDER BY 1, 2 LIMIT 1)$$,
  'is immutable');

SELECT pg_temp.refused('A5 deleting an option',
  $$DELETE FROM question_option
    WHERE (question_id, version_no, label) = (SELECT question_id, version_no, label FROM question_option ORDER BY 1, 2, 3 LIMIT 1)$$,
  'is immutable');

SELECT pg_temp.refused('A5 adding an option to a version that an exam uses',
  $$INSERT INTO question_option (question_id, version_no, label, option_text)
    SELECT eq.question_id, eq.version_no, 'E', 'An extra option.'
    FROM exam_question eq JOIN question q USING (question_id)
    WHERE q.question_type = 'MULTIPLE_CHOICE' ORDER BY eq.exam_id, eq.position LIMIT 1$$,
  'its options cannot change');

-- valid: a new multiple-choice question with version 1, three options and a key
SELECT pg_temp.accepted('A5 a new question with version 1, options and a key',
  $$WITH q AS (
      INSERT INTO question (question_code, topic_id, author_id, question_type, difficulty, default_points, created_at)
      SELECT 'FIN-TV-TEST', topic_id, 3, 'MULTIPLE_CHOICE', 'MEDIUM', 2.5, now() FROM topic WHERE topic_code = 'FIN-TV'
      RETURNING question_id),
    v AS (
      INSERT INTO question_version (question_id, version_no, stem, created_by, created_at)
      SELECT question_id, 1, 'Which rate turns a future amount into a present value?', 3, now() FROM q
      RETURNING question_id, version_no),
    o AS (
      INSERT INTO question_option (question_id, version_no, label, option_text)
      SELECT question_id, version_no, x.label, x.txt FROM v,
             (VALUES ('A', 'The discount rate.'), ('B', 'The tax rate.'), ('C', 'The exchange rate.')) x(label, txt)
      RETURNING question_id)
    SELECT 1 FROM o$$,
  $$SELECT count(*) = 3 FROM question_option o JOIN question q USING (question_id) WHERE q.question_code = 'FIN-TV-TEST'$$);

SELECT pg_temp.accepted('A5 the key of the new version',
  $$INSERT INTO answer_key (question_id, version_no, correct_label)
    SELECT question_id, 1, 'A' FROM question WHERE question_code = 'FIN-TV-TEST'$$);

SELECT pg_temp.refused('A5 skipping a version number',
  $$INSERT INTO question_version (question_id, version_no, stem, created_by, created_at)
    SELECT question_id, 3, 'Skipped version.', 3, now() FROM question WHERE question_code = 'FIN-TV-TEST'$$,
  'gets version 2, not 3');

SELECT pg_temp.refused('A4 a word limit on a multiple-choice version',
  $$INSERT INTO question_version (question_id, version_no, stem, max_words, created_by, created_at)
    SELECT question_id, 2, 'With a word limit.', 100, 3, now() FROM question WHERE question_code = 'FIN-TV-TEST'$$,
  'only OPEN_ENDED questions have a word limit');

SELECT pg_temp.refused('A4 an option on a numeric question',
  $$INSERT INTO question_option (question_id, version_no, label, option_text)
    SELECT q.question_id, 1, 'A', 'Not for numeric questions.' FROM question q
    WHERE q.question_type = 'NUMERIC' ORDER BY q.question_id LIMIT 1$$,
  'only MULTIPLE_CHOICE and TRUE_FALSE questions have options');

SELECT pg_temp.refused('A18 a numeric key for a multiple-choice question',
  $$UPDATE answer_key SET correct_label = NULL, expected_value = 5, tolerance = 0
    WHERE question_id = (SELECT question_id FROM question WHERE question_code = 'FIN-TV-TEST')$$,
  'needs a correct option label');

SELECT pg_temp.refused('A4 changing the type of a question',
  $$UPDATE question SET question_type = 'NUMERIC' WHERE question_code = 'FIN-TV-TEST'$$,
  'the type of a question is fixed when it is created (A4)');

SELECT pg_temp.refused('A5/A18 deleting the key of a version that an exam uses',
  $$DELETE FROM answer_key k USING exam_question eq
    WHERE k.question_id = eq.question_id AND k.version_no = eq.version_no
      AND eq.exam_id = (SELECT exam_id FROM exam WHERE exam_code = 'ACC101-MID-2026')$$,
  'is used by exam ACC101-MID-2026: it can be corrected, not deleted');

SELECT pg_temp.accepted('A5 the key of a version that no exam uses can be deleted (and is audited, BR11)',
  $$DELETE FROM answer_key WHERE question_id = (SELECT question_id FROM question WHERE question_code = 'FIN-TV-TEST')$$,
  $$SELECT EXISTS (SELECT 1 FROM audit_log WHERE table_name = 'answer_key' AND record_key = 'question FIN-TV-TEST version 1'
                   AND column_name = 'correct_label' AND old_value = '"A"' AND new_value IS NULL)$$);
SELECT pg_temp.accepted('A5 (cont.) the key is written again for the next tests',
  $$INSERT INTO answer_key (question_id, version_no, correct_label)
    SELECT question_id, 1, 'A' FROM question WHERE question_code = 'FIN-TV-TEST'$$);

-- =====================================================================
-- A9 / A8 / BR4 / BR9: exam questions, default points, total points
-- =====================================================================
SELECT pg_temp.accepted('BR4/BR9 adding a question to a DRAFT exam without points: default points, total updated',
  $$INSERT INTO exam_question (exam_id, position, question_id, version_no)
    SELECT e.exam_id, (SELECT max(position) + 1 FROM exam_question WHERE exam_id = e.exam_id), q.question_id, 1
    FROM exam e, question q WHERE e.exam_code = 'FIN201-RET-2027' AND q.question_code = 'FIN-TV-TEST'$$,
  $$SELECT eq.points = 2.5 AND e.total_points = (SELECT sum(points) FROM exam_question WHERE exam_id = e.exam_id)
    FROM exam e JOIN exam_question eq USING (exam_id) JOIN question q USING (question_id)
    WHERE e.exam_code = 'FIN201-RET-2027' AND q.question_code = 'FIN-TV-TEST'$$);

SELECT pg_temp.accepted('BR4 old exams keep their points when the default changes',
  $$UPDATE question SET default_points = 4 WHERE question_code = 'FIN-TV-TEST'$$,
  $$SELECT eq.points = 2.5 FROM exam_question eq JOIN question q USING (question_id)
    WHERE q.question_code = 'FIN-TV-TEST'$$);

SELECT pg_temp.accepted('BR9 removing a question from a DRAFT exam updates the total',
  $$DELETE FROM exam_question
    WHERE exam_id = (SELECT exam_id FROM exam WHERE exam_code = 'FIN201-RET-2027')
      AND question_id = (SELECT question_id FROM question WHERE question_code = 'FIN-TV-TEST')$$,
  $$SELECT e.total_points = (SELECT sum(points) FROM exam_question WHERE exam_id = e.exam_id)
    FROM exam e WHERE e.exam_code = 'FIN201-RET-2027'$$);

SELECT pg_temp.refused('BR9 setting the total points directly',
  $$UPDATE exam SET total_points = total_points + 1 WHERE exam_code = 'FIN201-RET-2027'$$,
  'total points are the sum of its questions');

SELECT pg_temp.refused('A9 adding a question to a CLOSED exam',
  $$INSERT INTO exam_question (exam_id, position, question_id, version_no, points)
    SELECT e.exam_id, 99, q.question_id, 1, 2 FROM exam e, question q
    WHERE e.exam_code = 'ACC101-MID-2026' AND q.question_code = 'FIN-TV-TEST'$$,
  'exam ACC101-MID-2026 is CLOSED: its questions cannot change');

SELECT pg_temp.refused('A9 removing a question from a CLOSED exam',
  $$DELETE FROM exam_question
    WHERE exam_id = (SELECT exam_id FROM exam WHERE exam_code = 'ACC101-MID-2026') AND position = 1$$,
  'exam ACC101-MID-2026 is CLOSED: its questions cannot change');

SELECT pg_temp.refused('A9 moving an exam question to another exam',
  $$UPDATE exam_question SET exam_id = (SELECT exam_id FROM exam WHERE exam_code = 'HRM101-RET-2027')
    WHERE exam_id = (SELECT exam_id FROM exam WHERE exam_code = 'FIN201-RET-2027') AND position = 1$$,
  'cannot move to another exam');

SELECT pg_temp.refused('A8 adding a RETIRED question to a DRAFT exam',
  $$INSERT INTO exam_question (exam_id, position, question_id, version_no)
    SELECT e.exam_id, 99, q.question_id, 1 FROM exam e, question q
    WHERE e.exam_code = 'FIN201-RET-2027' AND q.status = 'RETIRED' ORDER BY q.question_id LIMIT 1$$,
  'is RETIRED and cannot be added');

SELECT pg_temp.refused('BR4 using a version without an answer key',
  $$WITH v AS (
      INSERT INTO question_version (question_id, version_no, stem, created_by, created_at)
      SELECT question_id, 2, 'Which rate discounts a future cash flow?', 3, now() FROM question WHERE question_code = 'FIN-TV-TEST'
      RETURNING question_id, version_no)
    INSERT INTO exam_question (exam_id, position, question_id, version_no)
    SELECT e.exam_id, 99, v.question_id, v.version_no FROM exam e, v WHERE e.exam_code = 'FIN201-RET-2027'$$,
  'has no answer key');

-- =====================================================================
-- BR10: an exam without sessions can be deleted with its questions
-- =====================================================================
SELECT pg_temp.accepted('BR10 deleting a DRAFT exam without sessions deletes its exam questions',
  $$DELETE FROM exam WHERE exam_code = 'HRM101-RET-2027'$$,
  $$SELECT NOT EXISTS (SELECT 1 FROM exam WHERE exam_code = 'HRM101-RET-2027')
       AND NOT EXISTS (SELECT 1 FROM exam_question eq WHERE NOT EXISTS (SELECT 1 FROM exam e WHERE e.exam_id = eq.exam_id))$$);

SELECT pg_temp.refused('BR10 deleting an exam that has sessions',
  $$DELETE FROM exam WHERE exam_code = 'ACC101-MID-2026'$$,
  'violates foreign key constraint');

-- =====================================================================
-- A9 / A22: exam life cycle
-- =====================================================================
SELECT pg_temp.refused('A9 creating an exam that is already PUBLISHED',
  $$INSERT INTO exam (exam_code, course_id, exam_type, title, duration_minutes, pass_mark, status, created_at)
    VALUES ('TEST-PUB-2027', 1, 'MIDTERM', 'Test', 60, 10, 'PUBLISHED', now())$$,
  'a new exam starts as DRAFT');

SELECT pg_temp.accepted('A9 a new DRAFT exam',
  $$INSERT INTO exam (exam_code, course_id, exam_type, title, duration_minutes, pass_mark, created_at)
    VALUES ('TEST-DRAFT-2027', 1, 'MIDTERM', 'Financial Accounting Test Exam', 60, 10, now())$$);

SELECT pg_temp.refused('A9 publishing an exam without sessions or questions',
  $$UPDATE exam SET status = 'PUBLISHED' WHERE exam_code = 'TEST-DRAFT-2027'$$,
  '0 session(s) and 0 question(s)');

SELECT pg_temp.refused('A22 publishing an exam whose session has no proctors',
  $$UPDATE exam SET status = 'PUBLISHED' WHERE exam_code = 'FIN201-RET-2027'$$,
  'has 0 assigned proctor(s), capacity 60 needs 2');

SELECT pg_temp.accepted('A22 publishing once the session has its two proctors',
  $$WITH s AS (SELECT s.session_id FROM exam_session s JOIN exam e USING (exam_id) WHERE e.exam_code = 'FIN201-RET-2027'),
    p AS (
      INSERT INTO proctor_assignment (session_id, instructor_id, role, assigned_at)
      SELECT s.session_id, x.instructor_id, x.role, now() FROM s, (VALUES (1, 'CHIEF'), (2, 'ASSISTANT')) x(instructor_id, role)
      RETURNING session_id)
    SELECT count(*) FROM p$$);
SELECT pg_temp.accepted('A9 publishing the exam',
  $$UPDATE exam SET status = 'PUBLISHED' WHERE exam_code = 'FIN201-RET-2027'$$,
  $$SELECT status = 'PUBLISHED' FROM exam WHERE exam_code = 'FIN201-RET-2027'$$);

SELECT pg_temp.refused('A9 changing questions after publishing',
  $$UPDATE exam_question SET points = points + 1
    WHERE exam_id = (SELECT exam_id FROM exam WHERE exam_code = 'FIN201-RET-2027') AND position = 1$$,
  'is PUBLISHED: its questions cannot change');

SELECT pg_temp.refused('A9 changing the fee after publishing',
  $$UPDATE exam SET fee = fee + 50 WHERE exam_code = 'FIN201-RET-2027'$$,
  'course, type, fee, pass mark and duration are fixed');

SELECT pg_temp.refused('A9/BR7 closing an exam that has a scheduled session',
  $$UPDATE exam SET status = 'CLOSED' WHERE exam_code = 'FIN201-RET-2027'$$,
  'has a session that is not finalized');

SELECT pg_temp.refused('A9 reopening a CLOSED exam',
  $$UPDATE exam SET status = 'PUBLISHED' WHERE exam_code = 'ACC101-MID-2026'$$,
  'cannot go from CLOSED to PUBLISHED');

-- =====================================================================
-- BR9: payments
-- =====================================================================
CREATE TEMP TABLE open_fee ON COMMIT DROP AS
  SELECT g.registration_id, g.fee_amount - coalesce(sum(p.amount), 0) AS open
  FROM registration g LEFT JOIN payment p USING (registration_id)
  WHERE g.fee_amount > 0 AND g.status <> 'CANCELLED'
  GROUP BY g.registration_id, g.fee_amount
  HAVING g.fee_amount - coalesce(sum(p.amount), 0) > 0
  ORDER BY g.registration_id LIMIT 1;

SELECT pg_temp.refused('BR9 a payment above the open amount',
  $$INSERT INTO payment (registration_id, amount, method, paid_at)
    SELECT registration_id, open + 1, 'CARD', now() FROM open_fee$$,
  'exceeds its fee');

SELECT pg_temp.accepted('BR9 paying exactly the open amount',
  $$INSERT INTO payment (registration_id, amount, method, paid_at)
    SELECT registration_id, open, 'BANK_TRANSFER', now() FROM open_fee$$,
  $$SELECT g.fee_amount = (SELECT sum(amount) FROM payment p WHERE p.registration_id = g.registration_id)
    FROM registration g JOIN open_fee USING (registration_id)$$);

SELECT pg_temp.refused('BR9 a payment for a cancelled registration',
  $$INSERT INTO payment (registration_id, amount, method, paid_at)
    SELECT min(registration_id), 10, 'CASH', now() FROM registration WHERE status = 'CANCELLED'$$,
  'is CANCELLED: no payment is accepted');

SELECT pg_temp.refused('BR9 changing a payment',
  $$UPDATE payment SET amount = amount + 1 WHERE payment_id = (SELECT min(payment_id) FROM payment)$$,
  'payment is append-only');

-- =====================================================================
-- the triggers do not depend on the caller's search_path (each function
-- sets its own), e.g. an application session with the default "$user", public
-- =====================================================================
SET LOCAL search_path = public;
SELECT pg_temp.accepted('triggers work for a caller whose search_path does not contain exam',
  $$INSERT INTO exam.payment (registration_id, amount, method, paid_at)
    SELECT g.registration_id, 1, 'CASH', now() FROM exam.registration g
    WHERE g.status <> 'CANCELLED'
      AND g.fee_amount > (SELECT coalesce(sum(p.amount), 0) FROM exam.payment p WHERE p.registration_id = g.registration_id)
    ORDER BY g.registration_id LIMIT 1$$);
SELECT pg_temp.refused('BR9 the limit also holds for that caller',
  $$INSERT INTO exam.payment (registration_id, amount, method, paid_at)
    SELECT g.registration_id, g.fee_amount + 1, 'CASH', now() FROM exam.registration g
    WHERE g.status <> 'CANCELLED' AND g.fee_amount > 0 ORDER BY g.registration_id LIMIT 1$$,
  'exceeds its fee');
SET LOCAL search_path = exam;

-- #####################################################################
-- Part 2: registration to appeal, end to end (BR1, BR2, BR3, BR5, BR6,
-- BR7, BR8, BR11, A10, A13, A15, A16, A17, A18, A22).
-- Exam FIN201-RET-2027 (published above, fee 750). The test sessions are
-- dated relative to the current time, so the tests do not expire:
--   T: room KDK-C301, 400 days ahead at 09:30, capacity 3 (no proctors yet)
--   P: room KDK-C301, two days ago (already started)
-- Students: s, t, u, w, v = the first five ACTIVE FIN201 enrolments;
-- x = a student without a FIN201 enrolment.
-- #####################################################################
CREATE TEMP TABLE ctx (k text PRIMARY KEY, v int) ON COMMIT DROP;
CREATE FUNCTION pg_temp.v(key text) RETURNS int LANGUAGE sql STABLE AS $f$ SELECT v FROM ctx WHERE k = key $f$;
-- a local time (Europe/Istanbul) `days` days from today, e.g. pg_temp.local_at(400, '09:30')
CREATE FUNCTION pg_temp.local_at(days int, hhmm text) RETURNS timestamptz LANGUAGE sql STABLE AS $f$
  SELECT ((now() AT TIME ZONE 'Europe/Istanbul')::date + days + hhmm::time) AT TIME ZONE 'Europe/Istanbul' $f$;

INSERT INTO ctx
SELECT 'exam', exam_id FROM exam WHERE exam_code = 'FIN201-RET-2027'
UNION ALL
SELECT (ARRAY['s', 't', 'u', 'w', 'v'])[rn], student_id
FROM (SELECT en.student_id, row_number() OVER (ORDER BY en.student_id) AS rn
      FROM enrolment en JOIN course c USING (course_id)
      WHERE c.course_code = 'FIN201' AND en.status = 'ACTIVE') e
WHERE rn <= 5
UNION ALL
SELECT 'x', min(st.student_id) FROM student st
WHERE NOT EXISTS (SELECT 1 FROM enrolment en JOIN course c USING (course_id)
                  WHERE en.student_id = st.student_id AND c.course_code = 'FIN201');

WITH s AS (
  INSERT INTO exam_session (exam_id, room_id, starts_at, capacity)
  SELECT pg_temp.v('exam'), room_id, x.starts_at, 3
  FROM room, (VALUES (pg_temp.local_at(400, '09:30')), (pg_temp.local_at(-2, '09:30'))) x(starts_at)
  WHERE room_code = 'KDK-C301'
  RETURNING session_id, starts_at)
INSERT INTO ctx SELECT CASE WHEN starts_at > clock_timestamp() THEN 'T' ELSE 'P' END, session_id FROM s;

-- ---------------------------------------------------------------------
-- BR2 / BR3 / A10: registering
-- ---------------------------------------------------------------------
SELECT pg_temp.refused('BR2 a student without an ACTIVE enrolment in the course',
  $$INSERT INTO registration (student_id, session_id, registered_at) VALUES (pg_temp.v('x'), pg_temp.v('T'), now())$$,
  'has no ACTIVE enrolment in the course of exam FIN201-RET-2027');

SELECT pg_temp.refused('BR2 a session that has already started',
  $$INSERT INTO registration (student_id, session_id, registered_at) VALUES (pg_temp.v('s'), pg_temp.v('P'), now())$$,
  'has already started: registration closed');

SELECT pg_temp.refused('BR2 a session of an exam that is not PUBLISHED (DRAFT)',
  $$WITH s AS (
      INSERT INTO exam_session (exam_id, room_id, starts_at, capacity)
      SELECT e.exam_id, r.room_id, pg_temp.local_at(400, '13:30'), 20
      FROM exam e, room r WHERE e.exam_code = 'TEST-DRAFT-2027' AND r.room_code = 'KDK-A102'
      RETURNING session_id)
    INSERT INTO registration (student_id, session_id, registered_at) SELECT pg_temp.v('s'), session_id, now() FROM s$$,
  'is DRAFT: registration needs a PUBLISHED exam');

SELECT pg_temp.refused('BR3 a registration that starts as GRADED',
  $$INSERT INTO registration (student_id, session_id, registered_at, status, final_score, graded_at)
    VALUES (pg_temp.v('s'), pg_temp.v('T'), now(), 'GRADED', 10, now())$$,
  'a registration starts as REGISTERED');

SELECT pg_temp.accepted('BR2/BR6/A10 a valid registration: fee copied from the exam, one seat taken through its REGISTER row',
  $$WITH g AS (
      INSERT INTO registration (student_id, session_id, registered_at)
      VALUES (pg_temp.v('s'), pg_temp.v('T'), now()) RETURNING registration_id)
    INSERT INTO ctx SELECT 'reg_s', registration_id FROM g$$,
  $$SELECT g.fee_amount = 750 AND o.free_seats = 2 AND o.ledger_balance = 2
       AND EXISTS (SELECT 1 FROM seat_movement m WHERE m.registration_id = g.registration_id
                   AND m.movement_type = 'REGISTER' AND m.delta = -1 AND m.created_at = g.registered_at)
    FROM registration g JOIN v_session_occupancy o USING (session_id)
    WHERE g.registration_id = pg_temp.v('reg_s')$$);

SELECT pg_temp.refused('BR2 a second active registration for the same exam, in its other session',
  $$INSERT INTO registration (student_id, session_id, registered_at)
    SELECT pg_temp.v('s'), s.session_id, now() FROM exam_session s JOIN room r USING (room_id)
    WHERE s.exam_id = pg_temp.v('exam') AND r.room_code = 'CNK-B201'$$,
  'already has an active registration for exam FIN201-RET-2027');

SELECT pg_temp.accepted('BR2 two more registrations fill the session',
  $$WITH g AS (
      INSERT INTO registration (student_id, session_id, registered_at)
      VALUES (pg_temp.v('t'), pg_temp.v('T'), now()), (pg_temp.v('u'), pg_temp.v('T'), now())
      RETURNING registration_id, student_id)
    INSERT INTO ctx SELECT CASE WHEN student_id = pg_temp.v('t') THEN 'reg_t' ELSE 'reg_u' END, registration_id FROM g$$,
  $$SELECT free_seats = 0 FROM exam_session WHERE session_id = pg_temp.v('T')$$);

SELECT pg_temp.refused('BR1 a registration in a full session',
  $$INSERT INTO registration (student_id, session_id, registered_at) VALUES (pg_temp.v('v'), pg_temp.v('T'), now())$$,
  'is full: capacity 3, free seats 0 (BR1)');

-- ---------------------------------------------------------------------
-- BR3: status transitions, cancellation
-- ---------------------------------------------------------------------
SELECT pg_temp.refused('BR3 skipping check-in (REGISTERED -> SUBMITTED)',
  $$UPDATE registration SET status = 'SUBMITTED' WHERE registration_id = pg_temp.v('reg_u')$$,
  'cannot go from REGISTERED to SUBMITTED');

SELECT pg_temp.refused('BR3 ABSENT before the session is finalized',
  $$UPDATE registration SET status = 'ABSENT' WHERE registration_id = pg_temp.v('reg_u')$$,
  'is marked ABSENT only when its session is finalized');

SELECT pg_temp.refused('BR3/A10 changing the fee of a registration',
  $$UPDATE registration SET fee_amount = 0 WHERE registration_id = pg_temp.v('reg_u')$$,
  'student, session, registration time and fee are fixed');

SELECT pg_temp.accepted('BR3/BR6 cancelling before the session starts returns the seat (CANCEL row)',
  $$UPDATE registration SET status = 'CANCELLED', cancelled_at = now() WHERE registration_id = pg_temp.v('reg_u')$$,
  $$SELECT o.free_seats = 1 AND o.ledger_balance = 1
       AND EXISTS (SELECT 1 FROM seat_movement m WHERE m.registration_id = pg_temp.v('reg_u')
                   AND m.movement_type = 'CANCEL' AND m.delta = 1)
    FROM v_session_occupancy o WHERE o.session_id = pg_temp.v('T')$$);

SELECT pg_temp.refused('BR3 a cancelled registration cannot come back',
  $$UPDATE registration SET status = 'REGISTERED', cancelled_at = NULL WHERE registration_id = pg_temp.v('reg_u')$$,
  'cannot go from CANCELLED to REGISTERED');

SELECT pg_temp.accepted('A11 a cancelled registration does not block a new one; the freed seat is taken again',
  $$WITH g AS (
      INSERT INTO registration (student_id, session_id, registered_at)
      VALUES (pg_temp.v('w'), pg_temp.v('T'), now()) RETURNING registration_id)
    INSERT INTO ctx SELECT 'reg_w', registration_id FROM g$$,
  $$SELECT free_seats = 0 FROM exam_session WHERE session_id = pg_temp.v('T')$$);

-- ---------------------------------------------------------------------
-- A22 / BR5: proctors at check-in and withdrawals
-- ---------------------------------------------------------------------
SELECT pg_temp.refused('A22 check-in in a session without enough proctors',
  $$UPDATE registration SET status = 'CHECKED_IN' WHERE registration_id = pg_temp.v('reg_s')$$,
  'has 0 assigned proctor(s), capacity 3 needs 1: no check-in yet');

SELECT pg_temp.accepted('BR5 assigning a chief proctor',
  $$INSERT INTO proctor_assignment (session_id, instructor_id, role, assigned_at) VALUES (pg_temp.v('T'), 1, 'CHIEF', now())$$);

SELECT pg_temp.refused('BR5 withdrawing the only proctor',
  $$UPDATE proctor_assignment SET status = 'WITHDRAWN', withdrawn_at = now()
    WHERE session_id = pg_temp.v('T') AND instructor_id = 1$$,
  'needs 1 assigned proctor(s); without instructor 1 only 0 would remain (BR5)');

SELECT pg_temp.refused('BR5 deleting the only proctor',
  $$DELETE FROM proctor_assignment WHERE session_id = pg_temp.v('T') AND instructor_id = 1$$,
  'without instructor 1 only 0 would remain (BR5)');

SELECT pg_temp.accepted('BR5 a withdrawal is allowed once another proctor is assigned',
  $$WITH a AS (INSERT INTO proctor_assignment (session_id, instructor_id, role, assigned_at)
               VALUES (pg_temp.v('T'), 2, 'ASSISTANT', now()) RETURNING session_id)
    UPDATE proctor_assignment SET status = 'WITHDRAWN', withdrawn_at = now()
    WHERE session_id = (SELECT session_id FROM a) AND instructor_id = 1$$,
  $$SELECT count(*) = 1 FROM proctor_assignment WHERE session_id = pg_temp.v('T') AND status = 'ASSIGNED'$$);

SELECT pg_temp.refused('BR5 a withdrawal is final',
  $$UPDATE proctor_assignment SET status = 'ASSIGNED', withdrawn_at = NULL
    WHERE session_id = pg_temp.v('T') AND instructor_id = 1$$,
  'a withdrawal is final');

-- ---------------------------------------------------------------------
-- BR3 / A4: check-in creates the attempt; answers only while checked in
-- ---------------------------------------------------------------------
SELECT pg_temp.accepted('BR3 check-in creates the attempt in the same transaction',
  $$UPDATE registration SET status = 'CHECKED_IN' WHERE registration_id IN (pg_temp.v('reg_s'), pg_temp.v('reg_t'))$$,
  $$SELECT count(*) = 2 FROM attempt WHERE registration_id IN (pg_temp.v('reg_s'), pg_temp.v('reg_t'))$$);
INSERT INTO ctx SELECT CASE registration_id WHEN pg_temp.v('reg_s') THEN 'att_s' ELSE 'att_t' END, attempt_id
FROM attempt WHERE registration_id IN (pg_temp.v('reg_s'), pg_temp.v('reg_t'));

SELECT pg_temp.refused('BR3 a second attempt for the same registration',
  $$INSERT INTO attempt (registration_id, checked_in_at) VALUES (pg_temp.v('reg_s'), now())$$,
  'duplicate key');

SELECT pg_temp.refused('BR3 an attempt without check-in',
  $$INSERT INTO attempt (registration_id, checked_in_at) VALUES (pg_temp.v('reg_w'), now())$$,
  'an attempt is created by checking in, not for a REGISTERED registration');

SELECT pg_temp.refused('A4 a numeric response to a multiple-choice question',
  $$INSERT INTO answer (attempt_id, position, numeric_response, answered_at) VALUES (pg_temp.v('att_s'), 1, 3, now())$$,
  '(MULTIPLE_CHOICE) has the wrong form (A4)');

SELECT pg_temp.refused('A4 an option label that the version does not have',
  $$INSERT INTO answer (attempt_id, position, selected_label, answered_at) VALUES (pg_temp.v('att_s'), 1, 'Z', now())$$,
  'has no option Z');

SELECT pg_temp.refused('BR4 an answer to a position the exam does not have',
  $$INSERT INTO answer (attempt_id, position, selected_label, answered_at) VALUES (pg_temp.v('att_s'), 99, 'A', now())$$,
  'has no question at position 99');

-- s: MC 1 correct (C), MC 2 wrong (A, key D), TF 6 correct (A), NUMERIC 8 within tolerance, OPEN 9 text;
-- positions 3, 4, 5 and 7 stay unanswered
SELECT pg_temp.accepted('BR3 answers while checked in',
  $$INSERT INTO answer (attempt_id, position, selected_label, numeric_response, text_response, answered_at)
    VALUES (pg_temp.v('att_s'), 1, 'B', NULL, NULL, now()), (pg_temp.v('att_s'), 2, 'A', NULL, NULL, now()),
           (pg_temp.v('att_s'), 6, 'A', NULL, NULL, now()), (pg_temp.v('att_s'), 8, NULL, 3.005, NULL, now()),
           (pg_temp.v('att_s'), 9, NULL, NULL, 'Retained earnings grow with net income and fall with dividends.', now())$$);
SELECT pg_temp.accepted('BR3 changing an answer before submission',
  $$UPDATE answer SET selected_label = 'C' WHERE attempt_id = pg_temp.v('att_s') AND position = 1$$,
  $$SELECT count(*) = 5 AND bool_or(position = 1 AND selected_label = 'C') FROM answer WHERE attempt_id = pg_temp.v('att_s')$$);

SELECT pg_temp.refused('BR3 moving an answer to another position',
  $$UPDATE answer SET position = 3 WHERE attempt_id = pg_temp.v('att_s') AND position = 2$$,
  'attempt and position are fixed');

-- ---------------------------------------------------------------------
-- BR3 / A13: submission
-- ---------------------------------------------------------------------
SELECT pg_temp.refused('BR3 SUBMITTED before the attempt has a submission time',
  $$UPDATE registration SET status = 'SUBMITTED' WHERE registration_id = pg_temp.v('reg_s')$$,
  'has no submission time yet');

SELECT pg_temp.accepted('BR3 the attempt gets its submission time',
  $$UPDATE attempt SET submitted_at = clock_timestamp() WHERE attempt_id = pg_temp.v('att_s')$$);

SELECT pg_temp.refused('A13 SUBMITTED while exam questions have no answer row',
  $$UPDATE registration SET status = 'SUBMITTED' WHERE registration_id = pg_temp.v('reg_s')$$,
  'has no answer for 4 exam question(s)');

SELECT pg_temp.accepted('A13 the unanswered questions get empty answers, then SUBMITTED',
  $$WITH a AS (
      INSERT INTO answer (attempt_id, position)
      SELECT pg_temp.v('att_s'), eq.position FROM exam_question eq
      WHERE eq.exam_id = pg_temp.v('exam')
        AND NOT EXISTS (SELECT 1 FROM answer x WHERE x.attempt_id = pg_temp.v('att_s') AND x.position = eq.position)
      RETURNING 1)
    UPDATE registration SET status = 'SUBMITTED' WHERE registration_id = pg_temp.v('reg_s') AND (SELECT count(*) FROM a) = 4$$,
  $$SELECT status = 'SUBMITTED' FROM registration WHERE registration_id = pg_temp.v('reg_s')$$);

SELECT pg_temp.refused('BR3 changing an answer after submission',
  $$UPDATE answer SET selected_label = 'D' WHERE attempt_id = pg_temp.v('att_s') AND position = 2$$,
  'is SUBMITTED: answers change only while the attempt is checked in');

SELECT pg_temp.refused('BR3 submitting an attempt twice',
  $$UPDATE attempt SET submitted_at = clock_timestamp() WHERE attempt_id = pg_temp.v('att_s')$$,
  'is submitted once');

SELECT pg_temp.refused('BR3 deleting an attempt',
  $$DELETE FROM attempt WHERE attempt_id = pg_temp.v('att_s')$$,
  'cannot be deleted');

-- ---------------------------------------------------------------------
-- BR8 / A13 / A15 / A18 / BR11: marking
-- ---------------------------------------------------------------------
INSERT INTO ctx SELECT 'ans_s' || position, answer_id FROM answer WHERE attempt_id = pg_temp.v('att_s');

SELECT pg_temp.refused('A18 an automatic pass that does not follow the key',
  $$INSERT INTO marking_pass (answer_id, pass_no, points, marked_at) VALUES (pg_temp.v('ans_s2'), 1, 3, now())$$,
  'the automatic pass awards 0 as the key says, not 3');

SELECT pg_temp.accepted('A13/A18 automatic passes for choice, numeric and blank answers: 2 + 1 + 3 points',
  $$INSERT INTO marking_pass (answer_id, pass_no, points, marked_at)
    SELECT answer_id, 1, automatic_points(answer_id), now() FROM answer
    WHERE attempt_id = pg_temp.v('att_s') AND position <> 9$$,
  $$SELECT registration_points(pg_temp.v('reg_s')) = 6$$);

SELECT pg_temp.refused('A13 an automatic pass for an open-ended answer that is not blank',
  $$INSERT INTO marking_pass (answer_id, pass_no, points, marked_at) VALUES (pg_temp.v('ans_s9'), 1, 0, now())$$,
  'an automatic pass (no marker) is only the first pass of a choice, numeric or blank answer');

SELECT pg_temp.refused('BR8 a marking pass above the question''s points',
  $$INSERT INTO marking_pass (answer_id, pass_no, marker_id, points, marked_at) VALUES (pg_temp.v('ans_s9'), 1, 1, 7, now())$$,
  'over its points: marked 0, adding 7, max 6 (BR8)');

SELECT pg_temp.refused('A15 a pass number that skips one',
  $$INSERT INTO marking_pass (answer_id, pass_no, marker_id, points, marked_at) VALUES (pg_temp.v('ans_s9'), 3, 1, 1, now())$$,
  'gets marking pass 1, not 3');

SELECT pg_temp.accepted('BR8/BR11 a lecturer''s pass of 4 points, written to the audit log',
  $$INSERT INTO marking_pass (answer_id, pass_no, marker_id, points, marked_at) VALUES (pg_temp.v('ans_s9'), 1, 1, 4, now())$$,
  $$SELECT l.old_value IS NULL AND l.new_value::numeric = 4 AND l.changed_by = session_user
    FROM audit_log l WHERE l.table_name = 'marking_pass' AND l.record_key = 'answer ' || pg_temp.v('ans_s9')$$);

SELECT pg_temp.refused('BR8 a correction below 0 points',
  $$INSERT INTO marking_pass (answer_id, pass_no, marker_id, points, marked_at) VALUES (pg_temp.v('ans_s9'), 2, 1, -5, now())$$,
  'below 0 points: marked 4, adding -5 (BR8)');

SELECT pg_temp.accepted('A15/BR11 a negative correction pass: 4 -> 3, audited with old and new total',
  $$INSERT INTO marking_pass (answer_id, pass_no, marker_id, points, marked_at) VALUES (pg_temp.v('ans_s9'), 2, 2, -1, now())$$,
  $$SELECT awarded_points(pg_temp.v('ans_s9')) = 3
       AND EXISTS (SELECT 1 FROM audit_log l WHERE l.table_name = 'marking_pass'
                   AND l.record_key = 'answer ' || pg_temp.v('ans_s9')
                   AND l.old_value::numeric = 4 AND l.new_value::numeric = 3)$$);

SELECT pg_temp.refused('A15 changing a marking pass',
  $$UPDATE marking_pass SET points = 6 WHERE answer_id = pg_temp.v('ans_s9') AND pass_no = 1$$,
  'marking_pass is append-only: UPDATE is not allowed (A15)');

SELECT pg_temp.refused('A15 deleting a marking pass',
  $$DELETE FROM marking_pass WHERE answer_id = pg_temp.v('ans_s9')$$,
  'marking_pass is append-only: DELETE is not allowed (A15)');

-- t answers nothing: all nine answers are empty
SELECT pg_temp.accepted('A13 empty answers while checked in',
  $$INSERT INTO answer (attempt_id, position)
    SELECT pg_temp.v('att_t'), position FROM exam_question WHERE exam_id = pg_temp.v('exam')$$);

SELECT pg_temp.refused('BR8 marking while the registration is still CHECKED_IN',
  $$INSERT INTO marking_pass (answer_id, pass_no, points, marked_at)
    SELECT answer_id, 1, 0, now() FROM answer WHERE attempt_id = pg_temp.v('att_t') AND position = 1$$,
  'is marked after submission, not while the registration is CHECKED_IN');

SELECT pg_temp.accepted('A13 a blank open-ended answer is auto-marked 0, no lecturer needed (Q6)',
  $$WITH a AS (UPDATE attempt SET submitted_at = clock_timestamp() WHERE attempt_id = pg_temp.v('att_t') RETURNING 1),
         g AS (UPDATE registration SET status = 'SUBMITTED'
               WHERE registration_id = pg_temp.v('reg_t') AND (SELECT count(*) FROM a) = 1 RETURNING 1)
    SELECT count(*) FROM g$$);
SELECT pg_temp.accepted('A13 (cont.) the automatic passes of the empty answers',
  $$INSERT INTO marking_pass (answer_id, pass_no, points, marked_at)
    SELECT answer_id, 1, 0, now() FROM answer WHERE attempt_id = pg_temp.v('att_t')$$,
  $$SELECT count(*) = 9 AND sum(p.points) = 0 FROM answer x JOIN marking_pass p USING (answer_id)
    WHERE x.attempt_id = pg_temp.v('att_t')$$);

-- ---------------------------------------------------------------------
-- BR7 / A17 / BR11: grades (the finalization procedure does these steps atomically)
-- ---------------------------------------------------------------------
SELECT pg_temp.refused('BR7 a grade before the session is finalized',
  $$UPDATE registration SET status = 'GRADED', final_score = 9, graded_at = now() WHERE registration_id = pg_temp.v('reg_s')$$,
  'is graded when its session is finalized, not while it is SCHEDULED');

SELECT pg_temp.accepted('BR7 finalizing the session',
  $$UPDATE exam_session SET status = 'FINALIZED', finalized_at = clock_timestamp() WHERE session_id = pg_temp.v('T')$$);

SELECT pg_temp.refused('A17 a grade that is not the sum of the marking passes',
  $$UPDATE registration SET status = 'GRADED', final_score = 10, graded_at = now() WHERE registration_id = pg_temp.v('reg_s')$$,
  'the grade must equal the sum of its marking passes, 9, not 10');

SELECT pg_temp.accepted('BR7/A17/BR11 SUBMITTED -> GRADED with the sum of the passes (9), audited',
  $$UPDATE registration SET status = 'GRADED', final_score = registration_points(registration_id), graded_at = now()
    WHERE registration_id IN (pg_temp.v('reg_s'), pg_temp.v('reg_t'))$$,
  $$SELECT g.final_score = 9 AND l.old_value IS NULL AND l.new_value::numeric = 9 AND l.changed_by = session_user
    FROM registration g JOIN audit_log l ON l.table_name = 'registration' AND l.record_key = 'registration ' || g.registration_id
    WHERE g.registration_id = pg_temp.v('reg_s')$$);

SELECT pg_temp.accepted('BR3/BR7 REGISTERED -> ABSENT in a finalized session',
  $$UPDATE registration SET status = 'ABSENT' WHERE registration_id = pg_temp.v('reg_w')$$);

SELECT pg_temp.refused('BR8 an ordinary marking pass after finalization',
  $$INSERT INTO marking_pass (answer_id, pass_no, marker_id, points, marked_at) VALUES (pg_temp.v('ans_s9'), 3, 1, 1, now())$$,
  'only the pass of an ACCEPTED appeal can be added');

-- ---------------------------------------------------------------------
-- A16 / A17 / BR8 / BR11: appeals
-- ---------------------------------------------------------------------
SELECT pg_temp.refused('A16 an appeal that is already decided when it is filed',
  $$INSERT INTO appeal (answer_id, reason, submitted_at, status, decided_by, decided_at)
    VALUES (pg_temp.v('ans_s9'), 'Please re-check.', now(), 'ACCEPTED', 1, now())$$,
  'a new appeal is PENDING and undecided');

SELECT pg_temp.refused('A16 an appeal after the 7-day window (seed answer of a session finalized long ago)',
  $$INSERT INTO appeal (answer_id, reason, submitted_at)
    SELECT x.answer_id, 'Please re-check.', now()
    FROM answer x JOIN attempt a USING (attempt_id) JOIN registration g USING (registration_id)
    JOIN exam_session s USING (session_id)
    WHERE g.status = 'GRADED' AND s.finalized_at < clock_timestamp() - interval '7 days'
      AND NOT EXISTS (SELECT 1 FROM appeal ap WHERE ap.answer_id = x.answer_id)
    ORDER BY x.answer_id LIMIT 1$$,
  'the appeal window of answer');

SELECT pg_temp.accepted('A16 an appeal within 7 days of finalization starts as PENDING',
  $$WITH ap AS (INSERT INTO appeal (answer_id, reason, submitted_at)
                VALUES (pg_temp.v('ans_s9'), 'The dividend effect is explained in the second sentence.', now())
                RETURNING appeal_id)
    INSERT INTO ctx SELECT 'appeal', appeal_id FROM ap$$);

SELECT pg_temp.refused('A16 a pass for an appeal that is still PENDING',
  $$INSERT INTO marking_pass (answer_id, pass_no, marker_id, points, marked_at, appeal_id)
    VALUES (pg_temp.v('ans_s9'), 3, 1, 2, now(), pg_temp.v('appeal'))$$,
  'only the pass of an ACCEPTED appeal can be added');

SELECT pg_temp.accepted('A16 the lecturer accepts the appeal',
  $$UPDATE appeal SET status = 'ACCEPTED', decided_by = 1, decided_at = now() WHERE appeal_id = pg_temp.v('appeal')$$);

SELECT pg_temp.refused('A16 an appeal decision is final',
  $$UPDATE appeal SET status = 'REJECTED' WHERE appeal_id = pg_temp.v('appeal')$$,
  'the decision is final');

SELECT pg_temp.refused('A16 an appeal pass for another answer than the appealed one',
  $$INSERT INTO marking_pass (answer_id, pass_no, marker_id, points, marked_at, appeal_id)
    VALUES (pg_temp.v('ans_s2'), 2, 1, 1, now(), pg_temp.v('appeal'))$$,
  'violates foreign key constraint');

SELECT pg_temp.accepted('A16/A17/BR11 the appeal pass (+2) and the recalculated grade (9 -> 11), both audited',
  $$WITH p AS (INSERT INTO marking_pass (answer_id, pass_no, marker_id, points, marked_at, appeal_id)
               VALUES (pg_temp.v('ans_s9'), 3, 1, 2, now(), pg_temp.v('appeal')) RETURNING 1)
    SELECT count(*) FROM p$$,
  $$SELECT 1 = 1$$);
SELECT pg_temp.accepted('A17 (cont.) the grade follows the passes',
  $$UPDATE registration SET final_score = registration_points(registration_id) WHERE registration_id = pg_temp.v('reg_s')$$,
  $$SELECT g.final_score = 11
       AND (SELECT array_agg(l.new_value::numeric ORDER BY l.log_id) FROM audit_log l
            WHERE l.table_name = 'registration' AND l.record_key = 'registration ' || g.registration_id) = '{9,11}'
       AND (SELECT l.old_value::numeric = 3 AND l.new_value::numeric = 5 FROM audit_log l
            WHERE l.table_name = 'marking_pass' AND l.record_key = 'answer ' || pg_temp.v('ans_s9')
            ORDER BY l.log_id DESC LIMIT 1)
    FROM registration g WHERE g.registration_id = pg_temp.v('reg_s')$$);

SELECT pg_temp.refused('A17 a grade that no longer matches the passes',
  $$UPDATE registration SET final_score = 12 WHERE registration_id = pg_temp.v('reg_s')$$,
  'the grade must equal the sum of its marking passes, 11, not 12');

SELECT pg_temp.refused('A16 a second pass for the same appeal',
  $$INSERT INTO marking_pass (answer_id, pass_no, marker_id, points, marked_at, appeal_id)
    VALUES (pg_temp.v('ans_s9'), 4, 1, 0, now(), pg_temp.v('appeal'))$$,
  'marking_pass_appeal_id_key');

-- ---------------------------------------------------------------------
-- BR11: answer-key corrections are audited (old and new value as jsonb)
-- ---------------------------------------------------------------------
SELECT pg_temp.accepted('A5/BR11 correcting a model answer writes the old and new text to the audit log',
  $$UPDATE answer_key k SET model_answer = model_answer || ' Dividends reduce it.'
    FROM exam_question eq WHERE eq.exam_id = pg_temp.v('exam') AND eq.position = 9
      AND k.question_id = eq.question_id AND k.version_no = eq.version_no$$,
  $$SELECT l.new_value #>> '{}' = k.model_answer AND l.old_value #>> '{}' || ' Dividends reduce it.' = k.model_answer
       AND l.changed_by = session_user
    FROM exam_question eq
    JOIN answer_key k ON k.question_id = eq.question_id AND k.version_no = eq.version_no
    JOIN question q   ON q.question_id = eq.question_id
    JOIN audit_log l  ON l.table_name = 'answer_key' AND l.column_name = 'model_answer'
                     AND l.record_key = 'question ' || q.question_code || ' version ' || eq.version_no
    WHERE eq.exam_id = pg_temp.v('exam') AND eq.position = 9
    ORDER BY l.log_id DESC LIMIT 1$$);

-- #####################################################################
-- Part 3: the procedures and functions of 02_functions.sql, and G1:
-- each procedure runs as one atomic unit (a failure in the middle leaves
-- no partial change). Exam FIN201-RET-2027 again; new session R (room
-- KDK-C301, 400 days ahead, 13:30, capacity 2; Q: a day later, capacity 1); students p1..p4 = the 6th to
-- 9th ACTIVE FIN201 enrolments. Procedures print NOTICE lines.
-- #####################################################################
INSERT INTO ctx
SELECT 'p' || (rn - 5), student_id
FROM (SELECT en.student_id, row_number() OVER (ORDER BY en.student_id) AS rn
      FROM enrolment en JOIN course c USING (course_id)
      WHERE c.course_code = 'FIN201' AND en.status = 'ACTIVE') e
WHERE rn BETWEEN 6 AND 9;
WITH s AS (
  INSERT INTO exam_session (exam_id, room_id, starts_at, capacity)
  SELECT pg_temp.v('exam'), room_id, x.starts_at, x.capacity
  FROM room, (VALUES (pg_temp.local_at(400, '13:30'), 2), (pg_temp.local_at(401, '09:30'), 1)) x(starts_at, capacity)
  WHERE room_code = 'KDK-C301' RETURNING session_id, capacity)
INSERT INTO ctx SELECT CASE capacity WHEN 2 THEN 'R' ELSE 'Q' END, session_id FROM s;
INSERT INTO ctx                                       -- B: the part-1 session in room CNK-B201
SELECT 'B', s.session_id FROM exam_session s JOIN room r USING (room_id)
WHERE s.exam_id = pg_temp.v('exam') AND r.room_code = 'CNK-B201';
CREATE FUNCTION pg_temp.reg(key text) RETURNS int LANGUAGE sql STABLE AS $f$
  SELECT registration_id FROM registration WHERE student_id = pg_temp.v(key) AND session_id = pg_temp.v('R')
  ORDER BY registration_id DESC LIMIT 1 $f$;
CREATE FUNCTION pg_temp.att(key text) RETURNS int LANGUAGE sql STABLE AS $f$
  SELECT attempt_id FROM attempt WHERE registration_id = pg_temp.reg(key) $f$;
CREATE FUNCTION pg_temp.ans(key text, pos int) RETURNS int LANGUAGE sql STABLE AS $f$
  SELECT answer_id FROM answer WHERE attempt_id = pg_temp.att(key) AND position = pos $f$;

-- ---------------------------------------------------------------------
-- register_for_session / cancel_registration (BR1, BR2, BR3, BR6)
-- ---------------------------------------------------------------------
SELECT pg_temp.refused('register_for_session: a session that does not exist',
  $$CALL register_for_session(pg_temp.v('p1'), -1)$$, 'register_for_session: session -1 does not exist');

SELECT pg_temp.refused('register_for_session: BR2 no ACTIVE enrolment',
  $$CALL register_for_session(pg_temp.v('x'), pg_temp.v('R'))$$, 'has no ACTIVE enrolment in the course of exam FIN201-RET-2027');

SELECT pg_temp.refused('register_for_session: BR2 a session that has already started',
  $$CALL register_for_session(pg_temp.v('p1'), pg_temp.v('P'))$$, 'has already started: registration closed');

SELECT pg_temp.refused('register_for_session: BR2 one active registration per exam (s is GRADED in session T)',
  $$CALL register_for_session(pg_temp.v('s'), pg_temp.v('R'))$$, 'already has an active registration for exam FIN201-RET-2027 (session KDK-C301');

SELECT pg_temp.accepted('register_for_session: two registrations fill the session (fee copied, ledger rows written)',
  $$CALL register_for_session(pg_temp.v('p1'), pg_temp.v('R')); CALL register_for_session(pg_temp.v('p2'), pg_temp.v('R'))$$,
  $$SELECT o.free_seats = 0 AND o.ledger_balance = 0 AND o.registered = 2
       AND (SELECT bool_and(fee_amount = 750) FROM registration WHERE session_id = pg_temp.v('R'))
    FROM v_session_occupancy o WHERE o.session_id = pg_temp.v('R')$$);

SELECT pg_temp.refused('register_for_session: BR1 a full session, with the message of the brief',
  $$CALL register_for_session(pg_temp.v('p3'), pg_temp.v('R'))$$,
  'is full: capacity 2, free seats 0 (BR1)');

SELECT pg_temp.accepted('cancel_registration: BR3/BR6 the seat comes back',
  $$CALL cancel_registration(pg_temp.reg('p2'))$$,
  $$SELECT free_seats = 1 FROM exam_session WHERE session_id = pg_temp.v('R')$$);

SELECT pg_temp.refused('cancel_registration: BR3 cancelling twice',
  $$CALL cancel_registration(pg_temp.reg('p2'))$$,
  'is CANCELLED: only a REGISTERED registration can be cancelled');

SELECT pg_temp.accepted('register_for_session: A11 the freed seat goes to the next student',
  $$CALL register_for_session(pg_temp.v('p3'), pg_temp.v('R'))$$,
  $$SELECT free_seats = 0 FROM exam_session WHERE session_id = pg_temp.v('R')$$);

-- ---------------------------------------------------------------------
-- check_in (BR3, A22)
-- ---------------------------------------------------------------------
SELECT pg_temp.refused('check_in: A22 the session has no proctor yet',
  $$CALL check_in(pg_temp.reg('p1'))$$, 'has 0 assigned proctor(s), capacity 2 needs 1: no check-in yet (A22)');

SELECT pg_temp.accepted('check_in: with a proctor, check-in creates the attempts',
  $$INSERT INTO proctor_assignment (session_id, instructor_id, role, assigned_at) VALUES (pg_temp.v('R'), 3, 'CHIEF', now());
    CALL check_in(pg_temp.reg('p1')); CALL check_in(pg_temp.reg('p3'))$$,
  $$SELECT pg_temp.att('p1') IS NOT NULL AND pg_temp.att('p3') IS NOT NULL$$);

SELECT pg_temp.refused('check_in: BR3 checking in twice',
  $$CALL check_in(pg_temp.reg('p1'))$$, 'is CHECKED_IN: only a REGISTERED student can check in');

-- ---------------------------------------------------------------------
-- submit_attempt (BR3, A13, A18); G1 with an injected failure
-- ---------------------------------------------------------------------
-- p1 answers MC 1 correctly (C), TF 6 wrongly (B), NUMERIC 8 correctly and OPEN 9; five questions stay unanswered
INSERT INTO answer (attempt_id, position, selected_label, numeric_response, text_response, answered_at)
VALUES (pg_temp.att('p1'), 1, 'C', NULL, NULL, now()), (pg_temp.att('p1'), 6, 'B', NULL, NULL, now()),
       (pg_temp.att('p1'), 8, NULL, 3, NULL, now()),
       (pg_temp.att('p1'), 9, NULL, NULL, 'Net income adds to retained earnings; dividends are deducted.', now());

SELECT pg_temp.refused('submit_attempt: an attempt that does not exist',
  $$CALL submit_attempt(-1)$$, 'submit_attempt: attempt -1 does not exist');

-- G1: a failure in the middle of submit_attempt. A trigger created only for this
-- test raises at the last step (the automatic passes), after the empty answers,
-- the submission time and the SUBMITTED status have been written.
CREATE FUNCTION pg_temp.injected_failure() RETURNS trigger LANGUAGE plpgsql AS $f$
BEGIN
  RAISE EXCEPTION 'injected failure in % on %', TG_WHEN || ' ' || TG_OP, TG_TABLE_NAME;
END $f$;
CREATE TRIGGER g1_injected_failure BEFORE INSERT ON marking_pass
  FOR EACH ROW EXECUTE FUNCTION pg_temp.injected_failure();
SELECT pg_temp.refused('G1 submit_attempt fails at its last step (injected)',
  $$CALL submit_attempt(pg_temp.att('p1'))$$, 'injected failure in BEFORE INSERT on marking_pass');
DROP TRIGGER g1_injected_failure ON marking_pass;
SELECT pg_temp.accepted('G1 ... and leaves no partial change: still CHECKED_IN, not submitted, no empty answers, no passes',
  $$SELECT 1$$,
  $$SELECT g.status = 'CHECKED_IN' AND a.submitted_at IS NULL
       AND (SELECT count(*) FROM answer x WHERE x.attempt_id = a.attempt_id) = 4
       AND NOT EXISTS (SELECT 1 FROM answer x JOIN marking_pass p USING (answer_id) WHERE x.attempt_id = a.attempt_id)
    FROM attempt a JOIN registration g USING (registration_id) WHERE a.attempt_id = pg_temp.att('p1')$$);

SELECT pg_temp.accepted('submit_attempt: A13 empty answers for the 5 open questions, A18 automatic passes for 8 answers (2 + 0 + 3 points)',
  $$CALL submit_attempt(pg_temp.att('p1'))$$,
  $$SELECT g.status = 'SUBMITTED' AND a.submitted_at IS NOT NULL
       AND (SELECT count(*) FROM answer x WHERE x.attempt_id = a.attempt_id) = 9
       AND (SELECT count(*) FROM answer x JOIN marking_pass p USING (answer_id)
            WHERE x.attempt_id = a.attempt_id AND p.marker_id IS NULL) = 8
       AND attempt_score(a.attempt_id) = 5
    FROM attempt a JOIN registration g USING (registration_id) WHERE a.attempt_id = pg_temp.att('p1')$$);

SELECT pg_temp.refused('submit_attempt: BR3 submitting twice',
  $$CALL submit_attempt(pg_temp.att('p1'))$$, 'cannot be submitted: its registration is SUBMITTED');

SELECT pg_temp.accepted('submit_attempt: A13 an attempt with no answers: nine empty answers, all auto-marked 0',
  $$CALL submit_attempt(pg_temp.att('p3'))$$,
  $$SELECT count(*) = 9 AND sum(p.points) = 0 AND bool_and(p.marker_id IS NULL)
    FROM answer x JOIN marking_pass p USING (answer_id) WHERE x.attempt_id = pg_temp.att('p3')$$);

-- ---------------------------------------------------------------------
-- mark_answer (BR8, A15) and finalize_session (BR7); G1 with an injected failure
-- ---------------------------------------------------------------------
SELECT pg_temp.refused('finalize_session: BR7 an open-ended answer is not marked yet',
  $$CALL finalize_session(pg_temp.v('R'))$$, 'cannot be finalized: 1 answer(s) are not marked yet');

SELECT pg_temp.refused('mark_answer: no marker (the build user is not an instructor and names none)',
  $$CALL mark_answer(pg_temp.ans('p1', 9), 4)$$, 'mark_answer: no marker for answer');

SELECT pg_temp.refused('mark_answer: A15 a multiple-choice answer is marked automatically',
  $$CALL mark_answer(pg_temp.ans('p1', 1), 1, 3)$$, 'is marked automatically on submission');

SELECT pg_temp.refused('mark_answer: BR8 over the points, with the message of the brief',
  $$CALL mark_answer(pg_temp.ans('p1', 9), 4.5, 3); CALL mark_answer(pg_temp.ans('p1', 9), 2.5, 3)$$,
  'over its points: marked 4.5, adding 2.5, max 6 (BR8)');

SELECT pg_temp.accepted('mark_answer: a pass of 4.5, then a correction of -0.5 (the build user is an administrator: it names the marker)',
  $$CALL mark_answer(pg_temp.ans('p1', 9), 4.5, 3);
    CALL mark_answer(pg_temp.ans('p1', 9), -0.5, 3)$$,
  $$SELECT awarded_points(pg_temp.ans('p1', 9)) = 4 AND attempt_score(pg_temp.att('p1')) = 9
       AND (SELECT count(*) FROM marking_pass WHERE answer_id = pg_temp.ans('p1', 9) AND marker_id = 3) = 2$$);

SELECT pg_temp.refused('mark_answer: BR8 below 0 points',
  $$CALL mark_answer(pg_temp.ans('p1', 9), -5, 3)$$, 'below 0 points: marked 4, adding -5 (BR8)');

-- G1: a failure in the middle of finalize_session. The injected trigger raises
-- when the second registration is graded, after the session has been set to
-- FINALIZED and the first registration has been graded.
CREATE FUNCTION pg_temp.fail_on_second_grade() RETURNS trigger LANGUAGE plpgsql AS $f$
BEGIN
  IF NEW.status = 'GRADED' AND EXISTS (SELECT 1 FROM registration
                                        WHERE session_id = NEW.session_id AND status = 'GRADED') THEN
    RAISE EXCEPTION 'injected failure while grading registration %', NEW.registration_id;
  END IF;
  RETURN NEW;
END $f$;
CREATE TRIGGER g1_injected_failure BEFORE UPDATE ON registration
  FOR EACH ROW EXECUTE FUNCTION pg_temp.fail_on_second_grade();
SELECT pg_temp.refused('G1 finalize_session fails while grading its second registration (injected)',
  $$CALL finalize_session(pg_temp.v('R'))$$, 'injected failure while grading registration');
DROP TRIGGER g1_injected_failure ON registration;
SELECT pg_temp.accepted('G1 ... and leaves no partial change: session SCHEDULED, nobody GRADED, no grade in the audit log',
  $$SELECT 1$$,
  $$SELECT s.status = 'SCHEDULED' AND s.finalized_at IS NULL
       AND NOT EXISTS (SELECT 1 FROM registration g WHERE g.session_id = s.session_id AND g.status = 'GRADED')
       AND NOT EXISTS (SELECT 1 FROM registration g JOIN audit_log l
                       ON l.table_name = 'registration' AND l.record_key = 'registration ' || g.registration_id
                       WHERE g.session_id = s.session_id)
    FROM exam_session s WHERE s.session_id = pg_temp.v('R')$$);

SELECT pg_temp.accepted('finalize_session: BR7 GRADED with the sum of the passes (9 and 0), audited; the exam stays PUBLISHED',
  $$CALL finalize_session(pg_temp.v('R'))$$,
  $$SELECT s.status = 'FINALIZED'
       AND (SELECT array_agg(g.final_score ORDER BY g.registration_id) FROM registration g
            WHERE g.session_id = s.session_id AND g.status = 'GRADED') = '{9,0}'
       AND (SELECT count(*) FROM registration g JOIN audit_log l
            ON l.table_name = 'registration' AND l.record_key = 'registration ' || g.registration_id
            WHERE g.session_id = s.session_id) = 2
       AND (SELECT status = 'PUBLISHED' FROM exam WHERE exam_id = pg_temp.v('exam'))
    FROM exam_session s WHERE s.session_id = pg_temp.v('R')$$);

SELECT pg_temp.refused('finalize_session: finalizing twice',
  $$CALL finalize_session(pg_temp.v('R'))$$, 'is already FINALIZED');

SELECT pg_temp.refused('mark_answer: BR8 after finalization only for an accepted appeal',
  $$CALL mark_answer(pg_temp.ans('p1', 9), 1, 3)$$, 'it can be marked again only for an ACCEPTED appeal without a pass');

SELECT pg_temp.accepted('mark_answer: A16/A17 the pass of an accepted appeal recalculates the grade (9 -> 10.5)',
  $$INSERT INTO appeal (answer_id, reason, submitted_at) VALUES (pg_temp.ans('p1', 9), 'Dividends are mentioned.', now());
    UPDATE appeal SET status = 'ACCEPTED', decided_by = 3, decided_at = now() WHERE answer_id = pg_temp.ans('p1', 9);
    CALL mark_answer(pg_temp.ans('p1', 9), 1.5, 3)$$,
  $$SELECT g.final_score = 10.5 AND attempt_score(pg_temp.att('p1')) = 10.5
       AND (SELECT p.appeal_id IS NOT NULL FROM marking_pass p WHERE p.answer_id = pg_temp.ans('p1', 9) ORDER BY p.pass_no DESC LIMIT 1)
    FROM registration g WHERE g.registration_id = pg_temp.reg('p1')$$);

SELECT pg_temp.refused('mark_answer: A16 at most one pass per appeal',
  $$CALL mark_answer(pg_temp.ans('p1', 9), 0.5, 3)$$, 'it can be marked again only for an ACCEPTED appeal without a pass');

SELECT pg_temp.accepted('finalize_session: A9 the last SCHEDULED sessions close the exam; REGISTERED -> ABSENT',
  $$CALL register_for_session(pg_temp.v('p4'), pg_temp.v('Q'));
    CALL finalize_session(pg_temp.v('P'));
    CALL finalize_session(pg_temp.v('B'));
    CALL finalize_session(pg_temp.v('Q'))$$,
  $$SELECT e.status = 'CLOSED'
       AND (SELECT g.status = 'ABSENT' FROM registration g JOIN exam_session s USING (session_id)
            WHERE g.student_id = pg_temp.v('p4') AND s.exam_id = e.exam_id)
    FROM exam e WHERE e.exam_id = pg_temp.v('exam')$$);

-- ---------------------------------------------------------------------
-- functions
-- ---------------------------------------------------------------------
SELECT pg_temp.accepted('attempt_score: NULL for an attempt that does not exist',
  $$SELECT 1$$, $$SELECT attempt_score(-1) IS NULL$$);

SELECT pg_temp.accepted('attempt_score: equals the grade of every graded registration in the sample data',
  $$SELECT 1$$,
  $$SELECT bool_and(attempt_score(a.attempt_id) = g.final_score)
    FROM attempt a JOIN registration g USING (registration_id) WHERE g.status = 'GRADED'$$);

SELECT pg_temp.accepted('exam_item_analysis: one row per question of FIN201-RET-2027; position 9: 4 marked answers, 10.5 of 24 points',
  $$SELECT 1$$,
  $$SELECT count(*) = 9
       AND bool_or(exam_position = 9 AND marked_answers = 4 AND awarded_points = 10.5 AND possible_points = 24
                   AND success_rate = 43.75)
    FROM exam_item_analysis(pg_temp.v('exam'))$$);

-- per answer first: on the sample data, possible points count each marked answer once,
-- even for answers with several passes
SELECT pg_temp.accepted('exam_item_analysis: possible points count each marked answer once, not once per pass',
  $$SELECT 1$$,
  $$WITH e AS (SELECT s.exam_id FROM exam_session s JOIN registration g USING (session_id) JOIN attempt a USING (registration_id)
               JOIN answer x USING (attempt_id) JOIN marking_pass p USING (answer_id)
               WHERE p.pass_no > 1 GROUP BY s.exam_id ORDER BY count(*) DESC LIMIT 1),
         f AS (SELECT sum(awarded_points) AS awarded, sum(possible_points) AS possible
               FROM e, exam_item_analysis(e.exam_id)),
         r AS (SELECT sum(p.points) AS awarded FROM e JOIN exam_session s USING (exam_id) JOIN registration g USING (session_id)
               JOIN attempt a USING (registration_id) JOIN answer x USING (attempt_id) JOIN marking_pass p USING (answer_id)),
         q AS (SELECT sum(eq.points) AS possible FROM e JOIN exam_session s USING (exam_id) JOIN registration g USING (session_id)
               JOIN attempt a USING (registration_id) JOIN answer x USING (attempt_id)
               JOIN exam_question eq ON eq.exam_id = e.exam_id AND eq.position = x.position
               WHERE EXISTS (SELECT 1 FROM marking_pass p WHERE p.answer_id = x.answer_id))
    SELECT f.awarded = r.awarded AND f.possible = q.possible FROM f, r, q$$);

SELECT pg_temp.accepted('student_open_fees: p1 owes 750 for FIN201-RET-2027; after a payment of 300, 450 are open',
  $$INSERT INTO payment (registration_id, amount, method, paid_at) VALUES (pg_temp.reg('p1'), 300, 'CASH', now())$$,
  $$SELECT count(*) = 1 AND min(exam_code) = 'FIN201-RET-2027' AND sum(fee_amount) = 750 AND sum(paid) = 300
       AND sum(open_amount) = 450
    FROM student_open_fees(pg_temp.v('p1'))$$);

SELECT pg_temp.accepted('student_open_fees: agrees with v_student_fees (open and overdue amount) for every student',
  $$SELECT 1$$,
  $$SELECT bool_and(v.open_amount = coalesce(f.open_amount, 0) AND v.overdue_amount = coalesce(f.overdue_amount, 0))
    FROM v_student_fees v
    LEFT JOIN LATERAL (SELECT sum(o.open_amount) AS open_amount,
                              sum(o.open_amount) FILTER (WHERE o.overdue) AS overdue_amount
                       FROM student_open_fees(v.student_id) o) f ON true$$);

DO $$ BEGIN RAISE NOTICE 'PASS  business-rule tests: all refused and accepted cases behaved as expected'; END $$;

\if :{?in_build}
ROLLBACK TO SAVEPOINT business_rule_tests;
RELEASE SAVEPOINT business_rule_tests;
\else
ROLLBACK;
\endif
