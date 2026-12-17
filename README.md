Scenario: S2 — Quiz & Exam Platform

# CMPE351 Project 03 — PostgreSQL Database Project

- **Scenario:** S2 — Quiz & Exam Platform (Pusula Academy)
- **PostgreSQL schema:** `exam`
- **Student:** Özge Meltem İnan (123200086)
- **Final deliverables:** report [`docs/REPORT.pdf`](docs/REPORT.pdf), ER diagram
  [`docs/ER.pdf`](docs/ER.pdf), demo video:
  <https://drive.google.com/file/d/1cg31LUXyovtJcLcgo_Gv0w4R5uTN3SPm/view?usp=sharing>

Pusula Academy is a private vocational academy with three campuses (İstanbul-Kadıköy,
Ankara-Çankaya, İzmir-Bornova). This repository contains the database design and the
PostgreSQL implementation of its quiz and exam platform: a question bank with versioned
questions, exams and sessions, a seat ledger, registrations and fees, attempts and marking,
appeals, finalization and auditing.

![ER overview](docs/img/er_overview.png)

## Milestones

| Milestone | Scope | Status |
|---|---|---|
| M1 (tag `m1`) | Part A — requirements and ER model; Part B — relational schema and normalization | Submitted |
| M2 (tag `m2`) | Schema with all constraints, sample data, `build.sh`, queries 1–20, views | Tagged: schema with all declarative constraints and a domain, `00_reset.sql`, `build.sh`, sample data for 2026 with its generator, the five views and the updatable view, queries 1–20 with checked row counts |
| Final (tag `v1.0`, due 27 Dec 2026) | Functions, procedures, triggers, roles, indexes and EXPLAIN, concurrency experiments, report, video | Done: business logic (`sql/02_functions.sql`, `sql/03_triggers.sql`, `sql/20_tests.sql` with the G1 atomicity demonstrations), security (`sql/05_security.sql`, `sql/21_security_tests.sql`, `tests/login_demo.sh`, `docs/privileges.md`), performance (`sql/07_indexes.sql`, `perf/`, `docs/performance.md`), concurrency (`concurrency/`, `docs/concurrency.md`), report (`docs/REPORT.pdf`), ER diagram (`docs/ER.pdf`), [demo video](https://drive.google.com/file/d/1cg31LUXyovtJcLcgo_Gv0w4R5uTN3SPm/view?usp=sharing) |

## Where to find each part (M1)

| Part | Where |
|---|---|
| A1 — Actors, tasks, assumptions | [`docs/requirements.md`](docs/requirements.md) §2–§3 |
| A2 — BR1–BR12 and where each is enforced | [`docs/requirements.md`](docs/requirements.md) §4 (lock protocol in §4.1) |
| A3 — ER diagram, cardinality, participation | [`docs/er_model.md`](docs/er_model.md) §2–§4: overview, four area diagrams, complete diagram |
| A4 — Weak entities, M:N, self relationship, specialization | [`docs/er_model.md`](docs/er_model.md) §5–§8 |
| B1 — Relational schema and mapping rules | [`docs/normalization.md`](docs/normalization.md) §B1, [relational schema diagram](docs/img/relational_schema.png) |
| B2 — `legacy_results` normalization and lossless-join check | [`docs/normalization.md`](docs/normalization.md) §B2, [`sql/b2_lossless_check.sql`](sql/b2_lossless_check.sql), [`docs/b2_output.txt`](docs/b2_output.txt), negative controls [`tests/b2_negative_check.sh`](tests/b2_negative_check.sh) → [`docs/b2_negative_output.txt`](docs/b2_negative_output.txt) |
| B3 — `grader_assignment` (3NF, not BCNF) | [`docs/normalization.md`](docs/normalization.md) §B3 |
| B4 — BCNF of four project tables | [`docs/normalization.md`](docs/normalization.md) §B4 |
| Open questions for the instructor | [`docs/requirements.md`](docs/requirements.md) §6 |

## Building the database

Requires PostgreSQL 16 or 17 (tested on 16.15) and `psql` on the PATH. Use an empty database
dedicated to this project:

```bash
createdb cmpe351_dev            # once
./build.sh cmpe351_dev          # builds everything and validates it
```

- `build.sh` creates everything in an empty database with `psql -v ON_ERROR_STOP=1`. It can be
  run again on the same database: its first step, `sql/00_reset.sql`, drops only schema `exam`
  and the project roles. `DROP SCHEMA exam CASCADE` also removes objects in **other** schemas
  that depend on schema `exam` (for example a view elsewhere that selects from `exam.student`),
  so do not point it at a shared database.
- Roles belong to the whole PostgreSQL **cluster**, not to one database, so a dedicated database
  does not protect roles of other projects that use the same generic names (`lecturer`,
  `auditor`, …). The assignment requires the reset to drop the project roles, so
  `sql/00_reset.sql` drops a role only if it carries this project's marker comment (set when
  `05_security.sql` creates the roles). If a role with one of the nine names (seven roles, two
  demo logins) exists without the marker, the build stops and changes nothing. Build in a PostgreSQL
  cluster dedicated to this project (for example a local one), or remove such a role yourself
  if it is a leftover of this project. If a project role still owns objects or has privileges
  in **another** database of the cluster, the build also stops with PostgreSQL's message.
