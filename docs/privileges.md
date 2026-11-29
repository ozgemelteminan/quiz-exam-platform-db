# Privilege matrix (Part I)

Generated from the catalog of a built database by `tests/privilege_matrix.sql`
(`psql -X -At -d <db> -f tests/privilege_matrix.sql`); the grants are in `sql/05_security.sql`.

S = SELECT, I = INSERT, U = UPDATE, D = DELETE, X = EXECUTE, `(cols)` = only some columns
(column privileges), `-` = nothing. `(RLS)` = row-level security: a student login (a member of
`student_portal`) sees and writes only its own rows; staff roles see all rows.
PUBLIC has no privilege on schema `exam` or on anything in it. Trigger functions are not listed:
they run as SECURITY DEFINER and no role calls them directly.

Notes:
- Balance and history data has no INSERT/UPDATE grant at all: `exam_session.free_seats`, `status`
  and `finalized_at`, `seat_movement`, `registration`, `attempt`, `marking_pass`, `audit_log`.
  The procedures (SECURITY DEFINER, `SET search_path = exam, pg_temp`) and the triggers write them.
- BR12: `answer_key` is readable only by `exam_admin` and `lecturer`. Everybody else reads
  `v_exam_paper`, whose key columns are filled only for CLOSED exams and only for those two roles.
  `auditor` reads `audit_log` without `old_value`/`new_value` and the values through
  `v_audit_log`, which masks answer-key values (A20, A24).
- Column lists: `exam_session` INSERT (exam_id, room_id, starts_at, capacity), UPDATE (room_id,
  starts_at); `exam` INSERT/UPDATE without `total_points`; `answer` (student) INSERT (attempt_id,
  position, responses, answered_at), UPDATE (responses, answered_at); `appeal` INSERT (answer_id,
  reason, submitted_at) for students, UPDATE (status, decided_by, decided_at) for lecturers;
  `payment` INSERT (registration_id, amount, method, paid_at); `proctor_assignment` INSERT
  (session_id, instructor_id, role, assigned_at), UPDATE (role, status, withdrawn_at), no DELETE
  (BR5: withdraw instead); `answer_key` UPDATE (the key columns: corrections, audited);
  `question` UPDATE (topic_id, difficulty, default_points, status, retired_at);
  `v_active_questions` UPDATE (difficulty, default_points): a view runs with its owner's rights, so
  its grant is as narrow as the grant on `question`; `student` UPDATE without `student_no` and
  `instructor` UPDATE without `email`, because they name the person's login (A24).
- Helper functions without any grant are called only inside SECURITY DEFINER procedures and
  triggers. `caller_student_id()` is granted to `student_portal` because the RLS policies call it.

| object | kind | exam_admin | lecturer | registrar_clerk | proctor | accountant | student_portal | auditor |
|---|---|---|---|---|---|---|---|---|
| `v_active_questions` | view | S | SU(cols) | - | - | - | - | S |
| `v_audit_log` | view | S | - | - | - | - | - | S |
| `v_exam_paper` | view | S | S | S | S | S | S | S |
| `v_monthly_results` | view | S | S | S | - | - | - | S |
| `v_session_occupancy` | view | S | - | S | S | - | - | S |
| `v_student_fees` | view | S | - | - | - | S | - | S |
| `v_upcoming_sessions` | view | S | S | S | S | S | S | S |
| `answer (RLS)` | table | S | S | - | S | - | SI(cols)U(cols) | S |
| `answer_key` | table | S | SIU(cols)D | - | - | - | - | - |
| `appeal (RLS)` | table | S | SU(cols) | - | - | - | SI(cols) | S |
| `attempt (RLS)` | table | S | S | - | S | - | S | S |
| `audit_log` | table | S | - | - | - | - | - | S(cols) |
| `campus` | table | SIUD | S | S | S | S | S | S |
| `course` | table | SIUD | S | S | S | S | S | S |
| `department` | table | SIUD | S | S | S | S | S | S |
| `enrolment (RLS)` | table | SIU | - | SIU | S | - | S | S |
| `exam` | table | S | SI(cols)U(cols)D | S | S | S | S | S |
| `exam_question` | table | S | SI(cols)U(cols)D | - | - | - | - | S |
| `exam_session` | table | SI(cols)U(cols) | S | SI(cols)U(cols) | S | S | S | S |
| `instructor` | table | SIU(cols) | S | S | S | - | - | S |
| `marking_pass (RLS)` | table | S | S | - | - | - | S | S |
| `payment (RLS)` | table | S | - | - | - | SI(cols) | S | S |
| `proctor_assignment` | table | SI(cols)U(cols) | - | S | S | - | - | S |
| `question` | table | S | SIU(cols) | - | - | - | - | S |
| `question_option` | table | S | SI | - | - | - | - | S |
| `question_version` | table | S | SI | - | - | - | - | S |
| `registration (RLS)` | table | S | S | S | S | S | S | S |
| `room` | table | SIUD | S | S | S | S | S | S |
| `seat_movement` | table | S | - | S | - | - | - | S |
| `student` | table | SIU(cols) | S | SIU(cols) | S | S | - | S |
| `student_email` | table | SIUD | - | SIUD | S | - | - | S |
| `topic` | table | SIUD | S | S | S | S | S | S |
| `exam.cancel_registration(integer)` | procedure | X | - | X | - | - | X | - |
| `exam.check_in(integer)` | procedure | X | - | - | X | - | - | - |
| `exam.finalize_session(integer)` | procedure | X | - | X | - | - | - | - |
| `exam.mark_answer(integer,numeric,integer)` | procedure | X | X | - | - | - | - | - |
| `exam.register_for_session(integer,integer)` | procedure | X | - | X | - | - | X | - |
| `exam.submit_attempt(integer)` | procedure | X | - | - | X | - | - | - |
| `exam.attempt_score(integer)` | function | X | X | X | - | - | - | X |
| `exam.automatic_points(integer)` | function | - | - | - | - | - | - | - |
| `exam.awarded_points(integer)` | function | - | - | - | - | - | - | - |
| `exam.caller_has_role(text)` | function | - | - | - | - | - | - | - |
| `exam.caller_instructor_id()` | function | - | - | - | - | - | - | - |
| `exam.caller_must_be_student(integer,text)` | function | - | - | - | - | - | - | - |
| `exam.caller_must_proctor(integer,text)` | function | - | - | - | - | - | - | - |
| `exam.caller_student_id()` | function | - | - | - | - | - | X | - |
| `exam.check_session_capacity(integer,integer)` | function | - | - | - | - | - | - | - |
| `exam.exam_item_analysis(integer)` | function | X | X | - | - | - | - | X |
| `exam.registration_points(integer)` | function | - | - | - | - | - | - | - |
| `exam.require_read_committed(text)` | function | - | - | - | - | - | - | - |
| `exam.session_label(integer)` | function | X | - | - | - | X | X | X |
| `exam.student_open_fees(integer)` | function | X | - | - | - | X | X | X |
