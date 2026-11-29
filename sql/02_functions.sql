-- =====================================================================
-- CMPE351 Project 03 - S2 Quiz & Exam Platform (Pusula Academy)
-- 02_functions.sql : functions and procedures (Part H)
--
-- Functions (required names):
--   exam_item_analysis(exam_id)  table function: success rate per question version
--   attempt_score(attempt_id)    sum of the marking passes of an attempt
--   student_open_fees(student_id) registrations with a fee that is not fully paid
-- Procedures (required names):
--   register_for_session(student_id, session_id)                     BR1, BR2, BR6, A10
--   submit_attempt(attempt_id)                                       BR3, A13, A18
--   mark_answer(answer_id, points [, marker_id])                     BR8, A15, A16, A17
--   finalize_session(session_id)                                     BR3, BR7, A9
-- Further procedures for the other status changes of a registration, which
-- requirements.md §4.1 allows only through procedures:
--   cancel_registration(registration_id), check_in(registration_id)  BR3, BR6, A22
--
-- Every procedure
--   * runs as one atomic unit: any error rolls back everything it did
--     (demonstrated in sql/20_tests.sql, "G1");
--   * follows the lock protocol of requirements.md §4.1: READ COMMITTED,
--     locks first (exam -> session -> student -> registration -> answer),
--     then checks in separate statements, then writes;
--   * raises exceptions whose message names the object and the numbers involved,
--     e.g. "session KDK-B204 2026-06-12 09:30 is full: capacity 40, free seats 0";
--   * is SECURITY DEFINER with SET search_path = exam, pg_temp: the clerk roles
--     get EXECUTE only (05_security.sql), the procedure writes the balance tables
--     with its owner's rights, and the fixed search_path stops a caller from
--     slipping in its own tables or functions (e.g. a public.registration).
-- The triggers of 03_triggers.sql check the same rules again as a backstop for
-- direct DML; the procedures check first so that the caller gets one clear message.
-- =====================================================================

SET search_path = exam;

-- ---------------------------------------------------------------------
-- helpers
-- ---------------------------------------------------------------------
-- "KDK-B204 2026-06-12 09:30": how messages name a session (local time)
CREATE FUNCTION session_label(p_session_id int) RETURNS text
LANGUAGE sql STABLE SET search_path = exam, pg_temp AS $$
  SELECT r.room_code || ' ' || to_char(s.starts_at AT TIME ZONE 'Europe/Istanbul', 'YYYY-MM-DD HH24:MI')
  FROM exam_session s JOIN room r USING (room_id)
  WHERE s.session_id = p_session_id
$$;

-- ---------------------------------------------------------------------
-- caller identity (Part I). Who is calling is the LOGIN, session_user:
-- inside a SECURITY DEFINER routine current_user is the routine's owner, and
-- SET ROLE changes current_user but not session_user. A user cannot change
-- session_user (SET SESSION AUTHORIZATION needs a superuser).
-- Logins are mapped to people by name (assumption A24, requirements.md):
--   instructor: the local part of the e-mail address (elif.sahin@... -> "elif.sahin"),
--               the same names the audit log of the sample data uses;
--   student:    "s" followed by the student number (2024001 -> "s2024001").
-- These helpers are SECURITY DEFINER because they read student/instructor rows
-- that the calling roles may not read themselves. EXECUTE is granted only
-- where a policy needs it (05_security.sql).
-- ---------------------------------------------------------------------
-- is the login a member of the role (directly or indirectly)? A superuser
-- counts as a member of every role, also before 05_security.sql creates them
CREATE FUNCTION caller_has_role(p_role text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = exam, pg_temp AS $$
  SELECT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = session_user AND rolsuper)
      OR EXISTS (SELECT 1 FROM pg_roles r
                 WHERE r.rolname = p_role AND pg_has_role(session_user, r.oid, 'MEMBER'))
$$;

CREATE FUNCTION caller_student_id() RETURNS int
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = exam, pg_temp AS $$
  SELECT student_id FROM student WHERE 's' || student_no = session_user
$$;

CREATE FUNCTION caller_instructor_id() RETURNS int
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = exam, pg_temp AS $$
  SELECT min(instructor_id) FROM instructor
  WHERE split_part(email::text, '@', 1) = session_user
  HAVING count(*) = 1