- The build steps run in **one transaction**: reset, schema and tests. If any of them fails,
  nothing is committed and the previous state stays as it was. The script prints the build time
  (the assignment requires under 2 minutes).
- After the commit, `build.sh` runs one read-only query to report the table count. It is
  outside the transaction: if it fails, the new schema is already committed, and the script
  says so and exits with 1.
- Build steps, in order: `sql/00_reset.sql`, `sql/01_schema.sql`, `tests/schema_constraints.sql`
  (on the empty schema; rolled back), `sql/02_functions.sql`, `sql/03_triggers.sql`, `sql/04_views.sql`,
  `sql/05_security.sql`, `sql/06_seed.sql`, `sql/07_indexes.sql`, `tests/invariants.sql`, `tests/seed_checks.sql` and
  `tests/views_check.sql` (both rolled back), `sql/20_tests.sql` and `sql/21_security_tests.sql`
  (rolled back). The whole build takes about 3 seconds.
- The constraint tests run on the empty schema, right after it is created and before any data
  and before the triggers (they insert a fixture with fixed ids and final states directly, which
  the triggers would refuse, and roll it back).
- The queries are not part of the build. After building, run them with
  `psql -X -v ON_ERROR_STOP=1 -d cmpe351_dev -f sql/10_queries.sql` and check them with
  `tests/query_counts.sh cmpe351_dev`.

### What the tests check

