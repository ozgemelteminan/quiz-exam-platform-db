---
title: "CMPE351 Project 03 — Quiz & Exam Platform (Scenario S2)"
subtitle: "Final report"
---

<div class="titleblock">

**Student:** Özge Meltem İnan (123200086) · **Scenario:** S2, Pusula Academy · **Schema:** `exam`
**Repository:** `github.com/ozgemelteminan/cmpe351-project03-quiz-exam-platform`, tag `v1.0` · PostgreSQL 16.15 · December 2026

</div>

## 1. Overview

The database runs the quiz and exam platform of Pusula Academy, a vocational academy with three
campuses. It covers the question bank (topics, four question types, immutable versions, hidden answer
keys), exams and their sessions, a seat ledger, registrations, fees and payments, check-in, attempts,
automatic and manual marking, finalization, appeals and auditing.

`./build.sh <db>` builds everything in an empty database in **one transaction** (reset, schema,
functions, triggers, views, security, sample data, indexes and all tests) in about 2–3 seconds.
If any step fails, nothing is committed.

| Object | Count | Files |
|---|---:|---|
| Tables / views | 25 / 7 | `01_schema.sql`, `04_views.sql` |
| Procedures / functions (not counting trigger functions) | 6 / 14 | `02_functions.sql` |
| Triggers | 33 | `03_triggers.sql` |
| Group roles / demo logins | 7 / 2 | `05_security.sql` |
| Additional indexes | 4 | `07_indexes.sql` |

| Test | Result |
|---|---|
| `tests/schema_constraints.sql` (on the empty schema), `invariants.sql` (28 checks), `seed_checks.sql`, `views_check.sql` | pass inside the build |
| `sql/20_tests.sql`: business rules, procedures, triggers, G1 atomicity | 160 PASS |
| `sql/21_security_tests.sql`: every allowed and every denied action per role | 65 PASS |
| `tests/query_counts.sh` and `query_semantics.sql`: all 22 query blocks | counts and content checks match |
| `tests/mutation_check.sh`: each constraint removed in turn | 249 targets: 215 killed, 0 survived, 34 not applicable |
| `tests/login_demo.sh`: real TCP logins of the two demo users | allowed and refused actions as expected |
| `concurrency/run_g2.sh`: 14 two-session experiments (+3 self-test cases that must fail) | 14 PASS (3 self-tests FAIL as intended) |

The build prints 505 PASS lines. Each part has a detailed document in `docs/`. This report
summarizes them and gives the measured results.

## 2. Requirements and assumptions

**Actors and roles.** Each actor of the scenario is a group role. An instructor who supervises a
session acts as a proctor.

| Actor | Role | Main tasks |
|---|---|---|
| Student | `student_portal` | registers or cancels (only through procedures), answers during an attempt, sees own grades, fees and the paper without keys, appeals within 7 days |
| Lecturer | `lecturer` | question bank (versions, options, keys), builds DRAFT exams, marks open-ended answers, decides appeals, item analysis |
| Registrar clerk | `registrar_clerk` | students and enrolments, schedules sessions, registers or cancels for students, finalizes sessions (A14) |
| Proctor | `proctor` | checks students in and submits attempts, only in sessions where they are ASSIGNED; cannot read keys |
| Accountant | `accountant` | records payments of RETAKE/CERTIFICATE fees, monitors open and overdue fees |
| Administrator | `exam_admin` | reference data, proctor assignments, corrections, reads keys and the audit log |
| (internal auditor) | `auditor` | reads everything except the answer key (BR12); changes nothing |

**Assumptions.** These fill gaps in the scenario text. Full wording: `docs/requirements.md` §3.

