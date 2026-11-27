-- =====================================================================
-- CMPE351 Project 03 - M1 - Part B2
-- Lossless-join check for the legacy_results decomposition.
--
-- * Uses TEMP tables only: nothing is created in schema "exam".
-- * Run:  psql -d <db> -v ON_ERROR_STOP=1 -f sql/b2_lossless_check.sql
-- * The "Expected" comments are what the design predicts; paste the
--   output you actually get into docs/normalization.md (section B2.8).
-- =====================================================================

SET client_min_messages = warning;
-- Run with a fresh psql connection, as shown above. Temporary tables disappear
-- at disconnect, so no DROP statement (and no risk to permanent tables) is needed.

-- ---------------------------------------------------------------------
-- 0. Sample legacy export (13 rows; two students have two e-mails)
-- ---------------------------------------------------------------------
CREATE TEMP TABLE legacy_results (
  exam_code      text NOT NULL,
  exam_date      date NOT NULL,
  course_code    text NOT NULL,
  course_title   text NOT NULL,
  student_no     text NOT NULL,
  student_name   text NOT NULL,
  student_emails text NOT NULL,          -- multi-valued: violates 1NF
  room_code      text NOT NULL,
  room_building  text NOT NULL,
  question_code  text NOT NULL,
  question_topic text NOT NULL,
  bank_points    numeric(5,2) NOT NULL,
  exam_points    numeric(5,2) NOT NULL,
  awarded_points numeric(5,2) NOT NULL
);

INSERT INTO legacy_results VALUES
-- FA-MID-2026: Financial Accounting midterm, three questions
('FA-MID-2026','2026-04-14','ACC101','Financial Accounting','2026001','Ayşe Kaya',
 'ayse.kaya@pusula.example, ayse.k@mail.example','KDK-A101','Kadıköy A Block','Q-ACC-001','Balance Sheet',5,5,5),
('FA-MID-2026','2026-04-14','ACC101','Financial Accounting','2026001','Ayşe Kaya',
 'ayse.kaya@pusula.example, ayse.k@mail.example','KDK-A101','Kadıköy A Block','Q-ACC-002','Journal Entries',10,10,7),
('FA-MID-2026','2026-04-14','ACC101','Financial Accounting','2026001','Ayşe Kaya',
 'ayse.kaya@pusula.example, ayse.k@mail.example','KDK-A101','Kadıköy A Block','Q-GEN-001','Workplace Communication',4,5,4),
('FA-MID-2026','2026-04-14','ACC101','Financial Accounting','2026002','Mehmet Demir',
 'mehmet.demir@pusula.example','KDK-A101','Kadıköy A Block','Q-ACC-001','Balance Sheet',5,5,0),
('FA-MID-2026','2026-04-14','ACC101','Financial Accounting','2026002','Mehmet Demir',
 'mehmet.demir@pusula.example','KDK-A101','Kadıköy A Block','Q-ACC-002','Journal Entries',10,10,10),
('FA-MID-2026','2026-04-14','ACC101','Financial Accounting','2026002','Mehmet Demir',
 'mehmet.demir@pusula.example','KDK-A101','Kadıköy A Block','Q-GEN-001','Workplace Communication',4,5,5),
('FA-MID-2026','2026-04-14','ACC101','Financial Accounting','2026003','Zeynep Aydın',
 'zeynep.aydin@pusula.example, z.aydin@mail.example','KDK-B204','Kadıköy B Block','Q-ACC-001','Balance Sheet',5,5,5),
('FA-MID-2026','2026-04-14','ACC101','Financial Accounting','2026003','Zeynep Aydın',
 'zeynep.aydin@pusula.example, z.aydin@mail.example','KDK-B204','Kadıköy B Block','Q-ACC-002','Journal Entries',10,10,8.5),
('FA-MID-2026','2026-04-14','ACC101','Financial Accounting','2026003','Zeynep Aydın',
 'zeynep.aydin@pusula.example, z.aydin@mail.example','KDK-B204','Kadıköy B Block','Q-GEN-001','Workplace Communication',4,5,3),
