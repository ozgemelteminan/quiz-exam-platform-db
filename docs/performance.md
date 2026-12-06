# Performance data, indexes and EXPLAIN (Part F)

All numbers below are from `perf/explain_output.txt`, written by `perf/run_perf.sh` on
PostgreSQL 16.15 (default settings, JIT off for the measurements, everything in shared buffers).
To reproduce: `./build.sh <db> && perf/run_perf.sh <db>` (about 8 minutes).

## Performance data

`perf/generate_perf_data.sql` is not part of `build.sh`, so the build stays at about 3 seconds. It
adds a consistent 2026 history to a built database:

| | sample data (build) | after the performance data |
|---|---:|---:|
| `answer` (the large table of S2) | 14,562 | 329,998 (+315,436) |
| `marking_pass` | 14,773 | 330,209 |
| `registration` | 1,654 | 32,851 |
| `exam_session` | 119 | 1,451 |

2,600 extra students, each enrolled in 5 of the 15 courses, sat every CLOSED 2026 exam of their
courses in extra sessions of 24 seats (one proctor each) one and two days after the exam's main
session. Every attempt has one answer per exam question, marked as the rules require (automatic
passes for choice, numeric and blank answers, one lecturer pass for open-ended answers); grades,
seat ledger and audit rows are written too. Answers are derived from the ids (no `random()`), so
a rerun gives the same data. The script refuses to load twice. `tests/invariants.sql` (28 checks)
passes on the enlarged data; `run_perf.sh` runs it after loading.

## The four indexes (`sql/07_indexes.sql`)

Primary keys, UNIQUE constraints and the partial unique indexes of BR2/BR6 already have indexes
(`01_schema.sql`). PostgreSQL does not index a referencing column by itself; the four indexes below
were chosen by timing all 22 query blocks of `sql/10_queries.sql` on the performance data.

| index | kind | for |
|---|---|---|
| `registration_session_idx` on `registration (session_id, registration_id)` | foreign key used by joins (composite) | Q19, Q1, Q12, `finalize_session`, `check_in`, `v_session_occupancy` |
| `exam_question_version_idx` on `exam_question (question_id, version_no)` | composite foreign key | Q1, `exam_item_analysis`, `trg_answer_key_in_use` |
| `marking_pass_marker_idx` on `marking_pass (marker_id) WHERE marker_id IS NOT NULL` | partial | Q6, lecturers' marking reports |
| `registration_graded_month_idx` on `registration ((date_trunc('month', graded_at AT TIME ZONE 'Europe/Istanbul'))::date)` | expression | `v_monthly_results` for one month |

Column order: in `registration_session_idx`, `session_id` comes first because it is searched by
equality; `registration_id` second so that "which registrations belong to this session" is answered
from the index alone (index-only scan, `Heap Fetches: 0`). In `exam_question_version_idx`, both
columns are compared by equality; `question_id` comes first because lookups by question alone
(Q7, Q18) can use the leading column, while `version_no` alone is not selective (most questions
have only version 1).

## Three slow queries, before and after

"Before" drops the index inside a transaction that is rolled back, so the database keeps it.

### 1. Q19, seat-ledger history of one session — 57,721 ms → 173 ms (333×)

Before: the ledger rows of the session are found with `m.session_id = s.session_id OR m.registration_id
IN (registrations of the session)`. The OR with a subquery runs as a SubPlan for each of the 34,379
ledger rows, and each SubPlan is a **Seq Scan on registration** (32,851 rows, 22 kept):
`loops=34379`, `Buffers: shared hit=22707489` (8 kB pages: about 173 GiB read from shared buffers).

After: the SubPlan becomes an **Index Only Scan using registration_session_idx** with
`Heap Fetches: 0`, about 0.003 ms per loop; the whole query reads 69,023 buffers instead of 22.7
million. The join method (nested loop with a join filter) is unchanged; the index changes the inner
side from a scan of the whole table to a lookup.

### 2. Q1, exams with expected score — 6,422 ms → 3,964 ms (1.6×)

Before: for each of the 428 exam questions, the lateral subquery joins the answers of earlier
sessions. In that join, `registration` is read with a **Seq Scan** 428 times (`Buffers: shared
hit=280264`) inside a **Hash Join**, and `exam_question` is searched by version with a **Seq Scan**
428 times.

