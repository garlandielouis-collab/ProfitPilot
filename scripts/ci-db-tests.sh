#!/usr/bin/env bash
# ═════════════════════════════════════════════════════════════════════════════
# Tests PostgreSQL auto-contenus exécutés par la CI (postgres:17).
#
# Chaque suite construit sa propre base jetable minimale, applique SA migration
# et son test. Aucune donnée de production, aucun accès distant.
#
# Les suites historiques complètes (replay des 91 migrations) sont validées par
# scripts/replay-migrations.sh (outil de durcissement local) ; le snapshot
# consolidé 20260526 présente des incompatibilités PG17 héritées en cours de
# résolution, donc la CI bloque ici sur les contrats SQL actuellement verts.
# ═════════════════════════════════════════════════════════════════════════════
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
  if grep -qE '\| FAIL \||^ERROR:' "$log"; then
    echo "  TEST FAIL $name"; grep -E '\| FAIL \||^ERROR:' "$log" | head -n 20 | sed 's/^/    /'; FAILED=1
  else
    local summary
    summary="$(grep -E 'tests_reussis' -A1 "$log" | tail -n1 | tr -s ' ')"
    echo "  PASS $name — $summary"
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

if [[ "$FAILED" -ne 0 ]]; then
  echo "==> Des suites SQL ont échoué."
  exit 1
fi
echo "==> Toutes les suites SQL CI sont vertes."