-- WP-FIN-2026: Web Programming final; Q-GEN-001 reused with different exam points
('WP-FIN-2026','2026-06-10','WEB201','Web Programming','2026001','Ayşe Kaya',
 'ayse.kaya@pusula.example, ayse.k@mail.example','CNK-C12','Çankaya C Block','Q-WEB-001','HTTP Basics',5,6,6),
('WP-FIN-2026','2026-06-10','WEB201','Web Programming','2026001','Ayşe Kaya',
 'ayse.kaya@pusula.example, ayse.k@mail.example','CNK-C12','Çankaya C Block','Q-GEN-001','Workplace Communication',4,3,3),
('WP-FIN-2026','2026-06-10','WEB201','Web Programming','2026003','Zeynep Aydın',
 'zeynep.aydin@pusula.example, z.aydin@mail.example','KDK-A101','Kadıköy A Block','Q-WEB-001','HTTP Basics',5,6,2),
('WP-FIN-2026','2026-06-10','WEB201','Web Programming','2026003','Zeynep Aydın',
 'zeynep.aydin@pusula.example, z.aydin@mail.example','KDK-A101','Kadıköy A Block','Q-GEN-001','Workplace Communication',4,3,1.5);

-- Every column is NOT NULL: the FD checks below use count(DISTINCT ...),
-- which ignores NULLs, so NULLs would make an FD violation invisible.

-- ---------------------------------------------------------------------
-- 1. Do the given FDs actually hold on this data?
--    Expected: 0 rows. Any row = an FD is violated by the data, and the
--    decomposition below would NOT be lossless for that data.
-- ---------------------------------------------------------------------
SELECT 'exam_code -> exam_date, course_code' AS violated_fd, exam_code AS lhs
FROM legacy_results GROUP BY exam_code HAVING count(DISTINCT (exam_date, course_code)) > 1
UNION ALL
SELECT 'course_code -> course_title', course_code
FROM legacy_results GROUP BY course_code HAVING count(DISTINCT course_title) > 1
UNION ALL
SELECT 'student_no -> student_name, student_emails', student_no
FROM legacy_results GROUP BY student_no HAVING count(DISTINCT (student_name, student_emails)) > 1
UNION ALL
SELECT 'exam_code, student_no -> room_code', exam_code || '/' || student_no
FROM legacy_results GROUP BY exam_code, student_no HAVING count(DISTINCT room_code) > 1
UNION ALL
SELECT 'room_code -> room_building', room_code
FROM legacy_results GROUP BY room_code HAVING count(DISTINCT room_building) > 1
UNION ALL
SELECT 'question_code -> question_topic, bank_points', question_code
FROM legacy_results GROUP BY question_code HAVING count(DISTINCT (question_topic, bank_points)) > 1
UNION ALL
SELECT 'exam_code, question_code -> exam_points', exam_code || '/' || question_code
FROM legacy_results GROUP BY exam_code, question_code HAVING count(DISTINCT exam_points) > 1
UNION ALL
SELECT 'exam_code, student_no, question_code -> awarded_points', exam_code || '/' || student_no || '/' || question_code
FROM legacy_results GROUP BY exam_code, student_no, question_code HAVING count(DISTINCT awarded_points) > 1;

-- ---------------------------------------------------------------------
-- 2. 1NF step: move the multi-valued attribute out (no row multiplication)
-- ---------------------------------------------------------------------
CREATE TEMP TABLE r_1nf AS
SELECT exam_code, exam_date, course_code, course_title, student_no, student_name,
       room_code, room_building, question_code, question_topic,
       bank_points, exam_points, awarded_points
FROM legacy_results;

CREATE TEMP TABLE b_student_email AS
SELECT DISTINCT l.student_no, e.email_pos::int AS email_pos, trim(e.email) AS email
FROM legacy_results l
CROSS JOIN LATERAL unnest(string_to_array(l.student_emails, ',')) WITH ORDINALITY AS e(email, email_pos);
ALTER TABLE b_student_email ALTER COLUMN email SET NOT NULL;
ALTER TABLE b_student_email ADD PRIMARY KEY (student_no, email_pos);
ALTER TABLE b_student_email ADD UNIQUE (student_no, email);

