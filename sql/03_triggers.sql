-- =====================================================================
-- CMPE351 Project 03 - S2 Quiz & Exam Platform (Pusula Academy)
-- 03_triggers.sql : triggers that enforce the business rules
--
-- Part 1 of the Final milestone: the structural rules.
--   BR1  capacity <= room seats; a room cannot shrink below a scheduled session
--   BR6  seat ledger: a new session gets its OPEN row, every ledger row
--        updates free_seats, the ledger is append-only
--   A9   exam life cycle DRAFT -> PUBLISHED -> CLOSED; questions change only
--        in DRAFT; no session for a CLOSED exam
--   A12  a session's capacity is fixed; room and start move only while it is
--        SCHEDULED and has no active registration
--   BR4  question versions and their options are immutable; an exam question
--        keeps its version and points; the default points fill an omitted value
--   BR9  exam.total_points = sum of the exam questions; payments <= fee
--   A4/A18 type-specific version settings and answer-key forms
--
-- Design: docs/requirements.md §4 (rule table) and §4.1 (lock protocol).
-- Lock-then-check: rows are locked in one statement and checked in the
-- next, in the order exam -> question_version / room -> exam_session ->
-- student -> registration -> answer. Those triggers refuse to run outside
-- READ COMMITTED (A21).
-- Every function sets its own search_path (exam, then pg_temp last), so it
-- works the same whatever search_path the calling session uses, and a
-- temporary object cannot shadow a table name.
-- Errors are raised with SQLSTATE P0001 and a message that names the rule
-- and the values involved, e.g.
--   session capacity 61 exceeds the 60 seats of room KDK-C301 (BR1)
-- =====================================================================

SET search_path = exam;

-- ---------------------------------------------------------------------
-- A21: lock-then-check needs a fresh snapshot per statement
-- ---------------------------------------------------------------------
CREATE FUNCTION require_read_committed(operation text) RETURNS void
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
BEGIN
  IF current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION '% must run at READ COMMITTED, not % (A21)',
                    operation, upper(current_setting('transaction_isolation'))
      USING ERRCODE = 'invalid_transaction_state',
            HINT = 'The lock-then-check protocol (requirements.md §4.1) needs a new snapshot for every statement.';
  END IF;
END $$;

-- =====================================================================
-- exam: life cycle (A9) and total points (BR9)
-- =====================================================================
CREATE FUNCTION trg_exam_insert() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
BEGIN
  IF NEW.status <> 'DRAFT' THEN
    RAISE EXCEPTION 'a new exam starts as DRAFT, not % (A9)', NEW.status;
  END IF;
  IF NEW.total_points <> 0 THEN
    RAISE EXCEPTION 'a new exam has no questions yet, so its total points are 0, not % (BR9)', NEW.total_points;
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER trg_exam_insert BEFORE INSERT ON exam
  FOR EACH ROW EXECUTE FUNCTION trg_exam_insert();

CREATE FUNCTION trg_exam_update() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
DECLARE
  n_sessions  int;
  n_questions int;
  bad         record;
BEGIN
  -- BR9: the total is maintained by trg_exam_total_points only
  IF NEW.total_points <> OLD.total_points AND pg_trigger_depth() < 2 THEN
    RAISE EXCEPTION 'exam % total points are the sum of its questions and cannot be set directly (BR9)', OLD.exam_code;
  END IF;

  -- what registrations and grades were based on does not change after publishing
  IF OLD.status <> 'DRAFT'
     AND (NEW.course_id, NEW.exam_type, NEW.fee, NEW.pass_mark, NEW.duration_minutes)
         IS DISTINCT FROM (OLD.course_id, OLD.exam_type, OLD.fee, OLD.pass_mark, OLD.duration_minutes) THEN
    RAISE EXCEPTION 'exam % is %: course, type, fee, pass mark and duration are fixed (A9)', OLD.exam_code, OLD.status;
  END IF;

  IF NEW.status IS DISTINCT FROM OLD.status THEN
    IF OLD.status = 'DRAFT' AND NEW.status = 'PUBLISHED' THEN
      -- the UPDATE has locked the exam row (lock order 1); sessions and questions
      -- are added under the same lock, so the counts below are stable
      SELECT count(*) INTO n_sessions FROM exam_session WHERE exam_id = OLD.exam_id;
      SELECT count(*) INTO n_questions FROM exam_question WHERE exam_id = OLD.exam_id;
      IF n_sessions = 0 OR n_questions = 0 THEN
        RAISE EXCEPTION 'exam % cannot be published: % session(s) and % question(s); at least one of each is needed (A9)',
                        OLD.exam_code, n_sessions, n_questions;
      END IF;
      -- A22: every session already has its proctors
      SELECT s.session_id, r.room_code, s.capacity,
             (SELECT count(*) FROM proctor_assignment p
              WHERE p.session_id = s.session_id AND p.status = 'ASSIGNED') AS assigned
        INTO bad
      FROM exam_session s JOIN room r USING (room_id)
      WHERE s.exam_id = OLD.exam_id
        AND (SELECT count(*) FROM proctor_assignment p
             WHERE p.session_id = s.session_id AND p.status = 'ASSIGNED') < ceil(s.capacity / 40.0)
      ORDER BY s.session_id
      LIMIT 1;
      IF FOUND THEN
        RAISE EXCEPTION 'exam % cannot be published: session % in room % has % assigned proctor(s), capacity % needs % (A22)',
                        OLD.exam_code, bad.session_id, bad.room_code, bad.assigned, bad.capacity, ceil(bad.capacity / 40.0);
      END IF;
    ELSIF OLD.status = 'PUBLISHED' AND NEW.status = 'CLOSED' THEN
      IF EXISTS (SELECT 1 FROM exam_session WHERE exam_id = OLD.exam_id AND status <> 'FINALIZED') THEN
        RAISE EXCEPTION 'exam % cannot be closed while it has a session that is not finalized (A9, BR7)', OLD.exam_code;
      END IF;
    ELSE
      RAISE EXCEPTION 'exam % cannot go from % to %: the life cycle is DRAFT -> PUBLISHED -> CLOSED (A9)',
                      OLD.exam_code, OLD.status, NEW.status;
    END IF;
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER trg_exam_update BEFORE UPDATE ON exam
  FOR EACH ROW EXECUTE FUNCTION trg_exam_update();

-- =====================================================================
-- question bank: versions and options are immutable (A5, BR4),
-- settings and keys match the question type (A4, A18)
-- =====================================================================
-- A4: a question's type is fixed when it is created (its versions, options
-- and key depend on it)
CREATE FUNCTION trg_question_type_fixed() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
BEGIN
  IF NEW.question_type IS DISTINCT FROM OLD.question_type THEN
    RAISE EXCEPTION 'question % is %: the type of a question is fixed when it is created (A4)',
                    OLD.question_code, OLD.question_type;
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER trg_question_type_fixed BEFORE UPDATE OF question_type ON question
  FOR EACH ROW EXECUTE FUNCTION trg_question_type_fixed();

CREATE FUNCTION trg_version_immutable() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
BEGIN
  RAISE EXCEPTION 'question % version % is immutable: % on % is not allowed; create version % instead (A5, BR4)',
                  OLD.question_id, OLD.version_no, TG_OP, TG_TABLE_NAME, OLD.version_no + 1;