| File | What it checks |
|---|---|
| `tests/schema_constraints.sql` | A business-rule-consistent fixture with rows in all 25 tables; then constraint tests and structural coverage checks for the 249 declarative constraints: hand-written negative tests for the CHECK, UNIQUE and partial-unique constraints and the business foreign keys, tests generated from the catalog for every PRIMARY KEY, FOREIGN KEY and NOT NULL column, and a coverage gate against a fixed inventory. The constraints are 47 CHECK (one of them the domain `email_address`, used by `instructor.email` and `student_email.email`), 18 UNIQUE, 25 PRIMARY KEY, 35 FOREIGN KEY, 4 partial unique indexes and 120 NOT NULL columns (249 in total). A test passes only if the expected constraint, by name, rejects the row. The two UNIQUE constraints that are supersets of a primary key (targets of composite FKs) cannot be violated on their own; they are required to exist. A fixed inventory of the 249 constraints makes the run fail if any of them is missing from the schema or if the schema has a constraint the inventory does not list. 267 checks in total. |
| `tests/invariants.sql` | 28 cross-table business-rule checks that the declarative schema cannot express (the triggers and procedures enforce them for new changes): ledger sums, totals, payments, status and timestamp consistency, appeal window, question-type consistency of keys and responses, and automatic marking (the first pass of a choice, numeric or blank open-ended answer exists once the attempt is submitted, has no marker, and awards full points or 0 as the key says; blank = 0, A13). Read-only; run on the test fixture and on the sample data. Not in this file: the audit log (BR11, checked on the sample data by `tests/seed_checks.sql`), the key masking (BR12, `tests/views_check.sql`) and the order of status changes (BR3), which needs the triggers of the Final milestone. |
| `tests/seed_checks.sql` | The sample data: the S2 minimum volumes, one answer per exam question of every attempt, all activity inside 2026 (only SCHEDULED January 2027 sessions start later), the order of events (nothing happens before what it depends on: versions before exams, sessions opened before registration, check-in before answers, marking before finalization, appeals after finalization, payments after registration, and so on) the audit log (an answer-key correction comes after the version it corrects; each change starts from the value the previous change left; the last audited value is the current grade, awarded total or key; every grade and every marked answer has an audit trail, one audit row per marking pass) and simple realism rules (no placeholder names, no fee of 0). Five negative tests break the audit log (a key correction dated before its version, a grade change that breaks the old/new chain, a marked answer without audit rows, a missing intermediate row, a graded registration without its grade audit) and show that each is reported. Rolled back. |
| `sql/20_tests.sql` | Business-rule tests (Part H), on the sample data: for each rule, statements that try to break it and are refused (the database's message is printed with PASS) and valid operations that are accepted. Part 1 covers sessions, questions and exams (BR1, BR4, BR6, BR9, BR10, A4, A5, A8, A9, A12, A18, A22) through the triggers; part 2 follows registrations from registering to an appeal (BR2, BR3, BR5, BR7, BR8, BR11, A10, A11, A13, A15–A17); part 3 does the same through the procedures and checks the three functions against independent queries. G1: for `submit_attempt` and `finalize_session` a trigger created only for the test makes the last step fail, and the test shows that nothing the procedure had already written remains. The test sessions are dated relative to the current time, so the tests do not expire. Also: the triggers work whatever `search_path` the caller has. Rolled back. A21 (READ COMMITTED only) needs its own transaction and is shown with the concurrency experiments. |
| `sql/21_security_tests.sql` | Security (Part I). With `SET ROLE`: for each of the seven roles at least one allowed and one denied action (`permission denied`, SQLSTATE 42501); a lecturer may change only difficulty and default points through `v_active_questions` (not the type or author: views run with their owner's rights); PUBLIC has no privilege in schema `exam`, also on a routine created after `05_security.sql`. As logins (`SET SESSION AUTHORIZATION`, which changes `session_user` like a real login): a student registers and cancels only for itself, sees only its own rows (RLS), gets nothing from `student_open_fees` for another student, cannot write into another student's attempt or appeal another student's answer, cannot read keys; a proctor checks in and submits only in its own sessions; a lecturer marks and decides appeals only in its own name (a parameter or a setting does not change the marker), and the audit log names the login; the clerk gets an attempt's score from `attempt_score` without reading the marking passes; a used answer key cannot be deleted, a correction is audited and hidden from the auditor; direct writes to free seats, session status, grades, the seat ledger and marking passes are denied; a temporary table named `registration` in front of the caller's `search_path` does not capture `register_for_session`. A denied test passes only with the expected message and SQLSTATE. Rolled back. |
| `tests/login_demo.sh` | The two demo users through **real** logins (new TCP connections with a random password set for the run): allowed actions, and denied ones checked with their SQLSTATE. Afterwards the users get back exactly the password they had before (none, as built). Run it on a test or development database, after the build: `tests/login_demo.sh <db>`. |
| `tests/b2_negative_check.sh` | The B2 lossless-join check and its negative controls in one command, in order: the unchanged check (must pass), then copies with one source value changed, one decomposed value changed, one decomposed row deleted, one source row duplicated with identical values, two different keys changed at the same time, a new source key without a counterpart in one decomposed relation, and one lost and one changed key together (each must fail with the expected assertion, exit code 3). Every broken copy prints a difference report: for each EXCEPT ALL comparison the number of differing rows and every key involved, then the keys classified as lost, extra or changed, with a self-check that the categories do not overlap and add up to the total; the two-key case passes only if both keys appear, the new-key case only if that key is reported as the only lost key, the mixed case only if it shows exactly 1 lost and 1 changed key (total 2). For the duplicate, the output also names the duplicated key, its multiplicity (1 → 2) and the set EXCEPT difference (0 / 0). Ends with a summary table. Output: `docs/b2_negative_output.txt`. |
| `tests/privilege_matrix.sql` | Prints the privilege matrix (role × table/view/routine) from the catalog; its output is `docs/privileges.md`. |
| `tests/views_check.sql` | Each view against the base tables (one row per session / exam question, free seats = ledger = capacity − registered, no understaffed session, upcoming = SCHEDULED sessions of PUBLISHED exams, audit values of answer keys hidden); a negative test that a future session of a DRAFT exam is not listed as upcoming; the BR12 key masking with two probe roles created for the test (a member of `lecturer` sees the keys of CLOSED exams only, any other role sees no keys; a negative control with the role check removed is caught); and the `WITH CHECK OPTION` demonstration: a valid update through `v_active_questions` is accepted, an update that would retire the question through the view is rejected with SQLSTATE 44000. Rolled back. |
| `tests/query_counts.sh` | Runs each query block of `sql/10_queries.sql` as written and compares its row count with the "Expected rows" comment above it (22 blocks: Q1–Q20 with 3a/3b and 15a/15b). A matching row count does not prove that a query is right, so it then runs `tests/query_semantics.sql`: Q1 and Q5, taken from the file, are compared with references written in a different way (Q1: expected score as of the exam's reference time, and a DRAFT exam without questions is listed; Q5: top 3 by the exact average), each with a negative control showing that the earlier formula would give a different result on this data. Run after the build: `tests/query_counts.sh <db>`. |
| `tests/mutation_check.sh` | Removes each of the 249 constraints in turn (in a rolled-back transaction), verifies in the catalog that it is really gone, runs the tests and classifies the result as KILLED, SURVIVED, NOT APPLICABLE or ERROR. It fails if the catalog query fails, returns nothing, or does not match the inventory. Last run: 215 killed, 0 survived, 0 errors; 34 not applicable (NOT NULL on primary-key columns cannot be removed in PostgreSQL; the PK tests cover them). Of the 215, 83 were caught by a behavioural test (a negative test or an invariant failed) and 132 by the coverage gate: the PK, FK and NOT NULL tests are generated from the catalog, so a removed constraint is not tested at all, and the fixed inventory reports it as missing. Coverage-gate kills prove that a constraint is gone; they do not show what a violating row would do without it. Output: `tests/mutation_check.out`. Run it on a scratch database: `tests/mutation_check.sh <scratch_db>`. |

Notes:
- The fixture's rows are always rolled back. Identity sequences are not transactional in
  PostgreSQL, so the tests reset them to 1 at the end; data files then start from id 1.
- Rules that need triggers, procedures or privileges (BR2, BR3, BR5–BR9, BR11, BR12; see
  `docs/requirements.md` §4) are not in the schema file: they are enforced by
  `sql/02_functions.sql`, `sql/03_triggers.sql` and `sql/05_security.sql`. The sample data
  satisfies them, which `tests/invariants.sql` checks.
- BR11 and BR12: what M2 tests and what the Final milestone adds.

  | Rule | Tested in M2 | Final milestone |
  |---|---|---|
  | BR11 audit log | Consistency of the audit rows in the sample data (`tests/seed_checks.sql`): chronology, old/new chains, last value = current value, one row per marking pass, every grade audited; five negative tests | Done: the audit triggers write these rows (`jsonb` old/new values, `session_user`, `now()`); `sql/20_tests.sql` shows that marking passes, grades and key corrections made through the database are audited |
  | BR12 answer keys | Masking in `v_exam_paper` with probe roles created for the test (`tests/views_check.sql`), with a negative control | Done: `05_security.sql` (the seven roles, nothing for `PUBLIC`, `SELECT` on `answer_key` only for `lecturer` and `exam_admin`, auditor without the audit values); `sql/21_security_tests.sql` |

## Sample data (Part D)

`sql/06_seed.sql` is generated by `scripts/generate_seed.py` (Python 3, standard library only;
texts in `scripts/seed_content.py`). The generator is deterministic, so it always writes the same
file: `python3 scripts/generate_seed.py` regenerates it, and `python3 scripts/generate_seed.py
--check` tells whether the file is up to date. The data loads with `COPY` and simulates the 2026
year of Pusula Academy:

- 8 spring courses (midterms in April, finals in June, retakes at the end of June for students
  who failed or missed the final) and 7 fall courses (midterms in November, finals in December;
  three finals are in January 2027 and their registration is open in December), plus
  certificate exams in May, November, December and January 2027;
- a question bank from autumn 2025; 40 questions of topics shared by a spring and a fall course
  got a second version in July 2026, and some default points changed in August 2026, while old
  exams keep their points (BR4); ten questions were retired in September;
- students register, cancel and register again, check in, answer, get marked automatically or by
  lecturers (with moderation passes), appeal within 7 days, pay fees in one or two parts, on time
  or late; every seat change is in the ledger and every change of points and grades in the
  audit log;
- eight students joined in December and have not registered for an exam yet.

| Data | S2 minimum | Generated |
|---|---|---|
| Campuses / rooms / departments / instructors | 3 / 12 / 5 / 30 | 3 / 12 / 5 / 30 |
| Students (cities) / courses / enrolments | 200 (8) / 15 / 800 | 220 (14) / 15 / 858 |
| Topics / questions (two versions) / options | 30 / 250 (30) / 600 | 33 / 279 (40) / 708 |
| Exams / exam questions | 30 / 300 | 42 / 428 |
| Sessions / proctor assignments | 40 / 70 | 119 / 161 |
| Registrations / attempts | 600 / 550 | 1,654 / 1,421 |
| Answers | one per exam question of every attempt | 14,562 |
| Payments / appeals | 100 / 50 | 182 / 68 |
| Seat ledger | consistent | 1,851 rows |

The data is a finished history with its own timestamps. The business-rule triggers of
`sql/03_triggers.sql` would rewrite parts of it with the current time (for example a new session's
OPEN ledger row), so `06_seed.sql` switches the user triggers off while it loads and on again at the
end (`ALTER TABLE … DISABLE TRIGGER USER`; foreign keys stay checked). `tests/invariants.sql` and
`tests/seed_checks.sql` then prove that the loaded data satisfies the rules, and every later change
goes through the triggers (`sql/20_tests.sql`).

## Security (Part I)

`sql/05_security.sql` creates the seven NOLOGIN roles and two demo logins: `registrar_office`
(member of `registrar_clerk`) and `elif.sahin` (member of `proctor`; instructor 3, named like her
e-mail address). PUBLIC has no privilege on schema `exam`; each role gets only what its tasks
need (matrix: `docs/privileges.md`). Balance data (free seats, seat ledger, registration status and
grades, attempts, marking passes, audit log) changes only through the SECURITY DEFINER procedures
(`SET search_path = exam, pg_temp`) and the triggers. Answer keys: only `lecturer` and
`exam_admin`; the auditor reads everything else, the audit log without its values, and the values
through `v_audit_log`, which masks answer keys. Logins are mapped to people by name (assumption
A24); a student acts only for itself and sees only its own rows (row-level security), a proctor only
in its own sessions, a lecturer marks only in its own name. The audit log records `session_user`
(the login), not `current_user`, which inside SECURITY DEFINER code is the owner; see
`docs/requirements.md`.

The demo logins have no password in the repository. To log in as one of them, give it a password
first, e.g. `ALTER ROLE registrar_office PASSWORD '...'` as a superuser, then
`psql -h localhost -U registrar_office -d cmpe351_dev`. `tests/login_demo.sh <db>` does this with a
random password for one run and removes it again.

## Performance (Part F)

The performance data is not part of the build (the build stays at about 3 seconds). On a built
database:

```bash
perf/run_perf.sh cmpe351_dev    # about 9 minutes; writes perf/explain_output.txt and perf/tests_on_perf_data.txt
```

It loads `perf/generate_perf_data.sql` (+315,436 answers, 330k in total; refuses to load twice),
checks that no room or proctor is booked twice at the same time and that every student has an
e-mail address, records `EXPLAIN (ANALYZE, BUFFERS)` before and after each index of
`sql/07_indexes.sql`, times all 22 query blocks without and with the indexes (median of three runs),
records the index sizes, and finally runs the test suites on the enlarged data. It stops with a
nonzero exit code if anything fails. Results and explanations: `docs/performance.md`. The largest
gain: Q19 from about 41 s to 0.1 s with the foreign-key index on
`registration (session_id, registration_id)`.
After `run_perf.sh` the database holds the performance data. `tests/invariants.sql`,
`tests/seed_checks.sql`, `sql/20_tests.sql` and `sql/21_security_tests.sql` pass on it as well; only
the documented row counts of `sql/10_queries.sql` (`tests/query_counts.sh`) refer to the build's
sample data, so rebuild before checking them.

## Concurrency (Part G)

```bash
concurrency/run_g2.sh cmpe351_dev             # about 40 s; rebuilds the database before and after
concurrency/run_g2.sh --selftest cmpe351_dev  # shows that broken experiments are reported as FAIL
```

Use a dedicated test database: the run rebuilds it (a preflight stops before any change if a schema
`g2` exists that the project did not create). Each experiment runs as two psql sessions at the same
time; the merged timeline with the real output goes to `concurrency/output/<experiment>.txt`. The
steps are ordered by short sleeps, which is not strictly deterministic, so the runner checks every
experiment (both sessions exit with 0, exactly the expected errors, every transaction ends with the
expected COMMIT or ROLLBACK, the expected final state) and exits with 1 if one fails. Experiments 1–4 of the brief (lost update and its two
fixes, REPEATABLE READ, deadlock and its fix, write skew under READ COMMITTED, REPEATABLE READ and
SERIALIZABLE) run on a sandbox schema `g2` without triggers, because on schema `exam` the triggers
prevent the anomalies; the lost update and the write skew also run on the real schema, to show how
the project's lock-then-check protocol handles them. G2.5 and G2.6 show the two races closed in Part I (a proctor
withdrawn during a check-in, an answer key deleted while its version is added to an exam).
Explanations and timelines: `docs/concurrency.md`. G1 (atomic procedures) is part of
`sql/20_tests.sql`.

## Views and queries

- `sql/04_views.sql`: the required views `v_session_occupancy`, `v_upcoming_sessions`,
  `v_monthly_results`, `v_student_fees` and `v_exam_paper` (hides the answer key, BR12: the key
  columns are filled only for CLOSED exams and only for users who can use the privileges of
  `lecturer` or `exam_admin`; before 05_security.sql creates those roles nobody sees keys),
  the updatable view `v_active_questions` with
  `WITH CHECK OPTION`, and `v_audit_log`, which hides the values of answer-key changes.
- `sql/10_queries.sql`: the 20 queries of the S2 catalog, each a single `SELECT` with the
  business question and the expected number of rows on the sample data in a comment. Months and
  quarters are Europe/Istanbul calendar periods, so the results do not depend on the session's
  TimeZone. Queries 9 and 12 ("upcoming" = SCHEDULED sessions of PUBLISHED exams, as in
  `v_upcoming_sessions`) use `now()`; their row counts hold until the first January 2027 session
  starts (11 Jan 2027, 09:30). Query 1 uses only marking passes made before the exam's reference
  time, and its expected score is NULL when no question has a history.

## Repository layout

```
README.md
build.sh               builds everything in an empty database and runs the tests
scripts/
  generate_seed.py     deterministic generator of sql/06_seed.sql (--check: is the file up to date?)
  seed_content.py      names, courses, topics and question texts used by the generator
  make_er_pdf.py       builds docs/ER.pdf from the PNGs in docs/img
  make_report_pdf.py   builds docs/REPORT.pdf from docs/report/REPORT.md (pandoc + headless Chrome)
docs/
  REPORT.pdf           Final report (13 pages)
  ER.pdf               ER model: overview, complete diagram, areas, specialization, relational schema
  report/              source of REPORT.pdf (REPORT.md, report.css)
  requirements.md      Part A1–A2
  er_model.md          Part A3–A4
  normalization.md     Part B1–B4
  b2_output.txt        recorded output of the B2 check
  b2_negative_output.txt  recorded output of tests/b2_negative_check.sh
  privileges.md        Final Part I: privilege matrix (role x table/view/routine)
  performance.md       Final Part F: performance data, indexes, EXPLAIN before/after
  concurrency.md       Final Part G: G1 atomicity and the G2 experiments with timelines
  img/                 PNG exports of all diagrams
  diagrams/            Mermaid sources of the PNGs, mermaid_config.json, make_er_views.py
sql/
  00_reset.sql         drops only schema exam and the project roles (first build step)
  01_schema.sql        M2: domain and all 25 tables with keys, foreign keys, CHECKs, partial unique indexes
  02_functions.sql     Final: the three functions and the procedures (BR1-BR3, BR7, BR8, A13-A17)
  03_triggers.sql      Final: business-rule triggers (BR1-BR11, A4-A22)
  04_views.sql         M2: the five required views, the WITH CHECK OPTION view, v_audit_log
  05_security.sql      Final: roles, demo logins, least-privilege grants, row-level security
  06_seed.sql          M2: sample data for 2026 (generated)
  07_indexes.sql       Final: foreign-key, composite, partial and expression indexes (Part F)
  10_queries.sql       M2: queries 1–20 with expected row counts
  20_tests.sql         Final: business-rule and procedure tests, G1 atomicity (rolled back)
  21_security_tests.sql  Final: allowed and denied actions per role and login (rolled back)
  b2_lossless_check.sql  M1 B2: sample data, FD checks, two-way EXCEPT ALL check, assertions
tests/
  schema_constraints.sql  fixture + a negative test for every declarative constraint (rolled back)
  invariants.sql          cross-table business-rule checks for any data set
  seed_checks.sql         volumes, 2026 window, order of events and realism of the sample data
  views_check.sql         view checks and the WITH CHECK OPTION demonstration (rolled back)
  query_counts.sh         compares each query's row count with its documented count, then runs:
  query_semantics.sql     content checks of Q1 and Q5 against independent references
  mutation_check.sh       removes each constraint and confirms the tests catch it
  mutation_check.out      output of the last mutation run
  login_demo.sh           the two demo users through real logins (after the build)
  privilege_matrix.sql    prints the privilege matrix of docs/privileges.md from the catalog
  b2_negative_check.sh    the B2 check and its negative controls in one command (difference report per case)
perf/
  generate_perf_data.sql  Part F: +315,436 answers of a consistent 2026 history (not in build.sh)
  run_perf.sh             loads it, checks the invariants, EXPLAIN before/after, times all queries
  explain_output.txt      output of the last run_perf.sh (real EXPLAIN ANALYZE, BUFFERS)
  tests_on_perf_data.txt  data checks and test suites on the enlarged data (last run_perf.sh)
concurrency/
  run_g2.sh               runs and checks every experiment with two psql sessions (--selftest); rebuilds the test database
  g2_setup.sql, g2_reset.sql   sandbox schema g2 and fixtures in schema exam
  g2_<n>_..._session_a.sql / _session_b.sql   the two sessions of each experiment
  output/                 real timelines of the last run (t | session | statement or output)
```

## Running the B2 lossless-join check

```bash
set -o pipefail
psql -X -d YOUR_DB_NAME -v ON_ERROR_STOP=1 -f sql/b2_lossless_check.sql 2>&1 | tee docs/b2_output.txt &&
psql -X -d YOUR_DB_NAME -tAc "select version()" >> docs/b2_output.txt
```

- Replace `YOUR_DB_NAME` with your database name and run in bash or zsh.
- The script uses only `TEMP` tables and views, so it does not touch schema `exam`. Run it in
  a new connection.
- It ends with assertions: a non-zero EXCEPT ALL difference raises an exception, so a failed
  lossless check gives a non-zero exit code, just like an SQL error.
- Check and negative controls in one command: `tests/b2_negative_check.sh YOUR_DB_NAME` runs
  the unchanged check first (it must pass), then four copies with one change inserted before the
  assertions: one value of the source export changed, one value of a decomposed relation changed,
  one row of a decomposed relation deleted, and one source row duplicated with all values kept
  (only the multiplicity changes, so a set-based EXCEPT would miss it). Each copy must fail with
  the expected assertion message and exit code 3. For the duplicate the output shows and checks
  the duplicated key (FA-MID-2026, 2026001, Q-ACC-002), its multiplicity 1 → 2 and that this key
  is the only EXCEPT ALL difference. A fifth copy changes two different keys at the same time;
  the difference report printed by every broken copy must name both keys. A sixth copy adds a new
  source key that has no row in `b_exam_question`; the report must show it separately as the
  only lost key (lost / extra / changed classification). A seventh copy has one lost and one
  changed key together; the report must keep them in their own categories (lost 1, changed 1,
  total 2), and a self-check stops the copy if categories overlap or do not add up. The run ends
  with a summary table and exits with 1 if any case fails. Output: `docs/b2_negative_output.txt`.

## Diagrams

The PNGs in `docs/img/` are rendered from the Mermaid sources in `docs/diagrams/` with
mermaid-cli:

```bash
npx -p @mermaid-js/mermaid-cli mmdc -c docs/diagrams/mermaid_config.json \
  -i docs/diagrams/er_diagram.mmd -o docs/img/er_diagram.png -b white -s 2
```

`docs/diagrams/er_diagram.mmd` (the complete ER diagram) is the master. After changing it, run
`python3 docs/diagrams/make_er_views.py` to regenerate the overview and the four area diagrams.

## Required object names (fixed by the scenario)

- Tables: `exam.student`, `exam.instructor`, `exam.question`, `exam.answer_key`, `exam.exam`,
  `exam.exam_question`, `exam.exam_session`, `exam.proctor_assignment`, `exam.registration`,
  `exam.seat_movement`, `exam.answer`, `exam.audit_log`
- Views: `exam.v_session_occupancy`, `exam.v_upcoming_sessions`, `exam.v_monthly_results`,
  `exam.v_student_fees`, `exam.v_exam_paper`
- Functions: `exam.exam_item_analysis(exam_id)`, `exam.attempt_score(attempt_id)`,
  `exam.student_open_fees(student_id)`
- Procedures: `exam.register_for_session(student_id, session_id)`, `exam.submit_attempt(attempt_id)`,
  `exam.mark_answer(answer_id, points)`, `exam.finalize_session(session_id)`
  (`mark_answer` takes the marking instructor from the login (A24); its optional third
  parameter may name another instructor only for `exam_admin`. Two more procedures, `cancel_registration` and
  `check_in`, make the other status changes of a registration.)
- Roles: `exam_admin`, `lecturer`, `registrar_clerk`, `proctor`, `accountant`, `student_portal`, `auditor`

All 12 required tables are part of the M1 design. The views, functions, procedures and roles are
mapped to business rules in `docs/requirements.md` and are implemented in `sql/02_functions.sql`, `sql/03_triggers.sql`, `sql/04_views.sql` and `sql/05_security.sql`.
