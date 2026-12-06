#!/usr/bin/env bash
# =====================================================================
# perf/run_perf.sh - Part F: performance data and index experiments
#
# Usage:   perf/run_perf.sh <database>     (on a database built by build.sh)
#
# 1. loads perf/generate_perf_data.sql (+300,000 answers; refuses to load twice)
# 2. runs tests/invariants.sql on the enlarged data (still consistent?)
# 3. records EXPLAIN (ANALYZE, BUFFERS) before and after each index of
#    sql/07_indexes.sql for the queries it was made for. "Before" drops the
#    index inside a transaction that is rolled back, so the database keeps it.
#    The queries are taken from sql/10_queries.sql as they are written there.
# 4. times all 22 query blocks without and with the indexes: the median of
#    three runs each, because single runs of the same plan vary by 10-30 %.
# Output: perf/explain_output.txt (overwritten). Takes about 8 minutes, most
# of it Q19 without its index (about one minute per run).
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
echo "==> invariants on the enlarged data"
"${PSQL[@]}" -f tests/invariants.sql 2>&1 | sed -E 's/^psql:[^ ]+ NOTICE:  /   /'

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
exec_ms() {   # exec_ms <query file> <sql to run first, inside the transaction>
  "${PSQL[@]}" -At <<SQL | grep -o '"Execution Time": [0-9.]*' | grep -o '[0-9.]*$'
SET search_path = exam;
SET jit = off;
BEGIN;
$2
EXPLAIN (ANALYZE, FORMAT JSON)
$(cat "$1")
ROLLBACK;
SQL
}
median_ms() {   # median_ms <query file> <sql to run first>: median of three runs
  { exec_ms "$1" "$2"; exec_ms "$1" "$2"; exec_ms "$1" "$2"; } | sort -g | sed -n 2p
}
echo "==> timing all 22 queries without and with the indexes (3 runs each)"
{
  echo "======================================================================"
  echo "7. All queries of sql/10_queries.sql: execution time in ms without / with the indexes (median of 3 runs)"
  echo "----------------------------------------------------------------------"
  printf '%-6s %12s %12s\n' query without with
  for f in $(ls "$WORK"/Q*.sql | sort -V); do
    printf '%-6s %12s %12s\n' "$(basename "$f" .sql)" "$(median_ms "$f" "$ALL_IDX")" "$(median_ms "$f" "")"
  done
} >> "$OUT" 2>&1

grep -E '^([0-9]\. |BEFORE|AFTER| Execution Time|index:)' "$OUT"
sed -n '/^7\. All queries/,$p' "$OUT"
echo "==> written: $OUT"
