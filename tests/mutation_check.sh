#!/usr/bin/env bash
# =====================================================================
# tests/mutation_check.sh - do the constraint tests really catch a
# missing constraint?
#
# Usage:  tests/mutation_check.sh <scratch_database>
#
# Builds schema exam once (DROP SCHEMA exam, sql/01_schema.sql and the
# constraint tests, without sample data), then for every constraint in the
# catalog (CHECK, UNIQUE, PRIMARY KEY, FOREIGN KEY, partial unique index,
# NOT NULL column) runs one psql script in a transaction that is rolled back:
#   1. remove that one constraint
#   2. verify in the catalog that it is really gone
#   3. run tests/schema_constraints.sql
# Result per mutant:
#   KILLED          removal verified, and the tests failed with their own
#                   FAIL / "invariants FAILED" message. Two kinds:
#                   - behavioural: a negative test or an invariant failed
#                     (a violating row was accepted, or the fixture broke a rule)
#                   - coverage: the run reached the coverage gate, which failed
#                     because an inventory constraint rejected nothing. The PK,
#                     FK and NOT NULL tests are generated from the catalog, so a
#                     removed one is simply not generated; the fixed inventory
#                     still notices it. This proves the constraint is gone, not
#                     what a violating row would do without it.
#   SURVIVED        removal verified, and all tests passed
#   NOT APPLICABLE  PostgreSQL cannot remove it on its own (NOT NULL on a
#                   primary-key column; the PK tests cover these columns)
#   ERROR           the removal failed or could not be verified, or the run
#                   failed for another reason (infrastructure problem)
# The script also checks that the mutation targets are exactly the 249
# entries of the fixed inventory in tests/schema_constraints.sql.
# Exit code 0 only if every applicable mutant is KILLED and there is no ERROR.
# Takes a few minutes. Use a scratch database: it drops and rebuilds schema exam.
# =====================================================================
set -uo pipefail

