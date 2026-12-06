# Performance data, indexes and EXPLAIN (Part F)

All numbers below are from `perf/explain_output.txt` and `perf/tests_on_perf_data.txt`, written
by one run of `perf/run_perf.sh` on PostgreSQL 16.15 (default settings, JIT off for the
measurements). To reproduce: `./build.sh <db> && perf/run_perf.sh <db>` (about 9 minutes).
`run_perf.sh` stops with a nonzero exit code if any step, check or timing fails.

## Performance data

`perf/generate_perf_data.sql` is not part of `build.sh`, so the build stays at about 3 seconds. It
adds a consistent 2026 history to a built database (about 9 seconds to load):

| | sample data (build) | after the performance data |
|---|---:|---:|
| `answer` (the large table of S2) | 14,562 | 329,998 (+315,436) |
| `marking_pass` | 14,773 | 330,209 |
| `registration` | 1,654 | 32,851 |
| `exam_session` | 119 | 1,451 |
| `student` (each with an e-mail address) | 220 | 2,820 |

2,600 extra students (each with a unique e-mail address: name + student number), each enrolled in
5 of the 15 courses, sat every CLOSED 2026 exam of their courses in extra sessions of 24 seats.
Each extra session gets the first free slot (08:30, 11:00, 13:30, 16:00 or 18:30) from the day after
the exam's main session on, in a room with at least 24 seats that no other session uses at that time,
and a proctor who has no overlapping assignment. Every attempt has one answer per exam question,
marked as the rules require (automatic passes for choice, numeric and blank answers, one lecturer
pass for open-ended answers); grades, seat ledger and audit rows are written too. Answers are
derived from the ids (no `random()`), so a rerun gives the same data. The script refuses to load
twice.

Checks on the enlarged data (`perf/tests_on_perf_data.txt`): no room and no proctor is booked for
two overlapping sessions (0 and 0), every student has an e-mail address, and the test suites pass:
`tests/invariants.sql` (28 checks), `tests/seed_checks.sql`, `tests/views_check.sql`,
`sql/20_tests.sql` (160 PASS) and `sql/21_security_tests.sql` (65 PASS). They run after the
measurements, because their rolled-back writes leave dead rows and pages that are not all-visible,
which would change index-only scans (heap fetches).

## The four indexes (`sql/07_indexes.sql`)

Primary keys, UNIQUE constraints and the partial unique indexes of BR2/BR6 already have indexes
(`01_schema.sql`). PostgreSQL does not index a referencing column by itself; the four indexes below
were chosen by timing all 22 query blocks of `sql/10_queries.sql` on the performance data.

| index | kind | size | for |
|---|---|---:|---|
| `registration_session_idx` on `registration (session_id, registration_id)` | foreign key used by joins (composite) | 1,448 kB | Q19, Q1, Q12, `finalize_session`, `check_in`, `v_session_occupancy` |
| `exam_question_version_idx` on `exam_question (question_id, version_no)` | composite foreign key | 32 kB | Q1, `exam_item_analysis`, `trg_answer_key_in_use` |
| `marking_pass_marker_idx` on `marking_pass (marker_id) WHERE marker_id IS NOT NULL` | partial | 336 kB | Q6, lecturers' marking reports |
| `registration_graded_month_idx` on `registration ((date_trunc('month', graded_at AT TIME ZONE 'Europe/Istanbul'))::date)` | expression | 440 kB | `v_monthly_results` for one month |

Column order: in `registration_session_idx`, `session_id` comes first because it is searched by
equality; `registration_id` second so that "which registrations belong to this session" is answered
from the index alone (index-only scan, `Heap Fetches: 0`). In `exam_question_version_idx`, both
columns are compared by equality; `question_id` comes first because lookups by question alone
(Q7, Q18) can use the leading column, while `version_no` alone is not selective (most questions
have only version 1).

## Three slow queries, before and after

"Before" drops the index inside a transaction that is rolled back, so the database keeps it.

### 1. Q19, seat-ledger history of one session — 40,753 ms → 104 ms (393×)

Before: the ledger rows of the session are found with `m.session_id = s.session_id OR m.registration_id
IN (registrations of the session)`. The OR with a subquery runs as a SubPlan for each of the 34,379
ledger rows, and each SubPlan is a **Seq Scan on registration** (32,851 rows, 22 kept):
`loops=34379`, `Buffers: shared hit=22707489` (8 kB pages, about 173 GiB read from shared buffers).

After: the SubPlan becomes an **Index Only Scan using registration_session_idx** with
`Heap Fetches: 0`, 0.002 ms per loop; that node reads 68,759 buffers instead of 22.7 million. The join
method (nested loop with a join filter) is unchanged; the index changes the inner side from a scan
of the whole table to a lookup.

### 2. Q1, exams with expected score — 4,332 ms → 2,937 ms (1.5×)