| # | Assumption (short form) |
|---|---|
| A1 | A course is one 2026 course with exactly one instructor; multi-term offerings are out of scope. |
| A2 | Every department has one head; every other instructor has one coordinator (self relationship). |
| A3 | A student has one or more e-mail addresses; an address belongs to at most one student. |
| A4–A6 | A question's type is fixed. Every version is immutable; a revision is version n+1. Options belong to a version. Only the answer key may be corrected, and each correction is audited. |
| A7–A8 | Difficulty and default points belong to the question; an exam copies the points when the question is added. A question appears at most once per exam; a RETIRED question cannot be added. |
| A9 | Exam life cycle DRAFT → PUBLISHED → CLOSED. Questions change only in DRAFT; a DRAFT exam may have no session (this is the BR10 case). |
| A10 | Only RETAKE and CERTIFICATE exams have a fee, copied to the registration. Due date = session start − 3 days (derived). |
| A11 | Active registration = REGISTERED, CHECKED_IN, SUBMITTED or GRADED. CANCELLED and ABSENT do not block a new one. |
| A12 | A session's capacity is fixed. Room and start time change only while it is SCHEDULED with no active registration. |
| A13 | One attempt per registration. On submission every question has an answer row; a blank answer of any type is auto-marked 0. |
| A14 | The registrar clerk (or the administrator) finalizes; `finalized_at` starts the 7-day appeal window. |
| A15 | Marking passes are additive and append-only; automatic passes have no marker; the running total stays between 0 and the question's points. |
| A16–A17 | At most one appeal per answer, at most one extra pass per accepted appeal. Grade = sum of awarded points; pass/fail is derived from `pass_mark`. |
| A18 | A numeric answer is correct if \|response − expected\| ≤ tolerance (0 = exact). |
| A19 | Building names are not unique across campuses. |
| A20 | The auditor sees **that** a key changed (who, when) but not the key values. |
| A21 | Lock-then-check procedures and triggers run only at READ COMMITTED and refuse other levels. |
| A22 | A session needs ⌈capacity/40⌉ ASSIGNED proctors when its exam is published and at every check-in, not only on withdrawal. |
| A23 | Unpaid fees after the due date are reported as overdue; nothing is cancelled automatically. |
| A24 | A login maps to a person by name: instructor = local part of the e-mail (`elif.sahin`), student = `s` + student number. |

Seven open questions (Q1–Q7, `requirements.md` §6) record the decisions taken where the text is
ambiguous. For example, Q3: keys are always stored, and BR12's "filled only for CLOSED exams"
applies to the paper view. Q6: a blank open-ended answer is auto-marked 0.

## 3. ER model

21 entity types, each with a primary key. The model contains:

- **Weak entities:** QUESTION_VERSION, QUESTION_OPTION, ANSWER and MARKING_PASS; ANSWER_KEY is a 1:1
  dependent entity.
- **M:N relationships with attributes:** EXAM–QUESTION_VERSION (points, position), INSTRUCTOR–EXAM_SESSION
  as a proctor (role, status) and STUDENT–COURSE as an enrolment (status, date).
- **Self relationship:** INSTRUCTOR coordinates INSTRUCTOR.
- **Specialization:** QUESTION into four disjoint, total subtypes.

Cardinality and participation are in every diagram and in the table in `er_model.md` §4.
`docs/ER.pdf` contains the overview, the complete diagram, four area diagrams, the specialization and
the relational schema at full size.

![Figure 1. ER overview: entity types and relationships (attributes in `docs/ER.pdf`)](../img/er_overview.png){.wide}

<div class="cols">
<div>

![Figure 2. Specialization of QUESTION (disjoint, total; discriminator `question_type`)](../img/question_specialization.png){.half}

</div>
<div>

**Specialization decision.** One table with a discriminator (`question.question_type`) and
nullable type-specific columns in `question_version`, `answer_key` and `answer`. CHECK constraints
enforce rules within a row, for example "a numeric key has an expected value and a tolerance and
nothing else". Triggers enforce rules across tables, for example "an MC version has at least 2
options; a TF version has exactly A and B".

Four subtype tables were rejected: every answer, key and version would need a type-dependent
foreign key, and the exam paper and item analysis would become unions of four branches.

</div>
</div>

## 4. Mapping the ER model to relations (Part B1)

| ER construct | Mapping rule | Examples |
|---|---|---|
| Strong entity | own relation; surrogate identity PK, natural identifier as UNIQUE | `student` (UK `student_no`), `exam` (UK `exam_code`) |
| Multi-valued attribute | separate relation; PK `email` because an address belongs to one student (A3) | `student_email(email, student_id)` |
| Weak entity | PK = owner key + partial key; NOT NULL FK to the owner | `question_version(question_id, version_no)`, `answer(attempt_id, position)`, `marking_pass(answer_id, pass_no)` |
| 1:N | FK on the N side, NOT NULL for total participation | `room.campus_id`, `exam_session.room_id` |
| 1:1 | FK + UNIQUE on the side with total participation | `department.head_instructor_id`, `attempt.registration_id`, `appeal.answer_id` |
| M:N with attributes | relation with both FKs and the attributes | `enrolment`, `proctor_assignment`, `exam_question` |
| Self relationship | nullable FK to the same table | `instructor.coordinator_id` |
| Specialization | single table + discriminator (§3) | `question.question_type` |
| Derived attribute | stored only where a rule needs it, kept by triggers | `exam.total_points` (BR9), `exam_session.free_seats` (BR6) |

