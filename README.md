Scenario: S2 — Quiz & Exam Platform

# CMPE351 Project 03 — Final: PostgreSQL Database Project

**Scenario:** S2 — Quiz & Exam Platform (Pusula Academy)
**PostgreSQL schema:** `exam`
**Student:** Özge Meltem İnan (123200086)

Pusula Academy is a private vocational academy with three campuses (İstanbul-Kadıköy,
Ankara-Çankaya, İzmir-Bornova). This repository contains the database design and, in later
milestones, the PostgreSQL implementation of its quiz and exam platform: question bank with
versioned questions, exams and sessions, seat ledger, registrations and fees, attempts and
marking, appeals, finalization and auditing.

## Milestone status

| Milestone | Scope | Status |
|---|---|---|
| M1 | Working assumption: Part A and Part B; confirm against the milestone-specific brief | Complete draft; `m1` tag pending (see M1 tagging) |
| Later | DDL, sample data for 2026, queries, views, functions, procedures, triggers, roles, indexes/EXPLAIN, concurrency experiments | Not started |

## Repository layout (M1)

```
README.md
docs/
  requirements.md      Part A1–A2: actors, tasks, assumptions, BR1–BR12 enforcement map
  er_model.md          Part A3–A4: entities, ER diagram (Mermaid), participation table,
                       weak entities, M:N relationships, self relationship, specialization
  normalization.md     Part B: B1 relational schema + mapping rules, B2 legacy_results
                       normalization, B3 grader_assignment, B4 BCNF of own tables
  b2_output.txt        raw psql output of the B2 check (evidence for B2.8)
  img/                 PNG exports: ER overview, four ER area diagrams, complete ER diagram,
                       question specialization, relational schema, B2 and B3 trees
  diagrams/            Mermaid sources of these PNGs, mermaid_config.json and
                       make_er_views.py (generates the ER overview and area diagrams)
sql/
  b2_lossless_check.sql  B2 sample data + FD checks + two-way EXCEPT ALL check (TEMP tables only)
```

## How to run the B2 check

```bash
set -o pipefail
psql -X -d YOUR_DB_NAME -v ON_ERROR_STOP=1 -f sql/b2_lossless_check.sql 2>&1 | tee docs/b2_output.txt &&
psql -X -d YOUR_DB_NAME -tAc "select version()" >> docs/b2_output.txt
```

The script only creates `TEMP` tables and views, so it does not touch schema `exam`.
Run it in a fresh connection: the temporary tables disappear when the connection closes.
Replace `YOUR_DB_NAME` with the actual database name. Run it in bash or zsh (`sh`/dash and
PowerShell do not support `set -o pipefail`).
- `pipefail` makes psql failures visible even though output is piped through `tee`.
- The script ends with assertions (step 8): a non-zero EXCEPT ALL result raises an exception.
  So the exit code reflects both SQL errors and a failed lossless check.
- The version query runs only if everything succeeded.
- If the run fails, `docs/b2_output.txt` still contains the partial output; fix the cause and
  rerun before committing it.
Copy the real output into `docs/normalization.md`, section B2.8, and commit
`docs/b2_output.txt` as the raw evidence.

## How to re-render the diagrams

The PNGs in `docs/img/` are rendered from the Mermaid sources in `docs/diagrams/` with
mermaid-cli (Chrome/Chromium required):

```bash
npx -p @mermaid-js/mermaid-cli mmdc -c docs/diagrams/mermaid_config.json \
  -i docs/diagrams/er_diagram.mmd -o docs/img/er_diagram.png -b white -s 2
```

The complete ER diagram (`docs/diagrams/er_diagram.mmd`) is the master. After changing it,
run `python3 docs/diagrams/make_er_views.py` to regenerate the overview and the four area
diagrams, copy the new blocks into `docs/er_model.md` §3, and re-render the PNGs.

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

The M1 design already contains every required table; the views, routines and roles are mapped
to business rules in `docs/requirements.md` but are implemented in later milestones.

## M1 tagging

After all M1 files are complete and checked:

```bash
git add README.md docs sql
git commit -m "M1: requirements, ER model, relational schema, normalization"
git push
git tag -a m1 -m "M1 submission"
git push origin m1
git log --oneline --decorate -1   # m1 must be on the last commit
```