$$;

-- a student login acting through the portal: it may act only for itself.
-- Staff (registrar_clerk, exam_admin) and superusers act for any student.
CREATE FUNCTION caller_must_be_student(p_student_id int, p_action text) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = exam, pg_temp AS $$
BEGIN
  IF caller_has_role('student_portal') AND NOT caller_has_role('registrar_clerk')
     AND NOT caller_has_role('exam_admin')
     AND caller_student_id() IS DISTINCT FROM p_student_id THEN
    RAISE EXCEPTION 'login % may % only for its own student record, not for student %', session_user, p_action, p_student_id
      USING ERRCODE = 'insufficient_privilege';
  END IF;
END $$;

-- a proctor login may act only in sessions it is ASSIGNED to (exam_admin and
-- superusers in any session)
CREATE FUNCTION caller_must_proctor(p_session_id int, p_action text) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = exam, pg_temp AS $$
BEGIN
  IF NOT caller_has_role('exam_admin') AND NOT EXISTS (
       SELECT 1 FROM proctor_assignment
       WHERE session_id = p_session_id AND status = 'ASSIGNED' AND instructor_id = caller_instructor_id()) THEN
    RAISE EXCEPTION 'login % is not an ASSIGNED proctor of session %: it cannot %',
                    session_user, session_label(p_session_id), p_action
      USING ERRCODE = 'insufficient_privilege';
  END IF;
END $$;

-- =====================================================================
-- Functions
-- =====================================================================

-- exam_item_analysis: one row per exam question (= question version) with the
-- marked answers, awarded and possible points and the success rate in percent.
-- The passes are summed per answer first; each marked answer then adds the
-- question's points once as its possible points (joining the passes directly
-- would count an answer's possible points once per pass).
CREATE FUNCTION exam_item_analysis(p_exam_id int)
RETURNS TABLE (exam_position   int,
               question_code   text,
               version_no      int,
               question_type   text,
               max_points      numeric,
               marked_answers  bigint,
               awarded_points  numeric,
               possible_points numeric,
               success_rate    numeric)
LANGUAGE sql STABLE SET search_path = exam, pg_temp AS $$
  WITH per_answer AS (
    SELECT x.answer_id, x.position, sum(p.points) AS awarded
    FROM exam_session s
    JOIN registration g USING (session_id)
    JOIN attempt a      USING (registration_id)
    JOIN answer x       USING (attempt_id)
    JOIN marking_pass p USING (answer_id)
    WHERE s.exam_id = p_exam_id
    GROUP BY x.answer_id, x.position
  )
  SELECT eq.position, q.question_code, eq.version_no, q.question_type, eq.points,
         count(pa.answer_id),
         coalesce(sum(pa.awarded), 0),
         count(pa.answer_id) * eq.points,
         round(100 * sum(pa.awarded) / nullif(count(pa.answer_id) * eq.points, 0), 2)
  FROM exam_question eq
  JOIN question q USING (question_id)
  LEFT JOIN per_answer pa ON pa.position = eq.position
  WHERE eq.exam_id = p_exam_id
  GROUP BY eq.position, q.question_code, eq.version_no, q.question_type, eq.points
  ORDER BY eq.position
$$;

-- attempt_score: the sum of all marking passes of the attempt's answers
-- (A15, A17); NULL if the attempt does not exist, 0 if nothing is marked yet.
-- SECURITY DEFINER: a role with EXECUTE (e.g. registrar_clerk) gets the total
-- without SELECT on the answers and marking passes themselves.
CREATE FUNCTION attempt_score(p_attempt_id int) RETURNS numeric
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = exam, pg_temp AS $$
  SELECT (SELECT coalesce(sum(p.points), 0)
          FROM answer x JOIN marking_pass p USING (answer_id)
          WHERE x.attempt_id = a.attempt_id)
  FROM attempt a
  WHERE a.attempt_id = p_attempt_id
$$;