The 25 tables: answer, answer_key, appeal, attempt, audit_log, campus, course, department,
enrolment, exam, exam_question, exam_session, instructor, marking_pass, payment, proctor_assignment,
question, question_option, question_version, registration, room, seat_movement, student,
student_email, topic.

`answer` keeps its weak-entity PK `(attempt_id, position)` and also has a surrogate alternate key
`answer_id`, because `mark_answer(answer_id, …)` and the marking and appeal foreign keys need one
(Q2). `exam_question` references the **version** `(question_id, version_no)`, not the question, so a
later revision does not change an old exam (BR4).

## 5. Normalization (Part B2–B4)

**B2, `legacy_results`.** Abbreviations: E exam_code, D exam_date, C course_code, T course_title,
S student_no, N student_name, M student_emails, R room_code, B room_building, Q question_code,
P question_topic, K bank_points, X exam_points, A awarded_points. Given FDs: E→D,C; C→T; S→N,M;
E,S→R; R→B; Q→P,K; E,Q→X; E,S,Q→A.

<div class="cols">
<div>

1. **1NF.** M holds a list, so it is split off by S → M (lossless by Heath's theorem) and unnested
   into `student_email(S, email_pos, email)`. Flattening in place was rejected: 13 sample rows would
   become 23, and the key would grow to {E,S,Q,email}.
2. **Key.** E, S and Q appear on no right-hand side, and {E,S,Q}⁺ is all 13 attributes, so
   **{E,S,Q}** is the only candidate key.
3. **2NF.** Five splits by E, S, {E,S}, Q and {E,Q} remove the partial dependencies.
4. **3NF.** C→T and R→B are transitive, so the relations are split again into exam + course and
   exam_seating + room.
5. **BCNF.** In every final relation each projected FD has a key on its left. The result is
   exam(E,D,C), course(C,T), student(S,N), student_email, room(R,B), question(Q,P,K),
   exam_seating(E,S,R), exam_question(E,Q,X) and result(E,S,Q,A). The 3NF synthesis algorithm gives
   the same schema.
6. **Lossless and dependency-preserving.** Seven binary splits, each one lossless by Heath's
   theorem. Each FD lies inside one relation.

`sql/b2_lossless_check.sql` rejoins the relations and compares the result with the original:
EXCEPT ALL in both directions leaves **0 and 0** rows. `tests/b2_negative_check.sh` shows that
the check is not vacuous: a copy with one source value changed, one decomposed value changed,
one decomposed row deleted or one source row duplicated fails its assertions (exit code 3). For
the duplicate, set EXCEPT finds no difference, so only the multiset check (EXCEPT ALL) catches it.

</div>
<div>

![Figure 3. B2 decomposition tree](../img/b2_decomposition.png){.half}

</div>
</div>

**B3, `grader_assignment(E, T, G)`.** The FDs are E,T→G and G→T. The candidate keys are {E,T} and
{E,G}, so every attribute is prime and the relation is in **3NF**. It is **not BCNF**, because G
is not a superkey. The BCNF split into grader_topic(G,T) and exam_grader(E,G) is lossless, but it
loses E,T→G.

That FD can be kept in one of two ways:

- a trigger, serialized with an advisory lock or run under SERIALIZABLE;
- controlled redundancy: `exam_grader(E,G,T)` with a composite FK to `grader_topic` and
  UNIQUE(E,T), which stays 3NF.

**B4.** `answer`, `exam_question`, `registration` and `exam_session` have only FDs whose left side
is a candidate key, so all four are BCNF. `exam_id` is deliberately not stored in `answer` or
`registration`: it would add a partial or transitive dependency. The rules that need it are checked
by triggers, and the linking columns are immutable after insert.

## 6. Business rules and where they are enforced

Key = PK/UNIQUE/FK or partial unique index; Check = CHECK/NOT NULL; Trig = trigger; Proc = procedure;
Priv = privileges, column grants, RLS or views. All cross-row checks follow the lock protocol of §7.

| Rule | What must hold | Where it is enforced |
|---|---|---|
| BR1 | 0 ≤ free_seats ≤ capacity | **Check** `free_seats BETWEEN 0 AND capacity`. **Trig** `trg_session_insert`/`_update` (capacity ≤ room seats; the room is locked `FOR SHARE`), `trg_room_seat_count` (seats cannot drop below a scheduled capacity), `trg_seat_movement_apply` (refuses the seat that would go below 0). |
| BR2 | Register only with a free seat, a future session, an ACTIVE enrolment and no other active registration for the exam; registering takes one seat | **Proc** `register_for_session`. **Trig** `trg_registration_insert` (locks session, student, enrolment; checks), `trg_registration_one_active_per_exam`, `trg_registration_take_seat` (REGISTER ledger row). **Key**: partial unique index on active registrations (A11). **Priv**: no INSERT on `registration`. |
| BR3 | Status order REGISTERED → CHECKED_IN → SUBMITTED → GRADED; CANCELLED only before the start (returns the seat); ABSENT only after finalization | **Check** status domain; `cancelled_at` iff CANCELLED. **Trig** `trg_registration_transition`, `trg_registration_after_transition` (attempt on check-in, CANCEL ledger row). **Proc** `cancel_registration`, `check_in`, `submit_attempt`, `finalize_session`. **Priv**: no UPDATE of status. |
| BR4 | An exam keeps the version and points it had when the question was added | **Key** FK to `(question_id, version_no)`. **Check**: own `points` column. **Trig** `trg_version_immutable`, `trg_option_immutable`, `trg_option_insert`, `trg_exam_question_draft_only` (DRAFT only; retired, keyless and malformed versions refused), `trg_question_type_fixed`. |
| BR5 | ≥ ⌈capacity/40⌉ ASSIGNED proctors remain after a withdrawal | **Trig** `trg_proctor_withdraw` (locks the session, counts the others). A22 check on publishing and check-in. **Key**: at most one ASSIGNED CHIEF. **Priv**: no DELETE (withdraw instead). |
| BR6 | Every seat change is a ledger row; free_seats = sum of the ledger | **Key/Check** on `seat_movement` (type/delta/anchor, one OPEN per session, one REGISTER and one CANCEL per registration). **Trig** `trg_session_open_ledger`, `trg_seat_movement_apply`, `trg_seat_movement_append_only`; `trg_session_update` refuses direct changes. **Priv**: no INSERT/UPDATE for any role. View `v_session_occupancy`. |
| BR7 | Finalization: SUBMITTED → GRADED with points, REGISTERED → ABSENT; nothing if anything is CHECKED_IN or unmarked; atomic | **Proc** `finalize_session` (locks exam → session; checks; FINALIZED first, then grades and ABSENT; closes the exam after its last session). One transaction; G1 fault-injection test. |
| BR8 | Several passes per open-ended answer; total ≤ the question's points | **Key** PK `(answer_id, pass_no)`; FK `(appeal_id, answer_id)`. **Proc** `mark_answer`. **Trig** `trg_marking_pass_limit` (0 ≤ sum ≤ points; after finalization only a pass for an ACCEPTED appeal), `trg_marking_pass_append_only`. |
| BR9 | total_points = sum of points; payments ≤ fee | **Trig** `trg_exam_total_points`, `trg_payment_limit` (locks the registration), `trg_payment_append_only`. **Check** `amount > 0`. Q8 returns 0 rows. |
| BR10 | Referenced persons, courses, rooms and questions cannot be deleted; deleting an exam without sessions deletes its questions | **Key** default NO ACTION/RESTRICT FKs; `exam_question.exam_id ON DELETE CASCADE`; `exam_session.exam_id ON DELETE RESTRICT`. **Priv**: no DELETE on `question` (retire instead). |
| BR11 | Changes of keys, awarded points and grades are audited (old, new, user, time) | **Trig** `trg_audit_answer_key`, `trg_audit_marking_pass`, `trg_audit_grade`; values as `jsonb`, `changed_by = session_user` (§12). **Priv**: no role writes `audit_log`. |
| BR12 | Only lecturer and administrator read keys; others see the paper without them | **Priv**: SELECT on `answer_key` only for `lecturer`, `exam_admin`. **View** `v_exam_paper` (keys only for CLOSED exams and these two roles), `v_audit_log` (key values masked); the auditor has no SELECT on the value columns of `audit_log`. |

## 7. Design decisions

- **Seat ledger.** `free_seats` is derived from `seat_movement` (OPEN +capacity, REGISTER −1,
  CANCEL +1). Triggers write the ledger and apply each row, and no role may write either one.
  `v_session_occupancy` shows that the stored value equals the ledger sum.
- **Lock-then-check at READ COMMITTED.** Cross-row rules (seats, one registration per exam,
  proctor count, payment limit, DRAFT-only questions) first lock a common parent row and check in
  the next statement. That statement sees everything the previous lock holder committed.
  - Lock order: exam → question version / room → session → student (+ enrolment) → registration →
    answer, and rows of one table in ascending id order.
  - Procedures and these triggers refuse REPEATABLE READ and SERIALIZABLE (A21), because a snapshot
    would hide the committed change they waited for.
  - Status changes of a registration are allowed only through procedures, so the lock order cannot
    be reversed.
- **`FOR NO KEY UPDATE` instead of `FOR UPDATE`.** It still serializes registrations but does not
  block foreign-key inserts that reference the same student or session.
- **Immutable history.** Question versions, options, seat movements, marking passes, payments and
  the audit log are append-only. Corrections are new rows (a new version, a correction pass), so old
  exams and grades can always be explained.
- **SECURITY DEFINER with a fixed `search_path`.** Procedures and trigger functions run as the
  owner with `SET search_path = exam, pg_temp`. Roles therefore need no privilege on the data that
  a trigger writes, and a temporary object cannot shadow a table.
- **Identity from `session_user`.** Inside a SECURITY DEFINER routine `current_user` is the owner,
  and `SET ROLE` changes only `current_user`. The login (`session_user`) is mapped to a student or
  instructor (A24). Effects:
  - a student acts only for itself;
  - a proctor acts only in sessions where it is ASSIGNED;
  - `mark_answer` takes the marker from the login; only `exam_admin` may name another marker.
- **Row-level security** limits a student login to its own enrolments, registrations, attempts,
  answers, passes, appeals and payments. Staff roles have a policy that sees all rows.
- **Masking by views.** `v_exam_paper` hides keys until the exam is CLOSED, and only these two
  roles ever see them. `v_audit_log` masks answer-key values, so the audit log cannot leak the keys
  (BR12).
- **Sample data** is a finished 2026 history from a deterministic generator
  (`scripts/generate_seed.py`), with sessions from December 2026 to January 2027 still open for
  registration. It is loaded with
  the user triggers off and checked afterwards by `tests/invariants.sql`. Performance data is
  separate (`perf/`), so the build stays fast.

## 8. Query results summary (sample data, `sql/10_queries.sql`)

`tests/query_counts.sh` checks each block against its documented row count. `query_semantics.sql`
also compares Q1 and Q5 with independent reference queries. Q9 and Q12 use `now()`; their counts
hold until 11 Jan 2027.

| Q | Question answered | Technique | Rows |
|---|---|---|---:|
| 1 | exams with question count, total and expected score from earlier success rates | LEFT JOIN LATERAL, as-of time | 42 |
| 2 | versions with < 30 % success in a 2026 exam, with the author | aggregation, HAVING | 10 |
| 3a/3b | students never registered | LEFT JOIN … IS NULL / NOT EXISTS | 8 / 8 |
| 4 | graded attempts per month: average % and pass rate | GROUP BY month, FILTER | 6 |
| 5 | top 3 students per course by average % | window `rank()` | 48 |
| 6 | instructors with more marking passes than the average marker | subquery in HAVING | 11 |
| 7 | active questions unused in the last 90 days of data | NOT EXISTS | 175 |
| 8 | exams whose stored total differs from the sum (BR9 check) | aggregate comparison | 0 |
| 9 | upcoming exams with more eligible students than free seats | CTEs | 1 |
| 10 | best version vs current version per multi-version question | window functions | 36 |
| 11 | instructors with coordinator and department headcount | self-join | 30 |
| 12 | upcoming sessions above 80 % occupancy | LEFT JOIN, HAVING on occupancy | 3 |
| 13 | average days to an appeal decision per department and quarter | date arithmetic | 12 |
| 14 | students who sat every held exam of ENG101 | relational division (double NOT EXISTS) | 14 |
| 15a/15b | topics with active questions not in / in a 2026 exam | EXCEPT / INTERSECT | 3 / 30 |
| 16 | 2026 fee revenue per department and course with subtotals | ROLLUP | 16 |
| 17 | % of appeals decided within 7 days per month | conditional aggregate | 5 |
| 18 | ABC classification of questions by number of answers | cumulative window sum | 279 |
| 19 | seat-ledger history of one session with running balance | window SUM (BR6) | 27 |
| 20 | late fee payments with days late and the student's late total | window SUM | 41 |

Two results also confirm consistency. Q8 returns no rows, so stored exam totals match their
questions (BR9). Q19 ends at the session's stored `free_seats`, so the ledger and the seat counter
agree (BR6).

## 9. Performance and EXPLAIN analysis (Part F)

`perf/generate_perf_data.sql` (not part of the build) adds a consistent 2026 history:

- 2,600 students, each enrolled in 5 courses;
- extra sessions of 24 seats, with rooms and proctors that never overlap;
- answers marked as the rules require, with grades, ledger and audit rows.

The data is deterministic. Afterwards the database holds **329,998 answers**, 330,209 marking
passes, 32,851 registrations, 1,451 sessions and 2,820 students. All test suites pass on it.

`perf/run_perf.sh` records the plans (`EXPLAIN (ANALYZE, BUFFERS)`) and median-of-3 timings in
`perf/explain_output.txt`. For "before", each index is dropped in a rolled-back transaction.

| Index (`07_indexes.sql`) | Kind | Size | Used by |
|---|---|---:|---|
| `registration_session_idx (session_id, registration_id)` | composite FK index | 1,448 kB | Q19, Q1, Q12, finalize, check-in, occupancy |
| `exam_question_version_idx (question_id, version_no)` | composite FK index | 32 kB | Q1, item analysis, key-in-use trigger |
| `marking_pass_marker_idx (marker_id) WHERE marker_id IS NOT NULL` | partial | 336 kB | Q6, marking reports |
| `registration_graded_month_idx` on the month of `graded_at` (Istanbul time) | expression | 440 kB | `v_monthly_results` for one month |

| Query | Before | After | What changed in the plan |
|---|---:|---:|---|
| Q19 ledger history | 40,753 ms | 104 ms | The `OR registration_id IN (…)` SubPlan ran a **Seq Scan on registration** for each of 34,379 ledger rows (22.7 M buffer hits). It becomes an **Index Only Scan** (Heap Fetches 0, 0.002 ms per loop). |
| Q1 expected score | 4,332 ms | 2,937 ms | `registration` Seq Scan in a Hash Join (424 loops) and 428 Seq Scans of `exam_question` become an Index Only Scan and an Index Scan. Most of the remaining time goes to about 700,000 lookups in `attempt`, `answer` and `marking_pass` that the query's shape requires. |
| Q6 marking passes | 38 ms | 15 ms | Two Parallel Seq Scans of 330,209 rows (4,328 buffers) become two Index Only Scans of the partial index (89 buffers). The partial index is 336 kB, against 2,264 kB for a full index (about 15 %). |
| `v_monthly_results`, one month | 16.4 ms | 6.6 ms | Seq Scan, estimated 163 rows for 8,172 actual, becomes an Index Scan on the expression. `ANALYZE` now has statistics on the expression, and the estimate becomes 8,071. |

**An index the planner does not use.** For the whole year, `v_monthly_results` still uses a **Seq
Scan** (71 ms) although the expression index matches the filter. 32,618 of 32,851 rows (99.3 %)
qualify. Reading them through the index would add a random heap access per row, while a sequential
scan reads each page once. The statistics on the expression tell the planner this (32,391 rows
estimated), and it chooses correctly.

Across all 22 query blocks, Q19, Q1, Q6 and Q12 (4.1 → 0.4 ms) gain. The other differences are
within the variation between runs. Q2 and Q10 stay at about 1 s because they must read every marked
answer of the year.

## 10. Transactions and concurrency (Part G)

**G1.** `sql/20_tests.sql` injects a failure at the last step of `submit_attempt` and of
`finalize_session` and checks that no partial change remains (**Atomicity**).

**G2.** `concurrency/run_g2.sh` runs each experiment with two real psql connections and writes
the merged timeline to `concurrency/output/`. Steps are ordered by short sleeps, so the runner does
not trust the timing alone. For each experiment it checks:

- both processes exit with code 0;
- exactly the expected errors occur;
- every transaction ends, and each session's last transaction ends with the expected COMMIT or
  ROLLBACK;
- the final state matches.

`--selftest` shows that three broken cases are reported as FAIL. The naive anomalies cannot
happen on schema `exam`, because no role may write seats or proctor rows without the triggers. They
therefore run on a sandbox schema `g2` without triggers. Experiments 1 and 4 are repeated on the
real schema.

<div class="cols">
<div>

**1. Lost update (READ COMMITTED)**

| t (s) | A | B |
|---:|---|---|
| 0.0 | reads free_seats → 1 | |
| 0.5 | | reads free_seats → 1 |
| 2.0 | registers; sets 1−1; COMMIT | |
| 3.0 | | registers; sets 1−1; COMMIT |

Result: free_seats = 0, but **2 students** hold the one seat. The CHECK of BR1 still holds; BR2 and
BR6 are broken. Fixes: `SELECT … FOR UPDATE` (B waits, reads 0) or an atomic
`UPDATE … WHERE free_seats > 0` (B updates no row). Real schema: B waits for A's session lock, then
fails with "session … is full (BR1)".

</div>
<div>

**2. The same under REPEATABLE READ**

| t (s) | A | B |
|---:|---|---|
| 0.0 | reads 1 | |
| 0.5 | | reads 1 |
| 2.0 | sets 0; COMMIT | |
| 3.0 | | UPDATE → **ERROR: could not serialize access due to concurrent update** |

B would overwrite a change that is not in its snapshot, so it is aborted (first updater wins), and
its registration is rolled back too. Result: 1 student. The caller must retry.

</div>
</div>

<div class="cols">
<div>

**3. Deadlock (moving two students)**

| t (s) | A (7 → 8) | B (8 → 7) |
|---:|---|---|
| 0.0 | locks session 8 | |
| 0.3 | | locks session 7 |
| 1.0 | waits for 7 | |
| 1.3 | | waits for 8 |
| 2.0 | **ERROR: deadlock detected**; ROLLBACK | proceeds; COMMIT |

After `deadlock_timeout` PostgreSQL aborts one transaction. A's first update is undone with the
rest of A, so no half-done move remains. Fix: lock both rows first,
`… ORDER BY session_id FOR UPDATE`. B then waits before it holds anything, and both moves succeed.

</div>
<div>

**4. Write skew (two proctors withdraw)**

| t (s) | A (proctor 4) | B (proctor 5) |
|---:|---|---|
| 0.0 | counts others → 1 | |
| 0.5 | | counts others → 1 |
| 1.5 | withdraws; COMMIT | |
| 2.0 | | withdraws; COMMIT |

READ COMMITTED and REPEATABLE READ: **0 proctors** remain, because the two transactions update
different rows. SERIALIZABLE: B fails with "could not serialize access due to read/write
dependencies". Real schema: `trg_proctor_withdraw` locks the session, so B waits and then fails
with BR5.

</div>
</div>

| Experiment | Problem | ACID property | Prevented by (isolation level / mechanism) |
|---|---|---|---|
| 1 lost update | B overwrites A's decrement | **C** (BR2, BR6) lost through weak **I** | REPEATABLE READ (with retry); at RC: `FOR UPDATE` or an atomic conditional UPDATE. Project: lock-then-check at RC |
| 2 repeatable read | none, B is aborted | **I** | REPEATABLE READ itself; caller retries |
| 3 deadlock | lock cycle, one transaction aborted | **A** keeps the aborted move complete | no isolation level prevents it; consistent lock order |
| 4 write skew | both checks pass on stale data | **C** (BR5) lost through **I** below serializable | SERIALIZABLE (with retry), or locking a common parent row. Project: `trg_proctor_withdraw` |

Three more experiments use the real schema:

- **G2.5:** a proctor is withdrawn during a check-in. `check_in` locks the session before checking
  the assignment, so the withdrawn proctor's check-in fails.
- **G2.6:** a key is deleted while its version is added to an exam. The two triggers lock the
  version in conflicting modes, so the delete waits and is refused.
- **G2.7:** a procedure called under REPEATABLE READ is refused; the same call under READ COMMITTED
  works.

**Durability** is not tested here: committed changes stay after the other session fails, but a
crash test is out of scope.

## 11. Security and privilege matrix (Part I)

Seven NOLOGIN group roles and two demo logins (`registrar_office` in `registrar_clerk`,
`elif.sahin` in `proctor`). PUBLIC has no privilege in schema `exam`, and EXECUTE on new routines
is revoked from PUBLIC. No role has INSERT or UPDATE on the ledger, statuses, attempts, marking
passes, grades or the audit log: only the SECURITY DEFINER procedures and triggers write them.
`21_security_tests.sql` tests every allowed and every denied action with `SET ROLE` and
`SET SESSION AUTHORIZATION`. `tests/login_demo.sh` repeats the main cases with real password logins.

S = SELECT, I = INSERT, U = UPDATE, D = DELETE, X = EXECUTE, (c) = only some columns, – = nothing,
RLS = a student login sees only its own rows. Generated from the catalog by
`tests/privilege_matrix.sql`.

<div class="matrix">

| Object | admin | lecturer | registrar | proctor | accountant | student | auditor |
|---|---|---|---|---|---|---|---|
| campus, course, department, room, topic | SIUD | S | S | S | S | S | S |
| student / student_email | SIU(c) / SIUD | S / – | SIU(c) / SIUD | S / S | S / – | – / – | S / S |
| instructor | SIU(c) | S | S | S | – | – | S |
| enrolment (RLS) | SIU | – | SIU | S | – | S | S |
| question / question_version / question_option | S | SIU(c) / SI / SI | – | – | – | – | S |
| answer_key | S | SIU(c)D | – | – | – | – | – |
| exam / exam_question | S | SI(c)U(c)D | S / – | S / – | S / – | S / – | S |
| exam_session | SI(c)U(c) | S | SI(c)U(c) | S | S | S | S |
| proctor_assignment | SI(c)U(c) | – | S | S | – | – | S |
| seat_movement | S | – | S | – | – | – | S |
| registration (RLS) | S | S | S | S | S | S | S |
| attempt (RLS) | S | S | – | S | – | S | S |
| answer (RLS) | S | S | – | S | – | SI(c)U(c) | S |
| marking_pass (RLS) | S | S | – | – | – | S | S |
| appeal (RLS) | S | SU(c) | – | – | – | SI(c) | S |
| payment (RLS) | S | – | – | – | SI(c) | S | S |
| audit_log | S | – | – | – | – | – | S(c) |
| v_exam_paper, v_upcoming_sessions | S | S | S | S | S | S | S |
| v_session_occupancy | S | – | S | S | – | – | S |
| v_monthly_results | S | S | S | – | – | – | S |
| v_student_fees | S | – | – | – | S | – | S |
| v_active_questions | S | SU(c) | – | – | – | – | S |
| v_audit_log | S | – | – | – | – | – | S |
| register_for_session, cancel_registration | X | – | X | – | – | X | – |
| check_in, submit_attempt | X | – | – | X | – | – | – |
| mark_answer | X | X | – | – | – | – | – |
| finalize_session | X | – | X | – | – | – | – |
| exam_item_analysis | X | X | – | – | – | – | X |
| attempt_score | X | X | X | – | – | – | X |
| student_open_fees, session_label | X | – | – | – | X | X | X |

</div>

Helper functions (`caller_*`, `require_read_committed`, `automatic_points`, …) have no grant. They
run only inside SECURITY DEFINER code; the one exception is `caller_student_id()`, which
`student_portal` needs for the RLS policies. `student.student_no` and `instructor.email` cannot be
updated by any role, because they name the person's login (A24). Full column lists:
`docs/privileges.md`.

## 12. Known limitations

1. **`session_user` instead of `current_user` in the audit log (deliberate deviation).** The brief
   asks for `current_user`. Inside the SECURITY DEFINER procedures and triggers `current_user` is
   always the owner, so it would hide who made the change. The audit log and all identity checks
   therefore use the login, `session_user`. A connection pool that logs in with one shared account
   would record that account.
2. **Login naming (A24).** The mapping depends on the naming convention. Two instructors whose
   e-mail addresses share a local part are refused rather than told apart: the local part is not
   declared unique, to avoid adding a constraint to the M2 schema.
3. **Interpretations.**
   - BR12's "keys filled only for CLOSED exams" is applied to the paper view; keys are always stored
     for automatic marking (Q3).
   - The auditor reads "everything" except key values (A20, A24).
   - A blank open-ended answer gets 0 automatically (Q6).
   - Overdue fees are only reported (A23).
4. **Scope.** One term per course (A1). No refunds. No "move a student" operation. Deadlocks from
   implicit locks remain possible: PostgreSQL detects them and the caller must retry, as with
   serialization errors.
5. **Measurements.** All timings are warm-cache (nearly all buffers were shared hits); cold-cache
   behaviour was not measured. The write overhead of the four indexes was not measured separately.
   The timings come from one machine with default settings.
6. **Concurrency experiments.**
   - Step order relies on sleeps: on a very slow machine it could change, and the runner would then
     report FAIL rather than a wrong PASS.
   - Experiments 2 and 3 run only on the sandbox.
   - G2.5 switches identity with `SET SESSION AUTHORIZATION` rather than a password login.
   - Durability is not tested.
7. **Time-dependent queries.** Q9 and Q12 use `now()`; their documented counts hold until
   11 Jan 2027.

## 13. Use of AI tools

I used AI tools in this project:

- **Claude (Anthropic)** was used as a coding and writing assistant. It drafted and revised the SQL
  scripts, tests, shell scripts, the sample-data generator, the diagrams' Mermaid sources and the
  documentation, including this report, following my instructions. I decided the requirements and
  design choices, reviewed the results, ran the builds and tests, and asked for corrections.
- **ChatGPT (OpenAI)** was used as an independent reviewer. I gave it snapshots of the repository to
  check against the brief, and its findings were verified and fixed in later commits.

All results in this report (row counts, test results, plans, timings and concurrency timelines) come
from real runs on PostgreSQL 16.15 and are kept in the repository. No result was produced or edited
by an AI tool.