-- Row counts. Expected: legacy = 13, r_1nf = 13, student_email rows = 5,
-- and the rejected "flatten in place" alternative = 23 (13 + 5 + 5 extra rows).
SELECT (SELECT count(*) FROM legacy_results)  AS legacy_rows,
       (SELECT count(*) FROM r_1nf)           AS r_1nf_rows,
       (SELECT count(*) FROM b_student_email) AS student_email_rows,
       (SELECT count(*) FROM legacy_results l
          CROSS JOIN LATERAL unnest(string_to_array(l.student_emails, ','))) AS flattened_in_place_rows;

-- ---------------------------------------------------------------------
-- 3. Final BCNF relations (projections of r_1nf).
--    ADD PRIMARY KEY fails if the claimed key is not unique in the data.
-- ---------------------------------------------------------------------
CREATE TEMP TABLE b_exam          AS SELECT DISTINCT exam_code, exam_date, course_code FROM r_1nf;
CREATE TEMP TABLE b_course        AS SELECT DISTINCT course_code, course_title FROM r_1nf;
CREATE TEMP TABLE b_student       AS SELECT DISTINCT student_no, student_name FROM r_1nf;
CREATE TEMP TABLE b_room          AS SELECT DISTINCT room_code, room_building FROM r_1nf;
CREATE TEMP TABLE b_question      AS SELECT DISTINCT question_code, question_topic, bank_points FROM r_1nf;
CREATE TEMP TABLE b_exam_seating  AS SELECT DISTINCT exam_code, student_no, room_code FROM r_1nf;
CREATE TEMP TABLE b_exam_question AS SELECT DISTINCT exam_code, question_code, exam_points FROM r_1nf;
CREATE TEMP TABLE b_result        AS SELECT DISTINCT exam_code, student_no, question_code, awarded_points FROM r_1nf;

ALTER TABLE b_exam          ADD PRIMARY KEY (exam_code);
ALTER TABLE b_course        ADD PRIMARY KEY (course_code);
ALTER TABLE b_student       ADD PRIMARY KEY (student_no);
ALTER TABLE b_room          ADD PRIMARY KEY (room_code);
ALTER TABLE b_question      ADD PRIMARY KEY (question_code);
ALTER TABLE b_exam_seating  ADD PRIMARY KEY (exam_code, student_no);
ALTER TABLE b_exam_question ADD PRIMARY KEY (exam_code, question_code);
ALTER TABLE b_result        ADD PRIMARY KEY (exam_code, student_no, question_code);

-- ---------------------------------------------------------------------
-- 4. Reconstruct r_1nf by joining on the common attributes
-- ---------------------------------------------------------------------
CREATE TEMP VIEW reconstructed AS
SELECT exam_code, exam_date, course_code, course_title, student_no, student_name,
       room_code, room_building, question_code, question_topic,
       bank_points, exam_points, awarded_points
FROM b_result
JOIN b_exam_seating  USING (exam_code, student_no)
JOIN b_exam_question USING (exam_code, question_code)
JOIN b_exam          USING (exam_code)
JOIN b_course        USING (course_code)
JOIN b_student       USING (student_no)
JOIN b_room          USING (room_code)
JOIN b_question      USING (question_code);

-- ---------------------------------------------------------------------
-- 5. EXCEPT ALL in both directions (multiset difference).
--    Expected: both counts = 0, and row counts equal (13 = 13).
-- ---------------------------------------------------------------------
SELECT 'r_1nf EXCEPT ALL reconstructed' AS direction, count(*) AS rows_left
FROM (SELECT * FROM r_1nf EXCEPT ALL SELECT * FROM reconstructed) d
UNION ALL
SELECT 'reconstructed EXCEPT ALL r_1nf', count(*)
FROM (SELECT * FROM reconstructed EXCEPT ALL SELECT * FROM r_1nf) d
UNION ALL
SELECT 'row count r_1nf', count(*) FROM r_1nf
UNION ALL
SELECT 'row count reconstructed', count(*) FROM reconstructed;

