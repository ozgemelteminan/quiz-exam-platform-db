-- =====================================================================
-- CMPE351 Project 03 - S2 Quiz & Exam Platform (Pusula Academy)
-- 04_views.sql : the five required views, the updatable view with
--                WITH CHECK OPTION, and the masked audit-log view
--
-- Required (S2 catalog): v_session_occupancy, v_upcoming_sessions,
-- v_monthly_results, v_student_fees, v_exam_paper. v_exam_paper is the one
-- that hides the confidential data (the answer key, BR12).
-- Privileges on the views are granted in 05_security.sql (Final milestone).
-- The demonstration of an update rejected by WITH CHECK OPTION is in
-- tests/views_check.sql (run by build.sh).
-- =====================================================================

SET search_path = exam;

-- ---------------------------------------------------------------------
-- v_session_occupancy: capacity, registered students, free seats,
-- assigned and required proctors and an understaffed flag per session.
--   registered        = registrations holding a seat (every status except
--                       CANCELLED; an ABSENT student kept the seat)
--   ledger_balance    = sum of the seat ledger (BR6); equals free_seats
--   required_proctors = one ASSIGNED proctor per 40 seats, rounded up (BR5)
-- ---------------------------------------------------------------------
CREATE VIEW v_session_occupancy AS
SELECT s.session_id,
       e.exam_code,
       c.name                                  AS campus,
       r.room_code,
       s.starts_at,
       s.status,
       s.capacity,
       g.registered,
       s.free_seats,
       l.ledger_balance,
       p.assigned_proctors,
       ceil(s.capacity / 40.0)::int            AS required_proctors,
       p.assigned_proctors < ceil(s.capacity / 40.0) AS understaffed
FROM exam_session s
JOIN exam e   USING (exam_id)
JOIN room r   USING (room_id)
JOIN campus c USING (campus_id)
CROSS JOIN LATERAL (SELECT count(*) AS registered
                    FROM registration x
                    WHERE x.session_id = s.session_id AND x.status <> 'CANCELLED') g
CROSS JOIN LATERAL (SELECT coalesce(sum(m.delta), 0) AS ledger_balance
                    FROM seat_movement m
                    LEFT JOIN registration x ON x.registration_id = m.registration_id
                    WHERE coalesce(m.session_id, x.session_id) = s.session_id) l
CROSS JOIN LATERAL (SELECT count(*) AS assigned_proctors
                    FROM proctor_assignment pa
                    WHERE pa.session_id = s.session_id AND pa.status = 'ASSIGNED') p;

-- ---------------------------------------------------------------------
-- v_upcoming_sessions: sessions that are still open for registration
-- (a SCHEDULED session of a PUBLISHED exam that has not started yet, BR2),
-- with where and when they take place, free seats and the fee due date
-- (A10: due 3 days before the session).
-- ---------------------------------------------------------------------
CREATE VIEW v_upcoming_sessions AS
SELECT s.session_id,
       e.exam_code,
       e.title                                  AS exam_title,
       e.exam_type,
       co.course_code,
       c.name                                   AS campus,
       c.city,
       r.room_code,
       s.starts_at,
       s.starts_at + e.duration_minutes * interval '1 minute' AS ends_at,
       s.capacity,
       s.free_seats,
       e.fee,
       CASE WHEN e.fee IS NOT NULL THEN s.starts_at - interval '3 days' END AS fee_due_at
FROM exam_session s
JOIN exam e    USING (exam_id)
JOIN course co USING (course_id)
JOIN room r    USING (room_id)
JOIN campus c  USING (campus_id)
WHERE e.status = 'PUBLISHED'
  AND s.status = 'SCHEDULED'
  AND s.starts_at > now();

-- ---------------------------------------------------------------------
-- v_monthly_results: grades per month (of finalization, Europe/Istanbul
-- calendar months) and course:
-- number of graded registrations, average score as a percentage of the
-- exam's total points, and the pass rate (final_score >= pass_mark, A17).
-- ---------------------------------------------------------------------
CREATE VIEW v_monthly_results AS
SELECT date_trunc('month', g.graded_at AT TIME ZONE 'Europe/Istanbul')::date AS month,
       co.course_code,
       co.title                                                          AS course_title,
       count(*)                                                          AS graded,
       round(avg(g.final_score / e.total_points) * 100, 1)               AS avg_score_pct,
       count(*) FILTER (WHERE g.final_score >= e.pass_mark)              AS passed,
       round(100.0 * count(*) FILTER (WHERE g.final_score >= e.pass_mark) / count(*), 1) AS pass_rate_pct
FROM registration g
JOIN exam_session s USING (session_id)
JOIN exam e         USING (exam_id)
JOIN course co      USING (course_id)
WHERE g.status = 'GRADED'
GROUP BY 1, co.course_code, co.title;

