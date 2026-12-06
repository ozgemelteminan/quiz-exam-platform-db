-- =====================================================================
-- g2_setup.sql : fixtures of the G2 concurrency experiments (run by run_g2.sh)
--
-- 1. Schema g2, a sandbox for the "naive application" versions of the
--    experiments: copies of the columns involved (seats of sessions 7 and 8,
--    registrations, proctor assignments) WITHOUT the triggers and procedures
--    of schema exam. On exam itself the anomalies cannot happen: the
--    triggers lock and check (requirements.md §4.1), and no role may write
--    free_seats directly. The g2 tables stand for an application that reads
--    a value and writes back a new one, which is what experiments 1-4 need.
-- 2. Fixtures in schema exam for the experiments on the real schema (the
--    procedures and triggers under two sessions). They are committed, so
--    run_g2.sh rebuilds the database afterwards.
-- =====================================================================
-- Run it only on a dedicated test database (run_g2.sh rebuilds it).
\set ON_ERROR_STOP on
BEGIN;
-- preflight: drop schema g2 only if this project created it (marker comment)
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'g2'
             AND obj_description(oid, 'pg_namespace') IS DISTINCT FROM
                 'CMPE351 Project 03: sandbox of the G2 concurrency experiments (concurrency/g2_setup.sql)') THEN
    RAISE EXCEPTION 'schema g2 exists but was not created by this project: nothing was changed';
  END IF;
END $$;
DROP SCHEMA IF EXISTS g2 CASCADE;
CREATE SCHEMA g2;
COMMENT ON SCHEMA g2 IS 'CMPE351 Project 03: sandbox of the G2 concurrency experiments (concurrency/g2_setup.sql)';

CREATE TABLE g2.exam_session (
  session_id int PRIMARY KEY,
  room_code  text NOT NULL,
  capacity   int  NOT NULL,
  free_seats int  NOT NULL CHECK (free_seats BETWEEN 0 AND capacity)
);
CREATE TABLE g2.registration (
  registration_id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  student_id      int NOT NULL,
  session_id      int NOT NULL REFERENCES g2.exam_session
);
CREATE TABLE g2.proctor_assignment (
  session_id    int  NOT NULL REFERENCES g2.exam_session,
  instructor_id int  NOT NULL,
  status        text NOT NULL CHECK (status IN ('ASSIGNED', 'WITHDRAWN')),
  PRIMARY KEY (session_id, instructor_id)
);
CREATE TABLE g2.fixture (k text PRIMARY KEY, v int NOT NULL);

INSERT INTO g2.exam_session
SELECT s.session_id, r.room_code, s.capacity, s.free_seats
FROM exam.exam_session s JOIN exam.room r USING (room_id) WHERE s.session_id IN (7, 8);

-- ---------------------------------------------------------------------
-- fixtures on the real schema: exam HRM101-FIN-2027 (PUBLISHED, no fee),
-- three new sessions 400 days ahead, students who may register
-- ---------------------------------------------------------------------
SET LOCAL search_path = exam;
CREATE TEMP TABLE st ON COMMIT DROP AS
SELECT en.student_id, row_number() OVER (ORDER BY en.student_id) AS rn
FROM enrolment en JOIN exam e ON e.course_id = en.course_id
WHERE e.exam_code = 'HRM101-FIN-2027' AND en.status = 'ACTIVE'
  AND NOT EXISTS (SELECT 1 FROM registration g JOIN exam_session s USING (session_id)
                  WHERE g.student_id = en.student_id AND s.exam_id = e.exam_id
                    AND g.status IN ('REGISTERED', 'CHECKED_IN', 'SUBMITTED', 'GRADED'));
INSERT INTO g2.fixture SELECT 'student_' || rn, student_id FROM st WHERE rn <= 4;

