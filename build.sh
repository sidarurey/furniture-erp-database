#!/usr/bin/env bash
# =====================================================================
# build.sh — builds the whole Furniture ERP database (schema erp) from empty
#
# Usage:   ./build.sh [database]          (default: $PGDATABASE, else cmpe351)
#          PGHOST/PGPORT/PGUSER are honoured as usual by psql.
#          The database is created if it does not exist.
#
# Every script runs with ON_ERROR_STOP=1, so the first error stops the build.
# Performance data (perf/generate_perf_data.sql) is NOT part of the build;
# load it separately:  psql -v ON_ERROR_STOP=1 -d <db> -f perf/generate_perf_data.sql
# =====================================================================
set -euo pipefail

DB="${1:-${PGDATABASE:-cmpe351}}"
cd "$(dirname "$0")"

FILES=(
  sql/00_reset.sql
  sql/01_schema.sql
  sql/02_functions.sql
  sql/03_triggers.sql
  sql/04_views.sql
  sql/05_security.sql
  sql/06_seed.sql
  sql/07_indexes.sql
  sql/10_queries.sql
  sql/20_tests.sql
  sql/21_security_tests.sql
)

if ! psql -X -d postgres -tAc "SELECT 1 FROM pg_database WHERE datname = '$DB'" | grep -q 1; then
  echo "Creating database $DB"
  createdb "$DB"
fi

start=$(date +%s)
for f in "${FILES[@]}"; do
  printf '==> %-28s' "$f"
  t0=$(date +%s)
  psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$f" > "/tmp/cmpe351_build_$$.log" 2>&1 || {
    echo " FAILED"; cat "/tmp/cmpe351_build_$$.log"; rm -f "/tmp/cmpe351_build_$$.log"; exit 1; }
  echo " ok ($(( $(date +%s) - t0 ))s)"
done
rm -f "/tmp/cmpe351_build_$$.log"
echo "Build of database '$DB' finished without errors in $(( $(date +%s) - start ))s."
