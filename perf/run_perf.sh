#!/usr/bin/env bash
# =====================================================================
# perf/run_perf.sh - Part F: performance data and index experiments
#
# Usage:   perf/run_perf.sh <database>     (on a database built by build.sh)
#
# 1. loads perf/generate_perf_data.sql (+300,000 answers; refuses to load twice)
# 2. checks the enlarged data: no room or proctor booked twice at the same
#    time, every student has an e-mail address
# 6. at the end (after the measurements: their rolled-back writes would
#    change the plans), runs the test suites on the enlarged data:
#    tests/invariants.sql, tests/seed_checks.sql, tests/views_check.sql,
#    sql/20_tests.sql, sql/21_security_tests.sql. Results of 2 and 6:
#    perf/tests_on_perf_data.txt
# 3. records EXPLAIN (ANALYZE, BUFFERS) before and after each index of
#    sql/07_indexes.sql for the queries it was made for. "Before" drops the
#    index inside a transaction that is rolled back, so the database keeps it.
#    The queries are taken from sql/10_queries.sql as they are written there.
# 4. times all 22 query blocks without and with the indexes: the median of
#    three runs each, because single runs of the same plan vary by 10-30 %.
# 5. records the sizes of the four indexes (and of a full index on
#    marking_pass.marker_id, built and dropped in a rolled-back transaction,
#    for comparison with the partial one).
# Output: perf/explain_output.txt and perf/tests_on_perf_data.txt
# (overwritten). Takes about 9 minutes, most of it Q19 without its index
# (about one minute per run). Any failure stops the script with a nonzero
# exit code.
# JIT is switched off for the measurements: at these plan costs PostgreSQL
# would spend about 0.25 s compiling each query, which no index changes and
# which would hide the differences between the plans.
# =====================================================================
set -euo pipefail
if [ $# -ne 1 ] || [ -z "$1" ]; then
  echo "usage: perf/run_perf.sh <database>" >&2
  exit 2
fi
DB="$1"
cd "$(dirname "$0")/.."
PSQL=(psql -X -q -v ON_ERROR_STOP=1 -d "$DB")
OUT=perf/explain_output.txt
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "==> loading the performance data"
"${PSQL[@]}" -f perf/generate_perf_data.sql 2>&1 | sed -E 's/^psql:[^ ]+ NOTICE:  /   /'
echo "==> checks of the enlarged data"
TESTS_OUT=perf/tests_on_perf_data.txt
{
  echo "Test suites on the enlarged data - output of perf/run_perf.sh"
  "${PSQL[@]}" -At -c "SELECT 'rows: answer ' || (SELECT count(*) FROM exam.answer) || ', registration ' || (SELECT count(*) FROM exam.registration) || ', exam_session ' || (SELECT count(*) FROM exam.exam_session) || ', student ' || (SELECT count(*) FROM exam.student)"
} > "$TESTS_OUT"
"${PSQL[@]}" -At >> "$TESTS_OUT" <<'SQL'
SET search_path = exam;
-- [start, start + duration) of every session, with its room and proctors
CREATE TEMP VIEW booked AS
  SELECT s.session_id, s.room_id, tstzrange(s.starts_at, s.starts_at + make_interval(mins => e.duration_minutes)) AS span
  FROM exam_session s JOIN exam e USING (exam_id);
SELECT CASE WHEN n = 0 THEN 'PASS' ELSE 'FAIL' END || '  room double bookings (overlapping sessions in one room): ' || n
FROM (SELECT count(*) AS n FROM booked b1 JOIN booked b2
      ON b2.room_id = b1.room_id AND b2.session_id > b1.session_id AND b2.span && b1.span) x;
SELECT CASE WHEN n = 0 THEN 'PASS' ELSE 'FAIL' END || '  proctor double bookings (one instructor ASSIGNED to overlapping sessions): ' || n
FROM (SELECT count(*) AS n
      FROM proctor_assignment a1 JOIN booked b1 ON b1.session_id = a1.session_id
      JOIN proctor_assignment a2 ON a2.instructor_id = a1.instructor_id AND a2.session_id > a1.session_id
      JOIN booked b2 ON b2.session_id = a2.session_id
      WHERE a1.status = 'ASSIGNED' AND a2.status = 'ASSIGNED' AND b1.span && b2.span) x;
SELECT CASE WHEN n = 0 THEN 'PASS' ELSE 'FAIL' END || '  students without an e-mail address: ' || n
FROM (SELECT count(*) AS n FROM student st
      WHERE NOT EXISTS (SELECT 1 FROM student_email e WHERE e.student_id = st.student_id)) x;
SQL
sed 's/^/   /' "$TESTS_OUT"
if grep -q '^FAIL' "$TESTS_OUT"; then
  echo "run_perf.sh: the enlarged data failed a check" >&2
  exit 1
fi

# the query blocks of sql/10_queries.sql (same split as tests/query_counts.sh)
awk -v dir="$WORK" '
  /^-- Q[0-9]+[ab]?\. / { id = $2; sub(/\.$/, "", id); expected = ""; insql = 0; next }
  /^-- Expected rows: [0-9]+/ { expected = $4; next }
  /^--/ { next }
  id != "" && expected != "" && !insql && NF > 0 { insql = 1; file = dir "/" id ".sql" }
  insql { line = $0; if (line ~ /;[[:space:]]*$/) { print line > file; close(file); insql = 0; id = ""; next } print line > file }
' sql/10_queries.sql
cat > "$WORK/month.sql" <<'SQL'
SELECT * FROM v_monthly_results WHERE month = '2026-06-01';
SQL
cat > "$WORK/year.sql" <<'SQL'
SELECT * FROM v_monthly_results WHERE month BETWEEN '2026-01-01' AND '2026-12-01';
SQL

# experiment <title> <indexes to drop for "before", comma-separated> <query file>
experiment() {
  local title="$1" index="$2" query="$3" drops
  drops=$(echo "$index" | tr ',' '\n' | sed 's/^ *//; s/^/DROP INDEX exam./; s/$/;/')
  {
    echo "======================================================================"
    echo "$title"
    echo "index: $index"
    echo "----------------------------------------------------------------------"
    echo "BEFORE (index dropped inside a rolled-back transaction)"
    "${PSQL[@]}" <<SQL
SET search_path = exam;
SET jit = off;
BEGIN;
$drops
EXPLAIN (ANALYZE, BUFFERS)
$(cat "$query")
ROLLBACK;
SQL
    echo "AFTER (with the index)"
    "${PSQL[@]}" <<SQL
SET search_path = exam;
SET jit = off;
EXPLAIN (ANALYZE, BUFFERS)
$(cat "$query")
SQL
  } >> "$OUT" 2>&1
}

# plan_only <title> <query file>: the plan with all indexes present
plan_only() {
  local title="$1" query="$2"
  {
    echo "======================================================================"
    echo "$title"
    echo "----------------------------------------------------------------------"
    "${PSQL[@]}" <<SQL
SET search_path = exam;
SET jit = off;
EXPLAIN (ANALYZE, BUFFERS)
$(cat "$query")
SQL
  } >> "$OUT" 2>&1
}

{
  echo "Part F index experiments - output of perf/run_perf.sh"
  echo "database: $DB, $("${PSQL[@]}" -At -c "SELECT version()")"
  "${PSQL[@]}" -At -c "SELECT 'rows: answer ' || (SELECT count(*) FROM exam.answer) || ', marking_pass ' || (SELECT count(*) FROM exam.marking_pass) || ', registration ' || (SELECT count(*) FROM exam.registration) || ', exam_session ' || (SELECT count(*) FROM exam.exam_session)"
} > "$OUT"

echo "==> EXPLAIN experiments"
experiment "1. Q19 seat-ledger history of one session - foreign-key index registration (session_id, registration_id)" registration_session_idx "$WORK/Q19.sql"
experiment "2. Q1 exams with expected score - the two foreign-key indexes registration (session_id, registration_id) and exam_question (question_id, version_no)" "registration_session_idx, exam_question_version_idx" "$WORK/Q1.sql"
experiment "3. Q6 instructors with more marking passes than average - partial index" marking_pass_marker_idx "$WORK/Q6.sql"
experiment "4. v_monthly_results for one month - expression index" registration_graded_month_idx "$WORK/month.sql"
plan_only "5. v_monthly_results for the whole year - the expression index is NOT used (low selectivity)" "$WORK/year.sql"
plan_only "6. Q4 graded attempts per month of 2026 - its filter does not contain the indexed expression" "$WORK/Q4.sql"

# all 22 query blocks of sql/10_queries.sql: execution time without and with the
# four indexes of sql/07_indexes.sql (median of three runs, JIT off)
ALL_IDX="DROP INDEX exam.registration_session_idx; DROP INDEX exam.exam_question_version_idx;
DROP INDEX exam.marking_pass_marker_idx; DROP INDEX exam.registration_graded_month_idx;"
exec_ms() {   # exec_ms <query file> <sql to run first, inside the transaction>; fails loudly
  local out ms
  if ! out=$("${PSQL[@]}" -At <<SQL
SET search_path = exam;
SET jit = off;
BEGIN;
$2
EXPLAIN (ANALYZE, FORMAT JSON)
$(cat "$1")
ROLLBACK;
SQL
  ); then
    echo "exec_ms: psql failed for $1" >&2
    return 1
  fi
  ms=$(grep -o '"Execution Time": [0-9.]*' <<<"$out" | grep -o '[0-9.]*$' || true)
  if ! [[ $ms =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
    echo "exec_ms: no execution time in the output for $1" >&2
    return 1
  fi
  echo "$ms"
}
median_ms() {   # median_ms <query file> <sql to run first>: median of three runs
  local r1 r2 r3
  r1=$(exec_ms "$1" "$2") || return 1
  r2=$(exec_ms "$1" "$2") || return 1
  r3=$(exec_ms "$1" "$2") || return 1
  printf '%s\n' "$r1" "$r2" "$r3" | sort -g | sed -n 2p
}
echo "==> timing all 22 queries without and with the indexes (3 runs each)"
{
  echo "======================================================================"
  echo "7. All queries of sql/10_queries.sql: execution time in ms without / with the indexes (median of 3 runs)"
  echo "----------------------------------------------------------------------"
  printf '%-6s %12s %12s\n' query without with
  for f in $(ls "$WORK"/Q*.sql | sort -V); do
    without=$(median_ms "$f" "$ALL_IDX") || { echo "timing failed: $f without the indexes" >&2; exit 1; }
    with=$(median_ms "$f" "") || { echo "timing failed: $f with the indexes" >&2; exit 1; }
    printf '%-6s %12s %12s\n' "$(basename "$f" .sql)" "$without" "$with"
  done
} >> "$OUT"

echo "==> index sizes"
{
  echo "======================================================================"
  echo "8. Index sizes (pg_relation_size); full_marker_idx: a full index on marking_pass (marker_id),"
  echo "   built and dropped in a rolled-back transaction, for comparison with the partial index"
  echo "----------------------------------------------------------------------"
  "${PSQL[@]}" <<'SQL'
BEGIN;
CREATE INDEX full_marker_idx ON exam.marking_pass (marker_id);
SELECT c.relname AS index, pg_size_pretty(pg_relation_size(c.oid)) AS size, pg_relation_size(c.oid) AS bytes,
       (SELECT reltuples::bigint FROM pg_class WHERE oid = c.oid) AS entries_estimate
FROM pg_class c
WHERE c.relname IN ('registration_session_idx', 'exam_question_version_idx', 'marking_pass_marker_idx',
                    'registration_graded_month_idx', 'full_marker_idx', 'marking_pass_pkey')
ORDER BY c.relname;
ROLLBACK;
SQL
} >> "$OUT"

# the test suites last: their rolled-back writes leave dead rows and pages that are
# not all-visible, which would change the plans measured above
echo "==> test suites on the enlarged data"
for f in tests/invariants.sql tests/seed_checks.sql tests/views_check.sql sql/20_tests.sql sql/21_security_tests.sql; do
  log="$WORK/$(basename "$f").log"
  if ! "${PSQL[@]}" -f "$f" > "$log" 2>&1; then
    cat "$log" >&2
    echo "FAIL  $f on the enlarged data" | tee -a "$TESTS_OUT" >&2
    exit 1
  fi
  echo "PASS  $f: $(grep -c 'PASS' "$log") PASS lines, $(grep -cE 'FAIL|ERROR' "$log" || true) FAIL/ERROR lines; last: $(grep 'PASS' "$log" | tail -1 | sed -E 's/^psql:[^ ]+ NOTICE:  //')" >> "$TESTS_OUT"
done
if grep -q '^FAIL' "$TESTS_OUT"; then
  cat "$TESTS_OUT" >&2
  exit 1
fi
grep -E '^(PASS|FAIL)  [st]' "$TESTS_OUT" | sed 's/^/   /'

grep -E '^([0-9]\. |BEFORE|AFTER| Execution Time|index:)' "$OUT"
sed -n '/^7\. All queries/,$p' "$OUT"
echo "==> written: $OUT"