After: `registration` is read with an **Index Only Scan using registration_session_idx** (62,469
buffers) and `exam_question` with an **Index Scan using exam_question_version_idx**. Most of the
remaining time is the 701,142 index lookups of `answer` and `marking_pass` that the query's shape
needs (each answer of every earlier session, per exam question); both already use their primary-key
indexes, so a new index cannot remove them.

### 3. Q6, instructors with more marking passes than average — 85 ms → 33 ms (2.6×)

Before: two **Parallel Seq Scans on marking_pass** (330,209 rows, 2,180 buffers each), of which only
41,642 rows (12.6 %) have a marker; the rest are automatic passes.

After: an **Index Only Scan using marking_pass_marker_idx** (45 buffers). The partial index holds only
the 41,642 lecturer passes, so it is about an eighth of a full index on `marker_id`, and the count
needs no table access. (Q6 is not slow in absolute terms; it shows the partial index.)

### Expression index: `v_monthly_results` for one month — 37 ms → 16 ms

Before: a **Seq Scan on registration** filtering on the month expression. Without the index there
are no statistics on the expression, so the planner estimates **163** rows; **8,172** come back.

After: an **Index Scan using registration_graded_month_idx** with
`Index Cond: (date_trunc('month', graded_at AT TIME ZONE 'Europe/Istanbul'))::date = '2026-06-01'`.
`ANALYZE` also collects statistics on an indexed expression, so the estimate becomes 8,125. The
filter in the view must be written exactly like the indexed expression; Q4 groups by a different
expression and does not use the index.

## A query that does not use an available index

`v_monthly_results` for the whole year (`month BETWEEN '2026-01-01' AND '2026-12-01'`): the planner
chooses a **Seq Scan on registration** (108 ms) although `registration_graded_month_idx` matches the
filter. 32,618 of 32,851 rows (99.3 %) qualify: reading almost every row through the index would mean
a random heap access per row on top of the index pages, while a sequential scan reads each of the
table's pages once. The statistics of the expression (collected by `ANALYZE` because of the index)
tell the planner this, so it estimates 32,388 rows and correctly prefers the sequential scan.
Q4 (graded attempts per month) does not use it either: its filter is on `graded_at` itself, not on the
indexed expression.

## All queries without and with the indexes

Median of three runs, in ms:

| query | without | with | | query | without | with |
|---|---:|---:|---|---|---:|---:|
| Q1 | 5,889 | 3,938 | | Q11 | 0.2 | 0.3 |
| Q2 | 1,544 | 1,803 | | Q12 | 8.1 | 0.6 |
| Q3a | 11.8 | 9.2 | | Q13 | 3.9 | 5.5 |
| Q3b | 11.4 | 11.3 | | Q14 | 33.7 | 46.5 |
| Q4 | 95.7 | 93.4 | | Q15a | 7.6 | 7.1 |
| Q5 | 89.1 | 97.8 | | Q15b | 9.7 | 6.5 |
| Q6 | 58.7 | 19.0 | | Q16 | 1.7 | 1.4 |
| Q7 | 2.1 | 2.1 | | Q17 | 0.4 | 0.5 |
| Q8 | 0.5 | 0.3 | | Q18 | 463 | 343 |
| Q9 | 8.7 | 6.0 | | Q19 | 63,913 | 217 |
| Q10 | 1,035 | 1,067 | | Q20 | 1.1 | 1.7 |

Q19, Q1, Q6 and Q12 (occupancy of upcoming sessions, 8.1 → 0.6 ms, same foreign-key index) gain.
Q2 and Q10 stay at 1–2 s: they aggregate every marked answer of the year, so they must read all of
`answer` and `marking_pass` whatever indexes exist; their differences, like those of the other
queries under 100 ms, are within the variation between runs (10–30 %).

## Limits

- Timings are from one machine with all data in shared buffers (`shared hit` only, no disk reads); on
  a cold cache the sequential plans would lose more.
- The indexes slow down writes a little (each new registration and marking pass updates them); the
  build time did not change measurably (about 3 s).
