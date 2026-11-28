Scenario: S2 — Quiz & Exam Platform

# CMPE351 Project 03 — PostgreSQL Database Project

- **Scenario:** S2 — Quiz & Exam Platform (Pusula Academy)
- **PostgreSQL schema:** `exam`
- **Student:** Özge Meltem İnan (123200086)

Pusula Academy is a private vocational academy with three campuses (İstanbul-Kadıköy,
Ankara-Çankaya, İzmir-Bornova). This repository contains the database design and, in later
milestones, the PostgreSQL implementation of its quiz and exam platform: a question bank with
versioned questions, exams and sessions, a seat ledger, registrations and fees, attempts and
marking, appeals, finalization and auditing.

![ER overview](docs/img/er_overview.png)

## Milestones

| Milestone | Scope | Status |
|---|---|---|
| M1 (tag `m1`) | Part A — requirements and ER model; Part B — relational schema and normalization | Submitted |
| M2 (tag `m2`, due 13 Dec 2026) | Schema with all constraints, sample data, `build.sh`, queries 1–20, views | In progress: schema with all declarative constraints, constraint tests and `build.sh` done; sample data, views, queries and the trigger/procedure part of the business rules pending |
| Later milestones | Functions, procedures, triggers, roles, indexes and EXPLAIN, concurrency experiments | Not started |

## Where to find each part (M1)

| Part | Where |
|---|---|
| A1 — Actors, tasks, assumptions | [`docs/requirements.md`](docs/requirements.md) §2–§3 |
| A2 — BR1–BR12 and where each is enforced | [`docs/requirements.md`](docs/requirements.md) §4 (lock protocol in §4.1) |
| A3 — ER diagram, cardinality, participation | [`docs/er_model.md`](docs/er_model.md) §2–§4: overview, four area diagrams, complete diagram |
| A4 — Weak entities, M:N, self relationship, specialization | [`docs/er_model.md`](docs/er_model.md) §5–§8 |
| B1 — Relational schema and mapping rules | [`docs/normalization.md`](docs/normalization.md) §B1, [relational schema diagram](docs/img/relational_schema.png) |
| B2 — `legacy_results` normalization and lossless-join check | [`docs/normalization.md`](docs/normalization.md) §B2, [`sql/b2_lossless_check.sql`](sql/b2_lossless_check.sql), [`docs/b2_output.txt`](docs/b2_output.txt) |
| B3 — `grader_assignment` (3NF, not BCNF) | [`docs/normalization.md`](docs/normalization.md) §B3 |
| B4 — BCNF of four project tables | [`docs/normalization.md`](docs/normalization.md) §B4 |
| Open questions for the instructor | [`docs/requirements.md`](docs/requirements.md) §6 |

## Building the database

Requires PostgreSQL 14 or newer and `psql` on the PATH. Use a database dedicated to this
project:

```bash
createdb cmpe351_dev            # once
./build.sh cmpe351_dev          # rebuilds schema exam and validates it
```

- `build.sh` runs `DROP SCHEMA exam CASCADE` and rebuilds the schema. CASCADE also removes
  objects in **other** schemas that depend on schema `exam` (for example a view elsewhere that
  selects from `exam.student`), so do not point it at a shared database.
- The build steps run in **one transaction**: drop, schema and tests. If any of them fails,
  nothing is committed and the previous schema `exam` stays as it was.
- After the commit, `build.sh` runs one read-only query to report the table count. It is
  outside the transaction: if it fails, the new schema is already committed, and the script
  says so and exits with 1.
- The constraint tests run on the empty schema, right after it is created and before any data
  (they insert a fixture with fixed ids and roll it back).

### What the tests check

| File | What it checks |
|---|---|
| `tests/schema_constraints.sql` | A business-rule-consistent fixture with rows in all 25 tables; then a negative test for **every** declarative constraint: 46 CHECK, 18 UNIQUE, 25 PRIMARY KEY, 35 FOREIGN KEY, 4 partial unique indexes and 120 NOT NULL columns (248 in total). A test passes only if the expected constraint, by name, rejects the row. The two UNIQUE constraints that are supersets of a primary key (targets of composite FKs) cannot be violated on their own; they are required to exist. A fixed inventory of the 248 constraints makes the run fail if any of them is missing from the schema or if the schema has a constraint the inventory does not list. 265 checks in total. |
| `tests/invariants.sql` | 28 cross-table business-rule checks that the declarative schema cannot enforce yet: ledger sums, totals, payments, status and timestamp consistency, appeal window, question-type consistency of keys and responses, and automatic marking (the first pass of a choice, numeric or blank open-ended answer exists once the attempt is submitted, has no marker, and awards full points or 0 as the key says; blank = 0, A13). Read-only; used for the fixture now and for the sample data later. Not covered yet: audit-log completeness (BR11), privileges (BR12) and the order of status changes (BR3), which need the triggers and roles of a later milestone. |
| `tests/mutation_check.sh` | Removes each of the 248 constraints in turn (in a rolled-back transaction), verifies in the catalog that it is really gone, runs the tests and classifies the result as KILLED, SURVIVED, NOT APPLICABLE or ERROR. It fails if the catalog query fails, returns nothing, or does not match the inventory. Last run: 214 killed, 0 survived, 0 errors; 34 not applicable (NOT NULL on primary-key columns cannot be removed in PostgreSQL; the PK tests cover them). Of the 214, 82 were caught by a behavioural test (a negative test or an invariant failed) and 132 by the coverage gate: the PK, FK and NOT NULL tests are generated from the catalog, so a removed constraint is not tested at all, and the fixed inventory reports it as missing. Coverage-gate kills prove that a constraint is gone; they do not show what a violating row would do without it. Output: `tests/mutation_check.out`. Run it on a scratch database: `tests/mutation_check.sh <scratch_db>`. |

Notes:
- The fixture's rows are always rolled back. Identity sequences are not transactional in
  PostgreSQL, so the tests reset them to 1 at the end; data files then start from id 1.
- Rules that need triggers, procedures or privileges (BR2, BR3, BR5–BR9, BR11, BR12; see
  `docs/requirements.md` §4) are not part of the schema file yet.

## Repository layout

```
README.md
build.sh               rebuilds schema exam and runs the tests
docs/
  requirements.md      Part A1–A2
  er_model.md          Part A3–A4
  normalization.md     Part B1–B4
  b2_output.txt        recorded output of the B2 check
  img/                 PNG exports of all diagrams
  diagrams/            Mermaid sources of the PNGs, mermaid_config.json, make_er_views.py
sql/
  01_schema.sql        M2: all 25 tables with keys, foreign keys, CHECKs, partial unique indexes
  b2_lossless_check.sql  M1 B2: sample data, FD checks, two-way EXCEPT ALL check, assertions
tests/
  schema_constraints.sql  fixture + a negative test for every declarative constraint (rolled back)
  invariants.sql          cross-table business-rule checks for any data set
  mutation_check.sh       removes each constraint and confirms the tests catch it
  mutation_check.out      output of the last mutation run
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
- Roles: `exam_admin`, `lecturer`, `registrar_clerk`, `proctor`, `accountant`, `student_portal`, `auditor`

All 12 required tables are part of the M1 design. The views, functions, procedures and roles are
mapped to business rules in `docs/requirements.md` and are implemented in later milestones.
