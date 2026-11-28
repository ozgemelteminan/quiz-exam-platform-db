#!/usr/bin/env bash
# =====================================================================
# tests/query_counts.sh - run every query of sql/10_queries.sql and compare
# its row count with the "Expected rows: N" comment above it.
#
# Usage:  tests/query_counts.sh <database>     (after ./build.sh <database>)
#
# Each query is taken from the file as it is and run as
#   SELECT count(*) FROM ( <query> ) q
# so the file itself is what is checked. A row count alone does not show
# that a query is right, so tests/query_semantics.sql then compares Q1 and
# Q5 (taken from the file as temporary views) with independent references.
# Exit code 0 only if all 22 query blocks (Q1-Q20, with 3a/3b and 15a/15b)
# match and the content checks pass.
# Queries 9 and 12 use now(); their counts hold until 11 Jan 2027 09:30.
# =====================================================================
set -uo pipefail

if [ $# -ne 1 ] || [ -z "$1" ]; then
  echo "usage: tests/query_counts.sh <database>" >&2
  exit 2
fi
DB="$1"
cd "$(dirname "$0")/.."
PSQL=(psql -X -q -At -v ON_ERROR_STOP=1 -d "$DB")
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# split the file into one block per query: id, expected count, SQL text
awk -v dir="$WORK" '
  /^-- Q[0-9]+[ab]?\. / { id = $2; sub(/\.$/, "", id); expected = ""; insql = 0; next }
  /^-- Expected rows: [0-9]+/ { expected = $4; next }
  /^--/ { next }
  id != "" && expected != "" && !insql && NF > 0 { insql = 1; file = dir "/" id ".sql"; print expected > (dir "/" id ".expected") }
  insql {
    line = $0
    if (line ~ /;[[:space:]]*$/) { sub(/;[[:space:]]*$/, "", line); print line > file; close(file); insql = 0; id = ""; next }
    print line > file
  }
' sql/10_queries.sql

blocks=$(ls "$WORK"/*.sql 2>/dev/null | wc -l)
if [ "$blocks" -ne 22 ]; then
  echo "ERROR: expected 22 query blocks in sql/10_queries.sql, found $blocks" >&2
  exit 1
fi

fail=0
for f in $(ls "$WORK"/*.sql | sort -V); do
  id=$(basename "$f" .sql)
  expected=$(cat "$WORK/$id.expected")
  if ! actual=$({ echo "SET search_path = exam;"; echo "SELECT count(*) FROM ("; cat "$f"; echo ") q;"; } | "${PSQL[@]}" 2>&1); then
    echo "ERROR  $id: query failed: $actual"
    fail=1
    continue
  fi
  if [ "$actual" = "$expected" ]; then
    printf 'PASS   %-4s %5s rows\n' "$id" "$actual"
  else
    printf 'FAIL   %-4s %5s rows, expected %s\n' "$id" "$actual" "$expected"
    fail=1
  fi
done
[ $fail -eq 0 ] && echo "query counts: all 22 query blocks match their documented row counts"

# content checks: Q1 and Q5 as temporary views, then tests/query_semantics.sql
if ! out=$({ echo "SET search_path = exam;"
             echo "BEGIN;"
             for id in Q1 Q5; do echo "CREATE TEMP VIEW $(tr 'Q' 'q' <<< "$id") AS"; cat "$WORK/$id.sql"; echo ";"; done
             echo "\\i tests/query_semantics.sql"
             echo "ROLLBACK;"; } | psql -X -q -v ON_ERROR_STOP=1 -d "$DB" 2>&1); then
  echo "FAIL   content checks:"; echo "$out" | sed 's/^/       /'
  fail=1
else
  echo "$out" | sed -E 's/^psql:[^ ]+ NOTICE:  //'
fi
exit $fail