END $$;

CREATE TRIGGER trg_version_immutable BEFORE UPDATE OR DELETE ON question_version
  FOR EACH ROW EXECUTE FUNCTION trg_version_immutable();
CREATE TRIGGER trg_option_immutable BEFORE UPDATE OR DELETE ON question_option
  FOR EACH ROW EXECUTE FUNCTION trg_version_immutable();

CREATE FUNCTION trg_version_insert() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
DECLARE
  q record;
  next_no int;
BEGIN
  SELECT question_code, question_type INTO q FROM question WHERE question_id = NEW.question_id;
  IF NOT FOUND THEN
    RETURN NEW;                                   -- the foreign key reports it
  END IF;
  SELECT coalesce(max(version_no), 0) + 1 INTO next_no FROM question_version WHERE question_id = NEW.question_id;
  IF NEW.version_no <> next_no THEN
    RAISE EXCEPTION 'question % gets version %, not % (A5)', q.question_code, next_no, NEW.version_no;
  END IF;
  IF NEW.numeric_unit IS NOT NULL AND q.question_type <> 'NUMERIC' THEN
    RAISE EXCEPTION 'question % is %: only NUMERIC questions have a unit (A4)', q.question_code, q.question_type;
  END IF;
  IF NEW.max_words IS NOT NULL AND q.question_type <> 'OPEN_ENDED' THEN
    RAISE EXCEPTION 'question % is %: only OPEN_ENDED questions have a word limit (A4)', q.question_code, q.question_type;
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER trg_version_insert BEFORE INSERT ON question_version
  FOR EACH ROW EXECUTE FUNCTION trg_version_insert();

-- options can be added only while no exam uses the version (A5)
CREATE FUNCTION trg_option_insert() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
DECLARE
  q record;
  used_by text;
BEGIN
  PERFORM require_read_committed('adding an option');
  PERFORM 1 FROM question_version                  -- lock order 1a
  WHERE question_id = NEW.question_id AND version_no = NEW.version_no
  FOR NO KEY UPDATE;
  SELECT question_code, question_type INTO q FROM question WHERE question_id = NEW.question_id;
  IF NOT FOUND THEN
    RETURN NEW;
  END IF;
  IF q.question_type NOT IN ('MULTIPLE_CHOICE', 'TRUE_FALSE') THEN
    RAISE EXCEPTION 'question % is %: only MULTIPLE_CHOICE and TRUE_FALSE questions have options (A4)',
                    q.question_code, q.question_type;
  END IF;
  IF q.question_type = 'TRUE_FALSE' AND NEW.label NOT IN ('A', 'B') THEN
    RAISE EXCEPTION 'question % is TRUE_FALSE: its options are A (true) and B (false), not % (A4)', q.question_code, NEW.label;
  END IF;
  SELECT min(e.exam_code) INTO used_by
  FROM exam_question eq JOIN exam e USING (exam_id)
  WHERE eq.question_id = NEW.question_id AND eq.version_no = NEW.version_no;
  IF used_by IS NOT NULL THEN
    RAISE EXCEPTION 'version % of question % is used by exam %: its options cannot change (A5, BR4)',
                    NEW.version_no, q.question_code, used_by;
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER trg_option_insert BEFORE INSERT ON question_option
  FOR EACH ROW EXECUTE FUNCTION trg_option_insert();

-- the key form matches the type; a key may be corrected (A5) but not moved
CREATE FUNCTION trg_answer_key_form() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
DECLARE
  q record;
BEGIN
  IF TG_OP = 'UPDATE' AND (NEW.question_id, NEW.version_no) <> (OLD.question_id, OLD.version_no) THEN
    RAISE EXCEPTION 'an answer key cannot move to another question version (A5)';
  END IF;
  SELECT question_code, question_type INTO q FROM question WHERE question_id = NEW.question_id;
  IF NOT FOUND THEN
    RETURN NEW;
  END IF;
  IF (q.question_type IN ('MULTIPLE_CHOICE', 'TRUE_FALSE') AND NEW.correct_label IS NULL)
     OR (q.question_type = 'NUMERIC' AND NEW.expected_value IS NULL)
     OR (q.question_type = 'OPEN_ENDED' AND NEW.model_answer IS NULL) THEN
    RAISE EXCEPTION 'the key of question % (%) needs %', q.question_code, q.question_type,
      CASE q.question_type WHEN 'NUMERIC' THEN 'an expected value and a tolerance (A18)'
                           WHEN 'OPEN_ENDED' THEN 'a model answer'
                           ELSE 'a correct option label' END;
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER trg_answer_key_form BEFORE INSERT OR UPDATE ON answer_key
  FOR EACH ROW EXECUTE FUNCTION trg_answer_key_form();

-- the key of a version that an exam uses cannot be deleted: automatic marking
-- needs it (A18). It can still be corrected (UPDATE, audited by BR11).
-- Lock first (order 1a: the version, FOR NO KEY UPDATE, which conflicts with the
-- FOR SHARE lock of trg_exam_question_draft_only), then check: a concurrent
-- "add this version to an exam" and "delete its key" are serialized, and the
-- second one sees the first one's result (READ COMMITTED, A21).
CREATE FUNCTION trg_answer_key_in_use() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
DECLARE
  v_exam text;
BEGIN
  PERFORM require_read_committed('deleting an answer key');
  PERFORM 1 FROM question_version
  WHERE question_id = OLD.question_id AND version_no = OLD.version_no
  FOR NO KEY UPDATE;
  SELECT e.exam_code INTO v_exam
  FROM exam_question eq JOIN exam e USING (exam_id)
  WHERE eq.question_id = OLD.question_id AND eq.version_no = OLD.version_no
  ORDER BY e.exam_code LIMIT 1;
  IF FOUND THEN
    RAISE EXCEPTION 'the key of question % version % is used by exam %: it can be corrected, not deleted (A5, A18)',
                    (SELECT question_code FROM question WHERE question_id = OLD.question_id), OLD.version_no, v_exam;
  END IF;
  RETURN OLD;
END $$;

CREATE TRIGGER trg_answer_key_in_use BEFORE DELETE ON answer_key
  FOR EACH ROW EXECUTE FUNCTION trg_answer_key_in_use();

-- =====================================================================
-- exam_question: only in DRAFT exams (A9, BR4), default points (BR4),
-- exam total points (BR9)
-- =====================================================================
CREATE FUNCTION trg_exam_question_draft_only() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
DECLARE
  v_exam_id int := CASE WHEN TG_OP = 'DELETE' THEN OLD.exam_id ELSE NEW.exam_id END;
  e record;
  q record;
  labels text;