-- student_open_fees: the student's registrations whose fee is not fully paid,
-- with the due date (session start - 3 days) and whether it is overdue (A23).
-- Same filter as v_student_fees: a fee, not cancelled.
CREATE FUNCTION student_open_fees(p_student_id int)
RETURNS TABLE (registration_id int,
               exam_code       text,
               session         text,
               due_at          timestamptz,
               fee_amount      numeric,
               paid            numeric,
               open_amount     numeric,
               overdue         boolean)
LANGUAGE sql STABLE SET search_path = exam, pg_temp AS $$
  SELECT f.registration_id, f.exam_code, f.session, f.due_at, f.fee_amount, f.paid,
         f.fee_amount - f.paid, f.due_at < now()
  FROM (SELECT g.registration_id, e.exam_code, session_label(s.session_id) AS session,
               s.starts_at - interval '3 days' AS due_at, g.fee_amount,
               (SELECT coalesce(sum(p.amount), 0) FROM payment p WHERE p.registration_id = g.registration_id) AS paid
        FROM registration g
        JOIN exam_session s USING (session_id)
        JOIN exam e         USING (exam_id)
        WHERE g.student_id = p_student_id AND g.fee_amount > 0 AND g.status <> 'CANCELLED') f
  WHERE f.paid < f.fee_amount
  ORDER BY f.due_at, f.registration_id
$$;

-- =====================================================================
-- Procedures
-- =====================================================================

-- ---------------------------------------------------------------------
-- register_for_session (BR1, BR2, BR6, A10, A11)
-- Lock: session, student (FOR NO KEY UPDATE), enrolment (FOR SHARE).
-- The INSERT runs in a nested BEGIN .. EXCEPTION block (a subtransaction,
-- i.e. an implicit SAVEPOINT): if a concurrent registration slipped past the
-- checks, the partial unique index (unique_violation) or the free-seats CHECK
-- (check_violation) fails inside the block; the block rolls back only its own
-- work and re-raises the error with a message that names the student and the
-- session. Because it re-raises, the whole procedure still fails as one unit.
-- ---------------------------------------------------------------------
CREATE PROCEDURE register_for_session(p_student_id int, p_session_id int)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = exam, pg_temp AS $$
DECLARE
  s record;
  v_enrolment text;
  v_other text;
  v_registration_id int;
BEGIN
  PERFORM require_read_committed('register_for_session');
  PERFORM caller_must_be_student(p_student_id, 'register');
  -- 1. locks
  PERFORM 1 FROM exam_session WHERE session_id = p_session_id FOR NO KEY UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'register_for_session: session % does not exist', p_session_id;
  END IF;
  PERFORM 1 FROM student WHERE student_id = p_student_id FOR NO KEY UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'register_for_session: student % does not exist', p_student_id;
  END IF;
  PERFORM 1 FROM enrolment en JOIN exam_session s2 ON s2.session_id = p_session_id
                             JOIN exam e ON e.exam_id = s2.exam_id
  WHERE en.student_id = p_student_id AND en.course_id = e.course_id
  FOR SHARE OF en;

  -- 2. checks (new statements: they see everything the previous lock holder committed)
  SELECT s2.session_id, s2.status, s2.starts_at, s2.capacity, s2.free_seats,
         e.exam_id, e.exam_code, e.status AS exam_status, e.course_id
    INTO s
  FROM exam_session s2 JOIN exam e USING (exam_id) WHERE s2.session_id = p_session_id;
  IF s.exam_status <> 'PUBLISHED' THEN
    RAISE EXCEPTION 'exam % is %: registration needs a PUBLISHED exam (BR2)', s.exam_code, s.exam_status;
  END IF;
  IF s.status <> 'SCHEDULED' OR s.starts_at <= clock_timestamp() THEN
    RAISE EXCEPTION 'session % has already started: registration closed (BR2)', session_label(p_session_id);
  END IF;
  SELECT status INTO v_enrolment FROM enrolment WHERE student_id = p_student_id AND course_id = s.course_id;
  IF v_enrolment IS DISTINCT FROM 'ACTIVE' THEN
    RAISE EXCEPTION 'student % has no ACTIVE enrolment in the course of exam % (enrolment: %) (BR2)',
                    p_student_id, s.exam_code, coalesce(v_enrolment, 'none');
  END IF;
  SELECT session_label(g.session_id) INTO v_other
  FROM registration g JOIN exam_session s2 USING (session_id)
  WHERE g.student_id = p_student_id AND s2.exam_id = s.exam_id
    AND g.status IN ('REGISTERED', 'CHECKED_IN', 'SUBMITTED', 'GRADED')
  LIMIT 1;
  IF FOUND THEN
    RAISE EXCEPTION 'student % already has an active registration for exam % (session %) (BR2)',
                    p_student_id, s.exam_code, v_other;
  END IF;
  IF s.free_seats < 1 THEN
    RAISE EXCEPTION 'session % is full: capacity %, free seats % (BR1)',
                    session_label(p_session_id), s.capacity, s.free_seats;
  END IF;

  -- 3. write: the registration; its trigger copies the fee (A10) and writes the
  --    REGISTER ledger row (-1), which updates free_seats (BR6)
  BEGIN
    INSERT INTO registration (student_id, session_id, registered_at)
    VALUES (p_student_id, p_session_id, clock_timestamp())
    RETURNING registration_id INTO v_registration_id;
  EXCEPTION
    WHEN unique_violation THEN
      RAISE EXCEPTION 'student % is already registered for session % (BR2)', p_student_id, session_label(p_session_id);
    WHEN check_violation THEN
      RAISE EXCEPTION 'session % is full: capacity %, free seats 0 (BR1)', session_label(p_session_id), s.capacity;
  END;
  RAISE NOTICE 'student % registered for session % (exam %): registration %',
               p_student_id, session_label(p_session_id), s.exam_code, v_registration_id;
