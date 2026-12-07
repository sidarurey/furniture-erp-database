#!/usr/bin/env bash
# =====================================================================
# bonus/b4_backup_restore.sh — BONUS: pg_dump / pg_restore round trip
#
# Usage:   bonus/b4_backup_restore.sh [source_db]       (default cmpe351)
#
#   1. pg_dump -Fc of the source database (custom format: compressed,
#      restorable table by table, in parallel with -j)
#   2. a new, empty database <source>_restored is created and the dump is
#      restored into it with pg_restore --exit-on-error
#   3. bonus/b4_fingerprint.sql is run on BOTH databases and the outputs
#      are compared with diff: every table (row count + md5 of all rows),
#      every sequence value, function, trigger, constraint, index, view,
#      RLS policy and grant of schema erp must be identical
#   4. the business-rule tests (sql/20_tests.sql) run on the restored copy,
#      to show the restored procedures and triggers work, not just exist
#
# Roles are cluster-wide objects and are not in a pg_dump of one database
# (pg_dumpall --roles-only would save them). The restore here goes to the
# same cluster, where the project roles already exist, so the grants and
# policies that name them restore without errors.
# The dump file is written to $TMPDIR (not the repository) and removed.
# =====================================================================
set -euo pipefail
cd "$(dirname "$0")/.."

SRC="${1:-cmpe351}"
DST="${SRC}_restored"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/cmpe351_backup.XXXXXX")"
DUMP="$WORK/$SRC.dump"
trap 'rm -rf "$WORK"' EXIT

echo "== 1. pg_dump -Fc $SRC"
t0=$(date +%s)
pg_dump -Fc -d "$SRC" -f "$DUMP"
echo "   dump file: $(du -h "$DUMP" | cut -f1) in $(( $(date +%s) - t0 ))s"
echo "   contents (pg_restore --list), objects by kind:"
pg_restore --list "$DUMP" | grep -v '^;' | awk '{print $4, $5}' | sed 's/ $//' | sort | uniq -c | sort -rn | head -12 | sed 's/^/     /'

echo "== 2. restore into a new database $DST"
dropdb --if-exists "$DST"
createdb "$DST"
t0=$(date +%s)
pg_restore --exit-on-error -j 4 -d "$DST" "$DUMP"
echo "   restored in $(( $(date +%s) - t0 ))s"

echo "== 3. compare the fingerprints of $SRC and $DST"
psql -X -q -v ON_ERROR_STOP=1 -d "$SRC" -f bonus/b4_fingerprint.sql > "$WORK/src.txt"
psql -X -q -v ON_ERROR_STOP=1 -d "$DST" -f bonus/b4_fingerprint.sql > "$WORK/dst.txt"
echo "   lines compared: $(grep -c . "$WORK/src.txt")"
awk -F' \\| ' 'NF { n[$1]++ } END { for (k in n) printf "     %-10s %d\n", k, n[k] }' "$WORK/src.txt" | sort
echo "   tables with data (rows):"
grep '^table' "$WORK/src.txt" | awk -F' \\| ' '{ split($3, a, " "); s += a[1] } END { printf "     %d tables, %d rows in total\n", NR, s }'
if diff -u "$WORK/src.txt" "$WORK/dst.txt"; then
  echo "   PASS the restored database is identical (data, sequences, code, constraints, indexes, policies, grants)"
else
  echo "   FAIL the fingerprints differ (diff above)"
  exit 1
fi

echo "== 3b. control: the comparison does catch a difference"
echo "   (one warehouse name changed in $DST inside a transaction that is rolled back)"
{ echo "BEGIN; UPDATE erp.warehouse SET name = name || ' (changed)' WHERE code = 'IST';"
  cat bonus/b4_fingerprint.sql
  echo "ROLLBACK;"; } | psql -X -q -v ON_ERROR_STOP=1 -d "$DST" > "$WORK/dst_changed.txt"
if diff "$WORK/src.txt" "$WORK/dst_changed.txt" > "$WORK/control.diff"; then
  echo "   FAIL the changed copy was not detected"; exit 1
else
  echo "   PASS detected, the differing line:"
  grep '^>' "$WORK/control.diff" | sed 's/^/     /'
fi

echo "== 4. business-rule tests on the restored copy"
psql -X -v ON_ERROR_STOP=1 -d "$DST" -f sql/20_tests.sql > "$WORK/tests.txt" 2>&1
echo "   $(grep -c 'PASS' "$WORK/tests.txt") PASS, $(grep -c 'FAIL' "$WORK/tests.txt") FAIL"