-- ---------------------------------------------------------------------
-- 6. Full round trip back to the ORIGINAL (non-1NF) export, e-mails included.
--    The e-mail list is rebuilt with string_agg ... ORDER BY email_pos.
--    Assumes the legacy separator is exactly ', '.
--    Expected: both counts = 0.
-- ---------------------------------------------------------------------
CREATE TEMP VIEW reconstructed_original AS
WITH emails AS (
  SELECT student_no, string_agg(email, ', ' ORDER BY email_pos) AS student_emails
  FROM b_student_email GROUP BY student_no
)
SELECT r.exam_code, r.exam_date, r.course_code, r.course_title, r.student_no, r.student_name,
       e.student_emails, r.room_code, r.room_building, r.question_code, r.question_topic,
       r.bank_points, r.exam_points, r.awarded_points
FROM reconstructed r JOIN emails e USING (student_no);

SELECT 'legacy EXCEPT ALL reconstructed_original' AS direction, count(*) AS rows_left
FROM (SELECT * FROM legacy_results EXCEPT ALL SELECT * FROM reconstructed_original) d
UNION ALL
SELECT 'reconstructed_original EXCEPT ALL legacy', count(*)
FROM (SELECT * FROM reconstructed_original EXCEPT ALL SELECT * FROM legacy_results) d;

-- ---------------------------------------------------------------------
-- 7. Pitfalls the check must catch
-- 7a. Joining the UN-aggregated e-mail table multiplies rows.
--     Expected: 23 joined rows vs 13 original rows.
-- ---------------------------------------------------------------------
SELECT (SELECT count(*) FROM reconstructed JOIN b_student_email USING (student_no)) AS joined_with_email_rows,
       (SELECT count(*) FROM legacy_results) AS legacy_rows;

-- 7b. Why EXCEPT ALL and not EXCEPT: one duplicated row is invisible to
--     EXCEPT but visible to EXCEPT ALL.  Expected: except = 0, except_all = 1.
SELECT
  (SELECT count(*) FROM (SELECT * FROM r_1nf UNION ALL (SELECT * FROM r_1nf LIMIT 1)
                         EXCEPT SELECT * FROM reconstructed) d) AS except_rows,
  (SELECT count(*) FROM ((SELECT * FROM r_1nf UNION ALL (SELECT * FROM r_1nf LIMIT 1))
                         EXCEPT ALL SELECT * FROM reconstructed) d) AS except_all_rows;

-- ---------------------------------------------------------------------
-- 8. Assertions: turn the checks above into a pass/fail exit code.
--    A failed assertion raises an exception, so psql stops with
--    ON_ERROR_STOP=1 and exits non-zero (visible through pipefail).
--    Expected: one NOTICE "B2 lossless check: all assertions passed".
-- ---------------------------------------------------------------------
SET client_min_messages = notice;
DO $$
DECLARE n bigint;
BEGIN
  SELECT count(*) INTO n FROM (SELECT * FROM r_1nf EXCEPT ALL SELECT * FROM reconstructed) d;
  IF n <> 0 THEN RAISE EXCEPTION 'r_1nf EXCEPT ALL reconstructed: % rows', n; END IF;
  SELECT count(*) INTO n FROM (SELECT * FROM reconstructed EXCEPT ALL SELECT * FROM r_1nf) d;
  IF n <> 0 THEN RAISE EXCEPTION 'reconstructed EXCEPT ALL r_1nf: % rows', n; END IF;
  SELECT count(*) INTO n FROM (SELECT * FROM legacy_results EXCEPT ALL SELECT * FROM reconstructed_original) d;
  IF n <> 0 THEN RAISE EXCEPTION 'legacy EXCEPT ALL reconstructed_original: % rows', n; END IF;
  SELECT count(*) INTO n FROM (SELECT * FROM reconstructed_original EXCEPT ALL SELECT * FROM legacy_results) d;
  IF n <> 0 THEN RAISE EXCEPTION 'reconstructed_original EXCEPT ALL legacy: % rows', n; END IF;
  IF (SELECT count(*) FROM r_1nf) <> (SELECT count(*) FROM legacy_results) THEN
    RAISE EXCEPTION '1NF step changed the row count';
  END IF;
  RAISE NOTICE 'B2 lossless check: all assertions passed';
END $$;
