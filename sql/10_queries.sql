-- =====================================================================
-- CMPE351 Project 03 - S2 Quiz & Exam Platform (Pusula Academy)
-- 10_queries.sql : the 20 queries of the S2 catalog (Part E)
--
-- Each query is a single SELECT (CTEs allowed). Queries 3 and 15 ask for
-- two forms, given as 3a/3b and 15a/15b. The comment above each query
-- states the business question and the expected number of rows on the
-- sample data of sql/06_seed.sql; tests/query_counts.sh checks them.
--
-- Definitions used below
--   * marked answer: an answer with at least one marking pass; its awarded
--     points are the sum of its passes (A15), its possible points are the
--     exam question's points (BR4).
--   * success rate of a question version = total awarded points / total
--     possible points over its marked answers (S2 story).
--   * an exam is "held" in a period when one of its sessions starts in it;
--     a 2026 exam is an exam with a session that starts in 2026.
--   * months and quarters are calendar periods in Europe/Istanbul time, so
--     the result does not depend on the TimeZone setting of the session.
--   * "upcoming" = a SCHEDULED session of a PUBLISHED exam that starts after
--     now() (the same rule as v_upcoming_sessions). Queries 9 and 12
--     therefore depend on the date they run; their row counts hold until the
--     first January 2027 session starts (11 Jan 2027 09:30).
--
-- Run: psql -X -d <db> -f sql/10_queries.sql
-- =====================================================================

SET search_path = exam;

-- ---------------------------------------------------------------------
-- Q1. Every exam with its number of questions, its total points and its
--     expected score: sum over its questions of (points x success rate of
--     the question version in all earlier marked answers).
--     "Earlier" is as of the exam's reference time: its first session's
--     start, or its creation time for a DRAFT exam without sessions. Only
--     marking passes made before that time count (a later pass, e.g. after
--     an appeal, was not known yet), and an answer counts as marked when it
--     had at least one such pass.
--     A version without earlier marked answers has no success rate and adds
--     nothing; questions_with_history shows how many questions had one.
--     expected_score is NULL when no question has a history: "unknown" is
--     not the same as an expected score of 0. An exam without questions
--     (possible while it is DRAFT) is listed with questions = 0.
-- Expected rows: 42
-- ---------------------------------------------------------------------
WITH answered AS (
  SELECT x.answer_id, eq.question_id, eq.version_no, eq.points
  FROM answer x
  JOIN attempt a          USING (attempt_id)
  JOIN registration g     USING (registration_id)
  JOIN exam_session s     USING (session_id)
  JOIN exam_question eq   ON eq.exam_id = s.exam_id AND eq.position = x.position
), reference_time AS (
  SELECT e.exam_id, coalesce(min(s.starts_at), e.created_at) AS t
  FROM exam e LEFT JOIN exam_session s USING (exam_id)
  GROUP BY e.exam_id
)
SELECT e.exam_code,
       e.exam_type,
       e.status,
       count(eq.position)                AS questions,
       e.total_points,
       round(sum(eq.points * h.rate), 2) AS expected_score,
       count(h.rate)                     AS questions_with_history
FROM exam e
JOIN reference_time rt       USING (exam_id)
LEFT JOIN exam_question eq   USING (exam_id)      -- a DRAFT exam may have no questions yet
LEFT JOIN LATERAL (
  SELECT sum(m.awarded) / sum(m.points) AS rate
  FROM (SELECT ad.points, sum(p.points) AS awarded       -- per answer: passes made before t
        FROM answered ad
        JOIN marking_pass p ON p.answer_id = ad.answer_id AND p.marked_at < rt.t
        WHERE ad.question_id = eq.question_id AND ad.version_no = eq.version_no
        GROUP BY ad.answer_id, ad.points) m
) h ON true
GROUP BY e.exam_id, e.exam_code, e.exam_type, e.status, e.total_points
ORDER BY e.exam_id;

