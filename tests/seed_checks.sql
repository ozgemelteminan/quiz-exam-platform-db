-- =====================================================================
-- tests/seed_checks.sql
-- Checks of the sample data (Part D) that tests/invariants.sql does not
-- cover: the scenario's minimum volumes, the 2026 activity window, the
-- order of events ("nothing happens before the thing it depends on"), the
-- audit log (chronology and old/new chains) and simple realism rules.
-- Any failure raises an exception.
-- The audit-log checks are a function, pg_temp.audit_problems(); negative
-- tests at the end break the audit log in five ways (a key correction
-- before its version, a broken old/new chain with a wrong last value, a
-- marked answer without audit rows, a missing intermediate row, a graded
-- registration without its grade audit) and show that each is reported.
-- Everything is rolled back.
-- Modes: inside build.sh (psql -v in_build=1) it runs between SAVEPOINT and
-- ROLLBACK TO SAVEPOINT; standalone it runs in its own BEGIN / ROLLBACK.
-- =====================================================================

\set ON_ERROR_STOP on
\if :{?in_build}
SAVEPOINT seed_checks;
\else
BEGIN;
\endif

-- audit log (BR11) consistency; returns '' when there is no problem
CREATE FUNCTION pg_temp.audit_problems() RETURNS text LANGUAGE plpgsql AS $f$
DECLARE
  n bigint;
  problems text := '';
BEGIN
  -- an answer-key correction names an existing version and happens after the version was created
  SELECT count(*) INTO n
  FROM exam.audit_log l
  LEFT JOIN exam.question q ON q.question_code = split_part(l.record_key, ' ', 2)
  LEFT JOIN exam.question_version v ON v.question_id = q.question_id
                                   AND v.version_no::text = split_part(l.record_key, ' ', 4)
  WHERE l.table_name = 'answer_key' AND (v.question_id IS NULL OR l.changed_at < v.created_at);
  IF n > 0 THEN problems := problems || format(E'\n  audit: answer-key correction before its version exists: %s', n); END IF;

  -- old/new chain: each change starts from the value the previous change of the same column left
  SELECT count(*) INTO n FROM (
    SELECT old_value, lag(new_value) OVER w AS previous_new, row_number() OVER w AS k
    FROM exam.audit_log
    WINDOW w AS (PARTITION BY table_name, record_key, column_name ORDER BY changed_at, log_id)) c
  WHERE k > 1 AND c.old_value IS DISTINCT FROM c.previous_new;
  IF n > 0 THEN problems := problems || format(E'\n  audit: old value does not continue the previous change: %s', n); END IF;

  -- the last audited value is the current value
  SELECT count(*) INTO n FROM (
    SELECT DISTINCT ON (record_key) record_key, new_value
    FROM exam.audit_log WHERE table_name = 'registration' AND column_name = 'final_score'
    ORDER BY record_key, changed_at DESC, log_id DESC) l
  JOIN exam.registration g ON g.registration_id = split_part(l.record_key, ' ', 2)::int
  WHERE g.final_score IS DISTINCT FROM l.new_value::numeric;
  IF n > 0 THEN problems := problems || format(E'\n  audit: last audited grade differs from final_score: %s', n); END IF;

  SELECT count(*) INTO n FROM (
    SELECT DISTINCT ON (record_key) record_key, new_value
    FROM exam.audit_log WHERE table_name = 'marking_pass' AND column_name = 'awarded_total'
    ORDER BY record_key, changed_at DESC, log_id DESC) l
  WHERE l.new_value::numeric IS DISTINCT FROM
        (SELECT sum(p.points) FROM exam.marking_pass p WHERE p.answer_id = split_part(l.record_key, ' ', 2)::int);
  IF n > 0 THEN problems := problems || format(E'\n  audit: last audited awarded total differs from the passes: %s', n); END IF;

  SELECT count(*) INTO n FROM (
    SELECT DISTINCT ON (record_key) record_key, new_value
    FROM exam.audit_log WHERE table_name = 'answer_key' AND column_name = 'model_answer'
    ORDER BY record_key, changed_at DESC, log_id DESC) l
  JOIN exam.question q ON q.question_code = split_part(l.record_key, ' ', 2)
  JOIN exam.answer_key k ON k.question_id = q.question_id AND k.version_no::text = split_part(l.record_key, ' ', 4)
  WHERE k.model_answer IS DISTINCT FROM l.new_value #>> '{}';
  IF n > 0 THEN problems := problems || format(E'\n  audit: last audited model answer differs from the key: %s', n); END IF;

  -- every grade and every marked answer has its audit trail
  SELECT count(*) INTO n FROM exam.registration g
  WHERE g.status = 'GRADED'
    AND NOT EXISTS (SELECT 1 FROM exam.audit_log l WHERE l.table_name = 'registration'
                    AND l.record_key = 'registration ' || g.registration_id AND l.column_name = 'final_score');
  IF n > 0 THEN problems := problems || format(E'\n  audit: graded registration without audit row: %s', n); END IF;

  SELECT count(*) INTO n FROM (SELECT DISTINCT answer_id FROM exam.marking_pass) p
  WHERE NOT EXISTS (SELECT 1 FROM exam.audit_log l WHERE l.table_name = 'marking_pass'
                    AND l.record_key = 'answer ' || p.answer_id AND l.column_name = 'awarded_total');
  IF n > 0 THEN problems := problems || format(E'\n  audit: marked answer without audit row: %s', n); END IF;

  -- one awarded-total audit row per marking pass (a missing intermediate row could otherwise
  -- leave the chain and the last value looking right)
  SELECT count(*) INTO n
  FROM (SELECT answer_id, count(*) AS c FROM exam.marking_pass GROUP BY answer_id) p
  FULL JOIN (SELECT split_part(record_key, ' ', 2)::int AS answer_id, count(*) AS c
             FROM exam.audit_log WHERE table_name = 'marking_pass' AND column_name = 'awarded_total'
             GROUP BY 1) a USING (answer_id)
  WHERE p.c IS DISTINCT FROM a.c;
  IF n > 0 THEN problems := problems || format(E'\n  audit: answers whose audit rows do not match their marking passes one to one: %s', n); END IF;
  RETURN problems;
