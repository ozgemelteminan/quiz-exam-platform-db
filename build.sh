#!/usr/bin/env bash
# =====================================================================
# build.sh - create everything from an empty database and validate it.
#
# Usage:   ./build.sh <database>
# Example: createdb cmpe351_dev && ./build.sh cmpe351_dev
#
# * Meant for an EMPTY database dedicated to this project. It can be run
#   again on the same database: sql/00_reset.sql first drops schema exam
#   (CASCADE, which also removes objects in OTHER schemas that depend on
#   it) and the project roles (which belong to the whole cluster; see
#   sql/00_reset.sql).
# * The whole build is ONE transaction (psql --single-transaction,
#   -v ON_ERROR_STOP=1): reset, schema, constraint tests, functions and
#   procedures, triggers, views, security, sample data, indexes, the checks
#   of the data and the views, and the business-rule and security tests.
#   If any step fails, everything is rolled back and the previous state
#   is kept unchanged.
# * The database must be named explicitly (no PGDATABASE fallback).
#   Host, port and user come from the usual PG* variables.
# * Works from any directory; paths are relative to this script.
# * psql output is shown in full; only the "psql:<file>:<line>: NOTICE:"
#   prefix is shortened.
# =====================================================================
set -euo pipefail

if [ $# -ne 1 ] || [ -z "$1" ]; then
  echo "usage: ./build.sh <database>" >&2
  exit 2
fi
DB="$1"

cd "$(dirname "$0")"
PSQL=(psql -X -q -v ON_ERROR_STOP=1 -d "$DB")

# Steps, in order, all inside one transaction.
# The constraint tests need an EMPTY schema (they use fixed ids and roll
# their rows back), so they run right after the schema and before any data.
STEPS=(
  -f sql/00_reset.sql
  -f sql/01_schema.sql
  -f tests/schema_constraints.sql    # on the empty schema, before the triggers; rolled back
  -f sql/02_functions.sql            # functions and procedures
  -f sql/03_triggers.sql
  -f sql/04_views.sql
  -f sql/05_security.sql             # roles, privileges, row-level security
  -f sql/06_seed.sql                 # loads with the triggers switched off, then on again
  -f sql/07_indexes.sql              # indexes of Part F (perf data: perf/run_perf.sh)
  -f tests/invariants.sql            # business rules on the sample data
  -f tests/seed_checks.sql           # volumes, 2026 window, order of events
  -f tests/views_check.sql           # views + WITH CHECK OPTION demo; rolled back
  -f sql/20_tests.sql                # business-rule and procedure tests; rolled back
  -f sql/21_security_tests.sql       # allowed and denied actions per role and login; rolled back
)

TARGET=$("${PSQL[@]}" -At -c "SELECT current_database() || ' on ' || coalesce(inet_server_addr()::text, 'local socket') || ':' || current_setting('port')")
echo "==> target: $TARGET"
echo "==> building schema exam in one transaction"
START=$SECONDS

"${PSQL[@]}" --single-transaction -v in_build=1 "${STEPS[@]}" 2>&1 \
  | sed -E 's/^psql:[^ ]+ NOTICE:  /   /'

# The transaction above has committed. The count below is only a report: if
# this query fails, say so and exit non-zero, but do not call the build failed.
if TABLES=$("${PSQL[@]}" -At -c "SELECT format('%s tables, %s views', count(*) FILTER (WHERE table_type = 'BASE TABLE'), count(*) FILTER (WHERE table_type = 'VIEW')) FROM information_schema.tables WHERE table_schema = 'exam'"); then
  echo "==> build OK: $TABLES in schema exam ($((SECONDS - START)) s)"
else
  echo "==> build committed, but the post-build table count query failed" >&2
  exit 1
fi
