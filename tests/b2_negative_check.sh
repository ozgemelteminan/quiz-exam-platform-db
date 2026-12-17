#!/usr/bin/env bash
# =====================================================================
# b2_negative_check.sh - the B2 lossless-join check with its negative controls
#
# Usage:   tests/b2_negative_check.sh <database>
#          (any database: sql/b2_lossless_check.sql uses TEMP tables only)
# Output:  docs/b2_negative_output.txt
#
# One command runs, in this order:
#   0. the unchanged check (sql/b2_lossless_check.sql): it must pass;
#   1-7. seven broken copies of it: the change is inserted just before step 8
#        (the assertions), followed by a difference report. The report lists,
#        for each of the four EXCEPT ALL comparisons, the number of differing
#        rows and the keys (exam_code, student_no, question_code) involved,
#        and then classifies the keys of each pair of relations (1NF vs
#        rejoin, export vs rebuilt export) into LOST (on the source side
#        only), EXTRA (on the rebuilt side only) and CHANGED (on both sides,
#        with different rows or multiplicity). The classification checks
#        itself: the three categories must not overlap and their counts must
#        add up to the number of differing keys (printed as "total"), or the
#        copy stops with another message. Each copy must then fail with the
#        expected assertion:
#   1. one value of the source export changed (an awarded point in
#      legacy_results): the round trip to the original must fail;
#   2. one value of a decomposed relation changed (a building in b_room):
#      the rejoin to the 1NF relation must fail;
#   3. one row of a decomposed relation deleted (a room in b_room): the
#      rejoin must fail (KDK-A101 is used by 8 of the 13 rows);
#   4. one row of the source export duplicated with all field values kept:
#      only the multiplicity changes. Before the assertions the copy prints
#      and verifies the key of the duplicated row, its multiplicity before
#      and after (1 -> 2), that the only EXCEPT ALL difference is that key,
#      and that set EXCEPT finds no difference (so a set-based check would
#      pass). If any of this does not hold, it stops with another message
#      and the case fails. Then the multiset assertion of the round trip
#      must fail;
#   5. two different keys changed at the same time (an awarded point of
#      (FA-MID-2026, 2026001, Q-ACC-002) and of (FA-MID-2026, 2026003,
#      Q-ACC-001)): the difference report must name BOTH keys in both
#      directions of the round trip, report no difference for the 1NF
#      rejoin, and the assertion must count 2 rows;
#   6. a new source key without a counterpart in one decomposed relation:
#      the row (FA-MID-2026, 2026001, Q-ACC-003) is added to the export, to
#      the 1NF relation, to b_question and to b_result, but not to
#      b_exam_question. The rejoin loses it, and the report must show it
#      separately as the only LOST key (no EXTRA or CHANGED key) for both
#      pairs; the assertion must count 1 row;
#   7. one lost and one changed key together: the change of case 6 plus an
#      awarded point of (FA-MID-2026, 2026003, Q-ACC-001) changed in b_result.
#      The report must list exactly one key in each of these two categories,
#      the right key in each, extra 0 and total 2, for both pairs; the
#      assertion must count 2 rows (one lost row, one changed row).
# A modified copy passes only with psql exit code 3 (ON_ERROR_STOP), every
# expected message, and without "all assertions passed". The output ends
# with a summary table. The script exits with 1 if any case fails.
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
# The check split at the marker: a change goes between the two parts.
awk -v mark="$MARK" '$0 == mark { exit } { print }' "$CHECK" > "$WORK/head.sql"
awk -v mark="$MARK" 'f || $0 == mark { f = 1; print }' "$CHECK" > "$WORK/tail.sql"

# Difference report, run in every broken copy after its change: one line per
# EXCEPT ALL comparison with the number of rows and every key that differs.
read -r -d '' REPORT_SQL <<'SQL'
SET client_min_messages = notice;
CREATE FUNCTION pg_temp.b2_report(label text, q text) RETURNS void LANGUAGE plpgsql AS $f$
DECLARE rows_n bigint; keys_n bigint; key_list text;
BEGIN
  EXECUTE 'SELECT count(*), count(DISTINCT (d.exam_code, d.student_no, d.question_code)), '
       || 'string_agg(DISTINCT ''('' || d.exam_code || '', '' || d.student_no || '', '' || d.question_code || '')'', ''; '' '
       || 'ORDER BY ''('' || d.exam_code || '', '' || d.student_no || '', '' || d.question_code || '')'') '
       || 'FROM (' || q || ') d'
     INTO rows_n, keys_n, key_list;
  IF rows_n = 0 THEN
    RAISE NOTICE 'difference report: %: 0 row(s)', label;
  ELSE
    RAISE NOTICE 'difference report: %: % row(s), % key(s): %', label, rows_n, keys_n, key_list;
  END IF;
