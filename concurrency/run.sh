#!/usr/bin/env bash
# =====================================================================
# concurrency/run.sh — runs the G2 concurrency experiments (Part G)
#
# Usage:   concurrency/run.sh <1|2|3|4|all> [database]     (default cmpe351_conc)
#
# Each experiment has two psql scripts, g2_N_session_a.sql and
# g2_N_session_b.sql. This runner
#   1. builds a fresh copy of the project in the lab database (build.sh),
#      because the experiments change data and commit;
#   2. picks a start time t0 three seconds ahead and starts BOTH psql
#      sessions at once with -v t0=…; every step of a script first waits
#      with pg_sleep_until(t0 + n seconds), so the steps interleave in the
#      same order on every run (A at whole seconds, B half a second later);
#   3. saves each session's real output (statements echoed with -e) in
#      concurrency/output/g2_N_session_a.out / _b.out. The wait statements
#      are left out of the saved output.
# The report shows the two outputs side by side as the Session A | Session B
# timeline.
# =====================================================================
set -euo pipefail
cd "$(dirname "$0")"
DB="${2:-cmpe351_conc}"

run_one() {
  local n=$1
  echo "== experiment G2.$n (database $DB)"
  ../build.sh "$DB" > /dev/null
  local t0
  t0=$(psql -X -d "$DB" -Atc "SELECT (now() + interval '3 s')::text")
  for s in a b; do
    ( psql -X -e -v t0="$t0" -d "$DB" -f "g2_${n}_session_${s}.sql" 2>&1 \
        | grep -v 'pg_sleep_until' > "output/g2_${n}_session_${s}.out" ) &
  done
  wait
  echo "   output/g2_${n}_session_a.out  output/g2_${n}_session_b.out"
}

mkdir -p output
case "${1:-}" in
  1|2|3|4) run_one "$1" ;;
  all)     for n in 1 2 3 4; do run_one "$n"; done ;;
  *)       echo "usage: $0 <1|2|3|4|all> [database]"; exit 1 ;;
esac
