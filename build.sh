#!/usr/bin/env bash
# =====================================================================
# build.sh - rebuild schema "exam" from scratch and validate it.
#
# Usage:   ./build.sh <database>
# Example: createdb cmpe351_dev && ./build.sh cmpe351_dev
#
# * Use a database dedicated to this project. The build runs
#   DROP SCHEMA exam CASCADE: CASCADE also removes objects in OTHER
#   schemas that depend on schema exam (for example a view elsewhere
#   that selects from exam.student).
# * The whole build is ONE transaction (psql --single-transaction):
#   drop, schema, constraint tests (and later data, invariant checks,
#   views). If any step fails, everything is rolled back and the previous
#   schema exam is kept unchanged.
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
  -c 'SET client_min_messages = warning'
  -c 'DROP SCHEMA IF EXISTS exam CASCADE'
  -f sql/01_schema.sql
  -f tests/schema_constraints.sql
  # later: -f sql/02_data.sql  -f tests/invariants.sql  -f sql/03_views.sql
)

TARGET=$("${PSQL[@]}" -At -c "SELECT current_database() || ' on ' || coalesce(inet_server_addr()::text, 'local socket') || ':' || current_setting('port')")
echo "==> target: $TARGET"
echo "==> rebuilding schema exam in one transaction"

"${PSQL[@]}" --single-transaction -v in_build=1 "${STEPS[@]}" 2>&1 \
  | sed -E 's/^psql:[^ ]+ NOTICE:  /   /'

# The transaction above has committed. The count below is only a report: if
# this query fails, say so and exit non-zero, but do not call the build failed.
if TABLES=$("${PSQL[@]}" -At -c "SELECT count(*) FROM information_schema.tables WHERE table_schema = 'exam'"); then
  echo "==> build OK: $TABLES tables in schema exam"
else
  echo "==> build committed, but the post-build table count query failed" >&2
  exit 1
fi