BEGIN
  PERFORM require_read_committed('changing exam questions');
  IF TG_OP = 'UPDATE' AND NEW.exam_id <> OLD.exam_id THEN
    RAISE EXCEPTION 'an exam question cannot move to another exam (requirements.md §4.1)';
  END IF;

  -- lock first (order 1: exam, 1a: question_version), check afterwards
  PERFORM 1 FROM exam WHERE exam_id = v_exam_id FOR NO KEY UPDATE;
  IF TG_OP <> 'DELETE' THEN
    PERFORM 1 FROM question_version
    WHERE question_id = NEW.question_id AND version_no = NEW.version_no
    FOR SHARE;
  END IF;

  SELECT exam_code, status INTO e FROM exam WHERE exam_id = v_exam_id;
  IF TG_OP = 'DELETE' THEN
    -- BR10: deleting an exam without sessions cascades to its questions
    -- (the exam row is already gone when the cascade runs, so it is not FOUND)
    IF NOT FOUND OR e.status = 'DRAFT'
       OR NOT EXISTS (SELECT 1 FROM exam_session WHERE exam_id = v_exam_id) THEN
      RETURN OLD;
    END IF;
    RAISE EXCEPTION 'exam % is %: its questions cannot change (A9, BR4)', e.exam_code, e.status;
  END IF;
  IF e.status <> 'DRAFT' THEN
    RAISE EXCEPTION 'exam % is %: its questions cannot change (A9, BR4)', e.exam_code, e.status;
  END IF;

  SELECT question_code, question_type, status, default_points INTO q
  FROM question WHERE question_id = NEW.question_id;
  IF NOT FOUND THEN
    RETURN NEW;                                   -- the foreign key reports it
  END IF;
  IF q.status = 'RETIRED' AND (TG_OP = 'INSERT' OR NEW.question_id <> OLD.question_id) THEN
    RAISE EXCEPTION 'question % is RETIRED and cannot be added to exam % (A8)', q.question_code, e.exam_code;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM answer_key k WHERE k.question_id = NEW.question_id AND k.version_no = NEW.version_no) THEN
    RAISE EXCEPTION 'version % of question % has no answer key and cannot be used in an exam (BR4)',
                    NEW.version_no, q.question_code;
  END IF;
  SELECT string_agg(label, '' ORDER BY label) INTO labels
  FROM question_option WHERE question_id = NEW.question_id AND version_no = NEW.version_no;
  IF q.question_type = 'MULTIPLE_CHOICE' AND coalesce(length(labels), 0) < 2 THEN
    RAISE EXCEPTION 'version % of multiple-choice question % has % option(s); at least 2 are needed (BR4)',
                    NEW.version_no, q.question_code, coalesce(length(labels), 0);
  END IF;
  IF q.question_type = 'TRUE_FALSE' AND labels IS DISTINCT FROM 'AB' THEN
    RAISE EXCEPTION 'version % of true/false question % needs exactly the options A and B (BR4)',
                    NEW.version_no, q.question_code;
  END IF;

  -- BR4: the exam keeps its own copy of the points; an omitted value takes the
  -- question's current default
  IF NEW.points IS NULL THEN
    NEW.points := q.default_points;
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER trg_exam_question_draft_only BEFORE INSERT OR UPDATE OR DELETE ON exam_question
  FOR EACH ROW EXECUTE FUNCTION trg_exam_question_draft_only();

CREATE FUNCTION trg_exam_total_points() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
DECLARE
  v_exam_id int := CASE WHEN TG_OP = 'DELETE' THEN OLD.exam_id ELSE NEW.exam_id END;
BEGIN
  -- the exam row is already locked by trg_exam_question_draft_only
  UPDATE exam
  SET total_points = (SELECT coalesce(sum(points), 0) FROM exam_question WHERE exam_id = v_exam_id)
  WHERE exam_id = v_exam_id;
  RETURN NULL;
END $$;

CREATE TRIGGER trg_exam_total_points AFTER INSERT OR UPDATE OR DELETE ON exam_question
  FOR EACH ROW EXECUTE FUNCTION trg_exam_total_points();

-- =====================================================================
-- room and exam_session: capacity (BR1, A12), seat ledger (BR6)
-- =====================================================================
CREATE FUNCTION trg_room_seat_count() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
DECLARE
  s record;
BEGIN
  PERFORM require_read_committed('changing the seats of a room');
  -- the UPDATE has locked the room row; it conflicts with the FOR SHARE lock
  -- that opening or moving a session takes, so both are serialized
  SELECT session_id, capacity, starts_at INTO s
  FROM exam_session
  WHERE room_id = NEW.room_id AND status = 'SCHEDULED' AND capacity > NEW.seat_count
  ORDER BY capacity DESC, session_id
  LIMIT 1;
  IF FOUND THEN
    RAISE EXCEPTION 'room % cannot shrink to % seats: scheduled session % on % has capacity % (BR1)',
                    NEW.room_code, NEW.seat_count, s.session_id,
                    to_char(s.starts_at AT TIME ZONE 'Europe/Istanbul', 'YYYY-MM-DD HH24:MI'), s.capacity;
  END IF;
  RETURN NEW;                                     -- FINALIZED sessions keep their history (A12)
END $$;

CREATE TRIGGER trg_room_seat_count BEFORE UPDATE OF seat_count ON room
  FOR EACH ROW EXECUTE FUNCTION trg_room_seat_count();

-- capacity check shared by opening and moving a session
CREATE FUNCTION check_session_capacity(p_room_id int, p_capacity int) RETURNS void
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
DECLARE
  r record;
BEGIN
  PERFORM 1 FROM room WHERE room_id = p_room_id FOR SHARE;   -- lock order 1b
  SELECT room_code, seat_count INTO r FROM room WHERE room_id = p_room_id;
  IF FOUND AND p_capacity > r.seat_count THEN
    RAISE EXCEPTION 'session capacity % exceeds the % seats of room % (BR1)', p_capacity, r.seat_count, r.room_code;
  END IF;
END $$;

CREATE FUNCTION trg_session_insert() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
DECLARE
  e record;
BEGIN
  PERFORM require_read_committed('opening an exam session');
  PERFORM 1 FROM exam WHERE exam_id = NEW.exam_id FOR NO KEY UPDATE;   -- lock order 1
  SELECT exam_code, status INTO e FROM exam WHERE exam_id = NEW.exam_id;
  IF FOUND AND e.status = 'CLOSED' THEN
    RAISE EXCEPTION 'exam % is CLOSED: no session can be added (A9)', e.exam_code;
  END IF;
  IF NEW.status <> 'SCHEDULED' OR NEW.finalized_at IS NOT NULL THEN
    RAISE EXCEPTION 'a new session starts as SCHEDULED, not % (BR7)', NEW.status;
  END IF;
  PERFORM check_session_capacity(NEW.room_id, NEW.capacity);          -- BR1, lock order 1b
  NEW.free_seats := 0;                     -- BR6: the OPEN ledger row adds the capacity
  RETURN NEW;
END $$;

CREATE TRIGGER trg_session_insert BEFORE INSERT ON exam_session
  FOR EACH ROW EXECUTE FUNCTION trg_session_insert();

CREATE FUNCTION trg_session_open_ledger() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
BEGIN
  INSERT INTO seat_movement (session_id, movement_type, delta, created_at)
  VALUES (NEW.session_id, 'OPEN', NEW.capacity, clock_timestamp());
  RETURN NULL;
END $$;

CREATE TRIGGER trg_session_open_ledger AFTER INSERT ON exam_session
  FOR EACH ROW EXECUTE FUNCTION trg_session_open_ledger();

CREATE FUNCTION trg_session_update() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
DECLARE
  n_active int;