END $f$;

DO $$
DECLARE
  n bigint;
  failures text := '';
  r record;
BEGIN
  -- minimum volumes of the S2 catalog entry
  FOR r IN
    SELECT * FROM (VALUES
      ('campuses',                         (SELECT count(*) FROM exam.campus), 3),
      ('rooms',                            (SELECT count(*) FROM exam.room), 12),
      ('departments',                      (SELECT count(*) FROM exam.department), 5),
      ('instructors',                      (SELECT count(*) FROM exam.instructor), 30),
      ('students',                         (SELECT count(*) FROM exam.student), 200),
      ('student home cities',              (SELECT count(DISTINCT home_city) FROM exam.student), 8),
      ('courses',                          (SELECT count(*) FROM exam.course), 15),
      ('enrolments',                       (SELECT count(*) FROM exam.enrolment), 800),
      ('topics',                           (SELECT count(*) FROM exam.topic), 30),
      ('questions',                        (SELECT count(*) FROM exam.question), 250),
      ('question types',                   (SELECT count(DISTINCT question_type) FROM exam.question), 4),
      ('questions with two versions',      (SELECT count(*) FROM (SELECT question_id FROM exam.question_version
                                                                  GROUP BY question_id HAVING count(*) >= 2) x), 30),
      ('options',                          (SELECT count(*) FROM exam.question_option), 600),
      ('exams',                            (SELECT count(*) FROM exam.exam), 30),
      ('exam questions',                   (SELECT count(*) FROM exam.exam_question), 300),
      ('exam sessions',                    (SELECT count(*) FROM exam.exam_session), 40),
      ('proctor assignments',              (SELECT count(*) FROM exam.proctor_assignment), 70),
      ('registrations',                    (SELECT count(*) FROM exam.registration), 600),
      ('attempts',                         (SELECT count(*) FROM exam.attempt), 550),
      ('payments',                         (SELECT count(*) FROM exam.payment), 100),
      ('appeals',                          (SELECT count(*) FROM exam.appeal), 50)
    ) v(what, actual, minimum)
  LOOP
    IF r.actual < r.minimum THEN
      failures := failures || format(E'\n  volume: %s = %s, minimum %s', r.what, r.actual, r.minimum);
    END IF;
  END LOOP;

  -- answers: one for every exam question of every attempt
  SELECT count(*) INTO n FROM exam.attempt a
  JOIN exam.registration g USING (registration_id) JOIN exam.exam_session s USING (session_id)
  WHERE (SELECT count(*) FROM exam.answer x WHERE x.attempt_id = a.attempt_id)
     <> (SELECT count(*) FROM exam.exam_question q WHERE q.exam_id = s.exam_id);
  IF n > 0 THEN failures := failures || format(E'\n  attempts without one answer per exam question: %s', n); END IF;

  -- 2026 activity window; only SCHEDULED sessions (January 2027) start later
  SELECT count(*) INTO n FROM (
    SELECT enrolled_at AS t FROM exam.enrolment
    UNION ALL SELECT registered_at FROM exam.registration
    UNION ALL SELECT cancelled_at FROM exam.registration WHERE cancelled_at IS NOT NULL
    UNION ALL SELECT graded_at FROM exam.registration WHERE graded_at IS NOT NULL
    UNION ALL SELECT paid_at FROM exam.payment
    UNION ALL SELECT created_at FROM exam.seat_movement
    UNION ALL SELECT checked_in_at FROM exam.attempt
    UNION ALL SELECT marked_at FROM exam.marking_pass
    UNION ALL SELECT submitted_at FROM exam.appeal
    UNION ALL SELECT decided_at FROM exam.appeal WHERE decided_at IS NOT NULL
    UNION ALL SELECT changed_at FROM exam.audit_log
    UNION ALL SELECT created_at FROM exam.exam
    UNION ALL SELECT finalized_at FROM exam.exam_session WHERE finalized_at IS NOT NULL) x
  WHERE t < '2026-01-01 00:00+03' OR t >= '2027-01-01 00:00+03';
  IF n > 0 THEN failures := failures || format(E'\n  activity outside 2026: %s', n); END IF;

  SELECT count(*) INTO n FROM exam.exam_session
  WHERE starts_at < '2026-01-01 00:00+03' OR (starts_at >= '2027-01-01 00:00+03' AND status <> 'SCHEDULED');
  IF n > 0 THEN failures := failures || format(E'\n  session outside 2026 that is not a scheduled January session: %s', n); END IF;

  -- order of events
  SELECT count(*) INTO n FROM exam.question_version v JOIN exam.question q USING (question_id)
  WHERE v.created_at < q.created_at;
  IF n > 0 THEN failures := failures || format(E'\n  version older than its question: %s', n); END IF;

  SELECT count(*) INTO n FROM exam.exam_question eq JOIN exam.exam e USING (exam_id)
  JOIN exam.question_version v USING (question_id, version_no) JOIN exam.question q USING (question_id)
  WHERE v.created_at > e.created_at OR (q.retired_at IS NOT NULL AND q.retired_at < e.created_at);
  IF n > 0 THEN failures := failures || format(E'\n  exam uses a version created later or a question retired earlier: %s', n); END IF;

  SELECT count(*) INTO n FROM exam.exam_session s JOIN exam.exam e USING (exam_id)
  JOIN exam.seat_movement m ON m.session_id = s.session_id AND m.movement_type = 'OPEN'
  WHERE m.created_at < e.created_at OR m.created_at >= s.starts_at;
  IF n > 0 THEN failures := failures || format(E'\n  session opened before its exam was created or after its start: %s', n); END IF;

  SELECT count(*) INTO n FROM exam.registration g
  JOIN exam.seat_movement o ON o.session_id = g.session_id AND o.movement_type = 'OPEN'
  JOIN exam.seat_movement m ON m.registration_id = g.registration_id AND m.movement_type = 'REGISTER'
  WHERE g.registered_at < o.created_at OR m.created_at <> g.registered_at;
  IF n > 0 THEN failures := failures || format(E'\n  registration before the session opened or ledger time mismatch: %s', n); END IF;

  SELECT count(*) INTO n FROM exam.registration g
  JOIN exam.seat_movement m ON m.registration_id = g.registration_id AND m.movement_type = 'CANCEL'
  WHERE m.created_at <> g.cancelled_at OR g.cancelled_at <= g.registered_at;
  IF n > 0 THEN failures := failures || format(E'\n  cancellation before registration or ledger time mismatch: %s', n); END IF;

  SELECT count(*) INTO n FROM exam.proctor_assignment p JOIN exam.exam_session s USING (session_id)
  WHERE p.assigned_at >= s.starts_at OR p.withdrawn_at <= p.assigned_at OR p.withdrawn_at >= s.starts_at;
  IF n > 0 THEN failures := failures || format(E'\n  proctor assigned or withdrawn at an impossible time: %s', n); END IF;

  SELECT count(*) INTO n FROM exam.attempt a
  JOIN exam.registration g USING (registration_id) JOIN exam.exam_session s USING (session_id) JOIN exam.exam e USING (exam_id)
  WHERE a.checked_in_at < g.registered_at OR a.checked_in_at < s.starts_at - interval '1 hour'
     OR a.checked_in_at > s.starts_at OR a.submitted_at > s.starts_at + e.duration_minutes * interval '1 minute';
  IF n > 0 THEN failures := failures || format(E'\n  attempt outside its session time: %s', n); END IF;

  SELECT count(*) INTO n FROM exam.answer x JOIN exam.attempt a USING (attempt_id)
  WHERE x.answered_at < a.checked_in_at OR x.answered_at > a.submitted_at;
  IF n > 0 THEN failures := failures || format(E'\n  answer outside its attempt: %s', n); END IF;

  SELECT count(*) INTO n FROM exam.marking_pass p
  JOIN exam.answer x USING (answer_id) JOIN exam.attempt a USING (attempt_id)
  JOIN exam.registration g USING (registration_id) JOIN exam.exam_session s USING (session_id)
  LEFT JOIN exam.appeal ap ON ap.appeal_id = p.appeal_id
  WHERE p.marked_at < a.submitted_at
     OR (p.appeal_id IS NULL AND p.marked_at > s.finalized_at)
     OR (p.appeal_id IS NOT NULL AND p.marked_at < ap.decided_at);
  IF n > 0 THEN failures := failures || format(E'\n  marking pass at an impossible time: %s', n); END IF;

  SELECT count(*) INTO n FROM exam.registration g JOIN exam.exam_session s USING (session_id)
  WHERE (g.status = 'GRADED' AND g.graded_at <> s.finalized_at) OR s.finalized_at <= s.starts_at;
  IF n > 0 THEN failures := failures || format(E'\n  grade not written at finalization, or finalized before the start: %s', n); END IF;

  SELECT count(*) INTO n FROM exam.appeal WHERE decided_at < submitted_at;
  IF n > 0 THEN failures := failures || format(E'\n  appeal decided before it was filed: %s', n); END IF;

  SELECT count(*) INTO n FROM exam.payment p JOIN exam.registration g USING (registration_id)
  WHERE p.paid_at < g.registered_at OR g.status = 'CANCELLED' OR g.fee_amount = 0;
  IF n > 0 THEN failures := failures || format(E'\n  payment before registration, for a cancelled or free registration: %s', n); END IF;

  SELECT count(*) INTO n FROM exam.instructor WHERE hired_on > '2026-01-01';
  IF n > 0 THEN failures := failures || format(E'\n  instructor hired after the start of the data year: %s', n); END IF;

  -- realism: no placeholder names, no zero fees
  SELECT count(*) INTO n FROM (
    SELECT first_name || last_name AS s FROM exam.student
    UNION ALL SELECT first_name || last_name FROM exam.instructor
    UNION ALL SELECT name FROM exam.campus
    UNION ALL SELECT title FROM exam.course) x
  WHERE s ~ '[0-9]';
  IF n > 0 THEN failures := failures || format(E'\n  names containing digits (placeholder data): %s', n); END IF;

  SELECT count(*) INTO n FROM exam.exam WHERE fee IS NOT NULL AND fee <= 0;
  IF n > 0 THEN failures := failures || format(E'\n  exam with a fee of 0: %s', n); END IF;

  failures := failures || pg_temp.audit_problems();

  IF failures <> '' THEN
    RAISE EXCEPTION 'seed checks FAILED:%', failures;
  END IF;
  RAISE NOTICE 'PASS  seed checks: minimum volumes, 2026 window, order of events, audit log and realism (% registrations, % answers, % audit rows)',
    (SELECT count(*) FROM exam.registration), (SELECT count(*) FROM exam.answer), (SELECT count(*) FROM exam.audit_log);
