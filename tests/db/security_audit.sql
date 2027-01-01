-- ═══════════════════════════════════════════════════════════════════════════════
-- AUDIT SÉCURITÉ SQL — ProfitPilot Database Reliability
--
-- Lecture seule (catalogues PostgreSQL). Exécutable sur toute base ayant appliqué
-- les migrations :
--   psql -d <db> -f tests/db/security_audit.sql
--
-- Il ne dépend d'aucune donnée métier. Il signale les écarts aux contrats
-- Tenant Security :
--   A. Fonctions SECURITY DEFINER sans search_path verrouillé (risque de hijack).
--   B. Tables métier sensibles sans RLS activé.
--   C. Fonctions sensibles (paiement / stock / finance / tenant) exposées à PUBLIC.
--   D. Politiques RLS manquantes sur des tables tenant (RLS activé mais 0 policy).
--
-- Chaque requête retourne des lignes « À CORRIGER ». Une sortie vide = conforme
-- pour le contrôle concerné.
-- ═══════════════════════════════════════════════════════════════════════════════

\echo '=== A. Fonctions SECURITY DEFINER sans search_path explicite ==='
SELECT n.nspname AS schema, p.proname AS function_name,
       pg_get_function_identity_arguments(p.oid) AS args
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE p.prosecdef = true
  AND n.nspname = 'public'
  AND NOT EXISTS (
    SELECT 1 FROM unnest(COALESCE(p.proconfig, ARRAY[]::text[])) cfg
    WHERE cfg LIKE 'search_path=%'
  )
ORDER BY p.proname;

\echo '=== B. Tables métier sensibles sans RLS (relrowsecurity = false) ==='
SELECT n.nspname AS schema, c.relname AS table_name
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE c.relkind = 'r'
  AND n.nspname = 'public'
  AND c.relname IN (
    'businesses','business_members','customers','sales','sale_items','sale_payments',
    'products','warehouses','warehouse_stock','inventory_movements','stock_operations',
    'expenses','purchases','suppliers','customer_transactions','journal_entries',
    'journal_entry_lines','invoices','payments','subscriptions','employees'
  )
  AND c.relrowsecurity = false
ORDER BY c.relname;

\echo '=== C. Fonctions sensibles exposées à PUBLIC (EXECUTE) ==='
SELECT n.nspname AS schema, p.proname AS function_name,
       pg_get_function_identity_arguments(p.oid) AS args
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
JOIN pg_roles r ON r.rolname = 'public'
WHERE n.nspname = 'public'
  AND (
    p.proname LIKE 'fn_record_sale_payment%'
    OR p.proname LIKE 'fn_refund_sale_payment%'
    OR p.proname LIKE 'fn_cancel_sale%'
    OR p.proname LIKE 'fn_stock_%'
    OR p.proname LIKE 'fn_financial_intelligence%'
    OR p.proname LIKE 'fn_set_product_stock_absolute%'
  )
  AND has_function_privilege('PUBLIC', p.oid, 'EXECUTE')
ORDER BY p.proname;

\echo '=== D. Tables tenant avec RLS activé mais AUCUNE politique ==='
SELECT n.nspname AS schema, c.relname AS table_name
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE c.relkind = 'r'
  AND n.nspname = 'public'
  AND c.relrowsecurity = true
  AND c.relname IN (
    'businesses','business_members','customers','sales','sale_items','sale_payments',
    'products','warehouses','warehouse_stock','inventory_movements','stock_operations',
    'expenses','purchases','suppliers','customer_transactions','journal_entries',
    'journal_entry_lines','invoices','payments','subscriptions','employees'
  )
  AND NOT EXISTS (
    SELECT 1 FROM pg_policy pol WHERE pol.polrelid = c.oid
  )
ORDER BY c.relname;

\echo '=== E. Synthèse des rôles applicatifs ==='
SELECT rolname,
       rolcanlogin AS can_login,
       rolbypassrls AS bypass_rls
FROM pg_roles
WHERE rolname IN ('anon','authenticated','service_role','postgres')
ORDER BY rolname;
