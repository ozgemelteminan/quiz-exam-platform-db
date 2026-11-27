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
| Later milestones | DDL, sample data for 2026, queries, views, functions, procedures, triggers, roles, indexes and EXPLAIN, concurrency experiments | Not started |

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

## Repository layout

```
README.md
docs/
  requirements.md      Part A1–A2
  er_model.md          Part A3–A4
  normalization.md     Part B1–B4
  b2_output.txt        recorded output of the B2 check
  img/                 PNG exports of all diagrams
  diagrams/            Mermaid sources of the PNGs, mermaid_config.json, make_er_views.py
sql/
  b2_lossless_check.sql  B2 sample data, FD checks, two-way EXCEPT ALL check, assertions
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