-- ---------------------------------------------------------------------
-- Q2. Question versions whose success rate in a 2026 exam is below 30 %,
--     with the exam and the author's name and e-mail.
-- Expected rows: 10
-- ---------------------------------------------------------------------
WITH marked AS (
  SELECT s.exam_id, eq.question_id, eq.version_no, eq.points, sum(p.points) AS awarded
  FROM answer x
  JOIN attempt a          USING (attempt_id)
  JOIN registration g     USING (registration_id)
  JOIN exam_session s     USING (session_id)
  JOIN exam_question eq   ON eq.exam_id = s.exam_id AND eq.position = x.position
  JOIN marking_pass p     ON p.answer_id = x.answer_id
  WHERE s.starts_at >= '2026-01-01 00:00+03' AND s.starts_at < '2027-01-01 00:00+03'
  GROUP BY x.answer_id, s.exam_id, eq.question_id, eq.version_no, eq.points
)
SELECT e.exam_code,
       q.question_code,
       m.version_no,
       count(*)                                          AS marked_answers,
       round(100 * sum(m.awarded) / sum(m.points), 1)    AS success_rate_pct,
       au.first_name || ' ' || au.last_name              AS author,
       au.email                                          AS author_email
FROM marked m
JOIN exam e        USING (exam_id)
JOIN question q    USING (question_id)
JOIN instructor au ON au.instructor_id = q.author_id
GROUP BY e.exam_code, q.question_code, m.version_no, au.first_name, au.last_name, au.email
HAVING sum(m.awarded) / sum(m.points) < 0.30
ORDER BY success_rate_pct, e.exam_code, q.question_code;

-- ---------------------------------------------------------------------
-- Q3a. Students who have never registered for an exam session
--      (LEFT JOIN ... IS NULL).
-- Expected rows: 8
-- ---------------------------------------------------------------------
SELECT st.student_no, st.first_name, st.last_name, st.home_city
FROM student st
LEFT JOIN registration g ON g.student_id = st.student_id
WHERE g.registration_id IS NULL
ORDER BY st.student_no;

-- ---------------------------------------------------------------------
-- Q3b. The same with NOT EXISTS.
-- Expected rows: 8
-- ---------------------------------------------------------------------
SELECT st.student_no, st.first_name, st.last_name, st.home_city
FROM student st
WHERE NOT EXISTS (SELECT 1 FROM registration g WHERE g.student_id = st.student_id)
ORDER BY st.student_no;

-- ---------------------------------------------------------------------
-- Q4. Graded attempts per month of 2026 (month of grading), with the
--     average score as a percentage of the exam's total points and the
--     pass rate (final_score >= pass_mark, A17).
-- Expected rows: 6
-- ---------------------------------------------------------------------
SELECT to_char(date_trunc('month', g.graded_at AT TIME ZONE 'Europe/Istanbul'), 'YYYY-MM') AS month,
       count(*)                                                                  AS graded_attempts,
       round(avg(100 * g.final_score / e.total_points), 1)                       AS avg_score_pct,
       round(100.0 * count(*) FILTER (WHERE g.final_score >= e.pass_mark) / count(*), 1) AS pass_rate_pct
FROM registration g
JOIN attempt a      USING (registration_id)
JOIN exam_session s USING (session_id)
JOIN exam e         USING (exam_id)
WHERE g.status = 'GRADED'
  AND g.graded_at >= '2026-01-01 00:00+03' AND g.graded_at < '2027-01-01 00:00+03'
GROUP BY 1
ORDER BY 1;

-- ---------------------------------------------------------------------
-- Q5. The top 3 students by average score percentage in each course
--     (window function). The rank uses the exact average; it is rounded
--     only for display. Students with exactly the same average share a
--     rank, so a course could show more than three students.
-- Expected rows: 48
-- ---------------------------------------------------------------------
WITH per_student AS (
  SELECT co.course_code, g.student_id,
         avg(100 * g.final_score / e.total_points) AS avg_score_pct,
         count(*) AS graded_exams
  FROM registration g
  JOIN exam_session s USING (session_id)
  JOIN exam e         USING (exam_id)
  JOIN course co      USING (course_id)
  WHERE g.status = 'GRADED'
  GROUP BY co.course_code, g.student_id
), ranked AS (
  SELECT ps.*, rank() OVER (PARTITION BY ps.course_code ORDER BY ps.avg_score_pct DESC) AS course_rank
  FROM per_student ps
)
SELECT r.course_code, r.course_rank, st.student_no, st.first_name || ' ' || st.last_name AS student,
       round(r.avg_score_pct, 1) AS avg_score_pct, r.graded_exams