END $f$;
-- Keys of a pair of relations: LOST = only on the source side, EXTRA = only on
-- the rebuilt side, CHANGED = on both sides but with different rows.
CREATE FUNCTION pg_temp.b2_classify(label text, src text, rebuilt text) RETURNS void LANGUAGE plpgsql AS $f$
DECLARE r record;
  fmt CONSTANT text := '''('' || x.exam_code || '', '' || x.student_no || '', '' || x.question_code || '')''';
BEGIN
  EXECUTE format($q$
    WITH a AS (%1$s), b AS (%2$s),
    ka AS (SELECT DISTINCT exam_code, student_no, question_code FROM a),
    kb AS (SELECT DISTINCT exam_code, student_no, question_code FROM b),
    diff AS (SELECT exam_code, student_no, question_code FROM (SELECT * FROM a EXCEPT ALL SELECT * FROM b) d
             UNION
             SELECT exam_code, student_no, question_code FROM (SELECT * FROM b EXCEPT ALL SELECT * FROM a) d),
    lost AS (SELECT * FROM ka EXCEPT SELECT * FROM kb),
    extra AS (SELECT * FROM kb EXCEPT SELECT * FROM ka),
    changed AS (SELECT * FROM diff INTERSECT SELECT * FROM ka INTERSECT SELECT * FROM kb),
    classified AS (SELECT * FROM lost UNION ALL SELECT * FROM extra UNION ALL SELECT * FROM changed)
    SELECT (SELECT count(*) FROM lost) AS lost_n, (SELECT string_agg(%3$s, '; ' ORDER BY %3$s) FROM lost x) AS lost_l,
           (SELECT count(*) FROM extra) AS extra_n, (SELECT string_agg(%3$s, '; ' ORDER BY %3$s) FROM extra x) AS extra_l,
           (SELECT count(*) FROM changed) AS changed_n, (SELECT string_agg(%3$s, '; ' ORDER BY %3$s) FROM changed x) AS changed_l,
           (SELECT count(*) FROM diff) AS total_n,
           (SELECT count(*) FROM (SELECT * FROM classified GROUP BY 1, 2, 3 HAVING count(*) > 1) o) AS overlap_n,
           (SELECT count(*) FROM (SELECT * FROM diff EXCEPT SELECT * FROM classified) m) AS unclassified_n,
           (SELECT count(*) FROM (SELECT * FROM classified EXCEPT SELECT * FROM diff) m) AS not_in_diff_n
  $q$, src, rebuilt, fmt) INTO r;
  IF r.overlap_n <> 0 OR r.unclassified_n <> 0 OR r.not_in_diff_n <> 0
     OR r.lost_n + r.extra_n + r.changed_n <> r.total_n THEN
    RAISE EXCEPTION 'difference report: % categories inconsistent: lost %, extra %, changed %, total %, overlapping %, unclassified %, not differing %',
      label, r.lost_n, r.extra_n, r.changed_n, r.total_n, r.overlap_n, r.unclassified_n, r.not_in_diff_n;
  END IF;
  RAISE NOTICE 'difference report: % keys: lost % key(s)%; extra % key(s)%; changed % key(s)%; total % differing key(s)', label,
    r.lost_n, coalesce(': ' || r.lost_l, ''), r.extra_n, coalesce(': ' || r.extra_l, ''),
    r.changed_n, coalesce(': ' || r.changed_l, ''), r.total_n;
END $f$;
DO $rep$
BEGIN
  PERFORM pg_temp.b2_report('r_1nf -> reconstructed', 'SELECT * FROM r_1nf EXCEPT ALL SELECT * FROM reconstructed');
  PERFORM pg_temp.b2_report('reconstructed -> r_1nf', 'SELECT * FROM reconstructed EXCEPT ALL SELECT * FROM r_1nf');
  PERFORM pg_temp.b2_report('legacy -> rebuilt original', 'SELECT * FROM legacy_results EXCEPT ALL SELECT * FROM reconstructed_original');
  PERFORM pg_temp.b2_report('rebuilt original -> legacy', 'SELECT * FROM reconstructed_original EXCEPT ALL SELECT * FROM legacy_results');
  PERFORM pg_temp.b2_classify('r_1nf vs reconstructed', 'SELECT * FROM r_1nf', 'SELECT * FROM reconstructed');
  PERFORM pg_temp.b2_classify('legacy vs rebuilt original', 'SELECT * FROM legacy_results', 'SELECT * FROM reconstructed_original');
