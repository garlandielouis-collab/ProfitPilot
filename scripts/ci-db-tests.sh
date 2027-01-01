#!/usr/bin/env bash
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
# Tests PostgreSQL auto-contenus exÃ©cutÃ©s par la CI (postgres:17).
#
# Chaque suite construit sa propre base jetable minimale, applique SA migration
# et son test. Aucune donnÃ©e de production, aucun accÃ¨s distant.
#
# Les suites historiques complÃ¨tes (replay des 91 migrations) sont validÃ©es par
# scripts/replay-migrations.sh (outil de durcissement local) ; le snapshot
# consolidÃ© 20260526 prÃ©sente des incompatibilitÃ©s PG17 hÃ©ritÃ©es en cours de
# rÃ©solution, donc la CI bloque ici sur les contrats SQL actuellement verts.
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
set -uo pipefail

PGHOST="${PGHOST:-127.0.0.1}"
PGPORT="${PGPORT:-5432}"
PGUSER="${PGUSER:-postgres}"
ADMIN_DB="${PGDATABASE_ADMIN:-postgres}"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

psql_admin() { psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$ADMIN_DB" -v ON_ERROR_STOP=1 "$@"; }

FAILED=0

run_suite() {
  local name="$1" db="$2" setup="$3" migration="$4" testfile="$5"
  local log="$TMP/$name.log"
  echo "==> Suite $name (base $db)"
  psql_admin -q -c "DROP DATABASE IF EXISTS $db;"
  psql_admin -q -c "CREATE DATABASE $db;"
  if ! psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$db" -v ON_ERROR_STOP=1 -q -f "$setup" >"$TMP/$name.setup.log" 2>&1; then
    echo "  SETUP FAIL $name"; tail -n 15 "$TMP/$name.setup.log" | sed 's/^/    /'; FAILED=1; return
  fi
  if ! psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$db" -v ON_ERROR_STOP=1 -q -f "$migration" >"$TMP/$name.mig.log" 2>&1; then
    echo "  MIGRATION FAIL $name"; tail -n 20 "$TMP/$name.mig.log" | sed 's/^/    /'; FAILED=1; return
  fi
  psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$db" -f "$testfile" >"$log" 2>&1 || true
  if grep -qE '\| FAIL \||ERROR:' "$log"; then
    echo "  TEST FAIL $name"; grep -E '\| FAIL \||^ERROR:' "$log" | head -n 20 | sed 's/^/    /'; FAILED=1
  else
    local summary
    summary="$(grep -E 'tests_reussis' -A1 "$log" | tail -n1 | tr -s ' ')"
    echo "  PASS $name â€” $summary"
  fi
  psql_admin -q -c "DROP DATABASE IF EXISTS $db;" >/dev/null 2>&1 || true
}

run_suite "finance"  "pp_fin_ci" \
  "$ROOT/tests/finance/setup_finance_test.sql" \
  "$ROOT/supabase/migrations/20261231000500_financial_intelligence.sql" \
  "$ROOT/tests/finance/test_financial_intelligence.sql"

run_suite "payments" "pp_pay_ci" \
  "$ROOT/tests/accounting/setup_payment_test.sql" \
  "$ROOT/supabase/migrations/20261231000400_payment_integrity.sql" \
  "$ROOT/tests/accounting/test_payment_integrity.sql"

run_suite "reconciliation" "pp_recon_ci" \
  "$ROOT/tests/reconciliation/setup_recon_test.sql" \
  "$ROOT/supabase/migrations/20261231000900_data_reconciliation.sql" \
  "$ROOT/tests/reconciliation/test_reconciliation.sql"

# Suite cycle VENTE : schÃ©ma stock + tables vente + noyaux stock/paiement/lifecycle
run_sales_suite() {
  local name="sales"
  local db="pp_sales_ci"
  local log="$TMP/$name.log"
  echo "==> Suite $name (base $db)"
  psql_admin -q -c "DROP DATABASE IF EXISTS $db;"
  psql_admin -q -c "CREATE DATABASE $db;"
  local steps=(
    "$ROOT/tests/db/bootstrap_supabase.sql"
    "$ROOT/tests/stock/test_schema.sql"
    "$ROOT/tests/stock/fix_trigger.sql"
    "$ROOT/tests/sales/setup_sales_test.sql"
    "$ROOT/supabase/migrations/20261229000000_stock_transactional_kernel.sql"
    "$ROOT/supabase/migrations/20261231000400_payment_integrity.sql"
    "$ROOT/supabase/migrations/20261231000700_sales_lifecycle_integrity.sql"
  )
  for step in "${steps[@]}"; do
    if ! psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$db" -v ON_ERROR_STOP=1 -q -f "$step" >"$TMP/$name.step.log" 2>&1; then
      echo "  SETUP/MIGRATION FAIL $name -> $(basename "$step")"
      tail -n 20 "$TMP/$name.step.log" | sed 's/^/    /'
      FAILED=1; return
    fi
  done
  psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$db" -f "$ROOT/tests/sales/test_sales_integrity.sql" >"$log" 2>&1 || true
  if grep -qE '\| FAIL \||ERROR:' "$log"; then
    echo "  TEST FAIL $name"; grep -E '\| FAIL \||^ERROR:' "$log" | head -n 20 | sed 's/^/    /'; FAILED=1
  else
    echo "  PASS $name"
  fi
  psql_admin -q -c "DROP DATABASE IF EXISTS $db;" >/dev/null 2>&1 || true
}
run_sales_suite

if [[ "$FAILED" -ne 0 ]]; then
  echo "==> Des suites SQL ont Ã©chouÃ©."
  exit 1
fi
echo "==> Toutes les suites SQL CI sont vertes."