END $$;

-- ---------------------------------------------------------------------
-- cancel_registration (BR3, BR6): only REGISTERED, only before the session
-- starts; the trigger writes the CANCEL ledger row (+1).
-- Lock: session, then registration.
-- ---------------------------------------------------------------------
CREATE PROCEDURE cancel_registration(p_registration_id int)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = exam, pg_temp AS $$
DECLARE
  v_session_id int;
  g record;
BEGIN
  PERFORM require_read_committed('cancel_registration');
  SELECT session_id INTO v_session_id FROM registration WHERE registration_id = p_registration_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'cancel_registration: registration % does not exist', p_registration_id;
  END IF;
  PERFORM caller_must_be_student((SELECT student_id FROM registration WHERE registration_id = p_registration_id),
                                 'cancel a registration');
  PERFORM 1 FROM exam_session WHERE session_id = v_session_id FOR NO KEY UPDATE;
  PERFORM 1 FROM registration WHERE registration_id = p_registration_id FOR NO KEY UPDATE;

  SELECT g2.status, s.status AS session_status, s.starts_at INTO g
  FROM registration g2 JOIN exam_session s USING (session_id) WHERE g2.registration_id = p_registration_id;
  IF g.status <> 'REGISTERED' THEN
    RAISE EXCEPTION 'registration % is %: only a REGISTERED registration can be cancelled (BR3)', p_registration_id, g.status;
  END IF;
  IF g.session_status <> 'SCHEDULED' OR g.starts_at <= clock_timestamp() THEN
    RAISE EXCEPTION 'registration % cannot be cancelled: session % has already started (BR3)',
                    p_registration_id, session_label(v_session_id);
  END IF;

  UPDATE registration SET status = 'CANCELLED', cancelled_at = clock_timestamp()
  WHERE registration_id = p_registration_id;
  RAISE NOTICE 'registration % cancelled: one seat back in session %', p_registration_id, session_label(v_session_id);
END $$;

-- ---------------------------------------------------------------------
-- check_in (BR3, A22): REGISTERED -> CHECKED_IN; the trigger creates the
-- attempt in the same transaction. Lock: session, then registration.
-- ---------------------------------------------------------------------
CREATE PROCEDURE check_in(p_registration_id int)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = exam, pg_temp AS $$
DECLARE
  v_session_id int;
  g record;
  v_proctors int;