BEGIN
  IF NEW.exam_id <> OLD.exam_id THEN
    RAISE EXCEPTION 'session % cannot move to another exam (requirements.md §4.1)', OLD.session_id;
  END IF;
  IF NEW.capacity <> OLD.capacity THEN
    RAISE EXCEPTION 'the capacity of session % is fixed at % once it is opened (A12)', OLD.session_id, OLD.capacity;
  END IF;
  -- BR6: free_seats changes only through a seat-ledger row (trg_seat_movement_apply)
  IF NEW.free_seats <> OLD.free_seats AND pg_trigger_depth() < 2 THEN
    RAISE EXCEPTION 'free seats of session % follow the seat ledger and cannot be set directly (BR6)', OLD.session_id;
  END IF;
  IF NEW.status <> OLD.status AND NOT (OLD.status = 'SCHEDULED' AND NEW.status = 'FINALIZED') THEN
    RAISE EXCEPTION 'session % cannot go from % to % (BR7)', OLD.session_id, OLD.status, NEW.status;
  END IF;

  IF NEW.room_id <> OLD.room_id OR NEW.starts_at <> OLD.starts_at THEN
    PERFORM require_read_committed('moving an exam session');
    IF OLD.status <> 'SCHEDULED' THEN
      RAISE EXCEPTION 'session % is %: its room and start time are history (A12)', OLD.session_id, OLD.status;
    END IF;
    -- the UPDATE holds the session row (order 2); registrations lock it first too
    SELECT count(*) INTO n_active FROM registration
    WHERE session_id = OLD.session_id AND status IN ('REGISTERED', 'CHECKED_IN', 'SUBMITTED', 'GRADED');
    IF n_active > 0 THEN
      RAISE EXCEPTION 'session % has % active registration(s): its room and start time are fixed (A12)',
                      OLD.session_id, n_active;
    END IF;
    IF NEW.room_id <> OLD.room_id THEN
      PERFORM check_session_capacity(NEW.room_id, NEW.capacity);      -- BR1
    END IF;
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER trg_session_update BEFORE UPDATE ON exam_session
  FOR EACH ROW EXECUTE FUNCTION trg_session_update();

-- every ledger row moves free_seats (BR6); the CHECK on exam_session keeps
-- 0 <= free_seats <= capacity (BR1)
CREATE FUNCTION trg_seat_movement_apply() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
DECLARE
  v_session_id int;
  s record;
BEGIN
  v_session_id := coalesce(NEW.session_id,
                           (SELECT session_id FROM registration WHERE registration_id = NEW.registration_id));
  SELECT s2.free_seats, s2.capacity, s2.starts_at, r.room_code INTO s
  FROM exam_session s2 JOIN room r USING (room_id)
  WHERE s2.session_id = v_session_id;
  IF s.free_seats + NEW.delta < 0 THEN
    RAISE EXCEPTION 'session % % is full: capacity %, free seats % (BR1)',
                    s.room_code, to_char(s.starts_at AT TIME ZONE 'Europe/Istanbul', 'YYYY-MM-DD HH24:MI'),
                    s.capacity, s.free_seats;
  END IF;
  UPDATE exam_session SET free_seats = free_seats + NEW.delta WHERE session_id = v_session_id;
  RETURN NULL;
END $$;

CREATE TRIGGER trg_seat_movement_apply AFTER INSERT ON seat_movement
  FOR EACH ROW EXECUTE FUNCTION trg_seat_movement_apply();

-- =====================================================================
-- append-only tables: seat ledger (BR6), payments (BR9)
-- =====================================================================
CREATE FUNCTION trg_append_only() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
BEGIN
  RAISE EXCEPTION '% is append-only: % is not allowed (%)', TG_TABLE_NAME, TG_OP, TG_ARGV[0];
END $$;

CREATE TRIGGER trg_seat_movement_append_only BEFORE UPDATE OR DELETE ON seat_movement
  FOR EACH ROW EXECUTE FUNCTION trg_append_only('BR6');
CREATE TRIGGER trg_payment_append_only BEFORE UPDATE OR DELETE ON payment
  FOR EACH ROW EXECUTE FUNCTION trg_append_only('BR9');

-- =====================================================================
-- payment: the sum of payments of a registration is at most its fee (BR9)
-- =====================================================================
CREATE FUNCTION trg_payment_limit() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
DECLARE
  g record;
  paid numeric;
BEGIN
  PERFORM require_read_committed('recording a payment');
  PERFORM 1 FROM registration WHERE registration_id = NEW.registration_id FOR NO KEY UPDATE;  -- lock order 4
  SELECT status, fee_amount INTO g FROM registration WHERE registration_id = NEW.registration_id;
  IF NOT FOUND THEN
    RETURN NEW;                                   -- the foreign key reports it
  END IF;
  IF g.status = 'CANCELLED' THEN
    RAISE EXCEPTION 'registration % is CANCELLED: no payment is accepted (BR9)', NEW.registration_id;
  END IF;
  SELECT coalesce(sum(amount), 0) INTO paid FROM payment WHERE registration_id = NEW.registration_id;
  IF paid + NEW.amount > g.fee_amount THEN
    RAISE EXCEPTION 'payment of % TRY for registration % exceeds its fee: fee %, already paid %, open % (BR9)',
                    NEW.amount, NEW.registration_id, g.fee_amount, paid, g.fee_amount - paid;
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER trg_payment_limit BEFORE INSERT ON payment
  FOR EACH ROW EXECUTE FUNCTION trg_payment_limit();

-- #####################################################################
-- Part 2: registrations, attempts, answers, marking, appeals, proctors,
-- audit log (BR2 backstop, BR3, BR5, BR8, BR11, A13, A15, A16, A22)
-- #####################################################################

-- sum of the marking passes of one answer / one registration (A15, A17)
CREATE FUNCTION awarded_points(p_answer_id int) RETURNS numeric
LANGUAGE sql STABLE SET search_path = exam, pg_temp AS $$
  SELECT coalesce(sum(points), 0) FROM marking_pass WHERE answer_id = p_answer_id
$$;

CREATE FUNCTION registration_points(p_registration_id int) RETURNS numeric
LANGUAGE sql STABLE SET search_path = exam, pg_temp AS $$
  SELECT coalesce(sum(p.points), 0)
  FROM attempt a JOIN answer x USING (attempt_id) JOIN marking_pass p USING (answer_id)
  WHERE a.registration_id = p_registration_id
$$;

-- points an automatic pass awards: full points if the response matches the key,
-- otherwise 0; a blank answer of any type gets 0 (A13, A18)
CREATE FUNCTION automatic_points(p_answer_id int) RETURNS numeric
LANGUAGE sql STABLE SET search_path = exam, pg_temp AS $$
  SELECT CASE WHEN x.selected_label = k.correct_label
                OR abs(x.numeric_response - k.expected_value) <= k.tolerance
              THEN eq.points ELSE 0 END
  FROM answer x
  JOIN attempt a          USING (attempt_id)
  JOIN registration g     USING (registration_id)
  JOIN exam_session s     USING (session_id)
  JOIN exam_question eq   ON eq.exam_id = s.exam_id AND eq.position = x.position
  JOIN answer_key k       ON k.question_id = eq.question_id AND k.version_no = eq.version_no
  WHERE x.answer_id = p_answer_id
$$;

