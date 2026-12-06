-- =====================================================================
-- CMPE351 Project 03 - S2 Quiz & Exam Platform (Pusula Academy)
-- perf/generate_perf_data.sql : performance data for Part F
--
-- NOT part of build.sh. Run it on a built database, before the index
-- experiments (perf/run_perf.sh does both):
--   psql -X -v ON_ERROR_STOP=1 -d <db> -f perf/generate_perf_data.sql
--
-- Adds a consistent, deterministic history in which exam.answer (the large
-- table of S2) grows by more than 300,000 rows:
--   2,600 students (numbers 2026101-2028700, each with a unique e-mail
--   address), each enrolled in 5 of the 15 courses; they sat every CLOSED
--   2026 exam of those courses in extra sessions of 24 seats in the days
--   after the exam's main session (one proctor each); every attempt has one
--   answer per exam question,
--   marked as the rules require (automatic passes for choice, numeric and
--   blank answers; one lecturer pass for open-ended answers); grades = sum
--   of the passes; seat ledger, proctors and the audit log of every pass and
--   grade are written as well.
-- Answers are chosen by arithmetic on the ids (no random()), so a rerun on
-- the same build gives the same data: about 65 % correct, 5 % blank.
-- tests/invariants.sql passes afterwards (perf/run_perf.sh runs it).
-- Like 06_seed.sql, the data is a finished history with its own timestamps,
-- so the user triggers are switched off while it loads (foreign keys and
-- CHECK constraints stay on) and switched on again at the end.
-- Scheduling: each extra session gets the first free slot (08:30, 11:00,
-- 13:30, 16:00, 18:30) from the day after the main session on, in a room with
-- at least 24 seats that is not used at that time by any other session
-- (sample data or extra; time ranges [start, start + duration) do not
-- overlap), and a proctor who is not assigned to an overlapping session.
-- perf/run_perf.sh checks afterwards that no room and no proctor is booked
-- twice at the same time.
-- =====================================================================

\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path = exam;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM student WHERE student_no = '2026101') THEN
    RAISE EXCEPTION 'performance data is already loaded (student 2026101 exists); rebuild the database first';
  END IF;
END $$;

ALTER TABLE student            DISABLE TRIGGER USER;
ALTER TABLE enrolment          DISABLE TRIGGER USER;
ALTER TABLE exam_session       DISABLE TRIGGER USER;
ALTER TABLE proctor_assignment DISABLE TRIGGER USER;
ALTER TABLE seat_movement      DISABLE TRIGGER USER;
ALTER TABLE registration       DISABLE TRIGGER USER;
ALTER TABLE attempt            DISABLE TRIGGER USER;
ALTER TABLE answer             DISABLE TRIGGER USER;
ALTER TABLE marking_pass       DISABLE TRIGGER USER;
ALTER TABLE audit_log          DISABLE TRIGGER USER;

-- ---------------------------------------------------------------------
-- students and enrolments
-- ---------------------------------------------------------------------
INSERT INTO student (student_no, first_name, last_name, home_city)
SELECT (2026100 + n)::text,
       (ARRAY['Ahmet','Ayşe','Mehmet','Fatma','Mustafa','Zeynep','Emre','Elif','Burak','Merve',
              'Can','Selin','Deniz','Ece','Kerem','İrem','Onur','Buse','Cem','Gizem',
              'Mert','Derya','Kaan','Nazlı','Barış','Pelin','Tolga','Seda','Umut','Yasemin'])[1 + n % 30],
       (ARRAY['Yılmaz','Kaya','Demir','Şahin','Çelik','Yıldız','Yıldırım','Öztürk','Aydın','Özdemir',
              'Arslan','Doğan','Kılıç','Aslan','Çetin','Kara','Koç','Kurt','Özkan','Şimşek',
              'Polat','Korkmaz','Erdem','Güneş','Aksoy','Bulut','Uçar','Tekin','Ateş','Sarı'])[1 + (n * 7) % 30],
       (ARRAY['İstanbul','Ankara','İzmir','Bursa','Antalya','Kocaeli','Eskişehir','Konya'])[1 + (n * 3) % 8]
FROM generate_series(1, 2600) n;

CREATE TEMP TABLE perf_student ON COMMIT DROP AS
SELECT student_id, student_no::int - 2026100 AS n FROM student
WHERE student_no ~ '^[0-9]+$' AND student_no::int BETWEEN 2026101 AND 2028700;