END $rep$;
SQL

failed=0
summary=""
: > "$OUT"
log() { printf '%s\n' "$*" | tee -a "$OUT"; }

# run_case <name> <expected exit code> <SQL inserted before step 8, or empty>
#          <required text> [<more required texts> ...]
run_case() {
  local name="$1" want_code="$2" change="$3" file="$WORK/$1.sql" code out ok=1 text
  shift 3
  if [ -z "$change" ]; then
    cp "$CHECK" "$file"
  else
    { cat "$WORK/head.sql"
      echo "-- NEGATIVE CONTROL: the change, then the difference report, then the assertions"
      printf '%s\n' "$change"
      printf '%s\n' "$REPORT_SQL"
      cat "$WORK/tail.sql"; } > "$file"
  fi
  out="$(psql -X -q -d "$DB" -v ON_ERROR_STOP=1 -f "$file" 2>&1)"
  code=$?
  log "====================================================================="
  log "case: $name"
  if [ -n "$change" ]; then
    log "change:"
    printf '%s\n' "$change" | sed 's/^/  /' | tee -a "$OUT"
  fi
  log "psql exit code: $code (expected $want_code)"
  log "messages:"
  printf '%s\n' "$out" | grep -E 'NOTICE|ERROR' | sed 's/^psql:[^ ]* //; s/^/  /' | tee -a "$OUT"
  [ "$code" -eq "$want_code" ] || ok=0
  for text in "$@"; do
    printf '%s' "$out" | grep -qF "$text" || { ok=0; log "missing expected text: $text"; }
  done
  if [ "$want_code" -ne 0 ] && printf '%s' "$out" | grep -qF 'all assertions passed'; then ok=0; fi
  if [ "$ok" -eq 1 ]; then
    log "result: PASS"
    summary="$summary$(printf '%-36s %-6s %s' "$name" "exit $code" PASS)"$'\n'
  else
    log "result: FAIL (expected exit code $want_code and every expected text)"
    summary="$summary$(printf '%-36s %-6s %s' "$name" "exit $code" FAIL)"$'\n'
    failed=1
  fi
}

log "B2 lossless check with negative controls - $(date '+%Y-%m-%d %H:%M %Z') - $(psql -X -At -d "$DB" -c 'SELECT version()')"

# 0. clean run
run_case 0_unchanged_check 0 '' \
  'B2 lossless check: all assertions passed'

# 1-3. one value changed or one row deleted
run_case 1_source_value_changed 3 \
  "UPDATE legacy_results SET awarded_points = awarded_points - 1 WHERE exam_code = 'FA-MID-2026' AND student_no = '2026001' AND question_code = 'Q-ACC-002';" \
  'difference report: legacy -> rebuilt original: 1 row(s), 1 key(s): (FA-MID-2026, 2026001, Q-ACC-002)' \
  'difference report: rebuilt original -> legacy: 1 row(s), 1 key(s): (FA-MID-2026, 2026001, Q-ACC-002)' \
  'difference report: legacy vs rebuilt original keys: lost 0 key(s); extra 0 key(s); changed 1 key(s): (FA-MID-2026, 2026001, Q-ACC-002)' \
  'legacy EXCEPT ALL reconstructed_original: 1 rows'

run_case 2_decomposed_value_changed 3 \
  "UPDATE b_room SET room_building = 'Kadıköy B Block' WHERE room_code = 'KDK-A101';" \
  'difference report: r_1nf -> reconstructed: 8 row(s), 8 key(s):' \
  'difference report: reconstructed -> r_1nf: 8 row(s), 8 key(s):' \
  'difference report: r_1nf vs reconstructed keys: lost 0 key(s); extra 0 key(s); changed 8 key(s):' \
  'r_1nf EXCEPT ALL reconstructed: 8 rows'

run_case 3_decomposed_row_deleted 3 \
  "DELETE FROM b_room WHERE room_code = 'KDK-A101';" \
  'difference report: r_1nf -> reconstructed: 8 row(s), 8 key(s):' \
  'difference report: reconstructed -> r_1nf: 0 row(s)' \
  'difference report: r_1nf vs reconstructed keys: lost 8 key(s):' \
  '; extra 0 key(s); changed 0 key(s)' \
  'r_1nf EXCEPT ALL reconstructed: 8 rows'

