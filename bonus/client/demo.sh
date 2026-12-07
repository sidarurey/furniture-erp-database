#!/usr/bin/env bash
# =====================================================================
# bonus/client/demo.sh — builds erp_client and runs it as the two demo
# employees on a copy of a built database (the source is not changed).
#
# Usage:   bonus/client/demo.sh [source_db]      (default cmpe351)
# Saved output: bonus/output/client_demo.out
# =====================================================================
set -uo pipefail
cd "$(dirname "$0")"

SRC="${1:-cmpe351}"
DB="${SRC}_client_demo"

cc -Wall -Wextra -o erp_client erp_client.c \
   -I"$(pg_config --includedir)" -L"$(pg_config --libdir)" -lpq || exit 1

dropdb --if-exists "$DB" 2>/dev/null
createdb -T "$SRC" "$DB" || exit 1

step() { echo; echo "---- $*"; }
as() {
  local user=$1; shift
  printf '$ PGUSER=%s erp_client' "$user"
  for x in "$@"; do case "$x" in *[\ \']*) printf ' "%s"' "$x" ;; *) printf ' %s' "$x" ;; esac; done; echo
 PGUSER=$user ./erp_client -d "$DB" "$@" 2>&1; echo "(exit $?)"; }

step "1. sales clerk mert.kaya lists the orders of his customer C-003"
as mert.kaya orders C-003

step "2. he creates a draft order (both INSERTs in one transaction) and confirms it: CALL erp.confirm_sales_order(\$1)"
as mert.kaya new-order SO-2026-9901 C-003 IST P-CH-001 2
as mert.kaya confirm SO-2026-9901

step "3. the procedures' own checks reach the client with SQLSTATE and message"
echo "   40 chairs: within the credit limit, but more than IST has available (BR2)"
as mert.kaya new-order SO-2026-9902 C-003 IST P-CH-001 40
as mert.kaya confirm SO-2026-9902
echo "   9,999 chairs: over the customer's credit limit (BR5)"
as mert.kaya new-order SO-2026-9904 C-003 IST P-CH-001 9999
as mert.kaya confirm SO-2026-9904

step "4. C-002 is not his customer: row-level security refuses the order, the transaction is rolled back"
as mert.kaya new-order SO-2026-9903 C-002 IST P-CH-001 1

step "5. shipping is not a sales clerk's job: no EXECUTE on erp.ship_sales_order"
as mert.kaya ship SO-2026-9901

step "6. warehouse clerk emre.kurt ships it: CALL erp.ship_sales_order(\$1) books the ISSUE and the invoice"
as emre.kurt ship SO-2026-9901

step "7. a receipt larger than the open quantity of the purchase-order line (BR8): CALL erp.receive_purchase_order_line(\$1, \$2)"
as emre.kurt receive 201 1000

step "8. SQL injection: the same input, as a parameter and glued into the SQL text"
as mert.kaya injection-demo "C-003' OR '1'='1"
as mert.kaya injection-demo "x'; DROP TABLE erp.customer; --"

dropdb "$DB"
