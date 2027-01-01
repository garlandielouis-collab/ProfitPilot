# ═════════════════════════════════════════════════════════════════════════════
# Rejoue TOUTES les migrations ProfitPilot sur une base PostgreSQL 17 jetable.
#
# Usage (PowerShell) :
#   ./scripts/test-migrations.ps1
#   ./scripts/test-migrations.ps1 -DbName profitpilot_rebuild -Psql "C:\...\psql.exe"
#
# Prérequis : PostgreSQL 17 local, utilisateur postgres, accès sans mot de passe
# (ou PGPASSWORD défini). Le script DROP puis CRÉE la base cible : ne jamais
# pointer vers une base contenant des données conservées.
#
# Sortie : rapport fichier par fichier ; exit code 1 si une migration échoue.
# ═════════════════════════════════════════════════════════════════════════════
param(
  [string]$DbName = "profitpilot_rebuild",
  [string]$Psql   = "psql",
  [string]$Host_   = "127.0.0.1",
  [string]$User    = "postgres",
  [int]$Port       = 5432
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$migDir = Join-Path (Join-Path $root "supabase") "migrations"
$baseline = Join-Path (Join-Path $root "supabase") "schema.sql"
$bootstrap = Join-Path (Join-Path (Join-Path $root "tests") "db") "bootstrap_supabase.sql"

function Invoke-PsqlFile {
  param([string]$Database, [string]$File)
  & $Psql -h $Host_ -p $Port -U $User -d $Database -v ON_ERROR_STOP=1 -q -f $File 2>&1
  return $LASTEXITCODE
}

Write-Host "==> Recréation de la base jetable '$DbName'" -ForegroundColor Cyan
if (-not $env:PGPASSWORD) { $env:PGPASSWORD = "postgres" }
& $Psql -h $Host_ -p $Port -U $User -d postgres -c "DROP DATABASE IF EXISTS $DbName;" | Out-Null
& $Psql -h $Host_ -p $Port -U $User -d postgres -c "CREATE DATABASE $DbName;" | Out-Null
if ($LASTEXITCODE -ne 0) { Write-Error "Impossible de créer la base (vérifiez PGPASSWORD)." ; exit 1 }

Write-Host "==> Bootstrap Supabase (rôles / auth / extensions)" -ForegroundColor Cyan
& $Psql -h $Host_ -p $Port -U $User -d $DbName -v ON_ERROR_STOP=1 -f $bootstrap
if ($LASTEXITCODE -ne 0) { Write-Error "Bootstrap en échec." ; exit 1 }

# Le dépôt conserve le schéma initial (pré-2026-05-26) dans supabase/schema.sql.
# Les premières migrations historiques (2025-2026) supposent ces tables présentes :
# c'est la baseline réelle avant la consolidation 20260526_complete_schema_v2.
if (Test-Path $baseline) {
  Write-Host "==> Baseline supabase/schema.sql" -ForegroundColor Cyan
  $baseOut = & $Psql -h $Host_ -p $Port -U $User -d $DbName -v ON_ERROR_STOP=1 -q -f $baseline 2>&1
  if ($LASTEXITCODE -ne 0) {
    Write-Host "Baseline schema.sql en échec :" -ForegroundColor Red
    $baseOut | Select-Object -Last 15 | ForEach-Object { Write-Host "  $_" -ForegroundColor Yellow }
    exit 1
  }
}

$files = Get-ChildItem (Join-Path $migDir "*.sql") | Sort-Object Name
Write-Host "==> $($files.Count) migrations à appliquer dans l'ordre" -ForegroundColor Cyan

$failed = @()
$ok = 0
foreach ($f in $files) {
  $out = & $Psql -h $Host_ -p $Port -U $User -d $DbName -v ON_ERROR_STOP=1 -q -f $f.FullName 2>&1
  if ($LASTEXITCODE -eq 0) {
    $ok++
    Write-Host ("  OK   {0}" -f $f.Name) -ForegroundColor Green
  } else {
    Write-Host ("  FAIL {0}" -f $f.Name) -ForegroundColor Red
    $out | Select-Object -Last 12 | ForEach-Object { Write-Host "       $_" -ForegroundColor Yellow }
    $failed += $f.Name
    # On s'arrête à la première migration cassée : les suivantes dépendent
    # souvent de ses objets et produiraient des erreurs en cascade.
    break
  }
}

Write-Host ""
Write-Host "==> Résultat : $ok migration(s) appliquée(s), $($failed.Count) échec(s)" -ForegroundColor Cyan
if ($failed.Count -gt 0) {
  Write-Host ("==> Première migration en échec : {0}" -f $failed[0]) -ForegroundColor Red
  exit 1
}
Write-Host "==> Reconstruction complète réussie." -ForegroundColor Green
exit 0
