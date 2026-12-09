#!/usr/bin/env bash
# =====================================================================
# b2_negative_check.sh - negative controls for the B2 lossless-join check
#
# Usage:   tests/b2_negative_check.sh <database>
#          (any database: sql/b2_lossless_check.sql uses TEMP tables only)
# Output:  docs/b2_negative_output.txt
#
# sql/b2_lossless_check.sql passes when the BCNF relations rejoin to the 1NF
# relation and to the original export (EXCEPT ALL in both directions = 0).
# A check that always passes proves nothing, so this script runs the
# unchanged check once (it must pass) and then four modified copies, each
# with ONE change inserted just before step 8 (the assertions):
#   1. one value of the source export changed (an awarded point in
#      legacy_results): the round trip to the original must fail;
#   2. one value of a decomposed relation changed (a building in b_room):
#      the rejoin to the 1NF relation must fail;
#   3. one row of a decomposed relation deleted (a room in b_room): the
#      rejoin must fail (KDK-A101 is used by 8 of the 13 rows);
#   4. one row of the source export duplicated with all field values kept:
#      only the multiplicity changes. The copy first shows that this is the
#      only difference (set EXCEPT = 0 in both directions, EXCEPT ALL = 1 and
#      0, the row now occurs twice); then the multiset assertion of the round
#      trip must fail. A set-based check (EXCEPT) would miss this case.
# Each modified copy must stop with psql exit code 3 (ON_ERROR_STOP), raise
# the expected assertion message (for case 4 also the notice that shows the
# reason) and not print "all assertions passed".
# The script exits with 1 if any case does not behave as expected.
# =====================================================================
set -u

if [ $# -ne 1 ] || [ -z "$1" ]; then
  echo "usage: tests/b2_negative_check.sh <database>" >&2
  exit 2
fi
DB="$1"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHECK="$ROOT/sql/b2_lossless_check.sql"
OUT="$ROOT/docs/b2_negative_output.txt"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

MARK='SET client_min_messages = notice;'   # first line of step 8 (assertions)
if [ "$(grep -cxF "$MARK" "$CHECK")" -ne 1 ]; then
  echo "b2_negative_check: the step-8 marker line was not found exactly once in $CHECK" >&2
  exit 1
fi

failed=0
: > "$OUT"
log() { printf '%s\n' "$*" | tee -a "$OUT"; }

# run_case <name> <expected exit code> <expected text> <SQL inserted before step 8 or empty>
#          [<second required text>]
run_case() {
  local name="$1" want_code="$2" want_text="$3" change="$4" also="${5:-}" file="$WORK/$1.sql" code out
  if [ -z "$change" ]; then
    cp "$CHECK" "$file"
  else
    awk -v mark="$MARK" -v change="$change" '
      $0 == mark { print "-- NEGATIVE CONTROL: one change before the assertions"; print change }
      { print }' "$CHECK" > "$file"
  fi
  out="$(psql -X -q -d "$DB" -v ON_ERROR_STOP=1 -f "$file" 2>&1)"
  code=$?
  log "====================================================================="
  log "case: $name"
  [ -n "$change" ] && log "change: $change"
  log "psql exit code: $code (expected $want_code)"
  log "messages:"
  printf '%s\n' "$out" | grep -E 'NOTICE|ERROR' | sed 's/^psql:[^ ]* //; s/^/  /' | tee -a "$OUT"
  if [ "$code" -eq "$want_code" ] && printf '%s' "$out" | grep -qF "$want_text" &&
     { [ -z "$also" ] || printf '%s' "$out" | grep -qF "$also"; } &&
     { [ "$want_code" -eq 0 ] || ! printf '%s' "$out" | grep -qF 'all assertions passed'; }; then
    log "result: PASS"
  else
    log "result: FAIL (expected exit code $want_code and the text: $want_text${also:+ / $also})"
    failed=1
  fi
}

log "B2 negative controls - $(date '+%Y-%m-%d %H:%M %Z') - $(psql -X -At -d "$DB" -c 'SELECT version()')"

run_case unchanged_check 0 'B2 lossless check: all assertions passed' ''

run_case source_value_changed 3 'legacy EXCEPT ALL reconstructed_original: 1 rows' \
  "UPDATE legacy_results SET awarded_points = awarded_points - 1 WHERE exam_code = 'FA-MID-2026' AND student_no = '2026001' AND question_code = 'Q-ACC-002';"

run_case decomposed_value_changed 3 'r_1nf EXCEPT ALL reconstructed: 8 rows' \
  "UPDATE b_room SET room_building = 'Kadıköy B Block' WHERE room_code = 'KDK-A101';"

run_case decomposed_row_deleted 3 'r_1nf EXCEPT ALL reconstructed: 8 rows' \
  "DELETE FROM b_room WHERE room_code = 'KDK-A101';"

# Case 4: an exact copy of one source row. The DO block first shows that only
# the multiplicity differs (and stops with another message if anything else does).
run_case source_row_duplicated 3 'legacy EXCEPT ALL reconstructed_original: 1 rows' \
  "SET client_min_messages = notice; INSERT INTO legacy_results SELECT * FROM legacy_results WHERE exam_code = 'FA-MID-2026' AND student_no = '2026001' AND question_code = 'Q-ACC-002'; DO \$dup\$ DECLARE set_a bigint; set_b bigint; all_a bigint; all_b bigint; copies bigint; BEGIN SELECT count(*) INTO set_a FROM (SELECT * FROM legacy_results EXCEPT SELECT * FROM reconstructed_original) d; SELECT count(*) INTO set_b FROM (SELECT * FROM reconstructed_original EXCEPT SELECT * FROM legacy_results) d; SELECT count(*) INTO all_a FROM (SELECT * FROM legacy_results EXCEPT ALL SELECT * FROM reconstructed_original) d; SELECT count(*) INTO all_b FROM (SELECT * FROM reconstructed_original EXCEPT ALL SELECT * FROM legacy_results) d; SELECT count(*) INTO copies FROM legacy_results WHERE exam_code = 'FA-MID-2026' AND student_no = '2026001' AND question_code = 'Q-ACC-002'; IF set_a <> 0 OR set_b <> 0 OR all_a <> 1 OR all_b <> 0 OR copies <> 2 THEN RAISE EXCEPTION 'duplicate case is not a pure multiplicity change: EXCEPT % / %, EXCEPT ALL % / %, copies %', set_a, set_b, all_a, all_b, copies; END IF; RAISE NOTICE 'duplicate row: the row occurs % times; set EXCEPT difference % / % (a set check would pass); EXCEPT ALL difference % / %', copies, set_a, set_b, all_a, all_b; END \$dup\$;" \
  'duplicate row: the row occurs 2 times; set EXCEPT difference 0 / 0 (a set check would pass); EXCEPT ALL difference 1 / 0'

log "====================================================================="
if [ "$failed" -eq 0 ]; then
  log "b2 negative check: PASS (the unchanged check passes; each single change, including an exact duplicate row, is caught)"
else
  log "b2 negative check: FAIL"
fi
exit "$failed"