-- =====================================================================
-- registration: insert (BR2 backstop, BR3, A10), seat (BR6)
-- =====================================================================
CREATE FUNCTION trg_registration_insert() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
DECLARE
  s record;
  enrolment_status text;
BEGIN
  PERFORM require_read_committed('registering for a session');
  -- lock order 2 (session) and 3 (student, enrolment FOR SHARE), then check
  PERFORM 1 FROM exam_session WHERE session_id = NEW.session_id FOR NO KEY UPDATE;
  PERFORM 1 FROM student WHERE student_id = NEW.student_id FOR NO KEY UPDATE;
  SELECT s2.status, s2.starts_at, e.exam_id, e.exam_code, e.status AS exam_status, e.course_id,
         coalesce(e.fee, 0) AS fee, r.room_code
    INTO s
  FROM exam_session s2 JOIN exam e USING (exam_id) JOIN room r USING (room_id)
  WHERE s2.session_id = NEW.session_id;
  IF NOT FOUND THEN
    RETURN NEW;                                   -- the foreign key reports it
  END IF;
  PERFORM 1 FROM enrolment WHERE student_id = NEW.student_id AND course_id = s.course_id FOR SHARE;

  IF NEW.status <> 'REGISTERED' OR num_nonnulls(NEW.cancelled_at, NEW.final_score, NEW.graded_at) > 0 THEN
    RAISE EXCEPTION 'a registration starts as REGISTERED without cancellation or grade, not % (BR3)', NEW.status;
  END IF;
  IF s.exam_status <> 'PUBLISHED' THEN
    RAISE EXCEPTION 'exam % is %: registration needs a PUBLISHED exam (BR2)', s.exam_code, s.exam_status;
  END IF;
  IF s.status <> 'SCHEDULED' OR s.starts_at <= clock_timestamp() THEN
    RAISE EXCEPTION 'session % % has already started: registration closed (BR2)',
                    s.room_code, to_char(s.starts_at AT TIME ZONE 'Europe/Istanbul', 'YYYY-MM-DD HH24:MI');
  END IF;
  SELECT status INTO enrolment_status FROM enrolment WHERE student_id = NEW.student_id AND course_id = s.course_id;
  IF enrolment_status IS DISTINCT FROM 'ACTIVE' THEN
    RAISE EXCEPTION 'student % has no ACTIVE enrolment in the course of exam % (enrolment: %) (BR2)',
                    NEW.student_id, s.exam_code, coalesce(enrolment_status, 'none');
  END IF;
  NEW.fee_amount := s.fee;                        -- A10: the fee is copied at registration
  RETURN NEW;
END $$;

CREATE TRIGGER trg_registration_insert BEFORE INSERT ON registration
  FOR EACH ROW EXECUTE FUNCTION trg_registration_insert();

-- BR2 backstop: the partial unique index covers one session only; this covers all
-- sessions of the same exam (exam_id is not stored in registration, normalization B4).
-- Runs after trg_registration_insert (alphabetical order), so the student row is locked.
CREATE FUNCTION trg_registration_one_active_per_exam() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
DECLARE
  o record;
BEGIN
  SELECT e.exam_code, r.room_code, s2.starts_at INTO o
  FROM exam_session s1
  JOIN exam_session s2 ON s2.exam_id = s1.exam_id
  JOIN registration g  ON g.session_id = s2.session_id
  JOIN exam e          ON e.exam_id = s1.exam_id
  JOIN room r          ON r.room_id = s2.room_id
  WHERE s1.session_id = NEW.session_id AND g.student_id = NEW.student_id
    AND g.status IN ('REGISTERED', 'CHECKED_IN', 'SUBMITTED', 'GRADED')
  LIMIT 1;
  IF FOUND THEN
    RAISE EXCEPTION 'student % already has an active registration for exam % (session % %) (BR2)',
                    NEW.student_id, o.exam_code, o.room_code,
                    to_char(o.starts_at AT TIME ZONE 'Europe/Istanbul', 'YYYY-MM-DD HH24:MI');
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER trg_registration_one_active_per_exam BEFORE INSERT ON registration
  FOR EACH ROW EXECUTE FUNCTION trg_registration_one_active_per_exam();

-- registering takes one seat: the REGISTER ledger row (BR6); a full session refuses it (BR1)
CREATE FUNCTION trg_registration_take_seat() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
BEGIN
  INSERT INTO seat_movement (registration_id, movement_type, delta, created_at)
  VALUES (NEW.registration_id, 'REGISTER', -1, NEW.registered_at);
  RETURN NULL;
END $$;

CREATE TRIGGER trg_registration_take_seat AFTER INSERT ON registration
  FOR EACH ROW EXECUTE FUNCTION trg_registration_take_seat();

-- =====================================================================
-- registration: status transitions (BR3, BR7, A22) and grade recalculation (A17)
-- =====================================================================
CREATE FUNCTION trg_registration_transition() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
DECLARE
  s record;
  n int;
  a record;