END $$;

-- negative tests: pg_temp.audit_problems() must report broken audit rows
DO $$
DECLARE
  id bigint;
  res text;
  qcode text;
  vcreated timestamptz;
  rkey text;
  last_new text;
BEGIN
  -- 1. an answer-key correction dated before its version was created
  SELECT q.question_code, v.created_at INTO qcode, vcreated
  FROM exam.question q JOIN exam.question_version v USING (question_id)
  WHERE v.version_no = 2 ORDER BY q.question_id LIMIT 1;
  INSERT INTO exam.audit_log (table_name, record_key, column_name, old_value, new_value, changed_by, changed_at)
  VALUES ('answer_key', 'question ' || qcode || ' version 2', 'model_answer', '"x"', '"y"', 'seed_checks', vcreated - interval '1 day')
  RETURNING log_id INTO id;
  res := pg_temp.audit_problems();
  DELETE FROM exam.audit_log WHERE log_id = id;
  IF res NOT LIKE '%answer-key correction before its version exists: 1%' THEN
    RAISE EXCEPTION 'FAIL  audit negative test 1: a correction before its version was not reported (%)', res;
  END IF;
  RAISE NOTICE 'PASS  audit negative test: a key correction dated before its version is reported';

  -- 2. a grade change whose old value is not the previous new value (and leaves a wrong last value)
  SELECT DISTINCT ON (record_key) record_key, new_value INTO rkey, last_new
  FROM exam.audit_log WHERE table_name = 'registration' AND column_name = 'final_score'
  ORDER BY record_key, changed_at DESC, log_id DESC LIMIT 1;
  INSERT INTO exam.audit_log (table_name, record_key, column_name, old_value, new_value, changed_by, changed_at)
  VALUES ('registration', rkey, 'final_score', to_jsonb(last_new::numeric + 3), to_jsonb(last_new::numeric + 4),
          'seed_checks', '2026-12-31 23:00+03')
  RETURNING log_id INTO id;
  res := pg_temp.audit_problems();
  DELETE FROM exam.audit_log WHERE log_id = id;
  IF res NOT LIKE '%old value does not continue the previous change: 1%'
     OR res NOT LIKE '%last audited grade differs from final_score: 1%' THEN
    RAISE EXCEPTION 'FAIL  audit negative test 2: a broken chain was not reported (%)', res;
  END IF;
  RAISE NOTICE 'PASS  audit negative test: a grade change that breaks the old/new chain is reported';

  -- 3. a marked answer whose whole audit trail is missing
  BEGIN
    DELETE FROM exam.audit_log
    WHERE table_name = 'marking_pass'
      AND record_key = (SELECT 'answer ' || min(answer_id) FROM exam.marking_pass);
    res := pg_temp.audit_problems();
    RAISE EXCEPTION USING ERRCODE = 'ZZ002';          -- undo the delete
  EXCEPTION WHEN SQLSTATE 'ZZ002' THEN NULL;
  END;
  IF res NOT LIKE '%marked answer without audit row: 1%'
     OR res NOT LIKE '%do not match their marking passes one to one: 1%' THEN
    RAISE EXCEPTION 'FAIL  audit negative test 3: a missing audit trail was not reported (%)', res;
  END IF;
  RAISE NOTICE 'PASS  audit negative test: a marked answer without any audit row is reported';

  -- 4. one intermediate audit row missing for an answer with several passes
  BEGIN
    DELETE FROM exam.audit_log
    WHERE log_id = (SELECT min(l.log_id) FROM exam.audit_log l
                    WHERE l.table_name = 'marking_pass'
                      AND l.record_key = (SELECT 'answer ' || min(answer_id) FROM exam.marking_pass WHERE pass_no = 2));
    res := pg_temp.audit_problems();
    RAISE EXCEPTION USING ERRCODE = 'ZZ002';
  EXCEPTION WHEN SQLSTATE 'ZZ002' THEN NULL;
  END;
  IF res NOT LIKE '%do not match their marking passes one to one: 1%' THEN
    RAISE EXCEPTION 'FAIL  audit negative test 4: a missing intermediate audit row was not reported (%)', res;
  END IF;
  RAISE NOTICE 'PASS  audit negative test: a missing intermediate audit row of a marked answer is reported';

  -- 5. a graded registration whose grade audit is missing
  BEGIN
    DELETE FROM exam.audit_log
    WHERE table_name = 'registration'
      AND record_key = (SELECT 'registration ' || min(registration_id) FROM exam.registration WHERE status = 'GRADED');
    res := pg_temp.audit_problems();
    RAISE EXCEPTION USING ERRCODE = 'ZZ002';
  EXCEPTION WHEN SQLSTATE 'ZZ002' THEN NULL;
  END;
  IF res NOT LIKE '%graded registration without audit row: 1%' THEN
    RAISE EXCEPTION 'FAIL  audit negative test 5: a graded registration without audit row was not reported (%)', res;
  END IF;
  RAISE NOTICE 'PASS  audit negative test: a graded registration without its grade audit is reported';

  IF pg_temp.audit_problems() <> '' THEN
    RAISE EXCEPTION 'FAIL  audit negative tests did not clean up';
  END IF;
END $$;

\if :{?in_build}
ROLLBACK TO SAVEPOINT seed_checks;
RELEASE SAVEPOINT seed_checks;
\else
ROLLBACK;
\endif
