-- ============================================================================
-- Déploiement de la sécurité tenant sur une base PostgreSQL JETABLE.
--
-- Usage : psql -h 127.0.0.1 -U pp_deploy -d profitpilot_tenant_test_XXXX
--         -v ON_ERROR_STOP=1 -f tests/postgres/tenant-security-deploy.sql
--
-- NE JAMAIS EXECUTER SUR LA PRODUCTION.
-- ============================================================================

\set ON_ERROR_STOP on

-- 0. Garde-fou d'environnement : refuse les contextes ambigus.
--
-- Vérifications :
--   - Nom de la base doit correspondre au pattern profitpilot_tenant_test_%
--   - Connexion TCP obligatoire sur localhost (refuse socket Unix et distant)
--   - Rôle courant ne doit pas être superuser ni BYPASSRLS
-- ============================================================================
DO $$
DECLARE
  v_client inet;
  v_is_super boolean;
  v_has_bypassrls boolean;
BEGIN
  -- 0.1 Nom de base jetable obligatoire
  IF current_database() NOT LIKE 'profitpilot_tenant_test_%' THEN
    RAISE EXCEPTION 'DEPLOY_REQUIRES_DISPOSABLE_DATABASE_NAME';
  END IF;

  -- 0.2 Adresse client : obligatoire (refuse socket Unix) et locale uniquement
  SELECT inet_client_addr() INTO v_client;
  IF v_client IS NULL THEN
    RAISE EXCEPTION 'DEPLOY_REQUIRES_TCP_CONNECTION';
  END IF;
  IF v_client NOT IN ('127.0.0.1'::inet, '::1'::inet) THEN
    RAISE EXCEPTION 'DEPLOY_REQUIRES_LOCALHOST_CONNECTION';
  END IF;

  -- 0.3 Le rôle courant ne doit pas être superuser
  SELECT rolsuper INTO v_is_super
  FROM pg_catalog.pg_roles WHERE rolname = current_user;
  IF v_is_super THEN
    RAISE EXCEPTION 'DEPLOY_REQUIRES_NON_SUPERUSER_ROLE';
  END IF;

  -- 0.4 Le rôle courant ne doit pas avoir BYPASSRLS
  SELECT rolbypassrls INTO v_has_bypassrls
  FROM pg_catalog.pg_roles WHERE rolname = current_user;
  IF v_has_bypassrls THEN
    RAISE EXCEPTION 'DEPLOY_REQUIRES_NO_BYPASSRLS_ROLE';
  END IF;
END;
$$;

-- 1. Fixture de base (rôles, tables, auth, politiques RLS minimales)
\ir tenant-security-fixture.sql

-- 2. Migration de sécurité tenant (délégation, quarantaine, protections membres)
\ir ../../supabase/migrations/20261215200000_tenant_membership_invitation_security.sql

-- 3. Confirmation : les trois tables de sécurité existent
DO $$
DECLARE v_count int;
BEGIN
  SELECT count(*) INTO v_count
  FROM pg_catalog.pg_class c
  JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public'
    AND c.relname IN ('invitation_review_delegations',
                      'invitation_security_reviews',
                      'invitation_security_events');

  IF v_count <> 3 THEN
    RAISE EXCEPTION 'SECURITY_TABLES_MISSING: expected 3, found %', v_count;
  END IF;
END;
$$;

SELECT 'DEPLOY_OK' AS etape;