BEGIN
  IF (NEW.student_id, NEW.session_id, NEW.registered_at, NEW.fee_amount)
     IS DISTINCT FROM (OLD.student_id, OLD.session_id, OLD.registered_at, OLD.fee_amount) THEN
    RAISE EXCEPTION 'registration %: student, session, registration time and fee are fixed (BR3, A10)', OLD.registration_id;
  END IF;
  SELECT s2.status, s2.starts_at, s2.capacity, s2.exam_id, e.status AS exam_status, e.exam_code
    INTO s
  FROM exam_session s2 JOIN exam e USING (exam_id) WHERE s2.session_id = OLD.session_id;

  IF NEW.status = OLD.status THEN
    IF OLD.status = 'GRADED' AND NEW.final_score IS DISTINCT FROM OLD.final_score
       AND NEW.graded_at = OLD.graded_at THEN
      -- A17: after an appeal pass the grade is the new sum of the passes
      IF NEW.final_score <> registration_points(OLD.registration_id) THEN
        RAISE EXCEPTION 'registration %: the grade must equal the sum of its marking passes, %, not % (A17)',
                        OLD.registration_id, trim_scale(registration_points(OLD.registration_id)), trim_scale(NEW.final_score);
      END IF;
      RETURN NEW;
    END IF;
    IF (NEW.cancelled_at, NEW.final_score, NEW.graded_at) IS DISTINCT FROM (OLD.cancelled_at, OLD.final_score, OLD.graded_at) THEN
      RAISE EXCEPTION 'registration % is %: cancellation and grade fields change only with a status change (BR3)',
                      OLD.registration_id, OLD.status;
    END IF;
    RETURN NEW;
  END IF;

  CASE OLD.status || ' -> ' || NEW.status
  WHEN 'REGISTERED -> CHECKED_IN' THEN
    IF s.status <> 'SCHEDULED' OR s.exam_status <> 'PUBLISHED' THEN
      RAISE EXCEPTION 'check-in needs a SCHEDULED session of a PUBLISHED exam (exam % is %, session %) (BR3)',
                      s.exam_code, s.exam_status, s.status;
    END IF;
    SELECT count(*) INTO n FROM proctor_assignment WHERE session_id = OLD.session_id AND status = 'ASSIGNED';
    IF n < ceil(s.capacity / 40.0) THEN
      RAISE EXCEPTION 'session % has % assigned proctor(s), capacity % needs %: no check-in yet (A22)',
                      OLD.session_id, n, s.capacity, ceil(s.capacity / 40.0);
    END IF;
  WHEN 'CHECKED_IN -> SUBMITTED' THEN
    SELECT a2.attempt_id, a2.submitted_at INTO a FROM attempt a2 WHERE a2.registration_id = OLD.registration_id;
    IF a.submitted_at IS NULL THEN
      RAISE EXCEPTION 'attempt % of registration % has no submission time yet (BR3)', a.attempt_id, OLD.registration_id;
    END IF;
    SELECT count(*) INTO n FROM exam_question eq
    WHERE eq.exam_id = s.exam_id
      AND NOT EXISTS (SELECT 1 FROM answer x WHERE x.attempt_id = a.attempt_id AND x.position = eq.position);
    IF n > 0 THEN
      RAISE EXCEPTION 'attempt % has no answer for % exam question(s); submission creates them, empty if needed (A13)',
                      a.attempt_id, n;
    END IF;
  WHEN 'SUBMITTED -> GRADED' THEN
    IF s.status <> 'FINALIZED' THEN
      RAISE EXCEPTION 'registration % is graded when its session is finalized, not while it is % (BR7)',
                      OLD.registration_id, s.status;
    END IF;
    SELECT count(*) INTO n FROM attempt a2 JOIN answer x USING (attempt_id)
    WHERE a2.registration_id = OLD.registration_id
      AND NOT EXISTS (SELECT 1 FROM marking_pass p WHERE p.answer_id = x.answer_id);
    IF n > 0 THEN
      RAISE EXCEPTION 'registration % has % unmarked answer(s): it cannot be graded (BR7)', OLD.registration_id, n;
    END IF;
    IF NEW.final_score IS DISTINCT FROM registration_points(OLD.registration_id) THEN
      RAISE EXCEPTION 'registration %: the grade must equal the sum of its marking passes, %, not % (A17)',
                      OLD.registration_id, trim_scale(registration_points(OLD.registration_id)), trim_scale(NEW.final_score);
    END IF;
  WHEN 'REGISTERED -> CANCELLED' THEN
    IF s.status <> 'SCHEDULED' OR s.starts_at <= clock_timestamp() THEN
      RAISE EXCEPTION 'registration % cannot be cancelled: its session has already started (BR3)', OLD.registration_id;
    END IF;
  WHEN 'REGISTERED -> ABSENT' THEN
    IF s.status <> 'FINALIZED' THEN
      RAISE EXCEPTION 'registration % is marked ABSENT only when its session is finalized (BR3)', OLD.registration_id;
    END IF;
  ELSE
    RAISE EXCEPTION 'registration % cannot go from % to %: REGISTERED -> CHECKED_IN -> SUBMITTED -> GRADED, '
                    'or REGISTERED -> CANCELLED / ABSENT (BR3)', OLD.registration_id, OLD.status, NEW.status;
  END CASE;
  RETURN NEW;
END $$;

CREATE TRIGGER trg_registration_transition BEFORE UPDATE ON registration
  FOR EACH ROW EXECUTE FUNCTION trg_registration_transition();

-- after the transition: CANCEL ledger row (BR3, BR6), attempt at check-in (BR3)
CREATE FUNCTION trg_registration_after_transition() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
BEGIN
  IF NEW.status = 'CANCELLED' AND OLD.status <> 'CANCELLED' THEN
    INSERT INTO seat_movement (registration_id, movement_type, delta, created_at)
    VALUES (NEW.registration_id, 'CANCEL', 1, NEW.cancelled_at);
  ELSIF NEW.status = 'CHECKED_IN' AND OLD.status <> 'CHECKED_IN' THEN
    INSERT INTO attempt (registration_id, checked_in_at) VALUES (NEW.registration_id, clock_timestamp());
  END IF;
  RETURN NULL;
END $$;

CREATE TRIGGER trg_registration_after_transition AFTER UPDATE OF status ON registration
  FOR EACH ROW EXECUTE FUNCTION trg_registration_after_transition();

-- =====================================================================
-- attempt: created at check-in, submitted once (BR3)
-- =====================================================================
CREATE FUNCTION trg_attempt_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
DECLARE
  g_status text;
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'attempt % cannot be deleted (BR3)', OLD.attempt_id;
  END IF;
  SELECT status INTO g_status FROM registration
  WHERE registration_id = NEW.registration_id;
  IF TG_OP = 'INSERT' THEN
    IF g_status IS DISTINCT FROM 'CHECKED_IN' THEN
      RAISE EXCEPTION 'an attempt is created by checking in, not for a % registration (BR3)', coalesce(g_status, 'missing');
    END IF;
    IF NEW.submitted_at IS NOT NULL THEN
      RAISE EXCEPTION 'a new attempt is not submitted yet (BR3)';
    END IF;
    RETURN NEW;
  END IF;
  IF (NEW.registration_id, NEW.checked_in_at) IS DISTINCT FROM (OLD.registration_id, OLD.checked_in_at) THEN
    RAISE EXCEPTION 'attempt %: registration and check-in time are fixed (BR3)', OLD.attempt_id;
  END IF;
  IF NEW.submitted_at IS DISTINCT FROM OLD.submitted_at
     AND (OLD.submitted_at IS NOT NULL OR g_status <> 'CHECKED_IN') THEN
    RAISE EXCEPTION 'attempt % is submitted once, while it is checked in (BR3)', OLD.attempt_id;
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER trg_attempt_guard BEFORE INSERT OR UPDATE OR DELETE ON attempt
  FOR EACH ROW EXECUTE FUNCTION trg_attempt_guard();

-- =====================================================================
-- answer: written only while checked in; response fits the question (BR3, A4, A13)
-- =====================================================================
CREATE FUNCTION trg_answer_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
DECLARE
  v_attempt_id int := CASE WHEN TG_OP = 'DELETE' THEN OLD.attempt_id ELSE NEW.attempt_id END;
  g record;
  q record;
  v_status text;
BEGIN
  IF TG_OP = 'UPDATE' AND (NEW.attempt_id, NEW.position, NEW.answer_id) IS DISTINCT FROM (OLD.attempt_id, OLD.position, OLD.answer_id) THEN
    RAISE EXCEPTION 'answer %: attempt and position are fixed (requirements.md §4.1)', OLD.answer_id;
  END IF;
  -- lock order 4: the registration; submission locks it too, so an answer and a submission are serialized
  SELECT g2.registration_id, g2.status, s.exam_id INTO g
  FROM attempt a JOIN registration g2 USING (registration_id) JOIN exam_session s USING (session_id)
  WHERE a.attempt_id = v_attempt_id;
  IF NOT FOUND THEN
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;   -- the foreign key reports it
  END IF;
  PERFORM 1 FROM registration WHERE registration_id = g.registration_id FOR SHARE;
  SELECT status INTO v_status FROM registration WHERE registration_id = g.registration_id;
  IF v_status <> 'CHECKED_IN' THEN
    RAISE EXCEPTION 'registration % is %: answers change only while the attempt is checked in (BR3)',
                    g.registration_id, v_status;
  END IF;
  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  SELECT qq.question_code, qq.question_type, eq.question_id, eq.version_no INTO q
  FROM exam_question eq JOIN question qq USING (question_id)
  WHERE eq.exam_id = g.exam_id AND eq.position = NEW.position;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'the exam of attempt % has no question at position % (BR4)', NEW.attempt_id, NEW.position;
  END IF;
  IF (NEW.selected_label IS NOT NULL AND q.question_type NOT IN ('MULTIPLE_CHOICE', 'TRUE_FALSE'))
     OR (NEW.numeric_response IS NOT NULL AND q.question_type <> 'NUMERIC')
     OR (NEW.text_response IS NOT NULL AND q.question_type <> 'OPEN_ENDED') THEN
    RAISE EXCEPTION 'the answer to question % (%) has the wrong form (A4)', q.question_code, q.question_type;
  END IF;
  IF NEW.selected_label IS NOT NULL AND NOT EXISTS (
       SELECT 1 FROM question_option o
       WHERE o.question_id = q.question_id AND o.version_no = q.version_no AND o.label = NEW.selected_label) THEN
    RAISE EXCEPTION 'question % has no option %', q.question_code, NEW.selected_label;
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER trg_answer_guard BEFORE INSERT OR UPDATE OR DELETE ON answer
  FOR EACH ROW EXECUTE FUNCTION trg_answer_guard();