FROM ranked r
JOIN student st USING (student_id)
WHERE r.course_rank <= 3
ORDER BY r.course_code, r.course_rank, st.student_no;

-- ---------------------------------------------------------------------
-- Q6. Instructors who made more marking passes than the average of all
--     markers (automatic passes have no marker and are not counted).
-- Expected rows: 11
-- ---------------------------------------------------------------------
SELECT i.instructor_id, i.first_name || ' ' || i.last_name AS marker, d.name AS department,
       count(*) AS marking_passes
FROM marking_pass p
JOIN instructor i ON i.instructor_id = p.marker_id
JOIN department d USING (department_id)
GROUP BY i.instructor_id, i.first_name, i.last_name, d.name
HAVING count(*) > (SELECT avg(per_marker.n)
                   FROM (SELECT count(*) AS n FROM marking_pass
                         WHERE marker_id IS NOT NULL GROUP BY marker_id) per_marker)
ORDER BY marking_passes DESC, i.instructor_id;

-- ---------------------------------------------------------------------
-- Q7. Active questions not used in any exam held in the last 90 days of
--     the data (the 90 days up to the start of the last FINALIZED session).
-- Expected rows: 175
-- ---------------------------------------------------------------------
WITH last_day AS (
  SELECT max(starts_at) AS t FROM exam_session WHERE status = 'FINALIZED'
)
SELECT q.question_code, t.topic_code, q.question_type, q.difficulty
FROM question q
JOIN topic t USING (topic_id)
WHERE q.status = 'ACTIVE'
  AND NOT EXISTS (
    SELECT 1
    FROM exam_question eq
    JOIN exam_session s ON s.exam_id = eq.exam_id
    CROSS JOIN last_day
    WHERE eq.question_id = q.question_id
      AND s.status = 'FINALIZED'
      AND s.starts_at > last_day.t - interval '90 days')
ORDER BY q.question_code;

-- ---------------------------------------------------------------------
-- Q8. Exams whose stored total points differ from the sum of their exam
--     questions' points (BR9 consistency check).
-- Expected rows: 0
-- ---------------------------------------------------------------------
SELECT e.exam_code, e.total_points, coalesce(sum(eq.points), 0) AS sum_of_questions
FROM exam e
LEFT JOIN exam_question eq USING (exam_id)
GROUP BY e.exam_id, e.exam_code, e.total_points
HAVING e.total_points <> coalesce(sum(eq.points), 0)
ORDER BY e.exam_code;

-- ---------------------------------------------------------------------
-- Q9. For every upcoming exam: students with an ACTIVE enrolment in its
--     course who have no active registration for it yet, against the free
--     seats of all its upcoming sessions together; only exams with a seat
--     shortage.
-- Expected rows: 1
-- ---------------------------------------------------------------------
WITH upcoming AS (
  SELECT e.exam_id, e.exam_code, e.course_id, sum(s.free_seats) AS free_seats, count(*) AS sessions
  FROM exam e
  JOIN exam_session s USING (exam_id)
  WHERE e.status = 'PUBLISHED' AND s.status = 'SCHEDULED' AND s.starts_at > now()
  GROUP BY e.exam_id, e.exam_code, e.course_id
)
SELECT u.exam_code, u.sessions, w.not_registered, u.free_seats, w.not_registered - u.free_seats AS shortage
FROM upcoming u
CROSS JOIN LATERAL (
  SELECT count(*) AS not_registered
  FROM enrolment en
  WHERE en.course_id = u.course_id
    AND en.status = 'ACTIVE'
    AND NOT EXISTS (SELECT 1
                    FROM registration g
                    JOIN exam_session s2 USING (session_id)
                    WHERE g.student_id = en.student_id
                      AND s2.exam_id = u.exam_id
                      AND g.status IN ('REGISTERED', 'CHECKED_IN', 'SUBMITTED', 'GRADED'))
) w
WHERE w.not_registered > u.free_seats
ORDER BY shortage DESC, u.exam_code;

