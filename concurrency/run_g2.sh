#!/usr/bin/env bash
# =====================================================================
# run_g2.sh - runs the G2 concurrency experiments with two real psql sessions
#
# Usage:   concurrency/run_g2.sh <database>              run all experiments
#          concurrency/run_g2.sh --selftest <database>   show that the runner
#                                                        catches broken experiments
#
# USE A DEDICATED TEST DATABASE. The experiments commit data, so the script
# rebuilds the database with build.sh before and after the run (build.sh drops
# schema exam and the project roles) and creates and drops the sandbox schema
# g2. Before anything is changed, a preflight stops the run if a schema g2
# exists that this project did not create (no project marker comment).
#
# For each experiment, session A and session B run at the same time as two
# separate psql processes (two connections). The scripts order their steps
# with short client-side sleeps (\! sleep); this ordering is not guaranteed
# (a very slow machine could reorder the steps), which is why every
# experiment is checked afterwards:
#   * both psql processes must exit with 0 (a missing script, a lost
#     connection or a psql failure fails the experiment);
#   * every ERROR line in the timeline must be one of the errors the
#     experiment expects, and every expected error must appear;
#   * every transaction a session opens must end (as many BEGIN as COMMIT or
#     ROLLBACK command tags), and each session's last transaction must end
#     the way the experiment expects (e.g. B: ROLLBACK after its error; a
#     COMMIT after an error is reported by PostgreSQL as ROLLBACK);
#   * a final-state query (as the build user) must return true, e.g. "two
#     students got the one seat" for the lost update, "one did" for the fixes.
# Expected SQL errors do not stop a session (ON_ERROR_STOP=0): they are the
# point of the experiments. The run exits with 1 if any experiment fails.
# Timelines:  concurrency/output/<experiment>.txt   (t | session | line; result)
# Needs a superuser connection (PG* variables), as build.sh does, and perl
# (time stamps). Takes about 40 seconds.
# =====================================================================
set -euo pipefail
SELFTEST=0
if [ "${1:-}" = "--selftest" ]; then SELFTEST=1; shift; fi
if [ $# -ne 1 ] || [ -z "$1" ]; then
  echo "usage: concurrency/run_g2.sh [--selftest] <database>" >&2
  exit 2
fi
DB="$1"
cd "$(dirname "$0")/.."
OUT=concurrency/output
mkdir -p "$OUT"
PSQL=(psql -X -d "$DB" -v ON_ERROR_STOP=0)
MARKER='CMPE351 Project 03: sandbox of the G2 concurrency experiments (concurrency/g2_setup.sql)'

# ---------------------------------------------------------------------
# preflight: nothing is changed before this passes
# ---------------------------------------------------------------------
foreign=$(psql -X -At -v ON_ERROR_STOP=1 -d "$DB" -v marker="$MARKER" <<'SQL'
SELECT count(*) FROM pg_namespace
WHERE nspname = 'g2' AND obj_description(oid, 'pg_namespace') IS DISTINCT FROM :'marker';
SQL
)
if [ "$foreign" != 0 ]; then
  echo "run_g2.sh: database $DB has a schema g2 that this project did not create; nothing was changed." >&2
  exit 1
fi

now() { perl -MTime::HiRes=time -e 'printf "%.3f", time'; }
stamp() {   # stamp <session letter> <t0>: prefix each line with the seconds since t0
  WHO="$1" T0="$2" perl -MTime::HiRes=time -ne 'BEGIN { $| = 1 } printf "%.3f\t%s\t%s", time - $ENV{T0}, $ENV{WHO}, $_'
}
fixture() { psql -X -At -v ON_ERROR_STOP=1 -d "$DB" -c "SELECT v FROM g2.fixture WHERE k = '$1'"; }

# ends <timeline file> <expected last end: COMMIT, ROLLBACK or COMMIT|ROLLBACK> <session>:
# prints a problem if a transaction stays open or the last one ends otherwise
ends() {
  local file="$1" want="$2" who="$3" begins finishes last
  begins=$(awk -F'\t' '$3 == "BEGIN"' "$file" | wc -l | tr -d ' ')
  finishes=$(awk -F'\t' '$3 == "COMMIT" || $3 == "ROLLBACK"' "$file" | wc -l | tr -d ' ')
  last=$(awk -F'\t' '$3 == "COMMIT" || $3 == "ROLLBACK" { t = $3 } END { print t }' "$file")
  [ "$begins" -ge 1 ] && [ "$begins" -eq "$finishes" ] \
    || echo "session $who: $begins BEGIN but $finishes COMMIT/ROLLBACK (a transaction did not end)"
  [[ "|$want|" == *"|$last|"* ]] || echo "session $who: last transaction ended with '${last:-nothing}', expected $want"
}

# run <name> <title> <file A> <file B> <reset|noreset> <expected errors, '|'-separated, or ->
#     <check SQL> <expected end of A> <expected end of B>
# returns 0 if the experiment behaved as expected, 1 otherwise (and says why)
run() {
  local name="$1" title="$2" a="$3" b="$4" reset="$5" expected="$6" check="$7" enda="$8" endb="$9"
  local t0 pa pb rca=0 rcb=0 problems=() pattern line ok p
  [ "$reset" = reset ] && psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f concurrency/g2_reset.sql >/dev/null
  t0=$(now)
  ( "${PSQL[@]}" -f "concurrency/$a" 2>&1 | stamp A "$t0" > "$OUT/.$name.A" ) & pa=$!
  ( "${PSQL[@]}" -f "concurrency/$b" 2>&1 | stamp B "$t0" > "$OUT/.$name.B" ) & pb=$!
  wait "$pa" || rca=$?
  wait "$pb" || rcb=$?
  [ "$rca" -eq 0 ] || problems+=("session A exited with $rca")
  [ "$rcb" -eq 0 ] || problems+=("session B exited with $rcb")
  # every ERROR must be expected, every expected error must appear
  while IFS= read -r line; do
    ok=0
    if [ "$expected" != - ]; then
      IFS='|' read -ra pats <<<"$expected"
      for pattern in "${pats[@]}"; do grep -qF -- "$pattern" <<<"$line" && ok=1; done
    fi
    [ "$ok" -eq 1 ] || problems+=("unexpected error in session $line")
  done < <(cat "$OUT/.$name.A" "$OUT/.$name.B" | grep -E 'ERROR:|FATAL:|No such file' | cut -f2- | tr '\t' ' ' || true)
  if [ "$expected" != - ]; then
    IFS='|' read -ra pats <<<"$expected"
    for pattern in "${pats[@]}"; do
      cat "$OUT/.$name.A" "$OUT/.$name.B" | grep -qF -- "$pattern" || problems+=("expected error missing: $pattern")
    done
  fi
  while IFS= read -r p; do [ -n "$p" ] && problems+=("$p"); done < <(ends "$OUT/.$name.A" "$enda" A; ends "$OUT/.$name.B" "$endb" B)
  ok=$(psql -X -At -d "$DB" -c "$check" 2>&1 || true)
  [ "$ok" = t ] || problems+=("final-state check is not true ($ok): $check")
  {
    echo "# $title"
    echo "# session A: concurrency/$a"
    echo "# session B: concurrency/$b"
    echo "#  t (s)  | S | output (statements are echoed, results follow)"
    sort -t $'\t' -k1,1g -s "$OUT/.$name.A" "$OUT/.$name.B" \
      | awk -F'\t' '{ printf "%8.2f  | %s | %s\n", $1, $2, $3 }'
    if [ "$expected" = - ]; then echo "# expected errors: none"; else echo "# expected errors: $expected"; fi
    echo "# final-state check: $check"
    echo "# expected transaction ends: A $enda, B $endb"
    if [ ${#problems[@]} -eq 0 ]; then
      echo "# result: PASS (both sessions exited with 0, errors, transaction ends and final state as expected)"
    else
      echo "# result: FAIL - $(IFS=';'; echo "${problems[*]}")"
    fi
  } > "$OUT/$name.txt"
  rm -f "$OUT/.$name.A" "$OUT/.$name.B"
  if [ ${#problems[@]} -eq 0 ]; then
    echo "   PASS  $name"
    return 0
  fi
  echo "   FAIL  $name: $(IFS=';'; echo "${problems[*]}")"
  return 1
}

echo "==> rebuilding $DB"
./build.sh "$DB" | tail -1
echo "==> setup (sandbox schema g2 and fixtures in schema exam)"
psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f concurrency/g2_setup.sql >/dev/null
LU=$(fixture lu_session); WS=$(fixture ws_session); PR=$(fixture pr_session)
PREG=$(fixture pr_registration); TFQ=$(fixture tf_question); S3=$(fixture student_3)

SEATS7="(SELECT free_seats FROM g2.exam_session WHERE session_id = 7)"
NEWREGS="(SELECT count(*) FROM g2.registration WHERE session_id = 7 AND student_id IN (201, 202))"
LEFT7="(SELECT count(*) FROM g2.proctor_assignment WHERE session_id = 7 AND status = 'ASSIGNED')"
SESS_OF() { echo "(SELECT session_id FROM g2.registration WHERE student_id = $1)"; }

failures=0
if [ "$SELFTEST" -eq 1 ]; then
  echo "==> self-test: three experiments that are broken on purpose; the runner must report all"
  caught=0
  run selftest_wrong_expectation "SELF-TEST: lost-update scripts checked against the outcome of the fix" \
      g2_1_session_a.sql g2_1_session_b.sql reset - \
      "SELECT $SEATS7 = 0 AND $NEWREGS = 1" COMMIT COMMIT || caught=$((caught + 1))
  run selftest_missing_script "SELF-TEST: session B's script does not exist" \
      g2_1_session_a.sql g2_1_no_such_script.sql reset - \
      "SELECT $SEATS7 = 0 AND $NEWREGS = 2" COMMIT COMMIT || caught=$((caught + 1))
  run selftest_wrong_transaction_end "SELF-TEST: lost update, but B is expected to roll back" \
      g2_1_session_a.sql g2_1_session_b.sql reset - \
      "SELECT $SEATS7 = 0 AND $NEWREGS = 2" COMMIT ROLLBACK || caught=$((caught + 1))
  psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -c "DROP SCHEMA g2 CASCADE" 2>/dev/null
  ./build.sh "$DB" | tail -1
  if [ "$caught" -eq 3 ]; then
    echo "==> self-test PASS: the runner reported all three broken experiments as FAIL"
    exit 0
  fi
  echo "==> self-test FAIL: the runner missed $((3 - caught)) broken experiment(s)" >&2
  exit 1
fi

echo "==> experiments"
run g2_1_lost_update "G2.1 lost update under READ COMMITTED (naive read-modify-write)" \
    g2_1_session_a.sql g2_1_session_b.sql reset - \
    "SELECT $SEATS7 = 0 AND $NEWREGS = 2" COMMIT COMMIT \
    || failures=$((failures + 1))
run g2_1_fix_for_update "G2.1 fix 1: SELECT ... FOR UPDATE" \
    g2_1_for_update_session_a.sql g2_1_for_update_session_b.sql reset - \
    "SELECT $SEATS7 = 0 AND $NEWREGS = 1" COMMIT COMMIT \
    || failures=$((failures + 1))
run g2_1_fix_atomic_update "G2.1 fix 2: one atomic UPDATE ... WHERE free_seats > 0" \
    g2_1_atomic_session_a.sql g2_1_atomic_session_b.sql reset - \
    "SELECT $SEATS7 = 0 AND $NEWREGS = 1" COMMIT COMMIT \
    || failures=$((failures + 1))
run g2_1_real_schema "G2.1 on the real schema: register_for_session (lock, then check)" \
    g2_1_real_session_a.sql g2_1_real_session_b.sql noreset \
    "is full: capacity 2, free seats 0 (BR1)" \
    "SELECT free_seats = 0 AND ledger_balance = 0 AND registered = 2 FROM exam.v_session_occupancy WHERE session_id = $LU" COMMIT ROLLBACK \
    || failures=$((failures + 1))
run g2_2_repeatable_read "G2.2 experiment 1 under REPEATABLE READ" \
    g2_2_session_a.sql g2_2_session_b.sql reset \
    "could not serialize access due to concurrent update" \
    "SELECT $SEATS7 = 0 AND $NEWREGS = 1" COMMIT ROLLBACK \
    || failures=$((failures + 1))
run g2_3_deadlock "G2.3 deadlock: two moves between sessions 7 and 8 in opposite order" \
    g2_3_session_a.sql g2_3_session_b.sql reset \
    "deadlock detected|current transaction is aborted" \
    "SELECT (SELECT sum(free_seats) FROM g2.exam_session) = 3 AND (($(SESS_OF 101) = 8) <> ($(SESS_OF 102) = 7))" 'COMMIT|ROLLBACK' 'COMMIT|ROLLBACK' \
    || failures=$((failures + 1))
run g2_3_fix_lock_order "G2.3 fix: lock both session rows in ascending order first" \
    g2_3_ordered_session_a.sql g2_3_ordered_session_b.sql reset - \
    "SELECT $(SESS_OF 101) = 8 AND $(SESS_OF 102) = 7 AND (SELECT array_agg(free_seats ORDER BY session_id) FROM g2.exam_session) = '{1,2}'" COMMIT COMMIT \
    || failures=$((failures + 1))
run g2_4_write_skew_rc "G2.4 write skew under READ COMMITTED: both proctors withdraw" \
    g2_4_session_a.sql g2_4_session_b.sql reset - \
    "SELECT $LEFT7 = 0" COMMIT COMMIT \
    || failures=$((failures + 1))
run g2_4_write_skew_rr "G2.4 write skew under REPEATABLE READ: still both withdraw" \
    g2_4_rr_session_a.sql g2_4_rr_session_b.sql reset - \
    "SELECT $LEFT7 = 0" COMMIT COMMIT \
    || failures=$((failures + 1))
run g2_4_write_skew_serializable "G2.4 write skew under SERIALIZABLE: one transaction is aborted" \
    g2_4_serializable_session_a.sql g2_4_serializable_session_b.sql reset \
    "could not serialize access due to read/write dependencies among transactions" \
    "SELECT $LEFT7 = 1" COMMIT ROLLBACK \
    || failures=$((failures + 1))
run g2_4_real_schema "G2.4 on the real schema: trg_proctor_withdraw (lock the session, then count)" \
    g2_4_real_session_a.sql g2_4_real_session_b.sql noreset \
    "needs 1 assigned proctor(s); without instructor 5 only 0 would remain (BR5)" \
    "SELECT array_agg(status ORDER BY instructor_id) = '{WITHDRAWN,ASSIGNED}' FROM exam.proctor_assignment WHERE session_id = $WS" COMMIT ROLLBACK \
    || failures=$((failures + 1))
run g2_5_withdraw_vs_check_in "G2.5 proctor withdrawn while checking a student in (check after the lock)" \
    g2_5_session_a.sql g2_5_session_b.sql noreset \
    "login elif.sahin is not an ASSIGNED proctor of session" \
    "SELECT (SELECT status FROM exam.registration WHERE registration_id = $PREG) = 'REGISTERED'
        AND (SELECT status FROM exam.proctor_assignment WHERE session_id = $PR AND instructor_id = 3) = 'WITHDRAWN'" COMMIT ROLLBACK \
    || failures=$((failures + 1))
run g2_6_key_delete_vs_use "G2.6 answer key deleted while its version is added to an exam" \
    g2_6_session_a.sql g2_6_session_b.sql noreset \
    "is used by exam FIN201-RET-2027: it can be corrected, not deleted" \
    "SELECT EXISTS (SELECT 1 FROM exam.answer_key WHERE question_id = $TFQ)
        AND EXISTS (SELECT 1 FROM exam.exam_question WHERE question_id = $TFQ)" COMMIT ROLLBACK \
    || failures=$((failures + 1))
run g2_7_read_committed_only "G2.7 A21: the procedures run only under READ COMMITTED" \
    g2_7_session_a.sql g2_7_session_b.sql noreset \
    "register_for_session must run at READ COMMITTED, not REPEATABLE READ (A21)" \
    "SELECT EXISTS (SELECT 1 FROM exam.registration WHERE student_id = $S3 AND session_id = $PR AND status = 'REGISTERED')" ROLLBACK COMMIT \
    || failures=$((failures + 1))

echo "==> cleaning up: dropping schema g2 and rebuilding $DB"
psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -c "DROP SCHEMA g2 CASCADE" 2>/dev/null
./build.sh "$DB" | tail -1
if [ "$failures" -ne 0 ]; then
  echo "==> $failures experiment(s) FAILED" >&2
  exit 1
fi
echo "==> all 14 experiments behaved as expected"