if [ $# -ne 1 ] || [ -z "$1" ]; then
  echo "usage: tests/mutation_check.sh <scratch_database>" >&2
  exit 2
fi
DB="$1"
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
PSQL=(psql -X -q -v ON_ERROR_STOP=1 -d "$DB")
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# schema only: the constraint tests need an empty schema exam (build.sh also loads the sample data).
# Only the schema is dropped, not the project roles (sql/00_reset.sql would drop them too): the
# constraint tests need no roles, and the roles may still hold privileges in the main database
# of the same cluster, which would make DROP ROLE fail.
"${PSQL[@]}" --single-transaction -v in_build=1 -c 'DROP SCHEMA IF EXISTS exam CASCADE' -f sql/01_schema.sql -f tests/schema_constraints.sql \
  > "$WORK/build.log" 2>&1 || { echo "ERROR: the schema build or its constraint tests failed (see below)" >&2; tail -20 "$WORK/build.log" >&2; exit 1; }

# one line per mutant: kind|target|removal SQL|verification SQL (true = removed)
if ! MUTANTS=$("${PSQL[@]}" -At -F '|' <<'SQL'
SELECT CASE c.contype WHEN 'c' THEN 'CHECK' WHEN 'u' THEN 'UNIQUE' WHEN 'p' THEN 'PK' ELSE 'FK' END,
       c.conname,
       -- a domain constraint (email_address_format). PostgreSQL 16.15 then refuses the next
       -- SAVEPOINT in the same transaction ("cannot start a subtransaction when there are
       -- unprocessed inval messages"); the ANALYZE of a table that uses the domain avoids that.
       -- It only collects statistics and changes no constraint.
       CASE WHEN c.contypid <> 0
              THEN format('ALTER DOMAIN %s DROP CONSTRAINT %I; ANALYZE exam.instructor', c.contypid::regtype, c.conname)
            ELSE format('ALTER TABLE %s DROP CONSTRAINT %I CASCADE', c.conrelid::regclass, c.conname) END,
       format('SELECT NOT EXISTS (SELECT 1 FROM pg_constraint WHERE connamespace = %L::regnamespace AND conname = %L)', 'exam', c.conname)
FROM pg_constraint c
WHERE c.connamespace = 'exam'::regnamespace AND c.contype IN ('c', 'u', 'p', 'f')
UNION ALL
SELECT 'PARTIAL_UNIQUE', ic.relname,
       format('DROP INDEX exam.%I', ic.relname),
       format('SELECT to_regclass(%L) IS NULL', 'exam.' || ic.relname)
FROM pg_index i JOIN pg_class ic ON ic.oid = i.indexrelid
WHERE ic.relnamespace = 'exam'::regnamespace AND i.indpred IS NOT NULL
UNION ALL
SELECT 'NOT_NULL', 'column:' || c.relname || '.' || a.attname,
       CASE WHEN EXISTS (SELECT 1 FROM pg_constraint p WHERE p.conrelid = c.oid AND p.contype = 'p' AND a.attnum = ANY (p.conkey))
              THEN 'N/A'
            WHEN a.attidentity <> ''   -- an identity column must lose its identity before NOT NULL can be dropped
              THEN format('ALTER TABLE exam.%I ALTER COLUMN %I DROP IDENTITY, ALTER COLUMN %I DROP NOT NULL', c.relname, a.attname, a.attname)
            ELSE format('ALTER TABLE exam.%I ALTER COLUMN %I DROP NOT NULL', c.relname, a.attname) END,
       format('SELECT NOT attnotnull FROM pg_attribute WHERE attrelid = %L::regclass AND attname = %L', 'exam.' || c.relname, a.attname)
FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid
WHERE c.relnamespace = 'exam'::regnamespace AND c.relkind = 'r' AND a.attnum > 0 AND NOT a.attisdropped AND a.attnotnull
ORDER BY 1, 2;
SQL
); then
  echo "ERROR: the catalog query for mutation targets failed" >&2
  exit 1
fi
if [ -z "$MUTANTS" ]; then
  echo "ERROR: no mutation targets found" >&2
  exit 1
fi

# the targets must be exactly the fixed inventory in the test file
grep -oE "^  \('[^']+', (true|false)\)" tests/schema_constraints.sql | cut -d"'" -f2 | sort > "$WORK/inventory.txt"
cut -d'|' -f2 <<< "$MUTANTS" | sort > "$WORK/targets.txt"
if [ ! -s "$WORK/inventory.txt" ] || ! diff -q "$WORK/inventory.txt" "$WORK/targets.txt" > /dev/null; then
  echo "ERROR: mutation targets ($(wc -l < "$WORK/targets.txt")) differ from the inventory ($(wc -l < "$WORK/inventory.txt")):" >&2
  diff "$WORK/inventory.txt" "$WORK/targets.txt" >&2
  exit 1
fi

killed=0; killed_cov=0; survived=0; na=0; errors=0
while IFS='|' read -r kind target drop verify; do
  if [ "$drop" = "N/A" ]; then
    na=$((na + 1)); printf '%-15s %-60s %s\n' "$kind" "$target" "NOT APPLICABLE (primary-key column)"; continue
  fi
  cat > "$WORK/mutant.sql" <<EOF
\\set ON_ERROR_STOP on
\\set in_build 1
BEGIN;
$drop;
SELECT ($verify) AS removed \\gset
\\if :removed
\\echo MUTATION_APPLIED
\\else
\\echo MUTATION_NOT_VERIFIED
\\quit
\\endif
\\i $ROOT/tests/schema_constraints.sql
ROLLBACK;
EOF
  out=$("${PSQL[@]}" -f "$WORK/mutant.sql" 2>&1); rc=$?
  if ! grep -q '^MUTATION_APPLIED$' <<< "$out"; then
    errors=$((errors + 1)); result="ERROR (removal failed or not verified: $(grep -m1 -o 'ERROR:.*' <<< "$out"))"
  elif [ $rc -eq 0 ]; then
    survived=$((survived + 1)); result="SURVIVED"
  elif grep -qE 'ERROR:  (FAIL  |invariants FAILED)' <<< "$out"; then
    killed=$((killed + 1)); grep -qE 'ERROR:  FAIL  coverage' <<< "$out" && killed_cov=$((killed_cov + 1))
    result="KILLED ($(grep -m1 -oE '(FAIL  [^:]+|invariants FAILED)' <<< "$out" | sed 's/^FAIL  //' | cut -c1-60))"
  else
    errors=$((errors + 1)); result="ERROR (tests aborted without a FAIL: $(grep -m1 -o 'ERROR:.*' <<< "$out" | cut -c1-80))"
  fi
  printf '%-15s %-60s %s\n' "$kind" "$target" "$result"
done <<< "$MUTANTS"

total=$((killed + survived + na + errors))
echo "----"
echo "targets: $total (inventory: $(wc -l < "$WORK/inventory.txt"))"
echo "killed: $killed (behavioural: $((killed - killed_cov)), coverage gate: $killed_cov)   survived: $survived   not applicable: $na   errors: $errors"
[ "$survived" -eq 0 ] && [ "$errors" -eq 0 ]