Before: for each of the 428 exam questions, the lateral subquery joins the answers of earlier
sessions. In that join, `registration` is read with a **Seq Scan** inside a **Hash Join**: `loops=424`
(`Buffers: shared hit=280264`). It is 424, not 428, because for 4 exam questions the hash of the
inner side (sessions of earlier exams that used the same version) is empty, and a hash join with an
empty inner side does not read its outer side. `exam_question` is searched by version with a
**Seq Scan** 428 times.

After: `registration` is read with an **Index Only Scan using registration_session_idx**
(`loops=31203`, one per matching earlier session, `Heap Fetches: 0`, 62,469 buffers) and `exam_question` with
an **Index Scan using exam_question_version_idx** (428 loops, 1,543 buffers). The whole query reads
7,822,485 buffers instead of 8,040,021. Most of the remaining time is the 706,145 lookups of
`attempt` and 701,142 lookups each of `answer` and `marking_pass` that the query's shape needs (every
answer of every earlier session, per exam question); they already use their primary-key or unique
indexes, so a new index cannot remove them.

### 3. Q6, instructors with more marking passes than average — 38 ms → 15 ms (2.5×)

Before: two **Parallel Seq Scans on marking_pass** (330,209 rows; the query reads 4,328 buffers), of
which only 41,642 rows (12.6 %) have a marker; the rest are automatic passes.

After: two **Index Only Scans using marking_pass_marker_idx** (`Heap Fetches: 0`; the query reads
89 buffers). The partial index holds only the 41,642 lecturer passes: 336 kB, against 2,264 kB for a
full index on `marker_id` (measured by building one in a rolled-back transaction), i.e. about 15 %.
(Q6 is not slow in absolute terms; it shows the partial index.)

### Expression index: `v_monthly_results` for one month — 16.4 ms → 6.6 ms

Before: a **Seq Scan on registration** filtering on the month expression. Without the index there
are no statistics on the expression, so the planner estimates **163** rows; **8,172** come back.

After: an **Index Scan using registration_graded_month_idx** with
`Index Cond: (date_trunc('month', graded_at AT TIME ZONE 'Europe/Istanbul'))::date = '2026-06-01'`.
`ANALYZE` also collects statistics on an indexed expression, so the estimate becomes 8,071. The
filter in the view must be written exactly like the indexed expression; Q4 groups by a different
expression and does not use the index.

## A query that does not use an available index

`v_monthly_results` for the whole year (`month BETWEEN '2026-01-01' AND '2026-12-01'`): the planner
chooses a **Seq Scan on registration** (71 ms) although `registration_graded_month_idx` matches the
filter. 32,618 of 32,851 rows (99.3 %) qualify: reading almost every row through the index would mean
a random heap access per row on top of the index pages, while a sequential scan reads each of the
table's pages once. The statistics of the expression (collected by `ANALYZE` because of the index)
tell the planner this, so it estimates 32,391 rows and correctly prefers the sequential scan.
Q4 (graded attempts per month) does not use it either: its filter is on `graded_at` itself, not on the
indexed expression.

## All queries without and with the indexes

Median of three runs, in ms:

| query | without | with | | query | without | with |
|---|---:|---:|---|---|---:|---:|
| Q1 | 4,052 | 2,641 | | Q11 | 0.2 | 0.2 |
| Q2 | 1,305 | 1,420 | | Q12 | 4.1 | 0.4 |
| Q3a | 6.2 | 6.2 | | Q13 | 2.7 | 2.7 |
| Q3b | 6.3 | 6.8 | | Q14 | 29.0 | 36.2 |
| Q4 | 39.8 | 39.7 | | Q15a | 4.7 | 4.6 |
| Q5 | 56.2 | 50.1 | | Q15b | 4.5 | 4.7 |
| Q6 | 37.1 | 13.2 | | Q16 | 0.8 | 0.8 |
| Q7 | 1.5 | 1.6 | | Q17 | 0.3 | 0.3 |
| Q8 | 0.3 | 0.3 | | Q18 | 230 | 232 |
| Q9 | 3.5 | 3.6 | | Q19 | 40,385 | 104 |
| Q10 | 826 | 789 | | Q20 | 0.9 | 0.9 |

Q19, Q1, Q6 and Q12 (occupancy of upcoming sessions, 4.1 → 0.4 ms, same foreign-key index) gain.
Q2 and Q10 stay at about 1 s: they aggregate every marked answer of the year, so they must read all
of `answer` and `marking_pass` whatever indexes exist; their differences, like those of the queries
under 100 ms, are within the variation between runs.

## Limits

- Buffers: nearly all pages came from PostgreSQL's shared buffers (`shared hit`). A few were not
  there and had to be read (`shared read`): 38 pages in Q1 before (and 1 while planning it) and
  1 page in Q6 after. PostgreSQL does not tell whether such a read came from the operating system's cache or
  from the disk. The measurements are therefore warm-cache ones; cold-cache behaviour (all pages
  from disk) was not measured.
- Write overhead: every new row of `registration` and of `marking_pass` with a marker also updates
  the indexes above (their sizes are in the table). This cost was not measured separately; the
  build (which creates the indexes after loading the sample data) stays at about 3 seconds, and the
  performance data loads in about 9 seconds with all indexes present.
