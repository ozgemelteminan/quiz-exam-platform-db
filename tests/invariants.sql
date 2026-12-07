-- =====================================================================
-- tests/invariants.sql
-- Cross-table business-rule invariants that must hold for ANY data set
-- in schema exam (the test fixture now, the sample data later).
-- Each check counts violating rows; any violation raises an exception.
-- Read-only: changes nothing.
--
-- These checks describe the state the triggers/procedures of a later
-- milestone must preserve. Until then, data files keep them by hand.
-- =====================================================================

DO $$
DECLARE
  n bigint;
  failures text := '';
BEGIN
  -- BR6: free_seats = sum of the ledger (OPEN row + REGISTER/CANCEL rows of its registrations)
  SELECT count(*) INTO n FROM exam.exam_session s
  WHERE s.free_seats <> coalesce((SELECT sum(m.delta) FROM exam.seat_movement m
                                  LEFT JOIN exam.registration r ON r.registration_id = m.registration_id
                                  WHERE coalesce(m.session_id, r.session_id) = s.session_id), 0);
  IF n > 0 THEN failures := failures || format(E'\n  BR6 free_seats <> ledger sum: %s session(s)', n); END IF;

  -- BR6: the OPEN row opens the session with its capacity
  SELECT count(*) INTO n FROM exam.exam_session s
  WHERE NOT EXISTS (SELECT 1 FROM exam.seat_movement m
                    WHERE m.session_id = s.session_id AND m.movement_type = 'OPEN' AND m.delta = s.capacity);
  IF n > 0 THEN failures := failures || format(E'\n  BR6 session without OPEN row = capacity: %s', n); END IF;

  -- BR6: every registration has its REGISTER row; exactly the cancelled ones have a CANCEL row
  SELECT count(*) INTO n FROM exam.registration r
  WHERE NOT EXISTS (SELECT 1 FROM exam.seat_movement m WHERE m.registration_id = r.registration_id AND m.movement_type = 'REGISTER')
     OR (r.status = 'CANCELLED') <> EXISTS (SELECT 1 FROM exam.seat_movement m WHERE m.registration_id = r.registration_id AND m.movement_type = 'CANCEL');
  IF n > 0 THEN failures := failures || format(E'\n  BR6 registration with missing/extra ledger rows: %s', n); END IF;

  -- BR1: capacity <= room seat count for SCHEDULED sessions; FINALIZED sessions keep
  -- their historical capacity even if the room's seat count changes later (A12)
  SELECT count(*) INTO n FROM exam.exam_session s JOIN exam.room r USING (room_id)
  WHERE s.status = 'SCHEDULED' AND s.capacity > r.seat_count;
  IF n > 0 THEN failures := failures || format(E'\n  BR1 capacity > seat_count (scheduled sessions): %s', n); END IF;

  -- BR2: a registered student has an enrolment in the exam's course (ACTIVE at registration time;
  -- it may be COMPLETED later), registers before the session starts, for a PUBLISHED/CLOSED exam,
  -- and has at most one active registration per exam
  SELECT count(*) INTO n FROM exam.registration r
  JOIN exam.exam_session s USING (session_id) JOIN exam.exam e USING (exam_id)
  WHERE NOT EXISTS (SELECT 1 FROM exam.enrolment en WHERE en.student_id = r.student_id AND en.course_id = e.course_id
                    AND en.status IN ('ACTIVE', 'COMPLETED') AND en.enrolled_at <= r.registered_at)
     OR r.registered_at >= s.starts_at
     OR e.status = 'DRAFT';
  IF n > 0 THEN failures := failures || format(E'\n  BR2 registration without enrolment / after start / on DRAFT exam: %s', n); END IF;

  SELECT count(*) INTO n FROM (
    SELECT r.student_id, s.exam_id FROM exam.registration r JOIN exam.exam_session s USING (session_id)
    WHERE r.status IN ('REGISTERED', 'CHECKED_IN', 'SUBMITTED', 'GRADED')
    GROUP BY 1, 2 HAVING count(*) > 1) x;
  IF n > 0 THEN failures := failures || format(E'\n  BR2 more than one active registration per exam: %s', n); END IF;

  -- BR3: cancellation before the session starts; ABSENT/GRADED only in FINALIZED sessions;
  -- REGISTERED/CHECKED_IN/SUBMITTED only in SCHEDULED sessions
  SELECT count(*) INTO n FROM exam.registration r JOIN exam.exam_session s USING (session_id)
  WHERE (r.status = 'CANCELLED' AND r.cancelled_at >= s.starts_at)
     OR (r.status IN ('ABSENT', 'GRADED') AND s.status <> 'FINALIZED')
     OR (r.status IN ('REGISTERED', 'CHECKED_IN', 'SUBMITTED') AND s.status = 'FINALIZED');
  IF n > 0 THEN failures := failures || format(E'\n  BR3 registration status inconsistent with session: %s', n); END IF;

  -- A9 / R14 / R15: a PUBLISHED or CLOSED exam has at least one session and one exam question
  SELECT count(*) INTO n FROM exam.exam e
  WHERE e.status <> 'DRAFT'
    AND (NOT EXISTS (SELECT 1 FROM exam.exam_session s WHERE s.exam_id = e.exam_id)
         OR NOT EXISTS (SELECT 1 FROM exam.exam_question q WHERE q.exam_id = e.exam_id));
  IF n > 0 THEN failures := failures || format(E'\n  published/closed exam without session or question: %s', n); END IF;

  -- attempts exist exactly for registrations that were checked in
  SELECT count(*) INTO n FROM exam.registration r
  WHERE (r.status IN ('CHECKED_IN', 'SUBMITTED', 'GRADED')) <> EXISTS (SELECT 1 FROM exam.attempt a WHERE a.registration_id = r.registration_id);
  IF n > 0 THEN failures := failures || format(E'\n  attempt existence inconsistent with registration status: %s', n); END IF;

  -- submitted_at is set exactly for SUBMITTED / GRADED registrations (CHECKED_IN: not yet)
  SELECT count(*) INTO n FROM exam.registration r JOIN exam.attempt a USING (registration_id)
  WHERE (r.status IN ('SUBMITTED', 'GRADED')) <> (a.submitted_at IS NOT NULL);
  IF n > 0 THEN failures := failures || format(E'\n  submitted_at inconsistent with registration status: %s', n); END IF;

  -- A13: a submitted attempt has one answer for every exam question, and answers fit the exam
  SELECT count(*) INTO n FROM exam.attempt a
  JOIN exam.registration r USING (registration_id) JOIN exam.exam_session s USING (session_id)
  WHERE a.submitted_at IS NOT NULL
    AND (SELECT count(*) FROM exam.answer x WHERE x.attempt_id = a.attempt_id)
     <> (SELECT count(*) FROM exam.exam_question q WHERE q.exam_id = s.exam_id);
  IF n > 0 THEN failures := failures || format(E'\n  A13 submitted attempt without an answer per question: %s', n); END IF;

  SELECT count(*) INTO n FROM exam.answer x
  JOIN exam.attempt a USING (attempt_id) JOIN exam.registration r USING (registration_id) JOIN exam.exam_session s USING (session_id)
  WHERE NOT EXISTS (SELECT 1 FROM exam.exam_question q WHERE q.exam_id = s.exam_id AND q.position = x.position);
  IF n > 0 THEN failures := failures || format(E'\n  answer position not in the attempt''s exam: %s', n); END IF;

  -- response form matches the question type; a selected label is an option of that version
  SELECT count(*) INTO n FROM exam.answer x
  JOIN exam.attempt a USING (attempt_id) JOIN exam.registration r USING (registration_id)
  JOIN exam.exam_session s USING (session_id)
  JOIN exam.exam_question q ON q.exam_id = s.exam_id AND q.position = x.position
  JOIN exam.question qq ON qq.question_id = q.question_id
  WHERE (x.selected_label   IS NOT NULL AND qq.question_type NOT IN ('MULTIPLE_CHOICE', 'TRUE_FALSE'))
     OR (x.numeric_response IS NOT NULL AND qq.question_type <> 'NUMERIC')
     OR (x.text_response    IS NOT NULL AND qq.question_type <> 'OPEN_ENDED')
     OR (x.selected_label IS NOT NULL AND NOT EXISTS (SELECT 1 FROM exam.question_option o
           WHERE o.question_id = q.question_id AND o.version_no = q.version_no AND o.label = x.selected_label));
  IF n > 0 THEN failures := failures || format(E'\n  response form does not match the question type: %s', n); END IF;

  -- automatic marking: for MULTIPLE_CHOICE, TRUE_FALSE and NUMERIC answers the first pass is
  -- automatic (marker_id NULL) and awards the full points if correct, otherwise 0
  -- (correct = selected key label, or |response - expected| <= tolerance, A18; blank = 0, A13).
  -- Once the attempt is SUBMITTED or GRADED this first pass must exist; a CHECKED_IN attempt
  -- has no passes yet. Checked here on the data; submit_attempt (sql/02_functions.sql)
  -- produces the same.
  SELECT count(*) INTO n FROM exam.answer x
  JOIN exam.attempt a USING (attempt_id) JOIN exam.registration r USING (registration_id)
  JOIN exam.exam_session s USING (session_id)
  JOIN exam.exam_question q ON q.exam_id = s.exam_id AND q.position = x.position
  JOIN exam.question qq ON qq.question_id = q.question_id
  JOIN exam.answer_key k ON k.question_id = q.question_id AND k.version_no = q.version_no
  LEFT JOIN exam.marking_pass p ON p.answer_id = x.answer_id AND p.pass_no = 1
  WHERE qq.question_type IN ('MULTIPLE_CHOICE', 'TRUE_FALSE', 'NUMERIC')
    AND ((p.answer_id IS NULL AND r.status IN ('SUBMITTED', 'GRADED'))
         OR p.marker_id IS NOT NULL
         OR p.points <> CASE WHEN x.selected_label = k.correct_label
                               OR abs(x.numeric_response - k.expected_value) <= k.tolerance
                             THEN q.points ELSE 0 END);
  IF n > 0 THEN failures := failures || format(E'\n  automatic marking pass missing or not 0 / full points as the key says: %s', n); END IF;

  -- A13: a blank OPEN_ENDED answer is not marked by a lecturer; its first pass is automatic
  -- (marker_id NULL) with 0 points, and must exist once the attempt is SUBMITTED or GRADED
  SELECT count(*) INTO n FROM exam.answer x
  JOIN exam.attempt a USING (attempt_id) JOIN exam.registration r USING (registration_id)
  JOIN exam.exam_session s USING (session_id)
  JOIN exam.exam_question q ON q.exam_id = s.exam_id AND q.position = x.position
  JOIN exam.question qq ON qq.question_id = q.question_id
  LEFT JOIN exam.marking_pass p ON p.answer_id = x.answer_id AND p.pass_no = 1
  WHERE qq.question_type = 'OPEN_ENDED'
    AND num_nonnulls(x.selected_label, x.numeric_response, x.text_response) = 0
    AND ((p.answer_id IS NULL AND r.status IN ('SUBMITTED', 'GRADED'))
         OR p.marker_id IS NOT NULL
         OR p.points <> 0);
  IF n > 0 THEN failures := failures || format(E'\n  A13 blank open-ended answer without an automatic 0-point first pass: %s', n); END IF;

  -- BR8: awarded points per answer between 0 and the exam question's points
  SELECT count(*) INTO n FROM (
    SELECT x.answer_id, q.points, sum(p.points) AS awarded
    FROM exam.answer x
    JOIN exam.attempt a USING (attempt_id) JOIN exam.registration r USING (registration_id)
    JOIN exam.exam_session s USING (session_id)
    JOIN exam.exam_question q ON q.exam_id = s.exam_id AND q.position = x.position
    JOIN exam.marking_pass p ON p.answer_id = x.answer_id
    GROUP BY x.answer_id, q.points) t
  WHERE awarded < 0 OR awarded > points;
  IF n > 0 THEN failures := failures || format(E'\n  BR8 awarded points outside [0, question points]: %s', n); END IF;

  -- BR7: GRADED registrations: every answer marked, final_score = sum of passes
  SELECT count(*) INTO n FROM exam.registration r JOIN exam.attempt a USING (registration_id)
  WHERE r.status = 'GRADED'
    AND (EXISTS (SELECT 1 FROM exam.answer x WHERE x.attempt_id = a.attempt_id
                 AND NOT EXISTS (SELECT 1 FROM exam.marking_pass p WHERE p.answer_id = x.answer_id))
         OR r.final_score <> (SELECT coalesce(sum(p.points), 0) FROM exam.answer x
                              JOIN exam.marking_pass p ON p.answer_id = x.answer_id WHERE x.attempt_id = a.attempt_id));
  IF n > 0 THEN failures := failures || format(E'\n  BR7 graded registration with unmarked answer or wrong final_score: %s', n); END IF;

  -- BR9: exam total_points = sum of exam_question points
  SELECT count(*) INTO n FROM exam.exam e
  WHERE e.total_points <> (SELECT coalesce(sum(q.points), 0) FROM exam.exam_question q WHERE q.exam_id = e.exam_id);
  IF n > 0 THEN failures := failures || format(E'\n  BR9 total_points <> sum of exam_question points: %s', n); END IF;

  -- BR9: payments <= fee; A10: fee copied from the exam (0 for exams without a fee)
  SELECT count(*) INTO n FROM exam.registration r
  WHERE (SELECT coalesce(sum(p.amount), 0) FROM exam.payment p WHERE p.registration_id = r.registration_id) > r.fee_amount;
  IF n > 0 THEN failures := failures || format(E'\n  BR9 payments exceed fee: %s', n); END IF;

  SELECT count(*) INTO n FROM exam.registration r JOIN exam.exam_session s USING (session_id) JOIN exam.exam e USING (exam_id)
  WHERE e.fee IS NULL AND r.fee_amount <> 0;
  IF n > 0 THEN failures := failures || format(E'\n  A10 fee_amount on an exam without a fee: %s', n); END IF;

  -- BR5/A22: sessions of published exams have at least ceil(capacity/40) ASSIGNED proctors
  SELECT count(*) INTO n FROM exam.exam_session s JOIN exam.exam e USING (exam_id)
  WHERE e.status <> 'DRAFT'
    AND (SELECT count(*) FROM exam.proctor_assignment pa WHERE pa.session_id = s.session_id AND pa.status = 'ASSIGNED')
        < ceil(s.capacity / 40.0);
  IF n > 0 THEN failures := failures || format(E'\n  BR5 session with too few ASSIGNED proctors: %s', n); END IF;

  -- exam status: CLOSED exactly when it has sessions and all are FINALIZED (BR7)
  SELECT count(*) INTO n FROM exam.exam e
  WHERE (e.status = 'CLOSED') <> (EXISTS (SELECT 1 FROM exam.exam_session s WHERE s.exam_id = e.exam_id)
                                  AND NOT EXISTS (SELECT 1 FROM exam.exam_session s WHERE s.exam_id = e.exam_id AND s.status <> 'FINALIZED'));
  IF n > 0 THEN failures := failures || format(E'\n  BR7 exam CLOSED status inconsistent with its sessions: %s', n); END IF;

  -- appeals: only on answers of GRADED registrations, within 7 days after finalization;
  -- an appeal pass belongs to an ACCEPTED appeal (A16)
  SELECT count(*) INTO n FROM exam.appeal ap
  JOIN exam.answer x USING (answer_id) JOIN exam.attempt a USING (attempt_id)
  JOIN exam.registration r USING (registration_id) JOIN exam.exam_session s USING (session_id)
  WHERE r.status <> 'GRADED' OR s.finalized_at IS NULL
     OR ap.submitted_at < s.finalized_at OR ap.submitted_at > s.finalized_at + interval '7 days';
  IF n > 0 THEN failures := failures || format(E'\n  appeal outside the 7-day window or on an ungraded answer: %s', n); END IF;

  SELECT count(*) INTO n FROM exam.marking_pass p JOIN exam.appeal ap USING (appeal_id) WHERE ap.status <> 'ACCEPTED';
  IF n > 0 THEN failures := failures || format(E'\n  A16 marking pass linked to a non-ACCEPTED appeal: %s', n); END IF;

  -- A2: coordinator is NULL exactly for department heads
  SELECT count(*) INTO n FROM exam.instructor i
  WHERE (i.coordinator_id IS NULL) <> EXISTS (SELECT 1 FROM exam.department d WHERE d.head_instructor_id = i.instructor_id);
  IF n > 0 THEN failures := failures || format(E'\n  A2 coordinator NULL not exactly for heads: %s', n); END IF;

  -- question type consistency (requirements.md section 8 / BR4 checks)
  SELECT count(*) INTO n FROM exam.answer_key k JOIN exam.question q USING (question_id)
  WHERE (q.question_type IN ('MULTIPLE_CHOICE', 'TRUE_FALSE') AND k.correct_label IS NULL)
     OR (q.question_type = 'NUMERIC' AND k.expected_value IS NULL)
     OR (q.question_type = 'OPEN_ENDED' AND k.model_answer IS NULL);
  IF n > 0 THEN failures := failures || format(E'\n  answer key form does not match question type: %s', n); END IF;

  SELECT count(*) INTO n FROM exam.question_version v JOIN exam.question q USING (question_id)
  WHERE (v.numeric_unit IS NOT NULL AND q.question_type <> 'NUMERIC')
     OR (v.max_words IS NOT NULL AND q.question_type <> 'OPEN_ENDED')
     OR (q.question_type = 'MULTIPLE_CHOICE' AND (SELECT count(*) FROM exam.question_option o
                                                  WHERE o.question_id = v.question_id AND o.version_no = v.version_no) < 2)
     OR (q.question_type = 'TRUE_FALSE' AND (SELECT string_agg(o.label, '' ORDER BY o.label) FROM exam.question_option o
                                             WHERE o.question_id = v.question_id AND o.version_no = v.version_no) IS DISTINCT FROM 'AB')
     OR (q.question_type IN ('NUMERIC', 'OPEN_ENDED') AND EXISTS (SELECT 1 FROM exam.question_option o
                                                                  WHERE o.question_id = v.question_id AND o.version_no = v.version_no));
  IF n > 0 THEN failures := failures || format(E'\n  version settings/options do not match question type: %s', n); END IF;

  -- every version used in an exam has an answer key (BR4)
  SELECT count(*) INTO n FROM exam.exam_question q
  WHERE NOT EXISTS (SELECT 1 FROM exam.answer_key k WHERE k.question_id = q.question_id AND k.version_no = q.version_no);
  IF n > 0 THEN failures := failures || format(E'\n  exam question version without answer key: %s', n); END IF;

  IF failures <> '' THEN
    RAISE EXCEPTION 'invariants FAILED:%', failures;
  END IF;
  -- Not covered here: audit-log consistency (BR11, tests/seed_checks.sql and sql/20_tests.sql),
  -- BR12 privileges (sql/21_security_tests.sql) and the order of status changes
  -- (BR3, enforced by triggers and tested in sql/20_tests.sql).
  RAISE NOTICE 'PASS  invariants: all 28 implemented invariant checks passed (% sessions, % registrations)',
    (SELECT count(*) FROM exam.exam_session), (SELECT count(*) FROM exam.registration);
END $$;