-- one e-mail address each: name (Turkish letters in ASCII) + student number, so unique
INSERT INTO student_email (email, student_id)
SELECT lower(translate(st.first_name || '.' || st.last_name, 'ÇĞİÖŞÜçğıöşü', 'CGIOSUcgiosu'))
       || '.' || st.student_no || '@pusula.example', st.student_id
FROM student st JOIN perf_student ps USING (student_id);

INSERT INTO enrolment (student_id, course_id, status, enrolled_at)
SELECT ps.student_id, c.course_id, 'COMPLETED', '2026-01-05 10:00+03'
FROM perf_student ps
CROSS JOIN generate_series(0, 4) k
JOIN (SELECT course_id, row_number() OVER (ORDER BY course_id) - 1 AS ci FROM course) c
  ON c.ci = (ps.n * 7 + k * 3) % 15;

-- ---------------------------------------------------------------------
-- sessions: per CLOSED exam, enough 24-seat sessions for its students
-- ---------------------------------------------------------------------
CREATE TEMP TABLE perf_exam ON COMMIT DROP AS
SELECT e.exam_id, e.course_id, coalesce(e.fee, 0) AS fee, e.duration_minutes,
       row_number() OVER (ORDER BY e.exam_id) AS r,
       (SELECT min(s.starts_at) FROM exam_session s WHERE s.exam_id = e.exam_id) AS main_start,
       (SELECT count(*) FROM enrolment en JOIN perf_student ps USING (student_id)
        WHERE en.course_id = e.course_id) AS students
FROM exam e
WHERE e.status = 'CLOSED';

CREATE TEMP TABLE perf_session (
  session_id int, exam_id int, starts_at timestamptz, finalized_at timestamptz, k int, r int
) ON COMMIT DROP;

DO $$
DECLARE
  p     record;
  d     int;
  t     time;
  rm    record;
  cand  timestamptz;
  dur   interval;
  sid   int;
  pr    int;
BEGIN
  FOR p IN SELECT pe.exam_id, pe.r, k, pe.main_start, pe.duration_minutes
           FROM perf_exam pe
           CROSS JOIN LATERAL generate_series(0, (ceil(pe.students / 24.0) - 1)::int) k
           ORDER BY pe.r, k LOOP
    dur := make_interval(mins => p.duration_minutes);
    sid := NULL;
    <<search>>
    FOR d IN 1 .. 120 LOOP
      FOREACH t IN ARRAY ARRAY['08:30', '11:00', '13:30', '16:00', '18:30']::time[] LOOP
        cand := ((p.main_start AT TIME ZONE 'Europe/Istanbul')::date + d + t) AT TIME ZONE 'Europe/Istanbul';
        FOR rm IN SELECT room_id FROM room WHERE seat_count >= 24 ORDER BY room_id LOOP
          CONTINUE WHEN EXISTS (
            SELECT 1 FROM exam_session s JOIN exam e USING (exam_id)
            WHERE s.room_id = rm.room_id
              AND tstzrange(s.starts_at, s.starts_at + make_interval(mins => e.duration_minutes))
                  && tstzrange(cand, cand + dur));
          -- a proctor without an overlapping assignment, starting at a different one per exam
          SELECT i.instructor_id INTO pr FROM instructor i
          WHERE NOT EXISTS (
            SELECT 1 FROM proctor_assignment a JOIN exam_session s USING (session_id) JOIN exam e USING (exam_id)
            WHERE a.instructor_id = i.instructor_id AND a.status = 'ASSIGNED'
              AND tstzrange(s.starts_at, s.starts_at + make_interval(mins => e.duration_minutes))
                  && tstzrange(cand, cand + dur))
          ORDER BY (i.instructor_id + p.r + p.k) % 30, i.instructor_id
          LIMIT 1;
          CONTINUE WHEN pr IS NULL;
          INSERT INTO exam_session (exam_id, room_id, starts_at, capacity, free_seats, status, finalized_at)
          VALUES (p.exam_id, rm.room_id, cand, 24, 24, 'FINALIZED', cand + interval '3 days')
          RETURNING session_id INTO sid;
          INSERT INTO proctor_assignment (session_id, instructor_id, role, assigned_at)
          VALUES (sid, pr, 'CHIEF', cand - interval '14 days');
          INSERT INTO perf_session VALUES (sid, p.exam_id, cand, cand + interval '3 days', p.k, p.r);
          EXIT search;
        END LOOP;
      END LOOP;
    END LOOP;
    IF sid IS NULL THEN
      RAISE EXCEPTION 'no free room and proctor for exam % session %', p.exam_id, p.k;
    END IF;
  END LOOP;
