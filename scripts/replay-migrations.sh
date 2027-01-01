#!/usr/bin/env bash
# ═════════════════════════════════════════════════════════════════════════════
# Rejoue la chaîne de migrations ProfitPilot sur PostgreSQL 17 (CI / git-bash).
#
# Topologie réelle documentée dans supabase/DATABASE_ARCHITECTURE.md :
#   • Les 8 migrations datées AVANT le 2026-05-26 sont l'historique v1
#     (schéma original supabase/schema.sql) : leurs effets sont REPLIÉS dans la
#     consolidation v2. Elles ne se rejouent PAS sur une base v2 vierge.
#   • Le baseline v2 est constitué des fichiers 20260526_* appliqués dans un
#     ORDRE DE DÉPENDANCE explicite (l'ordre alphabétique brut place
#     audit_fixes avant complete_schema_v2, ce qui est incorrect).
#   • Toutes les migrations de date postérieure (>= 2026-05-27) s'appliquent
#     ensuite dans l'ordre des noms.
#
# Variables : PGHOST PGPORT PGUSER PGDATABASE_ADMIN DB_NAME.
# Base JETABLE (DROP/CREATE). Exit 1 à la première migration en échec.
# ═════════════════════════════════════════════════════════════════════════════
set -uo pipefail

PGHOST="${PGHOST:-127.0.0.1}"
PGPORT="${PGPORT:-5432}"
PGUSER="${PGUSER:-postgres}"
ADMIN_DB="${PGDATABASE_ADMIN:-postgres}"
DB_NAME="${DB_NAME:-profitpilot_rebuild}"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MIG_DIR="$ROOT/supabase/migrations"
BOOTSTRAP="$ROOT/tests/db/bootstrap_supabase.sql"

psql_admin() { psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$ADMIN_DB" -v ON_ERROR_STOP=1 "$@"; }
psql_db()    { psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$DB_NAME" -v ON_ERROR_STOP=1 "$@"; }

echo "==> Recréation de la base jetable '$DB_NAME'"
psql_admin -q -c "DROP DATABASE IF EXISTS $DB_NAME;"
psql_admin -q -c "CREATE DATABASE $DB_NAME;"

echo "==> Bootstrap Supabase (rôles / auth / extensions)"
psql_db -q -f "$BOOTSTRAP"

# Baseline v2 — ordre de dépendance explicite (voir DATABASE_ARCHITECTURE.md).
BASELINE=(
  "20260526_complete_schema_v2.sql"
  "20260526_schema_v3_completion.sql"
  "20260526_accounting_engine_v4.sql"
  "20260526_accounting_engine_v4_supplemental.sql"
  "20260526_audit_fixes.sql"
)

ok=0
failed=""

run_file() {
  local path="$1" name="$2"
  if out="$(psql_db -q -f "$path" 2>&1)"; then
    ok=$((ok+1)); echo "  OK   $name"; return 0
  else
    echo "  FAIL $name"
    echo "$out" | tail -n 18 | sed 's/^/       /'
    failed="$name"; return 1
  fi
}

echo "==> Baseline consolidé v2 (${#BASELINE[@]} fichiers, ordre explicite)"
for name in "${BASELINE[@]}"; do
  if [[ -f "$MIG_DIR/$name" ]]; then
    run_file "$MIG_DIR/$name" "$name" || { echo "==> Échec baseline : $name"; exit 1; }
  else
    echo "  MISSING BASELINE FILE: $name"; exit 1
  fi
done

echo "==> Migrations forward (date > 20260526) dans l'ordre des noms"
shopt -s nullglob
for f in $(ls "$MIG_DIR"/*.sql | sort); do
  name="$(basename "$f")"
  dateprefix="${name:0:8}"
  # Ignore l'ère v1 (avant consolidation) et les fichiers baseline déjà joués.
  if [[ "$dateprefix" < "20260526" || "$dateprefix" == "20260526" ]]; then
    continue
  fi
  run_file "$f" "$name" || break
done

echo
echo "==> Résultat : $ok migration(s) appliquée(s), échec='${failed:-aucun}'"
if [[ -n "$failed" ]]; then
  echo "==> Première migration en échec : $failed"
  exit 1
fi
echo "==> Reconstruction v2 + chaîne forward réussie."