BEGIN
  PERFORM require_read_committed('check_in');
  SELECT session_id INTO v_session_id FROM registration WHERE registration_id = p_registration_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'check_in: registration % does not exist', p_registration_id;
  END IF;
  PERFORM 1 FROM exam_session WHERE session_id = v_session_id FOR NO KEY UPDATE;
  PERFORM 1 FROM registration WHERE registration_id = p_registration_id FOR NO KEY UPDATE;
  -- after the session lock: a withdrawal (trg_proctor_withdraw locks the session
  -- too) either finished before, and is seen here, or waits for this transaction
  PERFORM caller_must_proctor(v_session_id, 'check students in');

  SELECT g2.status, s.status AS session_status, s.capacity, e.exam_code, e.status AS exam_status INTO g
  FROM registration g2 JOIN exam_session s USING (session_id) JOIN exam e USING (exam_id)
  WHERE g2.registration_id = p_registration_id;
  IF g.status <> 'REGISTERED' THEN
    RAISE EXCEPTION 'registration % is %: only a REGISTERED student can check in (BR3)', p_registration_id, g.status;
  END IF;
  IF g.session_status <> 'SCHEDULED' OR g.exam_status <> 'PUBLISHED' THEN
    RAISE EXCEPTION 'check-in needs a SCHEDULED session of a PUBLISHED exam (exam % is %, session % is %) (BR3)',
                    g.exam_code, g.exam_status, session_label(v_session_id), g.session_status;
  END IF;
  SELECT count(*) INTO v_proctors FROM proctor_assignment WHERE session_id = v_session_id AND status = 'ASSIGNED';
  IF v_proctors < ceil(g.capacity / 40.0) THEN
    RAISE EXCEPTION 'session % has % assigned proctor(s), capacity % needs %: no check-in yet (A22)',
                    session_label(v_session_id), v_proctors, g.capacity, ceil(g.capacity / 40.0);
  END IF;

  UPDATE registration SET status = 'CHECKED_IN' WHERE registration_id = p_registration_id;
  RAISE NOTICE 'registration % checked in to session %: attempt %', p_registration_id, session_label(v_session_id),
               (SELECT attempt_id FROM attempt WHERE registration_id = p_registration_id);
END $$;

-- ---------------------------------------------------------------------
-- submit_attempt (BR3, A13, A18)
-- Lock: session, registration, then the attempt's answers (ascending position).
-- Then, in this order (each step needs the state of the previous one):
--   1. an empty answer for every exam question that has none (A13),
--   2. the attempt's submission time, 3. registration -> SUBMITTED,
--   4. the automatic passes: choice and numeric answers get the points the
--      key gives, blank answers of any type get 0 (A13, A18); non-blank
--      open-ended answers wait for mark_answer.
-- ---------------------------------------------------------------------
CREATE PROCEDURE submit_attempt(p_attempt_id int)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = exam, pg_temp AS $$
DECLARE
  c record;
  v_empty int;
  v_auto int;
  v_open int;