END $$;

INSERT INTO seat_movement (session_id, movement_type, delta, created_at)
SELECT session_id, 'OPEN', 24, starts_at - interval '30 days' FROM perf_session;

-- ---------------------------------------------------------------------
-- registrations: each student of the course in the exam's sessions, 24 per session
-- ---------------------------------------------------------------------
CREATE TEMP TABLE perf_reg_plan ON COMMIT DROP AS
SELECT pe.exam_id, pe.fee, pe.duration_minutes, en.student_id,
       (row_number() OVER (PARTITION BY pe.exam_id ORDER BY en.student_id) - 1) / 24 AS k
FROM perf_exam pe
JOIN enrolment en ON en.course_id = pe.course_id
JOIN perf_student ps ON ps.student_id = en.student_id;

INSERT INTO registration (student_id, session_id, status, fee_amount, registered_at, final_score, graded_at)
SELECT rp.student_id, ps.session_id, 'GRADED', rp.fee, ps.starts_at - interval '10 days',
       0, ps.finalized_at                                        -- the grade is set below
FROM perf_reg_plan rp JOIN perf_session ps ON ps.exam_id = rp.exam_id AND ps.k = rp.k;

CREATE TEMP TABLE perf_reg ON COMMIT DROP AS
SELECT g.registration_id, g.session_id, ps.exam_id, ps.starts_at, ps.finalized_at, rp.duration_minutes
FROM registration g
JOIN perf_session ps USING (session_id)
JOIN perf_reg_plan rp ON rp.student_id = g.student_id AND rp.exam_id = ps.exam_id;

INSERT INTO seat_movement (registration_id, movement_type, delta, created_at)
SELECT g.registration_id, 'REGISTER', -1, g.registered_at
FROM registration g JOIN perf_reg pr USING (registration_id);

UPDATE exam_session s SET free_seats = 24 - x.n
FROM (SELECT session_id, count(*) AS n FROM perf_reg GROUP BY session_id) x
WHERE s.session_id = x.session_id;

-- ---------------------------------------------------------------------
-- attempts and answers
-- ---------------------------------------------------------------------
INSERT INTO attempt (registration_id, checked_in_at, submitted_at)
SELECT registration_id, starts_at - interval '10 minutes', starts_at + make_interval(mins => duration_minutes)
FROM perf_reg;

CREATE TEMP TABLE perf_question ON COMMIT DROP AS
SELECT eq.exam_id, eq.position, eq.points, q.question_type, k.correct_label, k.expected_value, k.tolerance,
       k.model_answer,
       (SELECT min(o.label) FROM question_option o
        WHERE o.question_id = eq.question_id AND o.version_no = eq.version_no
          AND o.label <> k.correct_label) AS wrong_label
FROM exam_question eq
JOIN question q    USING (question_id)
JOIN answer_key k  ON k.question_id = eq.question_id AND k.version_no = eq.version_no
WHERE eq.exam_id IN (SELECT exam_id FROM perf_exam);

-- h in 0..99 decides the answer: < 5 blank, 5..69 correct, >= 70 wrong
INSERT INTO answer (attempt_id, position, selected_label, numeric_response, text_response, answered_at)
SELECT a.attempt_id, pq.position,
       CASE WHEN pq.question_type IN ('MULTIPLE_CHOICE', 'TRUE_FALSE') AND h >= 5
            THEN CASE WHEN h < 70 THEN pq.correct_label ELSE pq.wrong_label END END,
       CASE WHEN pq.question_type = 'NUMERIC' AND h >= 5
            THEN CASE WHEN h < 70 THEN pq.expected_value ELSE pq.expected_value + pq.tolerance + 1 + h % 7 END END,
       CASE WHEN pq.question_type = 'OPEN_ENDED' AND h >= 5
            THEN left(pq.model_answer, 40 + h % 80) END,
       CASE WHEN h >= 5 THEN a.checked_in_at + make_interval(mins => 15 + pq.position * 3) END
FROM perf_reg pr
JOIN attempt a ON a.registration_id = pr.registration_id
JOIN perf_question pq ON pq.exam_id = pr.exam_id
CROSS JOIN LATERAL (SELECT ((pr.registration_id * 7919 + pq.position * 104729) % 100)::int AS h) x;