-- =====================================================================
-- marking_pass: limits (BR8), automatic passes (A13, A18), appeal passes (A16),
-- grade recalculation after an appeal (A17)
-- =====================================================================
CREATE FUNCTION trg_marking_pass_limit() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
DECLARE
  c record;
  total numeric;
  next_no int;
  ap record;
  v_status text;
BEGIN
  PERFORM require_read_committed('adding a marking pass');
  SELECT g.registration_id, g.status AS reg_status, eq.points AS max_points, qq.question_type,
         num_nonnulls(x.selected_label, x.numeric_response, x.text_response) = 0 AS blank
    INTO c
  FROM answer x
  JOIN attempt a        USING (attempt_id)
  JOIN registration g   USING (registration_id)
  JOIN exam_session s   USING (session_id)
  JOIN exam_question eq ON eq.exam_id = s.exam_id AND eq.position = x.position
  JOIN question qq      ON qq.question_id = eq.question_id
  WHERE x.answer_id = NEW.answer_id;
  IF NOT FOUND THEN
    RETURN NEW;                                   -- the foreign key reports it
  END IF;
  -- lock order 4 (registration) then 5 (answer), then check
  PERFORM 1 FROM registration WHERE registration_id = c.registration_id FOR SHARE;
  PERFORM 1 FROM answer WHERE answer_id = NEW.answer_id FOR NO KEY UPDATE;
  SELECT status INTO v_status FROM registration WHERE registration_id = c.registration_id;
  SELECT coalesce(max(pass_no), 0) + 1, coalesce(sum(points), 0) INTO next_no, total
  FROM marking_pass WHERE answer_id = NEW.answer_id;

  IF NEW.pass_no <> next_no THEN
    RAISE EXCEPTION 'answer % gets marking pass %, not % (A15)', NEW.answer_id, next_no, NEW.pass_no;
  END IF;

  IF v_status = 'SUBMITTED' THEN
    IF NEW.appeal_id IS NOT NULL THEN
      RAISE EXCEPTION 'answer %: an appeal pass is possible only after the grade (A16)', NEW.answer_id;
    END IF;
  ELSIF v_status = 'GRADED' THEN
    -- after finalization only the pass of an ACCEPTED appeal of this answer (A16)
    SELECT status, answer_id INTO ap FROM appeal WHERE appeal_id = NEW.appeal_id;
    IF NEW.appeal_id IS NULL OR ap.status IS DISTINCT FROM 'ACCEPTED' THEN
      RAISE EXCEPTION 'answer % belongs to a finalized session: only the pass of an ACCEPTED appeal can be added (BR8, A16)',
                      NEW.answer_id;
    END IF;
  ELSE
    RAISE EXCEPTION 'answer % is marked after submission, not while the registration is % (BR8)', NEW.answer_id, v_status;
  END IF;

  IF NEW.marker_id IS NULL THEN
    -- an automatic pass: the first pass of a choice or numeric answer, or of a blank answer (A13, A18)
    IF NEW.pass_no <> 1 OR NEW.appeal_id IS NOT NULL
       OR NOT (c.question_type IN ('MULTIPLE_CHOICE', 'TRUE_FALSE', 'NUMERIC') OR c.blank) THEN
      RAISE EXCEPTION 'answer %: an automatic pass (no marker) is only the first pass of a choice, numeric or blank answer (A13)',
                      NEW.answer_id;
    END IF;
    IF NEW.points <> automatic_points(NEW.answer_id) THEN
      RAISE EXCEPTION 'answer %: the automatic pass awards % as the key says, not % (A18)',
                      NEW.answer_id, trim_scale(automatic_points(NEW.answer_id)), trim_scale(NEW.points);
    END IF;
  END IF;

  IF total + NEW.points > c.max_points THEN
    RAISE EXCEPTION 'answer % over its points: marked %, adding %, max % (BR8)',
                    NEW.answer_id, trim_scale(total), trim_scale(NEW.points), trim_scale(c.max_points);
  END IF;
  IF total + NEW.points < 0 THEN
    RAISE EXCEPTION 'answer % below 0 points: marked %, adding % (BR8)', NEW.answer_id, trim_scale(total), trim_scale(NEW.points);
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER trg_marking_pass_limit BEFORE INSERT ON marking_pass
  FOR EACH ROW EXECUTE FUNCTION trg_marking_pass_limit();

CREATE TRIGGER trg_marking_pass_append_only BEFORE UPDATE OR DELETE ON marking_pass
  FOR EACH ROW EXECUTE FUNCTION trg_append_only('A15');

-- =====================================================================
-- appeal: within 7 days after finalization, decided once (A16)
-- =====================================================================
CREATE FUNCTION trg_appeal_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
DECLARE
  s record;
BEGIN
  IF TG_OP = 'INSERT' THEN
    SELECT g.status AS reg_status, s2.finalized_at INTO s
    FROM answer x JOIN attempt a USING (attempt_id) JOIN registration g USING (registration_id)
    JOIN exam_session s2 USING (session_id)
    WHERE x.answer_id = NEW.answer_id;
    IF NOT FOUND THEN
      RETURN NEW;
    END IF;
    IF NEW.status <> 'PENDING' OR num_nonnulls(NEW.decided_by, NEW.decided_at) > 0 THEN
      RAISE EXCEPTION 'a new appeal is PENDING and undecided (A16)';
    END IF;
    IF s.reg_status <> 'GRADED' THEN
      RAISE EXCEPTION 'answer % can be appealed only after its grade is written (A16)', NEW.answer_id;
    END IF;
    IF clock_timestamp() < s.finalized_at OR clock_timestamp() > s.finalized_at + interval '7 days' THEN
      RAISE EXCEPTION 'the appeal window of answer % ran from % to % (A16)', NEW.answer_id,
                      to_char(s.finalized_at AT TIME ZONE 'Europe/Istanbul', 'YYYY-MM-DD HH24:MI'),
                      to_char((s.finalized_at + interval '7 days') AT TIME ZONE 'Europe/Istanbul', 'YYYY-MM-DD HH24:MI');
    END IF;
    RETURN NEW;
  END IF;
  IF (NEW.answer_id, NEW.reason, NEW.submitted_at) IS DISTINCT FROM (OLD.answer_id, OLD.reason, OLD.submitted_at) THEN
    RAISE EXCEPTION 'appeal %: answer, reason and submission time are fixed (A16)', OLD.appeal_id;
  END IF;
  IF OLD.status <> 'PENDING' AND (NEW.status, NEW.decided_by, NEW.decided_at) IS DISTINCT FROM (OLD.status, OLD.decided_by, OLD.decided_at) THEN
    RAISE EXCEPTION 'appeal % is already %: the decision is final (A16)', OLD.appeal_id, OLD.status;
  END IF;
  -- a lecturer decides in its own name (A24); exam_admin may record another instructor's decision
  IF NEW.decided_by IS DISTINCT FROM OLD.decided_by AND NOT caller_has_role('exam_admin')
     AND NEW.decided_by IS DISTINCT FROM caller_instructor_id() THEN
    RAISE EXCEPTION 'login % cannot decide appeal % as instructor %', session_user, OLD.appeal_id, NEW.decided_by
      USING ERRCODE = 'insufficient_privilege';
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER trg_appeal_guard BEFORE INSERT OR UPDATE ON appeal
  FOR EACH ROW EXECUTE FUNCTION trg_appeal_guard();