BEGIN
  PERFORM require_read_committed('submit_attempt');
  SELECT a.registration_id, g.session_id INTO c
  FROM attempt a JOIN registration g USING (registration_id) WHERE a.attempt_id = p_attempt_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'submit_attempt: attempt % does not exist', p_attempt_id;
  END IF;
  PERFORM 1 FROM exam_session WHERE session_id = c.session_id FOR NO KEY UPDATE;
  PERFORM 1 FROM registration WHERE registration_id = c.registration_id FOR NO KEY UPDATE;
  PERFORM 1 FROM answer WHERE attempt_id = p_attempt_id ORDER BY position FOR NO KEY UPDATE;
  PERFORM caller_must_proctor(c.session_id, 'submit attempts');   -- after the session lock (see check_in)

  SELECT g.status, a.submitted_at, s.exam_id INTO c
  FROM attempt a JOIN registration g USING (registration_id) JOIN exam_session s USING (session_id)
  WHERE a.attempt_id = p_attempt_id;
  IF c.status <> 'CHECKED_IN' OR c.submitted_at IS NOT NULL THEN
    RAISE EXCEPTION 'attempt % cannot be submitted: its registration is % (submitted at %) (BR3)',
                    p_attempt_id, c.status, coalesce(to_char(c.submitted_at AT TIME ZONE 'Europe/Istanbul', 'YYYY-MM-DD HH24:MI'), '-');
  END IF;

  INSERT INTO answer (attempt_id, position)
  SELECT p_attempt_id, eq.position FROM exam_question eq
  WHERE eq.exam_id = c.exam_id
    AND NOT EXISTS (SELECT 1 FROM answer x WHERE x.attempt_id = p_attempt_id AND x.position = eq.position)
  ORDER BY eq.position;
  GET DIAGNOSTICS v_empty = ROW_COUNT;

  UPDATE attempt SET submitted_at = clock_timestamp() WHERE attempt_id = p_attempt_id;
  UPDATE registration g SET status = 'SUBMITTED'
  FROM attempt a WHERE a.attempt_id = p_attempt_id AND g.registration_id = a.registration_id;

  INSERT INTO marking_pass (answer_id, pass_no, marker_id, points, marked_at)
  SELECT x.answer_id, 1, NULL, automatic_points(x.answer_id), clock_timestamp()
  FROM answer x
  JOIN exam_question eq ON eq.exam_id = c.exam_id AND eq.position = x.position
  JOIN question q       ON q.question_id = eq.question_id
  WHERE x.attempt_id = p_attempt_id
    AND (q.question_type IN ('MULTIPLE_CHOICE', 'TRUE_FALSE', 'NUMERIC')
         OR num_nonnulls(x.selected_label, x.numeric_response, x.text_response) = 0)
  ORDER BY x.position;
  GET DIAGNOSTICS v_auto = ROW_COUNT;
  SELECT count(*) INTO v_open FROM answer WHERE attempt_id = p_attempt_id;

  RAISE NOTICE 'attempt % submitted: % answers (% added empty), % marked automatically, % left for the lecturer',
               p_attempt_id, v_open, v_empty, v_auto, v_open - v_auto;
END $$;

-- ---------------------------------------------------------------------
-- mark_answer (BR8, A15, A16, A17)
-- A lecturer's marking pass: points may be negative (a correction), the
-- running total stays between 0 and the question's points.
--   * SUBMITTED registration: normal passes, for open-ended answers that are
--     not blank (the others are marked automatically on submission);
--   * GRADED registration: one pass for an ACCEPTED appeal of this answer that
--     has no pass yet; the grade is then recalculated (A17), and both the pass
--     and the grade change are audited (BR11).
-- The marker is the instructor of the login (caller_instructor_id, A24), so
-- the brief's two-argument call mark_answer(answer_id, points) is enough. A
-- lecturer cannot mark as another instructor: p_marker_id, if given, must be
-- the lecturer itself. Only exam_admin (and a superuser) may record a pass for
-- another, named instructor, e.g. to enter marks from paper.
-- Lock: session, registration, answer.
-- ---------------------------------------------------------------------
CREATE PROCEDURE mark_answer(p_answer_id int, p_points numeric, p_marker_id int DEFAULT NULL)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = exam, pg_temp AS $$
DECLARE
  c record;
  v_caller int := caller_instructor_id();
  v_marker int;
  v_total numeric;
  v_next int;
  v_appeal_id int;