-- ---------------------------------------------------------------------
-- Q10. For each question with two or more versions, the version with the
--      highest success rate and the difference to the success rate of the
--      current (latest) version, in percentage points. Questions none of
--      whose versions has a marked answer are not listed.
-- Expected rows: 36
-- ---------------------------------------------------------------------
WITH marked AS (
  SELECT eq.question_id, eq.version_no, eq.points, sum(p.points) AS awarded
  FROM answer x
  JOIN attempt a          USING (attempt_id)
  JOIN registration g     USING (registration_id)
  JOIN exam_session s     USING (session_id)
  JOIN exam_question eq   ON eq.exam_id = s.exam_id AND eq.position = x.position
  JOIN marking_pass p     ON p.answer_id = x.answer_id
  GROUP BY x.answer_id, eq.question_id, eq.version_no, eq.points
), rate AS (
  SELECT question_id, version_no, sum(awarded) / sum(points) AS rate, count(*) AS marked_answers
  FROM marked GROUP BY question_id, version_no
), multi AS (
  SELECT question_id, max(version_no) AS current_version
  FROM question_version GROUP BY question_id HAVING count(*) >= 2
), best AS (
  SELECT r.*, row_number() OVER (PARTITION BY r.question_id ORDER BY r.rate DESC, r.version_no DESC) AS rn
  FROM rate r JOIN multi USING (question_id)
)
SELECT q.question_code,
       b.version_no                          AS best_version,
       round(100 * b.rate, 1)                AS best_rate_pct,
       m.current_version,
       round(100 * c.rate, 1)                AS current_rate_pct,
       round(100 * (b.rate - c.rate), 1)     AS difference_pct_points
FROM multi m
JOIN question q  USING (question_id)
JOIN best b      ON b.question_id = m.question_id AND b.rn = 1
LEFT JOIN rate c ON c.question_id = m.question_id AND c.version_no = m.current_version
ORDER BY difference_pct_points DESC NULLS LAST, q.question_code;

-- ---------------------------------------------------------------------
-- Q11. Instructors with their coordinator's name and their department's
--      headcount (self-join on instructor; heads have no coordinator).
-- Expected rows: 30
-- ---------------------------------------------------------------------
SELECT d.name                                    AS department,
       i.first_name || ' ' || i.last_name        AS instructor,
       c.first_name || ' ' || c.last_name        AS coordinator,
       count(*) OVER (PARTITION BY i.department_id) AS department_headcount
FROM instructor i
LEFT JOIN instructor c ON c.instructor_id = i.coordinator_id
JOIN department d      ON d.department_id = i.department_id
ORDER BY d.name, c.instructor_id NULLS FIRST, i.last_name;

-- ---------------------------------------------------------------------
-- Q12. Upcoming sessions whose registered students are above 80 % of
--      their capacity (active registrations).
-- Expected rows: 3
-- ---------------------------------------------------------------------
SELECT e.exam_code, r.room_code, s.starts_at, s.capacity, count(g.registration_id) AS registered,
       round(100.0 * count(g.registration_id) / s.capacity, 1) AS occupancy_pct
FROM exam_session s
JOIN exam e  USING (exam_id)
JOIN room r  USING (room_id)
LEFT JOIN registration g ON g.session_id = s.session_id
                        AND g.status IN ('REGISTERED', 'CHECKED_IN', 'SUBMITTED', 'GRADED')
WHERE e.status = 'PUBLISHED' AND s.status = 'SCHEDULED' AND s.starts_at > now()
GROUP BY s.session_id, e.exam_code, r.room_code, s.starts_at, s.capacity
HAVING count(g.registration_id) > 0.8 * s.capacity
ORDER BY occupancy_pct DESC, s.starts_at, r.room_code;