# 4. an exact duplicate of one source row: only the multiplicity changes
read -r -d '' DUP_SQL <<'SQL'
SET client_min_messages = notice;
CREATE TEMP TABLE dup_key AS
SELECT 'FA-MID-2026'::text AS exam_code, '2026001'::text AS student_no, 'Q-ACC-002'::text AS question_code,
       (SELECT count(*) FROM legacy_results
         WHERE exam_code = 'FA-MID-2026' AND student_no = '2026001' AND question_code = 'Q-ACC-002') AS before_count;
INSERT INTO legacy_results
SELECT l.* FROM legacy_results l
JOIN dup_key k ON (l.exam_code, l.student_no, l.question_code) = (k.exam_code, k.student_no, k.question_code);
DO $dup$
DECLARE
  k record; after_count bigint; set_a bigint; set_b bigint; all_a bigint; all_b bigint;
  diff_rows bigint; diff_keys bigint; diff_key text; dup_key_text text;
BEGIN
  SELECT * INTO k FROM dup_key;
  dup_key_text := k.exam_code || ', ' || k.student_no || ', ' || k.question_code;
  SELECT count(*) INTO after_count FROM legacy_results l
   WHERE (l.exam_code, l.student_no, l.question_code) = (k.exam_code, k.student_no, k.question_code);
  SELECT count(*) INTO set_a FROM (SELECT * FROM legacy_results EXCEPT SELECT * FROM reconstructed_original) d;
  SELECT count(*) INTO set_b FROM (SELECT * FROM reconstructed_original EXCEPT SELECT * FROM legacy_results) d;
  SELECT count(*) INTO all_a FROM (SELECT * FROM legacy_results EXCEPT ALL SELECT * FROM reconstructed_original) d;
  SELECT count(*) INTO all_b FROM (SELECT * FROM reconstructed_original EXCEPT ALL SELECT * FROM legacy_results) d;
  SELECT count(*), count(DISTINCT (d.exam_code, d.student_no, d.question_code)),
         min(d.exam_code || ', ' || d.student_no || ', ' || d.question_code)
    INTO diff_rows, diff_keys, diff_key
    FROM (SELECT * FROM legacy_results EXCEPT ALL SELECT * FROM reconstructed_original) d;
  IF k.before_count <> 1 OR after_count <> 2 OR set_a <> 0 OR set_b <> 0 OR all_a <> 1 OR all_b <> 0
     OR diff_rows <> 1 OR diff_keys <> 1 OR diff_key IS DISTINCT FROM dup_key_text THEN
    RAISE EXCEPTION 'duplicate case is not a pure multiplicity change of (%): multiplicity % -> %, set EXCEPT % / %, EXCEPT ALL % / %, difference key %',
      dup_key_text, k.before_count, after_count, set_a, set_b, all_a, all_b, diff_key;
  END IF;
  RAISE NOTICE 'duplicated row key (exam_code, student_no, question_code) = (%): multiplicity % -> %',
    dup_key_text, k.before_count, after_count;
  RAISE NOTICE 'EXCEPT ALL export -> rebuilt: % row, key (%); rebuilt -> export: % rows',
    all_a, diff_key, all_b;
  RAISE NOTICE 'set EXCEPT: % / % rows (a set-based check would pass)', set_a, set_b;
END $dup$;
SQL

run_case 4_source_row_duplicated 3 "$DUP_SQL" \
  'duplicated row key (exam_code, student_no, question_code) = (FA-MID-2026, 2026001, Q-ACC-002): multiplicity 1 -> 2' \
  'EXCEPT ALL export -> rebuilt: 1 row, key (FA-MID-2026, 2026001, Q-ACC-002); rebuilt -> export: 0 rows' \
  'set EXCEPT: 0 / 0 rows (a set-based check would pass)' \
  'difference report: legacy -> rebuilt original: 1 row(s), 1 key(s): (FA-MID-2026, 2026001, Q-ACC-002)' \
  'difference report: rebuilt original -> legacy: 0 row(s)' \
  'difference report: legacy vs rebuilt original keys: lost 0 key(s); extra 0 key(s); changed 1 key(s): (FA-MID-2026, 2026001, Q-ACC-002)' \
  'legacy EXCEPT ALL reconstructed_original: 1 rows'