BEGIN
  PERFORM require_read_committed('mark_answer');
  IF caller_has_role('exam_admin') THEN
    v_marker := coalesce(p_marker_id, v_caller);
  ELSIF v_caller IS NULL THEN
    RAISE EXCEPTION 'login % is not an instructor: it cannot mark answer %', session_user, p_answer_id
      USING ERRCODE = 'insufficient_privilege';
  ELSIF p_marker_id IS DISTINCT FROM v_caller AND p_marker_id IS NOT NULL THEN
    RAISE EXCEPTION 'login % (instructor %) cannot mark answer % as instructor %', session_user, v_caller, p_answer_id, p_marker_id
      USING ERRCODE = 'insufficient_privilege';
  ELSE
    v_marker := v_caller;
  END IF;
  IF v_marker IS NULL THEN
    RAISE EXCEPTION 'mark_answer: no marker for answer % (the login is not an instructor; an administrator passes p_marker_id)', p_answer_id;
  END IF;
  IF p_points IS NULL THEN
    RAISE EXCEPTION 'mark_answer: answer % needs the points of the pass', p_answer_id;
  END IF;
  SELECT a.registration_id, g.session_id INTO c
  FROM answer x JOIN attempt a USING (attempt_id) JOIN registration g USING (registration_id)
  WHERE x.answer_id = p_answer_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'mark_answer: answer % does not exist', p_answer_id;
  END IF;
  PERFORM 1 FROM exam_session WHERE session_id = c.session_id FOR NO KEY UPDATE;
  PERFORM 1 FROM registration WHERE registration_id = c.registration_id FOR NO KEY UPDATE;
  PERFORM 1 FROM answer WHERE answer_id = p_answer_id FOR NO KEY UPDATE;

  SELECT g.registration_id, g.status, eq.points AS max_points, q.question_code, q.question_type,
         num_nonnulls(x.selected_label, x.numeric_response, x.text_response) = 0 AS blank
    INTO c
  FROM answer x
  JOIN attempt a        USING (attempt_id)
  JOIN registration g   USING (registration_id)
  JOIN exam_session s   USING (session_id)
  JOIN exam_question eq ON eq.exam_id = s.exam_id AND eq.position = x.position
  JOIN question q       ON q.question_id = eq.question_id
  WHERE x.answer_id = p_answer_id;
  SELECT coalesce(sum(points), 0), coalesce(max(pass_no), 0) + 1 INTO v_total, v_next
  FROM marking_pass WHERE answer_id = p_answer_id;

  IF c.status = 'SUBMITTED' THEN
    IF c.question_type <> 'OPEN_ENDED' OR c.blank THEN
      RAISE EXCEPTION 'answer % (question %, %) is marked automatically on submission; a lecturer marks only open-ended answers (A15)',
                      p_answer_id, c.question_code, CASE WHEN c.blank THEN 'blank' ELSE c.question_type END;
    END IF;
  ELSIF c.status = 'GRADED' THEN
    SELECT ap.appeal_id INTO v_appeal_id FROM appeal ap
    WHERE ap.answer_id = p_answer_id AND ap.status = 'ACCEPTED'
      AND NOT EXISTS (SELECT 1 FROM marking_pass p WHERE p.appeal_id = ap.appeal_id);
    IF v_appeal_id IS NULL THEN
      RAISE EXCEPTION 'answer % belongs to a finalized session: it can be marked again only for an ACCEPTED appeal without a pass (BR8, A16)',
                      p_answer_id;
    END IF;
  ELSE
    RAISE EXCEPTION 'answer % cannot be marked while its registration % is % (BR8)', p_answer_id, c.registration_id, c.status;
  END IF;
  IF v_total + p_points > c.max_points THEN
    RAISE EXCEPTION 'answer % over its points: marked %, adding %, max % (BR8)',
                    p_answer_id, trim_scale(v_total), trim_scale(p_points), trim_scale(c.max_points);
  END IF;
  IF v_total + p_points < 0 THEN
    RAISE EXCEPTION 'answer % below 0 points: marked %, adding % (BR8)', p_answer_id, trim_scale(v_total), trim_scale(p_points);
  END IF;

  INSERT INTO marking_pass (answer_id, pass_no, marker_id, points, marked_at, appeal_id)
  VALUES (p_answer_id, v_next, v_marker, p_points, clock_timestamp(), v_appeal_id);

  IF v_appeal_id IS NOT NULL THEN
    -- A17: the grade follows the passes, in the same transaction
    UPDATE registration SET final_score = registration_points(registration_id)
    WHERE registration_id = c.registration_id;
    RAISE NOTICE 'answer %: appeal % pass %, now % of % points; registration % grade recalculated: %',
                 p_answer_id, v_appeal_id, v_next, trim_scale(v_total + p_points), trim_scale(c.max_points), c.registration_id,
                 (SELECT trim_scale(final_score) FROM registration WHERE registration_id = c.registration_id);
  ELSE
    RAISE NOTICE 'answer %: pass % by instructor %, now % of % points',
                 p_answer_id, v_next, v_marker, trim_scale(v_total + p_points), trim_scale(c.max_points);
  END IF;
END $$;