-- ---------------------------------------------------------------------
-- Q13. Average days from appeal to decision per department (of the
--      exam's course) per quarter (of the appeal). Pending appeals have
--      no decision yet and are left out.
-- Expected rows: 12
-- ---------------------------------------------------------------------
SELECT d.name                                                                   AS department,
       to_char(ap.submitted_at AT TIME ZONE 'Europe/Istanbul', 'YYYY-"Q"Q')      AS quarter,
       count(*)                                                                 AS decided_appeals,
       round(avg(extract(epoch FROM ap.decided_at - ap.submitted_at) / 86400)::numeric, 1) AS avg_days_to_decision
FROM appeal ap
JOIN answer x       USING (answer_id)
JOIN attempt a      USING (attempt_id)
JOIN registration g USING (registration_id)
JOIN exam_session s USING (session_id)
JOIN exam e         USING (exam_id)
JOIN course co      USING (course_id)
JOIN department d   ON d.department_id = co.department_id
WHERE ap.decided_at IS NOT NULL
GROUP BY d.name, 2
ORDER BY d.name, 2;

-- ---------------------------------------------------------------------
-- Q14. Students who have sat all exams of a given course (here ENG101):
--      relational division with NOT EXISTS ... NOT EXISTS. "Sat" = has an
--      attempt; "all exams" = the course's exams that have been held
--      (status CLOSED: midterm, final and certificate exam).
-- Expected rows: 14
-- ---------------------------------------------------------------------
SELECT st.student_no, st.first_name || ' ' || st.last_name AS student
FROM student st
WHERE NOT EXISTS (
  SELECT 1
  FROM exam e
  JOIN course co USING (course_id)
  WHERE co.course_code = 'ENG101'
    AND e.status = 'CLOSED'
    AND NOT EXISTS (
      SELECT 1
      FROM registration g
      JOIN exam_session s USING (session_id)
      JOIN attempt a      USING (registration_id)
      WHERE g.student_id = st.student_id
        AND s.exam_id = e.exam_id))
ORDER BY st.student_no;

-- ---------------------------------------------------------------------
-- Q15a. Topics that have active questions but appear in no 2026 exam
--       (EXCEPT).
-- Expected rows: 3
-- ---------------------------------------------------------------------
SELECT t.topic_code, t.name
FROM topic t JOIN question q USING (topic_id)
WHERE q.status = 'ACTIVE'
EXCEPT
SELECT t.topic_code, t.name
FROM topic t
JOIN question q       USING (topic_id)
JOIN exam_question eq USING (question_id)
JOIN exam_session s   ON s.exam_id = eq.exam_id
WHERE s.starts_at >= '2026-01-01 00:00+03' AND s.starts_at < '2027-01-01 00:00+03'
ORDER BY 1;

-- ---------------------------------------------------------------------
-- Q15b. Topics that have active questions and appear in a 2026 exam
--       (INTERSECT).
-- Expected rows: 30
-- ---------------------------------------------------------------------
SELECT t.topic_code, t.name
FROM topic t JOIN question q USING (topic_id)
WHERE q.status = 'ACTIVE'
INTERSECT
SELECT t.topic_code, t.name
FROM topic t
JOIN question q       USING (topic_id)
JOIN exam_question eq USING (question_id)
JOIN exam_session s   ON s.exam_id = eq.exam_id
WHERE s.starts_at >= '2026-01-01 00:00+03' AND s.starts_at < '2027-01-01 00:00+03'
ORDER BY 1;

-- ---------------------------------------------------------------------
-- Q16. Fee revenue in 2026 (payments received in 2026) per department and
--      course, with department subtotals and a grand total row (ROLLUP).
-- Expected rows: 16
-- ---------------------------------------------------------------------
SELECT CASE WHEN grouping(d.name) = 1 THEN 'All departments' ELSE d.name END            AS department,
       CASE WHEN grouping(d.name) = 1 THEN 'Grand total'
            WHEN grouping(co.course_code) = 1 THEN 'Department subtotal'
            ELSE co.course_code END                                                     AS course,
       count(*)                                                                         AS payments,
       sum(p.amount)                                                                    AS revenue
FROM payment p
JOIN registration g USING (registration_id)
JOIN exam_session s USING (session_id)
JOIN exam e         USING (exam_id)
JOIN course co      USING (course_id)
JOIN department d   ON d.department_id = co.department_id
WHERE p.paid_at >= '2026-01-01 00:00+03' AND p.paid_at < '2027-01-01 00:00+03'
GROUP BY ROLLUP (d.name, co.course_code)
ORDER BY grouping(d.name), d.name, grouping(co.course_code), co.course_code;

-- ---------------------------------------------------------------------
-- Q17. Percentage of appeals decided within 7 days, per month of the
--      appeal (pending appeals count as not decided within 7 days).
-- Expected rows: 5
-- ---------------------------------------------------------------------
SELECT to_char(date_trunc('month', ap.submitted_at AT TIME ZONE 'Europe/Istanbul'), 'YYYY-MM') AS month,
       count(*)                                                                                AS appeals,
       count(*) FILTER (WHERE ap.decided_at <= ap.submitted_at + interval '7 days')            AS decided_within_7_days,
       round(100.0 * count(*) FILTER (WHERE ap.decided_at <= ap.submitted_at + interval '7 days') / count(*), 1) AS pct_within_7_days
FROM appeal ap
GROUP BY 1
ORDER BY 1;

-- ---------------------------------------------------------------------
-- Q18. ABC classification of all questions by their number of answers in
--      2026 exams: A = the questions that together make up the top 80 % of
--      all answers, B = the next 15 %, C = the rest (also the questions with
--      no answers). Classified by the cumulative share including the row.
-- Expected rows: 279
-- ---------------------------------------------------------------------
WITH counts AS (
  SELECT q.question_id, q.question_code,
         count(x.answer_id) AS answers
  FROM question q
  LEFT JOIN exam_question eq ON eq.question_id = q.question_id
  LEFT JOIN exam_session s   ON s.exam_id = eq.exam_id
                            AND s.starts_at >= '2026-01-01 00:00+03' AND s.starts_at < '2027-01-01 00:00+03'
  LEFT JOIN registration g   ON g.session_id = s.session_id
  LEFT JOIN attempt a        ON a.registration_id = g.registration_id
  LEFT JOIN answer x         ON x.attempt_id = a.attempt_id AND x.position = eq.position
  GROUP BY q.question_id, q.question_code
), cumulative AS (
  SELECT c.*,
         100.0 * sum(c.answers) OVER (ORDER BY c.answers DESC, c.question_id) / sum(c.answers) OVER () AS cumulative_pct
  FROM counts c
)
SELECT question_code, answers, round(cumulative_pct, 2) AS cumulative_pct,
       CASE WHEN cumulative_pct <= 80 THEN 'A' WHEN cumulative_pct <= 95 THEN 'B' ELSE 'C' END AS abc_class
FROM cumulative
ORDER BY answers DESC, question_id;

-- ---------------------------------------------------------------------
-- Q19. Seat-ledger history of one session (room KDK-A102, 9 June 2026
--      13:30, a session of the ACC102 final with four cancellations) with
--      the free seats after each movement (running balance, BR6).
-- Expected rows: 27
-- ---------------------------------------------------------------------
SELECT m.movement_id, m.created_at, m.movement_type, m.registration_id, m.delta,
       sum(m.delta) OVER (ORDER BY m.created_at, m.movement_id) AS free_seats_after
FROM exam_session s
JOIN room r ON r.room_id = s.room_id
JOIN seat_movement m ON m.session_id = s.session_id
                     OR m.registration_id IN (SELECT g.registration_id FROM registration g WHERE g.session_id = s.session_id)
WHERE r.room_code = 'KDK-A102' AND s.starts_at = '2026-06-09 13:30+03'
ORDER BY m.created_at, m.movement_id;

-- ---------------------------------------------------------------------
-- Q20. Fee payments made after the registration's due date (session start
--      minus 3 days, A10), with the days late and the student's total late
--      amount (window sum over the student's late payments).
-- Expected rows: 41
-- ---------------------------------------------------------------------
WITH late AS (
  SELECT p.payment_id, g.student_id, e.exam_code, p.amount, p.paid_at,
         s.starts_at - interval '3 days' AS due_at
  FROM payment p
  JOIN registration g USING (registration_id)
  JOIN exam_session s USING (session_id)
  JOIN exam e         USING (exam_id)
  WHERE p.paid_at > s.starts_at - interval '3 days'
)
SELECT st.student_no, st.first_name || ' ' || st.last_name AS student, l.exam_code, l.payment_id, l.amount,
       l.due_at, l.paid_at,
       round((extract(epoch FROM l.paid_at - l.due_at) / 86400)::numeric, 1) AS days_late,
       sum(l.amount) OVER (PARTITION BY l.student_id) AS student_total_late
FROM late l
JOIN student st USING (student_id)
ORDER BY student_total_late DESC, st.student_no, l.paid_at;
