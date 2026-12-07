# Requirements — S2 Quiz & Exam Platform (Pusula Academy)

Part A1–A2 of Project 03. All database objects live in schema `exam`.

## 1. Domain summary

Pusula Academy is a private vocational academy with three campuses: İstanbul-Kadıköy,
Ankara-Çankaya and İzmir-Bornova. It offers courses such as Financial Accounting, Web
Programming and Business English, and runs MIDTERM, FINAL, RETAKE and CERTIFICATE exams in rooms
with a fixed number of seats.

The platform covers:

- the question bank: topics, four question types, versions, options and hidden answer keys
- exams and their sessions
- the seat ledger
- registrations, fees and payments
- check-in, attempts and answers
- automatic and manual marking
- session finalization and grades
- appeals
- auditing

## 2. Actors and main tasks

| Actor | Main tasks | Database role |
|---|---|---|
| **Student** | Views upcoming sessions and own enrolments. Registers for a session and cancels before the session starts (only through procedures). Sees own fees and payments. Answers exam questions during an attempt. Sees the exam paper **without** the answer key. Sees own grades. Files an appeal on a marked answer within 7 days after finalization. | `student_portal` |
| **Lecturer** | Maintains the question bank: creates questions, new versions, options and answer keys, and retires questions. Builds exams by choosing question versions, positions and points. Marks open-ended answers (`mark_answer`). Accepts or rejects appeals. Runs item analysis (`exam_item_analysis`). May read answer keys. | `lecturer` |
| **Registrar clerk** | Maintains students, e-mails and enrolments. Schedules exam sessions in rooms. Registers or cancels students on their behalf. Runs `finalize_session` when marking is complete (assumption A14). | `registrar_clerk` |
| **Proctor** (an instructor assigned to a session) | Sees the sessions they are assigned to. Checks students in, which creates an attempt. Submits attempts at the end of the session (`submit_attempt`). Cannot read answer keys. | `proctor` |
| **Accountant** | Records payments for RETAKE and CERTIFICATE registrations. Monitors open fees (`v_student_fees`, `student_open_fees`). Has no access to answers or keys. | `accountant` |
| **Administrator** | Manages all reference data (campuses, rooms, departments, instructors, courses), proctor assignments and roles. Corrects data, reads answer keys and audit data. | `exam_admin` |
| *(no actor in the scenario)* | Reads every table and view except the answer key (BR12): `audit_log` without its value columns, the values through the masked view `v_audit_log`. Changes nothing. This role is required by the scenario but has no actor in the actor list (assumptions A20, A24). | `auditor` |

## 3. Assumptions

These assumptions fill gaps in the scenario text. Each one is a design decision that can be
revisited.