-- ---------------------------------------------------------------------
-- finalize_session (BR3, BR7, A9, A14)
-- One atomic unit; nothing changes if a check fails.
-- Lock: exam, session, the session's registrations (ascending id).
-- Steps: checks; session -> FINALIZED (first, so ABSENT is allowed, BR3);
-- SUBMITTED -> GRADED with the sum of the passes; REGISTERED -> ABSENT;
-- the exam -> CLOSED when no SCHEDULED session of it remains.
-- ---------------------------------------------------------------------
CREATE PROCEDURE finalize_session(p_session_id int)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = exam, pg_temp AS $$
DECLARE
  v_exam_id int;
  s record;
  v_n int;
  v_first int;
  v_graded int;
  v_absent int;
  v_closed boolean := false;
BEGIN
  PERFORM require_read_committed('finalize_session');
  SELECT exam_id INTO v_exam_id FROM exam_session WHERE session_id = p_session_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'finalize_session: session % does not exist', p_session_id;
  END IF;
  PERFORM 1 FROM exam WHERE exam_id = v_exam_id FOR NO KEY UPDATE;
  PERFORM 1 FROM exam_session WHERE session_id = p_session_id FOR NO KEY UPDATE;
  PERFORM 1 FROM registration WHERE session_id = p_session_id ORDER BY registration_id FOR NO KEY UPDATE;

  SELECT s2.status, e.exam_code INTO s
  FROM exam_session s2 JOIN exam e USING (exam_id) WHERE s2.session_id = p_session_id;
  IF s.status <> 'SCHEDULED' THEN
    RAISE EXCEPTION 'session % of exam % is already %', session_label(p_session_id), s.exam_code, s.status;
  END IF;
  SELECT count(*), min(registration_id) INTO v_n, v_first
  FROM registration WHERE session_id = p_session_id AND status = 'CHECKED_IN';
  IF v_n > 0 THEN
    RAISE EXCEPTION 'session % cannot be finalized: % registration(s) still CHECKED_IN (first: registration %) (BR7)',
                    session_label(p_session_id), v_n, v_first;
  END IF;
  SELECT count(*), min(g.registration_id) INTO v_n, v_first
  FROM registration g JOIN attempt a USING (registration_id)
  JOIN exam_question eq ON eq.exam_id = v_exam_id
  WHERE g.session_id = p_session_id AND g.status = 'SUBMITTED'
    AND NOT EXISTS (SELECT 1 FROM answer x WHERE x.attempt_id = a.attempt_id AND x.position = eq.position);
  IF v_n > 0 THEN
    RAISE EXCEPTION 'session % cannot be finalized: % exam question(s) without an answer row (first: registration %) (A13)',
                    session_label(p_session_id), v_n, v_first;
  END IF;
  SELECT count(*), min(x.answer_id) INTO v_n, v_first
  FROM registration g JOIN attempt a USING (registration_id) JOIN answer x USING (attempt_id)
  WHERE g.session_id = p_session_id AND g.status = 'SUBMITTED'
    AND NOT EXISTS (SELECT 1 FROM marking_pass p WHERE p.answer_id = x.answer_id);
  IF v_n > 0 THEN
    RAISE EXCEPTION 'session % cannot be finalized: % answer(s) are not marked yet (first: answer %) (BR7)',
                    session_label(p_session_id), v_n, v_first;
  END IF;

  UPDATE exam_session SET status = 'FINALIZED', finalized_at = clock_timestamp() WHERE session_id = p_session_id;
  UPDATE registration SET status = 'GRADED', final_score = registration_points(registration_id), graded_at = clock_timestamp()
  WHERE session_id = p_session_id AND status = 'SUBMITTED';
  GET DIAGNOSTICS v_graded = ROW_COUNT;
  UPDATE registration SET status = 'ABSENT' WHERE session_id = p_session_id AND status = 'REGISTERED';
  GET DIAGNOSTICS v_absent = ROW_COUNT;
  IF NOT EXISTS (SELECT 1 FROM exam_session WHERE exam_id = v_exam_id AND status = 'SCHEDULED') THEN
    UPDATE exam SET status = 'CLOSED' WHERE exam_id = v_exam_id;
    v_closed := true;
  END IF;

  RAISE NOTICE 'session % finalized: % graded, % absent%', session_label(p_session_id), v_graded, v_absent,
               CASE WHEN v_closed THEN '; exam ' || s.exam_code || ' closed' ELSE '' END;
END $$;