WITH s AS (
  INSERT INTO exam_session (exam_id, room_id, starts_at, capacity)
  SELECT e.exam_id, r.room_id,
         (((now() AT TIME ZONE 'Europe/Istanbul')::date + 400 + x.t::time) AT TIME ZONE 'Europe/Istanbul'), x.cap
  FROM exam e, room r, (VALUES ('09:30', 2), ('13:30', 40), ('16:30', 40)) x(t, cap)
  WHERE e.exam_code = 'HRM101-FIN-2027' AND r.room_code = 'KDK-C301'
  RETURNING session_id, capacity, starts_at)
INSERT INTO g2.fixture
SELECT CASE WHEN capacity = 2 THEN 'lu_session'
            WHEN extract(hour FROM starts_at AT TIME ZONE 'Europe/Istanbul') = 13 THEN 'ws_session'
            ELSE 'pr_session' END, session_id
FROM s;

-- lu_session: capacity 2, one proctor, one seat already taken -> 1 seat left
INSERT INTO proctor_assignment (session_id, instructor_id, role, assigned_at)
SELECT v, 3, 'CHIEF', now() FROM g2.fixture WHERE k = 'lu_session';
DO $$ DECLARE st int; se int; BEGIN
  SELECT v INTO st FROM g2.fixture WHERE k = 'student_1';
  SELECT v INTO se FROM g2.fixture WHERE k = 'lu_session';
  CALL exam.register_for_session(st, se);
END $$;
-- ws_session: capacity 40 (needs 1 proctor) with two ASSIGNED proctors, instructors 4 and 5
INSERT INTO proctor_assignment (session_id, instructor_id, role, assigned_at)
SELECT v, x.i, x.r, now() FROM g2.fixture, (VALUES (4, 'CHIEF'), (5, 'ASSISTANT')) x(i, r) WHERE k = 'ws_session';
-- pr_session: proctors elif.sahin (instructor 3) and instructor 6; student_4 REGISTERED
INSERT INTO proctor_assignment (session_id, instructor_id, role, assigned_at)
SELECT v, x.i, x.r, now() FROM g2.fixture, (VALUES (3, 'CHIEF'), (6, 'ASSISTANT')) x(i, r) WHERE k = 'pr_session';
DO $$ DECLARE st int; se int; BEGIN
  SELECT v INTO st FROM g2.fixture WHERE k = 'student_4';
  SELECT v INTO se FROM g2.fixture WHERE k = 'pr_session';
  CALL exam.register_for_session(st, se);
END $$;
INSERT INTO g2.fixture
SELECT 'pr_registration', registration_id FROM registration
WHERE session_id = (SELECT v FROM g2.fixture WHERE k = 'pr_session');

-- a TRUE_FALSE question with a key that no exam uses yet; the DRAFT exam FIN201-RET-2027
WITH q AS (
  INSERT INTO question (question_code, topic_id, author_id, question_type, difficulty, default_points, created_at)
  SELECT 'G2-TF-01', topic_id, 3, 'TRUE_FALSE', 'EASY', 1, now() FROM topic WHERE topic_code = 'FIN-TV'
  RETURNING question_id),
v AS (
  INSERT INTO question_version (question_id, version_no, stem, created_by, created_at)
  SELECT question_id, 1, 'A higher discount rate lowers a present value.', 3, now() FROM q
  RETURNING question_id),
o AS (
  INSERT INTO question_option (question_id, version_no, label, option_text)
  SELECT question_id, 1, x.l, x.t FROM v, (VALUES ('A', 'True'), ('B', 'False')) x(l, t)
  RETURNING question_id)
INSERT INTO g2.fixture SELECT DISTINCT 'tf_question', question_id FROM o;
INSERT INTO answer_key (question_id, version_no, correct_label)
SELECT v, 1, 'A' FROM g2.fixture WHERE k = 'tf_question';
INSERT INTO g2.fixture SELECT 'draft_exam', exam_id FROM exam WHERE exam_code = 'FIN201-RET-2027';
COMMIT;

SELECT k, v FROM g2.fixture ORDER BY k;