| # | Assumption |
|---|---|
| A1 | A `course` row is one course taught in 2026 by exactly one instructor. `course_code` is unique. Multi-term offerings would need a separate `course_offering` table and are out of scope. |
| A2 | Every department has exactly one head, who is an instructor of that department. Every non-head instructor has exactly one coordinator, who is another instructor. Heads have no coordinator. |
| A3 | A student has one or more e-mail addresses (multi-valued attribute). An e-mail belongs to at most one student, so `email` alone identifies a `student_email` row. |
| A4 | A question's **type** is fixed when it is created. A revision creates a new version of the same type. |
| A5 | **Every** question version is immutable, whether or not an exam uses it yet. Stem, options and type-specific settings are never updated or deleted; a change creates version `n+1`. Options can only be added while no exam uses the version. The answer key of a version may be corrected; every correction is audited (BR11). |
| A6 | Options belong to a **version**, not to the question, because a revision may change the options and old exams must stay unchanged (BR4). |
| A7 | Difficulty and default points belong to the question and may change at any time. An exam copies the points into `exam_question.points` when the question is added (BR4). |
| A8 | A question appears at most once in an exam. A retired question cannot be added to new exams but stays valid in old ones. |
| A9 | Exam life cycle: `DRAFT → PUBLISHED → CLOSED`. A DRAFT exam may have no sessions yet, which is how the BR10 case "an exam without sessions" occurs. `exam_question` rows can only be inserted, changed or deleted while the exam is DRAFT. No session can be added to a CLOSED exam. |
| A10 | Only RETAKE and CERTIFICATE exams have a fee (`exam.fee`). The fee is copied to `registration.fee_amount` at registration time. For other exams `fee_amount = 0`. The payment due date is `session start − 3 days` and is derived, not stored. |
| A11 | An **active registration** is one with status REGISTERED, CHECKED_IN, SUBMITTED or GRADED. CANCELLED and ABSENT registrations do not block a new registration for the same exam (BR2). The partial unique index on `registration` uses exactly this status list. |
| A12 | A session's capacity is fixed when the session is opened: a trigger rejects any UPDATE of `capacity`. `room_id` and `starts_at` can change only while the session is SCHEDULED and has no active registration; such a change re-runs the BR1 capacity check. FINALIZED sessions keep their historical capacity even if the room's `seat_count` changes later. |
| A13 | One attempt per registration. On submission, every exam question has an answer row. An unanswered question of **any** type, open-ended included, gets an empty answer that is auto-marked 0, because there is nothing to judge (Q6). |
| A14 | The registrar clerk (or the administrator) runs session finalization. Finalization time is stored in `exam_session.finalized_at` and starts the 7-day appeal window. |
| A15 | Marking passes are **additive** and **append-only**: the awarded points of an answer are the sum of its passes, and passes are never updated or deleted. Auto-marked answers (multiple choice, true/false, numeric) get one pass with `marker_id = NULL`. A correction pass may be negative, but the running total stays between 0 and the exam question's points (BR8). |
| A16 | At most one appeal per answer. An accepted appeal allows **at most one** additional marking pass, which is linked to that appeal; the lecturer may also accept without changing points. |
| A17 | A student's exam grade is `registration.final_score`, the sum of awarded points. Pass or fail is derived by comparing it with `exam.pass_mark`. After an appeal pass the score is recalculated in the same transaction (BR8). |
| A18 | A numeric answer is correct if \|response − expected_value\| ≤ tolerance. Every numeric key has a tolerance; 0 means an exact match. |
| A19 | Building names are not globally unique (two campuses may both have an "A Block"), so `building` does not determine `campus`. |
| A20 | The `auditor` role is for an internal auditor who only reads. The auditor sees **that** an answer key changed (who, when), but not the key values (BR12). |
| A21 | Procedures and triggers that rely on lock-then-check (§4.1) run at READ COMMITTED. Each procedure **and** each lock-then-check trigger function (`trg_proctor_withdraw`, `trg_payment_limit`, `trg_exam_question_draft_only`, `trg_session_capacity`, `trg_room_seat_count`, `trg_registration_one_active_per_exam`, `trg_version_immutable`) checks `current_setting('transaction_isolation')` first and raises an error otherwise, because triggers run in the caller's transaction. The later concurrency experiments should include REPEATABLE READ as a negative test. |
| A22 | A session must also have at least ⌈capacity / 40⌉ ASSIGNED proctors when its exam is published and before its first check-in. BR5 itself only states the rule for withdrawals. |
| A23 | The database reports fees that are not fully paid by the due date as overdue (`v_student_fees`, `student_open_fees`). It does not cancel the registration or block check-in automatically (Q7). |
| A24 | A login is mapped to a person by its name: an instructor's login is the local part of the e-mail address (`elif.sahin@pusula.example` → `elif.sahin`, the names the audit log of the sample data uses), a student's login is `s` + student number (`s2024001`). The procedures, triggers and row-level security read the login with `session_user` (§ Implementation notes). Because these attributes name logins, no role may change `student.student_no` or `instructor.email` (column privileges; only the database owner, as a controlled change). Two instructors whose addresses share a local part (e.g. the same name at two domains) are not told apart: such a login maps to nobody and is refused, never to the wrong person; the local part is not declared unique, as that would add a constraint to the M2 schema. The general brief also lists the auditor as reading "everything, including the audit log"; with BR12 this means everything except the answer key: the auditor reads `audit_log` without its value columns and the values through `v_audit_log`, where answer-key values are masked. |

## 4. Business rules and where they are enforced