# 5. two different keys differ at the same time: the report must name both
run_case 5_two_keys_changed 3 \
  "UPDATE legacy_results SET awarded_points = awarded_points - 1 WHERE (exam_code, student_no, question_code) IN (('FA-MID-2026', '2026001', 'Q-ACC-002'), ('FA-MID-2026', '2026003', 'Q-ACC-001'));" \
  'difference report: r_1nf -> reconstructed: 0 row(s)' \
  'difference report: reconstructed -> r_1nf: 0 row(s)' \
  'difference report: legacy -> rebuilt original: 2 row(s), 2 key(s): (FA-MID-2026, 2026001, Q-ACC-002); (FA-MID-2026, 2026003, Q-ACC-001)' \
  'difference report: rebuilt original -> legacy: 2 row(s), 2 key(s): (FA-MID-2026, 2026001, Q-ACC-002); (FA-MID-2026, 2026003, Q-ACC-001)' \
  'difference report: legacy vs rebuilt original keys: lost 0 key(s); extra 0 key(s); changed 2 key(s): (FA-MID-2026, 2026001, Q-ACC-002); (FA-MID-2026, 2026003, Q-ACC-001)' \
  'legacy EXCEPT ALL reconstructed_original: 2 rows'

# 6. a new source key without a counterpart in one decomposed relation
read -r -d '' LOST_SQL <<'SQL'
INSERT INTO legacy_results
SELECT exam_code, exam_date, course_code, course_title, student_no, student_name, student_emails,
       room_code, room_building, 'Q-ACC-003', 'Inventory Valuation', 6, 6, 3
FROM legacy_results WHERE exam_code = 'FA-MID-2026' AND student_no = '2026001' AND question_code = 'Q-ACC-001';
INSERT INTO r_1nf
SELECT exam_code, exam_date, course_code, course_title, student_no, student_name,
       room_code, room_building, 'Q-ACC-003', 'Inventory Valuation', 6, 6, 3
FROM r_1nf WHERE exam_code = 'FA-MID-2026' AND student_no = '2026001' AND question_code = 'Q-ACC-001';
INSERT INTO b_question (question_code, question_topic, bank_points) VALUES ('Q-ACC-003', 'Inventory Valuation', 6);
INSERT INTO b_result (exam_code, student_no, question_code, awarded_points) VALUES ('FA-MID-2026', '2026001', 'Q-ACC-003', 3);
-- deliberately NOT inserted: b_exam_question ('FA-MID-2026', 'Q-ACC-003', 6)
SQL

run_case 6_new_key_missing_in_one_relation 3 "$LOST_SQL" \
  'difference report: r_1nf -> reconstructed: 1 row(s), 1 key(s): (FA-MID-2026, 2026001, Q-ACC-003)' \
  'difference report: reconstructed -> r_1nf: 0 row(s)' \
  'difference report: r_1nf vs reconstructed keys: lost 1 key(s): (FA-MID-2026, 2026001, Q-ACC-003); extra 0 key(s); changed 0 key(s)' \
  'difference report: legacy vs rebuilt original keys: lost 1 key(s): (FA-MID-2026, 2026001, Q-ACC-003); extra 0 key(s); changed 0 key(s)' \
  'r_1nf EXCEPT ALL reconstructed: 1 rows'

# 7. one lost and one changed key together: the categories must stay apart
MIXED_SQL="$LOST_SQL
UPDATE b_result SET awarded_points = awarded_points - 1 WHERE exam_code = 'FA-MID-2026' AND student_no = '2026003' AND question_code = 'Q-ACC-001';"

run_case 7_lost_and_changed_key 3 "$MIXED_SQL" \
  'difference report: r_1nf -> reconstructed: 2 row(s), 2 key(s): (FA-MID-2026, 2026001, Q-ACC-003); (FA-MID-2026, 2026003, Q-ACC-001)' \
  'difference report: reconstructed -> r_1nf: 1 row(s), 1 key(s): (FA-MID-2026, 2026003, Q-ACC-001)' \
  'difference report: r_1nf vs reconstructed keys: lost 1 key(s): (FA-MID-2026, 2026001, Q-ACC-003); extra 0 key(s); changed 1 key(s): (FA-MID-2026, 2026003, Q-ACC-001); total 2 differing key(s)' \
  'difference report: legacy vs rebuilt original keys: lost 1 key(s): (FA-MID-2026, 2026001, Q-ACC-003); extra 0 key(s); changed 1 key(s): (FA-MID-2026, 2026003, Q-ACC-001); total 2 differing key(s)' \
  'r_1nf EXCEPT ALL reconstructed: 2 rows'

log "====================================================================="
log "summary (clean run first, then one change per case):"
printf '%s' "$summary" | sed 's/^/  /' | tee -a "$OUT"
if [ "$failed" -eq 0 ]; then
  log "b2 negative check: PASS (the clean check passes; each broken copy is caught for the expected reason; the difference report names every differing key and keeps lost, extra and changed keys apart)"
else
  log "b2 negative check: FAIL"
fi
exit "$failed"