-- =====================================================================
-- proctor_assignment: enough proctors remain (BR5)
-- =====================================================================
CREATE FUNCTION trg_proctor_withdraw() RETURNS trigger
LANGUAGE plpgsql SET search_path = exam, pg_temp AS $$
DECLARE
  v_session_id int := CASE WHEN TG_OP = 'INSERT' THEN NEW.session_id ELSE OLD.session_id END;
  s record;
  remaining int;
BEGIN
  PERFORM require_read_committed('changing proctor assignments');
  -- lock order 2: the session (the changed assignment row is already locked by its own statement;
  -- no operation locks a session and then an assignment, so this cannot form a cycle)
  PERFORM 1 FROM exam_session WHERE session_id = v_session_id FOR NO KEY UPDATE;
  SELECT s2.capacity, r.room_code INTO s
  FROM exam_session s2 JOIN room r USING (room_id) WHERE s2.session_id = v_session_id;
  IF TG_OP = 'INSERT' THEN
    IF NEW.status <> 'ASSIGNED' OR NEW.withdrawn_at IS NOT NULL THEN
      RAISE EXCEPTION 'a new proctor assignment starts as ASSIGNED (BR5)';
    END IF;
    RETURN NEW;
  END IF;
  IF TG_OP = 'UPDATE' THEN
    IF (NEW.session_id, NEW.instructor_id) IS DISTINCT FROM (OLD.session_id, OLD.instructor_id) THEN
      RAISE EXCEPTION 'a proctor assignment cannot move to another session or instructor (BR5)';
    END IF;
    IF OLD.status = 'WITHDRAWN' AND NEW.status = 'ASSIGNED' THEN
      RAISE EXCEPTION 'instructor % withdrew from session %; a withdrawal is final (BR5)', OLD.instructor_id, v_session_id;
    END IF;
  END IF;
  IF OLD.status = 'ASSIGNED' AND (TG_OP = 'DELETE' OR NEW.status = 'WITHDRAWN') THEN
    SELECT count(*) INTO remaining FROM proctor_assignment
    WHERE session_id = v_session_id AND status = 'ASSIGNED' AND instructor_id <> OLD.instructor_id;
    IF remaining < ceil(s.capacity / 40.0) THEN
      RAISE EXCEPTION 'session % in room % needs % assigned proctor(s); without instructor % only % would remain (BR5)',
                      v_session_id, s.room_code, ceil(s.capacity / 40.0), OLD.instructor_id, remaining;
    END IF;
  END IF;
  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END $$;

CREATE TRIGGER trg_proctor_withdraw BEFORE INSERT OR UPDATE OR DELETE ON proctor_assignment
  FOR EACH ROW EXECUTE FUNCTION trg_proctor_withdraw();

-- =====================================================================
-- audit log (BR11): answer keys, awarded points, grades.
-- old and new values as jsonb; changed_by = session_user (the user who logged
-- in): inside the SECURITY DEFINER procedures current_user is the procedure's
-- owner, so it would not show who made the change.
-- =====================================================================
CREATE FUNCTION trg_audit_answer_key() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = exam, pg_temp AS $$
DECLARE
  o   jsonb := '{}';
  n   jsonb := '{}';
  rec text;
  col text;
BEGIN
  IF TG_OP <> 'INSERT' THEN o := to_jsonb(OLD); END IF;
  IF TG_OP <> 'DELETE' THEN n := to_jsonb(NEW); END IF;
  SELECT 'question ' || q.question_code || ' version ' || coalesce(n ->> 'version_no', o ->> 'version_no') INTO rec
  FROM question q WHERE q.question_id = coalesce(n ->> 'question_id', o ->> 'question_id')::int;
  FOREACH col IN ARRAY ARRAY['correct_label', 'expected_value', 'tolerance', 'model_answer'] LOOP
    IF (o -> col) IS DISTINCT FROM (n -> col) AND NOT (coalesce(o -> col, 'null') = 'null' AND coalesce(n -> col, 'null') = 'null') THEN
      INSERT INTO audit_log (table_name, record_key, column_name, old_value, new_value, changed_by, changed_at)
      VALUES ('answer_key', rec, col, nullif(o -> col, 'null'), nullif(n -> col, 'null'), session_user, now());
    END IF;
  END LOOP;
  RETURN NULL;
END $$;

CREATE TRIGGER trg_audit_answer_key AFTER INSERT OR UPDATE OR DELETE ON answer_key
  FOR EACH ROW EXECUTE FUNCTION trg_audit_answer_key();

CREATE FUNCTION trg_audit_marking_pass() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = exam, pg_temp AS $$
DECLARE
  new_total numeric := awarded_points(NEW.answer_id);
BEGIN
  INSERT INTO audit_log (table_name, record_key, column_name, old_value, new_value, changed_by, changed_at)
  VALUES ('marking_pass', 'answer ' || NEW.answer_id, 'awarded_total',
          CASE WHEN NEW.pass_no > 1 THEN to_jsonb(round(new_total - NEW.points, 2)) END,
          to_jsonb(round(new_total, 2)), session_user, now());
  RETURN NULL;
END $$;

CREATE TRIGGER trg_audit_marking_pass AFTER INSERT ON marking_pass
  FOR EACH ROW EXECUTE FUNCTION trg_audit_marking_pass();

CREATE FUNCTION trg_audit_grade() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = exam, pg_temp AS $$
BEGIN
  IF NEW.final_score IS DISTINCT FROM OLD.final_score THEN
    INSERT INTO audit_log (table_name, record_key, column_name, old_value, new_value, changed_by, changed_at)
    VALUES ('registration', 'registration ' || NEW.registration_id, 'final_score',
            to_jsonb(OLD.final_score), to_jsonb(NEW.final_score), session_user, now());
  END IF;
  RETURN NULL;
END $$;

CREATE TRIGGER trg_audit_grade AFTER UPDATE OF final_score ON registration
  FOR EACH ROW EXECUTE FUNCTION trg_audit_grade();