Legend:
- **Key**: primary, unique or foreign key, including partial unique indexes
- **Check**: CHECK or NOT NULL constraint
- **Trigger**: trigger function
- **Procedure**: stored procedure
- **Privilege**: GRANT/REVOKE, column privileges or views

The object names below were planned in M1. They are implemented in `sql/02_functions.sql`,
`sql/03_triggers.sql` and `sql/05_security.sql` (see the implementation notes after the table).
"Lock (§4.1)" means the operation follows the common lock protocol in §4.1.

| Rule | What must hold | Enforcement |
|---|---|---|
| **BR1** | `0 ≤ free_seats ≤ capacity` | **Check** on `exam_session`: `CHECK (free_seats BETWEEN 0 AND capacity)`. **Trigger** `trg_session_capacity`: BEFORE INSERT and BEFORE UPDATE OF `room_id`, `capacity` on `exam_session`. It locks the room row `FOR SHARE`, then checks `capacity ≤ room.seat_count`. **Trigger** `trg_room_seat_count`: BEFORE UPDATE OF `seat_count` on `room`, rejects a value below the capacity of any SCHEDULED session in that room. The UPDATE itself locks the room row, and that lock conflicts with `FOR SHARE`, so a seat-count reduction and a new session in the same room are serialized. FINALIZED sessions are not re-checked (A12). |
| **BR2** | Registration requires a free seat, a future session, an ACTIVE enrolment in the exam's course, and no other active registration for the same exam. Registering takes one seat. | **Procedure** `exam.register_for_session`. Lock (§4.1): first the session row, then the student row, both `FOR NO KEY UPDATE`. It also locks the enrolment row `FOR SHARE`, so the enrolment cannot be DROPPED concurrently. After the locks, in separate statements, it checks the four conditions and inserts the registration and its REGISTER ledger row (−1). The student lock serializes two concurrent registrations by the same student for different sessions of one exam. **Key**: partial unique index on `registration(student_id, session_id) WHERE status IN ('REGISTERED','CHECKED_IN','SUBMITTED','GRADED')` (A11). This index only prevents two active registrations of a student **for the same session**. The rule across **different sessions of the same exam** is enforced by the procedure and **Trigger** `trg_registration_one_active_per_exam`, a backstop for the same-exam rule, because `exam_id` is not stored in `registration` (see normalization B4). **Privilege**: no role has INSERT on `registration`; `student_portal` and `registrar_clerk` only EXECUTE the procedure. BR1's CHECK makes a negative seat count impossible even under concurrency. **Isolation**: READ COMMITTED, checked on entry (A21). Under REPEATABLE READ the snapshot is taken before the lock wait, so the check could miss a concurrent registration (to be demonstrated in the concurrency experiments). `FOR NO KEY UPDATE` is used instead of `FOR UPDATE` because it still serializes registrations but does not block other sessions' foreign-key inserts that reference the same student or session. |
| **BR3** | Status moves only REGISTERED → CHECKED_IN → SUBMITTED → GRADED. CANCELLED is allowed only from REGISTERED before the session starts, and returns the seat. ABSENT is allowed only from REGISTERED in a finalized session. | **Check**: status domain, plus `CHECK ((status='CANCELLED') = (cancelled_at IS NOT NULL))`. **Trigger** `trg_registration_insert`: BEFORE INSERT, the status must be REGISTERED and `cancelled_at`, `final_score`, `graded_at` must be NULL. **Trigger** `trg_registration_transition`: BEFORE UPDATE OF status, allows only REGISTERED→CHECKED_IN, CHECKED_IN→SUBMITTED, SUBMITTED→GRADED, REGISTERED→CANCELLED (session not started, checked with `clock_timestamp()`) and REGISTERED→ABSENT (session FINALIZED). An unchanged status is allowed only for GRADED, when `final_score` is recalculated after an appeal. On CANCELLED it inserts a CANCEL ledger row (+1). Lock (§4.1). Check-in sets CHECKED_IN and creates the attempt in one transaction. |
| **BR4** | An exam question keeps the question version and points from the time it was added. Later revisions and default-point changes do not affect old exams. | **Key**: `exam_question` references `(question_id, version_no)` of `question_version`, not just `question_id`. **Check**: `exam_question.points` is its own column (a copy, not a reference to `question.default_points`). **Trigger** `trg_version_immutable`: rejects UPDATE/DELETE on every `question_version` and `question_option` row, for every role including `exam_admin` (A5). It also rejects INSERT of an option for a version that an exam already uses. That check first locks the `question_version` row `FOR NO KEY UPDATE`. **Trigger** `trg_exam_question_draft_only`: BEFORE INSERT/UPDATE/DELETE on `exam_question`. Lock (§4.1): first the exam row `FOR NO KEY UPDATE`, then (for INSERT/UPDATE) the referenced `question_version` row `FOR SHARE`. Only after the locks does it check that the exam is DRAFT (A9). Taking the version lock means an option INSERT and the use of that version in an exam cannot pass their checks concurrently. Publishing an exam is an UPDATE of the exam row, so it waits for, or blocks, these changes. Publishing also requires at least one session and at least one `exam_question` row (R14, R15). **Exception for BR10**: a DELETE is allowed when the exam has no sessions, so the `ON DELETE CASCADE` from deleting such an exam always succeeds. The same trigger rejects a RETIRED question, a version without an answer key, and an MC version with fewer than 2 options or a TF version whose options are not exactly A and B. **Privilege**: revisions are INSERTs. |
| **BR5** | When a proctor withdraws, at least ⌈capacity / 40⌉ ASSIGNED proctors must remain. | **Trigger** `trg_proctor_withdraw`: BEFORE UPDATE OF status from ASSIGNED to WITHDRAWN, and BEFORE DELETE of an ASSIGNED row. Lock (§4.1): it locks the session row, then counts the session's ASSIGNED rows **excluding the row being withdrawn**, and rejects the change if fewer than ⌈capacity / 40⌉ would remain. Concurrent withdrawals therefore cannot each pass against the same old count. A22 adds the same check when the exam is published and before the first check-in. **Key**: partial unique index, at most one ASSIGNED CHIEF per session. **Privilege**: no DELETE on `proctor_assignment` (withdraw instead). |
| **BR6** | Every seat change is one ledger row. `free_seats` = sum of the ledger rows of the session. | **Key/Check** on `seat_movement`: movement-type/delta/anchor CHECK, one OPEN row per session, at most one REGISTER and one CANCEL row per registration. **Trigger** `trg_session_open_ledger`: BEFORE INSERT on `exam_session` forces `free_seats = 0`; AFTER INSERT writes the OPEN row with `delta = capacity`. **Trigger** `trg_seat_movement_apply`: AFTER INSERT on `seat_movement`, adds `delta` to `exam_session.free_seats`. It also rejects an OPEN row whose delta differs from the session's capacity. **Procedure/trigger pairing**: the REGISTER row is written in the same transaction as the registration (BR2), and the CANCEL row in the same transaction as the cancellation (BR3). **Privilege**: no role has INSERT on `seat_movement` or UPDATE on `free_seats`; only the SECURITY DEFINER procedures and triggers write them. `seat_movement` is append-only. `v_session_occupancy` exposes the invariant for checking. |
| **BR7** | Finalization sets SUBMITTED → GRADED with total points, writes grades, and sets REGISTERED → ABSENT. Nothing changes if any registration is CHECKED_IN or any answer is unmarked. It is atomic. | **Procedure** `exam.finalize_session`, in one transaction. 1) Lock (§4.1): the exam row, then the session row. 2) Check: the session is SCHEDULED, no registration is CHECKED_IN, every SUBMITTED attempt has one answer for every exam question, and every answer has at least one marking pass. 3) Set the session to FINALIZED with `finalized_at` **first**, so the ABSENT transition in BR3 is allowed. 4) Set SUBMITTED → GRADED with `final_score` and `graded_at`, and REGISTERED → ABSENT. 5) If no SCHEDULED session of the exam remains, set the exam to CLOSED. Any failed check raises an exception, so the whole transaction rolls back. Because the exam row is locked first, two sessions of the same exam finalized at the same time are serialized, and the second one sees the first as FINALIZED and closes the exam. |
| **BR8** | Open-ended answers may have several marking passes (marker, points, time). The total awarded per answer is at most the exam question's points. | **Key**: `marking_pass` is a weak entity, PK `(answer_id, pass_no)`. A composite FK `(appeal_id, answer_id) → appeal(appeal_id, answer_id)` guarantees that an appeal pass belongs to the appealed answer. **Procedure** `exam.mark_answer(answer_id, points)`. Lock (§4.1): session → registration → answer. Then it computes the next `pass_no` and the new total. **Trigger** `trg_marking_pass_limit`: `0 ≤ SUM(points) ≤ exam_question.points` after the insert. After finalization, a pass is accepted only if it is linked to an ACCEPTED appeal of the same answer that has no pass yet. In that case the procedure recalculates `registration.final_score` in the same transaction (audited by BR11). **Privilege/Trigger**: `marking_pass` is append-only: no UPDATE/DELETE (A15). |
| **BR9** | `exam.total_points` = sum of `exam_question.points`. The sum of payments for a registration is at most its fee. | **Trigger** `trg_exam_total_points`: AFTER INSERT/UPDATE/DELETE on `exam_question`, recomputes the total. The exam row is already locked by the BEFORE trigger `trg_exam_question_draft_only` (BR4), and only DRAFT exams can change. **Trigger** `trg_payment_limit`: BEFORE INSERT on `payment`. It locks the registration row, then checks `SUM(amount) + NEW.amount ≤ fee_amount`. **Check**: `amount > 0`, `fee_amount ≥ 0`. **Privilege**: payments are append-only; refunds are out of scope. |
| **BR10** | A student, instructor, course, room or question referenced by exams, registrations or answers cannot be deleted. Deleting an exam with no sessions also deletes its exam questions. | **Key**: all foreign keys to these tables use the default `NO ACTION`/`RESTRICT`. `exam_question.exam_id` uses `ON DELETE CASCADE`. `exam_session.exam_id` uses `ON DELETE RESTRICT`, so an exam with sessions cannot be deleted. **Privilege**: no DELETE on `question` for anyone; questions are retired with `status = 'RETIRED'`. |
| **BR11** | Changes to answer keys, awarded points and grades are written to the audit log with old value, new value, user and time. | **Trigger** `trg_audit_answer_key` (INSERT/UPDATE/DELETE on `answer_key`). **Trigger** `trg_audit_marking_pass` (logs the answer's old and new total). **Trigger** `trg_audit_grade` (UPDATE OF `final_score` on `registration`). All write `audit_log(table_name, record_key, column_name, old_value, new_value, changed_by = session_user, changed_at = now())`. **Privilege**: `audit_log` is INSERT-only through SECURITY DEFINER triggers. Direct SELECT on `audit_log` only for `exam_admin`; `auditor` reads it without the value columns and the values through the masking view `v_audit_log` (BR12, A24). |
| **BR12** | Only lecturer and administrator can read answer keys. Others see the paper without keys. Key columns are filled only for CLOSED exams. | **Privilege**: `SELECT` on `answer_key` granted only to `lecturer` and `exam_admin`. Every other role reads `v_exam_paper`. **View** `v_exam_paper`: key columns are `CASE WHEN exam.status = 'CLOSED' AND (pg_has_role('lecturer','USAGE') OR pg_has_role('exam_admin','USAGE')) THEN … END`, otherwise NULL. `USAGE` instead of `MEMBER` checks that the role's privileges are actually usable without `SET ROLE` (respects NOINHERIT). The implementation looks the two roles up in `pg_roles` first, so the view also works before the roles exist. Interpretation: see open question Q3. **View** `v_audit_log` (additional view): shows every audit row, but `old_value` and `new_value` are NULL where `table_name = 'answer_key'`. Without this, the audit log would be a side channel for the keys. The auditor reads `audit_log` itself only without the value columns (column privileges, A24). |

Implementation notes (Final milestone, `sql/02_functions.sql` and `sql/03_triggers.sql`):
- BR1: the capacity check runs inside `trg_session_insert` and `trg_session_update` (shared
  function `check_session_capacity`) instead of a separate `trg_session_capacity`, so that one
  BEFORE trigger takes its locks in the order exam → room. `trg_session_update` also enforces A12
  and the session status direction, and refuses a direct change of `free_seats` (BR6).
- BR6: the OPEN row is written only by `trg_session_open_ledger`, and the partial unique index
  allows one per session, so no separate check of its delta is needed.
- BR2: the same-exam check is in `trg_registration_one_active_per_exam`; `trg_registration_insert`
  takes the locks (session, student, enrolment) and checks the other conditions. A full session is
  refused by the REGISTER ledger row (`trg_seat_movement_apply`, BR1). A10: the trigger copies
  `exam.fee` (0 when NULL) into `fee_amount`, whatever the caller passes.
- BR3: check-in creates the attempt in an AFTER trigger on the same UPDATE, so both happen in one
  transaction. CHECKED_IN → SUBMITTED needs the attempt's `submitted_at` and one answer per exam
  question (A13); SUBMITTED → GRADED needs a FINALIZED session, no unmarked answer, and
  `final_score` = the sum of the passes (A17). A22 is checked at every check-in.
- BR8 / A13 / A18: a pass without a marker is accepted only as the first pass of a choice, numeric
  or blank answer, with the points the key gives (`automatic_points`). The grade recalculation after
  an appeal pass stays in `mark_answer`; the trigger only refuses a grade that differs from the sum.
- A16: an appeal is filed PENDING, only for a GRADED registration, within 7 days after
  `finalized_at`; the decision cannot be changed once made.
- BR11: `old_value` and `new_value` are `jsonb` (numbers as JSON numbers, texts as JSON strings).
  `changed_by = session_user`: inside the SECURITY DEFINER procedures `current_user` is the owner,
  so it would not show who logged in.
- Procedures (`sql/02_functions.sql`): besides the four required ones, `cancel_registration` and
  `check_in` make the other status changes of a registration, as §4.1 allows them only through
  procedures. `mark_answer(answer_id, points)` takes the marker from the login (`session_user`, A24),
  because a marking pass with no marker would mean automatic marking (A15). The optional third
  parameter may name another instructor only for `exam_admin`; a lecturer can only mark in its
  own name. A lecturer's normal pass is for non-blank open-ended
  answers; the others are marked automatically by `submit_attempt`. `register_for_session`
  inserts in a nested `BEGIN … EXCEPTION` block (an implicit savepoint) that turns a unique or
  CHECK violation from a concurrent registration into a clear message and re-raises it, so the
  procedure still fails as a whole.
- Every trigger function sets `search_path = exam, pg_temp`, so it does not depend on the caller.

Implementation notes (Final milestone, `sql/05_security.sql`):
- Seven NOLOGIN roles and two demo logins (`registrar_office` in `registrar_clerk`, `elif.sahin` in
  `proctor`), all with the project marker that `00_reset.sql` checks. PUBLIC has no privilege on
  schema `exam` or anything in it. The matrix is in `docs/privileges.md`.
- No role has INSERT or UPDATE on the balance and history data: `exam_session.free_seats`,
  `status`, `finalized_at`, `seat_movement`, `registration` (status, grade), `attempt`,
  `marking_pass`, `audit_log`. They change only through the SECURITY DEFINER procedures and the
  triggers. Trigger functions are SECURITY DEFINER too, so a role that may insert a session or a
  payment needs no privilege on the ledger or the audit log that its trigger writes.
- Identity (A24): who calls is `session_user`, the login. Inside a SECURITY DEFINER routine
  `current_user` is the routine's owner, and `SET ROLE` changes `current_user` only; a user
  cannot change `session_user`. A student login acts only for itself in `register_for_session`
  and `cancel_registration`; a proctor login checks in and submits only in sessions it is
  ASSIGNED to; `mark_answer` takes the marker from the login (a lecturer cannot pass another
  instructor's id; only `exam_admin` may name the marker); a lecturer decides appeals only in its
  own name. Row-level security limits a student login to its own enrolments, registrations,
  attempts, answers, passes, appeals and payments; staff roles see all rows.
- BR11 and the brief: the brief asks for "current_user" in the audit log. The audit triggers write
  `session_user`, because in the SECURITY DEFINER procedures and triggers `current_user` is always
  the owner and would hide who made the change. This is a deliberate deviation, explained in the
  report.
- A key of a question version that an exam uses cannot be deleted (`trg_answer_key_in_use`); it can
  be corrected, and the correction is audited. The trigger first locks the version `FOR NO KEY UPDATE`,
  which conflicts with the `FOR SHARE` lock of `trg_exam_question_draft_only`, and checks afterwards,
  so "add this version to an exam" and "delete its key" cannot both succeed concurrently.
- A question's type cannot change (`trg_question_type_fixed`, A4).
- `check_in` and `submit_attempt` check that the login is an ASSIGNED proctor **after** locking the
  session. A withdrawal (`trg_proctor_withdraw`) locks the session too, so it either committed
  before and is seen by the check, or waits until the check-in has finished.
- Views run with their owner's rights, so the UPDATE grant on `v_active_questions` is limited to the
  columns a lecturer may change in `question` (difficulty, default points).
- `attempt_score` is SECURITY DEFINER, so roles with EXECUTE (registrar_clerk) get the total
  without SELECT on answers and marking passes. `student_open_fees` stays SECURITY INVOKER: for a
  student login, row-level security limits it to the student's own registrations.
- PUBLIC's EXECUTE on new routines is a global default; a schema-level `ALTER DEFAULT PRIVILEGES`
  cannot remove it, so `05_security.sql` revokes it globally for the build user in this dedicated
  database (`ALTER DEFAULT PRIVILEGES REVOKE EXECUTE ON ROUTINES FROM PUBLIC`).
- The sample data is a finished history; `06_seed.sql` loads it with the user triggers switched
  off and switches them on again (see README, "Sample data").

### 4.1 Common lock protocol (BR2, BR3, BR5, BR7, BR8, BR9)

Every procedure or trigger that checks an invariant across rows follows the same protocol.

1. **Isolation**: READ COMMITTED (A21).
2. **Lock first, then check, in separate statements**: rows are locked with `SELECT … FOR NO KEY UPDATE` (`FOR SHARE` for rows that are only read, such as the enrolment). The check runs in the next statement, so under READ COMMITTED it sees everything the previous lock holder committed. A lock and a check combined in one statement would share one snapshot and lose this guarantee.
3. **Consistent lock order.** A consistent acquisition order reduces the risk of deadlocks between operations that follow the protocol. It does not remove every possible deadlock: PostgreSQL also takes row locks implicitly during DML and foreign-key checks. Any deadlock that remains is detected by PostgreSQL, which aborts one transaction; the caller retries it. Rules:
   - Locks are taken in the procedure **before** its first DML statement.
   - Status-changing UPDATEs on `registration` (cancel, check-in, submit) are allowed only through procedures. A direct UPDATE would lock the registration row before its trigger could lock the session, which reverses the order.
   - Several rows on the same level are locked in ascending primary-key order.

   Levels that an operation does not need are skipped:

| Order | Row locked | Taken by |
|---|---|---|
| 1 | `exam` | `finalize_session`, `trg_exam_question_draft_only`, publishing, adding a session (rejected for a CLOSED exam) |
| 1a | `question_version` | option INSERT and answer-key DELETE (`FOR NO KEY UPDATE`), `trg_exam_question_draft_only` (`FOR SHARE`) |
| 1b | `room` (`FOR SHARE`) | `trg_session_capacity` |
| 2 | `exam_session` | `register_for_session`, cancellation, check-in, `submit_attempt`, `mark_answer`, `finalize_session`, `trg_proctor_withdraw` (the withdrawn `proctor_assignment` row is locked by its own UPDATE first; no operation locks a session and then a proctor assignment, so this order cannot form a cycle) |
| 3 | `student` (+ `enrolment` FOR SHARE) | `register_for_session` |
| 4 | `registration` | cancellation, check-in, `submit_attempt`, `mark_answer` (score recalculation), `finalize_session`, `trg_payment_limit` |
| 5 | `answer` | answer writes during the attempt, `submit_attempt`, `mark_answer` |

Supporting state guards, checked after the locks:
- Registration and check-in are allowed only for sessions of a **PUBLISHED** exam, so a DRAFT exam (whose questions may still change) or a CLOSED exam never gets registrations or attempts (BR2, BR3).
- No registration, cancellation or check-in on a FINALIZED session, and no normal marking pass after finalization (BR3, BR8).
- `answer` rows can be inserted, updated or deleted only while the registration is CHECKED_IN, following the lock order session → registration → answer. `submit_attempt` creates the missing empty answers (A13) in the same transaction, before it sets SUBMITTED. After submission the student's answers are immutable, so marking always refers to the submitted response.
- Time cutoffs use `clock_timestamp()`, not `now()`, because `now()` is the transaction start time.
- The columns that tie a row to its session or exam cannot change after insert: `registration.session_id`, `registration.student_id`, `exam_session.exam_id`, `exam_question.exam_id`, `attempt.registration_id`, `answer.attempt_id`, `answer.position`. In a DRAFT exam a question can still be removed and added again (DELETE + INSERT); only moving a row to another exam is blocked. This is enforced by column privileges and a trigger, so the "position belongs to the attempt's exam" check in `answer` (normalization B4.1) cannot be bypassed later.

## 5. Planned objects that depend on this design

| Object | Data it relies on |
|---|---|
| `v_session_occupancy` | `exam_session.capacity`, registered students, `free_seats`, ledger sum (OPEN rows + REGISTER/CANCEL rows via `registration`), ASSIGNED and required proctors (⌈capacity / 40⌉), understaffed flag (BR5) |
| `v_upcoming_sessions` | SCHEDULED sessions of PUBLISHED exams with `exam_session.starts_at > now()`, room, campus, exam, course, fee due date |
| `v_monthly_results` | `registration.final_score`, `graded_at`, `exam.pass_mark` |
| `v_student_fees` / `student_open_fees` | per student: `registration.fee_amount`, `payment`, open amount, due date = `starts_at − 3 days`, overdue amount (A23) |
| `v_exam_paper` | `exam_question`, `question_version`, `question_option`, `answer_key` (masked: CLOSED exams and lecturer/exam_admin only) |
| `v_audit_log` (additional) | `audit_log` with answer-key values masked (BR12) |
| `exam_item_analysis(exam_id)` | Success rate per question version = Σ awarded / Σ possible over marked answers. Aggregate the passes **per answer first**, then add each answer's `exam_question.points` once as its possible points; joining passes directly would count an answer's possible points once per pass. |
| `attempt_score(attempt_id)` | Σ marking passes of the attempt's answers |

## 6. Open questions to confirm with the instructor

| # | Question | Current decision |
|---|---|---|
| Q1 | The story says every exam has one or more sessions, but BR10 talks about deleting an exam without sessions. | Both hold through the life cycle: DRAFT exams may have 0 sessions, PUBLISHED exams must have at least 1 (A9). |
| Q2 | `mark_answer(answer_id, …)` needs an `answer_id`, but `answer` is a weak entity identified by attempt + position. | `answer` keeps PK `(attempt_id, position)` and also has a surrogate alternate key `answer_id` (identity, NOT NULL, UNIQUE) for procedures and foreign keys. |
| Q3 | BR12: "key columns are filled only for CLOSED exams". Auto-marking needs the key before the exam is closed. | Interpreted as a rule about `v_exam_paper`: `answer_key` itself is always filled. The paper view shows keys only for CLOSED exams and only to lecturer/admin. |
| Q4 | Can a student register again for an exam after being ABSENT? | Yes (A11). |
| Q5 | Is Mermaid acceptable as ER notation, or is a Chen-style drawing required? | Mermaid + participation/specialization tables. A drawn diagram may be added. |
| Q6 | Does a blank open-ended answer need a lecturer's marking pass? | No: it is auto-marked 0 (A13). The alternative is to leave it unmarked so that finalization waits for a lecturer. |
| Q7 | What happens if a RETAKE/CERTIFICATE fee is not paid 3 days before the session? | Reported as overdue, no automatic action (A23). The alternative is to reject check-in until the fee is fully paid. |