-- ---------------------------------------------------------------------
-- marking: one pass per answer (A13, A15, A18); lecturer passes by the
-- course's instructor in half points
-- ---------------------------------------------------------------------
INSERT INTO marking_pass (answer_id, pass_no, marker_id, points, marked_at)
SELECT x.answer_id, 1,
       CASE WHEN pq.question_type = 'OPEN_ENDED' AND x.text_response IS NOT NULL THEN c.instructor_id END,
       CASE WHEN num_nonnulls(x.selected_label, x.numeric_response, x.text_response) = 0 THEN 0
            WHEN pq.question_type = 'OPEN_ENDED'
            THEN round(pq.points * ((x.answer_id * 37) % 101) / 100.0 * 2) / 2
            WHEN x.selected_label = pq.correct_label
              OR abs(x.numeric_response - pq.expected_value) <= pq.tolerance THEN pq.points
            ELSE 0 END,
       pr.starts_at + interval '1 day'
FROM perf_reg pr
JOIN attempt a          ON a.registration_id = pr.registration_id
JOIN answer x           ON x.attempt_id = a.attempt_id
JOIN perf_question pq   ON pq.exam_id = pr.exam_id AND pq.position = x.position
JOIN exam e             ON e.exam_id = pr.exam_id
JOIN course c           ON c.course_id = e.course_id;

UPDATE registration g SET final_score = s.total
FROM (SELECT a.registration_id, sum(p.points) AS total
      FROM perf_reg pr JOIN attempt a USING (registration_id)
      JOIN answer x USING (attempt_id) JOIN marking_pass p USING (answer_id)
      GROUP BY a.registration_id) s
WHERE g.registration_id = s.registration_id;

-- ---------------------------------------------------------------------
-- audit log (BR11): one row per pass (awarded total) and per grade
-- ---------------------------------------------------------------------
INSERT INTO audit_log (table_name, record_key, column_name, old_value, new_value, changed_by, changed_at)
SELECT 'marking_pass', 'answer ' || p.answer_id, 'awarded_total', NULL, to_jsonb(round(p.points, 2)),
       coalesce(split_part(i.email::text, '@', 1), 'portal_service'), p.marked_at
FROM perf_reg pr JOIN attempt a USING (registration_id) JOIN answer x USING (attempt_id)
JOIN marking_pass p USING (answer_id)
LEFT JOIN instructor i ON i.instructor_id = p.marker_id;

INSERT INTO audit_log (table_name, record_key, column_name, old_value, new_value, changed_by, changed_at)
SELECT 'registration', 'registration ' || g.registration_id, 'final_score', NULL, to_jsonb(g.final_score),
       'registrar_office', g.graded_at
FROM registration g JOIN perf_reg pr USING (registration_id);

-- ---------------------------------------------------------------------
-- triggers back on, statistics, volume check
-- ---------------------------------------------------------------------
ALTER TABLE student            ENABLE TRIGGER USER;
ALTER TABLE enrolment          ENABLE TRIGGER USER;
ALTER TABLE exam_session       ENABLE TRIGGER USER;
ALTER TABLE proctor_assignment ENABLE TRIGGER USER;
ALTER TABLE seat_movement      ENABLE TRIGGER USER;
ALTER TABLE registration       ENABLE TRIGGER USER;
ALTER TABLE attempt            ENABLE TRIGGER USER;
ALTER TABLE answer             ENABLE TRIGGER USER;
ALTER TABLE marking_pass       ENABLE TRIGGER USER;
ALTER TABLE audit_log          ENABLE TRIGGER USER;

DO $$
DECLARE
  n bigint;
BEGIN
  SELECT count(*) INTO n FROM answer x JOIN attempt a USING (attempt_id)
  JOIN registration g USING (registration_id) JOIN perf_reg USING (registration_id);
  IF n < 300000 THEN
    RAISE EXCEPTION 'only % performance answers; at least 300,000 are required', n;
  END IF;
  RAISE NOTICE 'performance data: % students, % sessions, % registrations, % extra answers',
    (SELECT count(*) FROM perf_student), (SELECT count(*) FROM perf_session), (SELECT count(*) FROM perf_reg), n;
END $$;

COMMIT;

-- statistics for the planner, and the visibility map for index-only scans
VACUUM ANALYZE;
