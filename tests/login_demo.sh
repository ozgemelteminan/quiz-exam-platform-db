#!/usr/bin/env bash
# =====================================================================
# login_demo.sh - the two demo users of 05_security.sql through REAL logins
#
# Usage:   tests/login_demo.sh <database>        (after build.sh)
#
# sql/21_security_tests.sql switches identity with SET ROLE / SET SESSION
# AUTHORIZATION inside one connection. This script instead opens new
# connections as registrar_office and "elif.sahin" over TCP with a password.
# The demo users have no password in the repository: the script sets a
# random one for the run and, at the end (also on failure), puts back what
# the users had before: their previous password (the stored SCRAM/MD5 secret
# is saved and restored as it was) or none. Run it on a test or development
# database; while it runs, other sessions cannot log in as the demo users
# with their usual password.
# The run needs a superuser connection (the usual PG* variables) and a
# pg_hba.conf rule that allows password logins on localhost (the default of
# most installations, e.g. "host all all 127.0.0.1/32 scram-sha-256").
# Every action runs in a transaction that is rolled back.
# =====================================================================
set -euo pipefail
if [ $# -ne 1 ] || [ -z "$1" ]; then
  echo "usage: tests/login_demo.sh <database>" >&2
  exit 2
fi
DB="$1"
HOST="${DEMO_HOST:-127.0.0.1}"
ADMIN=(psql -X -q -v ON_ERROR_STOP=1 -d "$DB")
PW="demo_$(od -An -N12 -tx1 /dev/urandom | tr -d ' \n')"

# the stored secrets before the run (empty = no password)
OLD_RO=$("${ADMIN[@]}" -At -c "SELECT coalesce(rolpassword, '') FROM pg_authid WHERE rolname = 'registrar_office'")
OLD_ES=$("${ADMIN[@]}" -At -c "SELECT coalesce(rolpassword, '') FROM pg_authid WHERE rolname = 'elif.sahin'")
cleanup() {
  "${ADMIN[@]}" -v ro="$OLD_RO" -v es="$OLD_ES" >/dev/null <<'SQL'
SELECT CASE WHEN :'ro' = '' THEN 'ALTER ROLE registrar_office PASSWORD NULL'
            ELSE format('ALTER ROLE registrar_office PASSWORD %L', :'ro') END \gexec
SELECT CASE WHEN :'es' = '' THEN 'ALTER ROLE "elif.sahin" PASSWORD NULL'
            ELSE format('ALTER ROLE "elif.sahin" PASSWORD %L', :'es') END \gexec
SQL
}
trap cleanup EXIT
"${ADMIN[@]}" -v pw="$PW" >/dev/null <<'SQL'
ALTER ROLE registrar_office PASSWORD :'pw';
ALTER ROLE "elif.sahin" PASSWORD :'pw';
SQL

FAILED=0
# run <user> <label> <expected: ok | "SQLSTATE: error text"> <sql>
# (VERBOSITY verbose prints "ERROR:  42501: permission denied ...", so the
#  expected text includes the SQLSTATE)
run() {
  local user="$1" label="$2" expected="$3" sql="$4" out
  if out=$(PGPASSWORD="$PW" psql -X -q -At -h "$HOST" -U "$user" -d "$DB" -v ON_ERROR_STOP=1 -v VERBOSITY=verbose \
             -c "BEGIN" -c "$sql" -c "ROLLBACK" 2>&1); then
    if [ "$expected" = ok ]; then
      echo "PASS  [$user] $label -> allowed: $(echo "$out" | tr '\n' ' ')"
    else
      echo "FAIL  [$user] $label: allowed, expected: $expected"; FAILED=1
    fi
  else
    if [ "$expected" != ok ] && grep -qF "$expected" <<<"$out"; then
      echo "PASS  [$user] $label -> denied: $(grep -m1 ERROR <<<"$out")"
    else
      echo "FAIL  [$user] $label: $out"; FAILED=1
    fi
  fi
}

run registrar_office "who am I" ok \
  "SELECT session_user || ' / ' || current_user"
run registrar_office "reads session occupancy" ok \
  "SELECT count(*) || ' sessions' FROM exam.v_session_occupancy"
run registrar_office "cannot read answer keys (BR12)" "42501: permission denied for table answer_key" \
  "SELECT * FROM exam.answer_key"
run registrar_office "cannot set free seats directly (BR6)" "42501: permission denied for table exam_session" \
  "UPDATE exam.exam_session SET free_seats = 0"
run registrar_office "cannot write the seat ledger (BR6)" "42501: permission denied for table seat_movement" \
  "INSERT INTO exam.seat_movement (session_id, movement_type, delta, created_at) VALUES (1, 'OPEN', 1, now())"
run "elif.sahin" "who am I" ok \
  "SELECT session_user || ' / ' || current_user"
run "elif.sahin" "reads the exam paper" ok \
  "SELECT count(*) || ' paper rows' FROM exam.v_exam_paper"
run "elif.sahin" "cannot run finalize_session" "42501: permission denied for procedure finalize_session" \
  "CALL exam.finalize_session(1)"
run "elif.sahin" "cannot check in outside her sessions" "42501: login elif.sahin is not an ASSIGNED proctor of session" \
  "DO \$\$ DECLARE r int; BEGIN
     SELECT min(g.registration_id) INTO r FROM exam.registration g
     WHERE g.status = 'REGISTERED' AND NOT EXISTS (
       SELECT 1 FROM exam.proctor_assignment p JOIN exam.instructor i USING (instructor_id)
       WHERE p.session_id = g.session_id AND p.status = 'ASSIGNED' AND split_part(i.email::text, '@', 1) = 'elif.sahin');
     CALL exam.check_in(r);
   END \$\$"

if [ $FAILED -ne 0 ]; then
  echo "login demo: FAILED" >&2
  exit 1
fi
echo "login demo: both demo users behaved as expected"