-- ---------------------------------------------------------------------
-- v_student_fees: fee, paid and open amount per student, over the
-- registrations that carry a fee and were not cancelled. overdue_amount is
-- the open amount of registrations whose due date (session start - 3 days)
-- has passed (A23: reported, no automatic action).
-- ---------------------------------------------------------------------
CREATE VIEW v_student_fees AS
SELECT st.student_id,
       st.student_no,
       st.first_name || ' ' || st.last_name              AS student_name,
       count(*)                                          AS fee_registrations,
       sum(f.fee_amount)                                 AS fee,
       sum(f.paid)                                       AS paid,
       sum(f.fee_amount - f.paid)                        AS open_amount,
       coalesce(sum(f.fee_amount - f.paid) FILTER (WHERE f.due_at < now()), 0) AS overdue_amount
FROM student st
JOIN (SELECT g.student_id,
             g.fee_amount,
             s.starts_at - interval '3 days'                                          AS due_at,
             (SELECT coalesce(sum(p.amount), 0) FROM payment p WHERE p.registration_id = g.registration_id) AS paid
      FROM registration g
      JOIN exam_session s USING (session_id)
      WHERE g.fee_amount > 0 AND g.status <> 'CANCELLED') f USING (student_id)
GROUP BY st.student_id, st.student_no, st.first_name, st.last_name;

-- ---------------------------------------------------------------------
-- v_exam_paper: the exam paper, one row per exam question, with the
-- version's stem and options but without the answer key (BR12: "Only
-- lecturers and administrators can read answer keys"). The key columns are
-- filled only for CLOSED exams, and only when the current user can use the
-- privileges of lecturer or exam_admin; for everybody else they are NULL
-- (requirements.md BR12 and Q3). exam.answer_key itself is readable only
-- by those two roles (05_security.sql, Final milestone).
-- The role check looks the roles up in pg_roles first, so the view works
-- before 05_security.sql creates them (then nobody sees keys).
-- pg_has_role(..., 'USAGE') checks that the role's privileges are usable
-- without SET ROLE (it respects NOINHERIT).
-- ---------------------------------------------------------------------
CREATE VIEW v_exam_paper AS
SELECT e.exam_id,
       e.exam_code,
       e.status                                          AS exam_status,
       eq.position,
       q.question_code,
       q.question_type,
       eq.version_no,
       v.stem,
       eq.points,
       v.numeric_unit,
       v.max_words,
       (SELECT string_agg(o.label || ') ' || o.option_text, E'\n' ORDER BY o.label)
        FROM question_option o
        WHERE o.question_id = eq.question_id AND o.version_no = eq.version_no) AS options,
       CASE WHEN e.status = 'CLOSED' AND r.key_reader THEN k.correct_label  END AS correct_label,
       CASE WHEN e.status = 'CLOSED' AND r.key_reader THEN k.expected_value END AS expected_value,
       CASE WHEN e.status = 'CLOSED' AND r.key_reader THEN k.tolerance      END AS tolerance,
       CASE WHEN e.status = 'CLOSED' AND r.key_reader THEN k.model_answer   END AS model_answer
FROM exam e
CROSS JOIN (SELECT EXISTS (SELECT 1 FROM pg_roles pr
                           WHERE pr.rolname IN ('lecturer', 'exam_admin')
                             AND pg_has_role(pr.oid, 'USAGE')) AS key_reader) r
JOIN exam_question eq    USING (exam_id)
JOIN question q          USING (question_id)
JOIN question_version v  ON v.question_id = eq.question_id AND v.version_no = eq.version_no
LEFT JOIN answer_key k   ON k.question_id = eq.question_id AND k.version_no = eq.version_no;

-- ---------------------------------------------------------------------
-- v_active_questions: updatable view WITH CHECK OPTION (Part F).
-- The lecturers' window on the active question bank: they may change the
-- difficulty or the default points of an active question (A7), but a row
-- changed through the view must stay ACTIVE. Retiring a question is not a
-- view operation, so an UPDATE that sets status = 'RETIRED' through the
-- view is rejected (SQLSTATE 44000, see tests/views_check.sql).
-- ---------------------------------------------------------------------
CREATE VIEW v_active_questions AS
SELECT question_id, question_code, topic_id, author_id, question_type, difficulty,
       default_points, status, created_at, retired_at
FROM question
WHERE status = 'ACTIVE'
WITH CASCADED CHECK OPTION;

-- ---------------------------------------------------------------------
-- v_audit_log (additional, requirements.md BR12): every audit row, but the
-- old and new values of answer-key changes are hidden, so the audit log is
-- not a side channel for the keys. Meant for the auditor role (Final).
-- ---------------------------------------------------------------------
CREATE VIEW v_audit_log AS
SELECT log_id, table_name, record_key, column_name,
       CASE WHEN table_name = 'answer_key' THEN NULL ELSE old_value END AS old_value,
       CASE WHEN table_name = 'answer_key' THEN NULL ELSE new_value END AS new_value,
       changed_by, changed_at
FROM audit_log;
