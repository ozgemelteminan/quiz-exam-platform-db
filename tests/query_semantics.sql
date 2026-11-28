-- =====================================================================
-- tests/query_semantics.sql
-- Content checks for queries whose row count alone does not show that
-- they are right. Run by tests/query_counts.sh, which first creates the
-- temporary views q1 and q5 from the query blocks of sql/10_queries.sql
-- exactly as written there.
--
-- Each check compares the query with a reference written in a different
-- way, and a negative control shows that the check would catch the
-- earlier mistake on this data (otherwise the check proves nothing).
-- =====================================================================

DO $$
DECLARE
  n bigint;
BEGIN
  -- -------------------------------------------------------------------
  -- Q5: top 3 per course by the EXACT average score percentage.
  -- Reference: a student is in the top 3 when fewer than 3 students of
  -- the course have a strictly higher exact average (= rank() <= 3).
  -- -------------------------------------------------------------------
  CREATE TEMP TABLE q5_avg ON COMMIT DROP AS
    SELECT co.course_code, st.student_no, avg(100 * g.final_score / e.total_points) AS a
    FROM exam.registration g
    JOIN exam.exam_session s USING (session_id) JOIN exam.exam e USING (exam_id)
    JOIN exam.course co USING (course_id) JOIN exam.student st USING (student_id)
    WHERE g.status = 'GRADED'
    GROUP BY co.course_code, st.student_no;

  SELECT count(*) INTO n FROM (
    (SELECT course_code, student_no FROM q5
     EXCEPT
     SELECT x.course_code, x.student_no FROM q5_avg x
     WHERE (SELECT count(*) FROM q5_avg y WHERE y.course_code = x.course_code AND y.a > x.a) < 3)
    UNION ALL
    (SELECT x.course_code, x.student_no FROM q5_avg x
     WHERE (SELECT count(*) FROM q5_avg y WHERE y.course_code = x.course_code AND y.a > x.a) < 3
     EXCEPT
     SELECT course_code, student_no FROM q5)) d;
  IF n > 0 THEN
    RAISE EXCEPTION 'FAIL  Q5: % (course, student) pairs differ from the exact-average reference', n;
  END IF;

  -- negative control: ranking on the average rounded to one decimal gives a different result here
  SELECT count(*) INTO n FROM (
    SELECT x.course_code, x.student_no FROM q5_avg x
    WHERE (SELECT count(*) FROM q5_avg y WHERE y.course_code = x.course_code AND round(y.a, 1) > round(x.a, 1)) < 3
    EXCEPT
    SELECT course_code, student_no FROM q5) d;
  IF n = 0 THEN
    RAISE EXCEPTION 'FAIL  Q5 negative control: ranking on rounded averages gives the same result, so the check is not exercised';
  END IF;
  RAISE NOTICE 'PASS  Q5: same students as the exact-average reference (% rows); ranking on rounded averages would add % wrong row(s)',
    (SELECT count(*) FROM q5), n;

  -- -------------------------------------------------------------------
  -- Q1 edge case: "every exam" includes a DRAFT exam without questions
  -- (inserted here; query_counts.sh rolls everything back)
  -- -------------------------------------------------------------------
  INSERT INTO exam.exam (exam_code, course_id, exam_type, title, duration_minutes, pass_mark, created_at)
  SELECT 'QCHECK-EMPTY-DRAFT', min(course_id), 'MIDTERM', 'Empty draft exam (test)', 60, 0, now() FROM exam.course;
  IF NOT EXISTS (SELECT 1 FROM q1 WHERE exam_code = 'QCHECK-EMPTY-DRAFT' AND questions = 0
                 AND expected_score IS NULL AND questions_with_history = 0) THEN
    RAISE EXCEPTION 'FAIL  Q1: a DRAFT exam without questions is missing or not shown with 0 questions and a NULL expected score';
  END IF;
  -- negative control: an inner join with exam_question would drop this exam
  IF EXISTS (SELECT 1 FROM exam.exam e JOIN exam.exam_question eq USING (exam_id) WHERE e.exam_code = 'QCHECK-EMPTY-DRAFT') THEN
    RAISE EXCEPTION 'FAIL  Q1 negative control: the empty exam has questions';
  END IF;
  RAISE NOTICE 'PASS  Q1: a DRAFT exam without questions is listed (0 questions, expected score NULL); an inner join would drop it';

  -- -------------------------------------------------------------------
  -- Q1: expected score as of the exam's reference time.
  -- Reference: for every exam question, the awarded and possible points
  -- of the answers of that version that had a marking pass before the
  -- reference time, counting only those earlier passes.
  -- -------------------------------------------------------------------
  CREATE TEMP TABLE q1_ref ON COMMIT DROP AS
    WITH t AS (
      SELECT e.exam_id, e.exam_code,
             coalesce((SELECT min(s.starts_at) FROM exam.exam_session s WHERE s.exam_id = e.exam_id), e.created_at) AS t
      FROM exam.exam e
    ), item AS (
      SELECT t.exam_code, eq.points,
             (SELECT sum(p.points)
              FROM exam.marking_pass p JOIN exam.answer x USING (answer_id)
              JOIN exam.attempt a USING (attempt_id) JOIN exam.registration g USING (registration_id)
              JOIN exam.exam_session s USING (session_id)
              JOIN exam.exam_question q ON q.exam_id = s.exam_id AND q.position = x.position
              WHERE q.question_id = eq.question_id AND q.version_no = eq.version_no AND p.marked_at < t.t) AS awarded,
             (SELECT sum(q.points)
              FROM exam.answer x
              JOIN exam.attempt a USING (attempt_id) JOIN exam.registration g USING (registration_id)
              JOIN exam.exam_session s USING (session_id)
              JOIN exam.exam_question q ON q.exam_id = s.exam_id AND q.position = x.position
              WHERE q.question_id = eq.question_id AND q.version_no = eq.version_no
                AND EXISTS (SELECT 1 FROM exam.marking_pass p WHERE p.answer_id = x.answer_id AND p.marked_at < t.t)) AS possible
      FROM t LEFT JOIN exam.exam_question eq ON eq.exam_id = t.exam_id
    )
    SELECT exam_code, count(points) AS questions, round(sum(points * awarded / possible), 2) AS expected_score
    FROM item GROUP BY exam_code;

  SELECT count(*) INTO n
  FROM q1 FULL JOIN q1_ref r USING (exam_code)
  WHERE q1.expected_score IS DISTINCT FROM r.expected_score OR q1.questions IS DISTINCT FROM r.questions;
  IF n > 0 THEN
    RAISE EXCEPTION 'FAIL  Q1: % exams differ from the as-of-time reference (questions or expected score)', n;
  END IF;

  -- negative control: the earlier formula (every pass of answers from sessions that started
  -- before the reference time, also passes made later, e.g. after an appeal) gives a
  -- different expected score for at least one exam on this data
  SELECT count(*) INTO n FROM (
    WITH t AS (
      SELECT e.exam_id, e.exam_code,
             coalesce((SELECT min(s.starts_at) FROM exam.exam_session s WHERE s.exam_id = e.exam_id), e.created_at) AS t
      FROM exam.exam e
    ), marked AS (
      SELECT q.question_id, q.version_no, q.points, s.starts_at, sum(p.points) AS awarded
      FROM exam.answer x
      JOIN exam.attempt a USING (attempt_id) JOIN exam.registration g USING (registration_id)
      JOIN exam.exam_session s USING (session_id)
      JOIN exam.exam_question q ON q.exam_id = s.exam_id AND q.position = x.position
      JOIN exam.marking_pass p ON p.answer_id = x.answer_id
      GROUP BY x.answer_id, q.question_id, q.version_no, q.points, s.starts_at
    )
    SELECT t.exam_code,
           round(sum(eq.points * (SELECT sum(m.awarded) / sum(m.points) FROM marked m
                                  WHERE m.question_id = eq.question_id AND m.version_no = eq.version_no
                                    AND m.starts_at < t.t)), 2) AS expected_score
    FROM t JOIN exam.exam_question eq ON eq.exam_id = t.exam_id
    GROUP BY t.exam_code) old
  JOIN q1 USING (exam_code)
  WHERE old.expected_score IS DISTINCT FROM q1.expected_score;
  IF n = 0 THEN
    RAISE EXCEPTION 'FAIL  Q1 negative control: the earlier formula gives the same result, so the check is not exercised';
  END IF;
  RAISE NOTICE 'PASS  Q1: expected scores equal the as-of-time reference (% exams); the earlier formula, which also counted later passes, differs for % exam(s)',
    (SELECT count(*) FROM q1), n;
END $$;
