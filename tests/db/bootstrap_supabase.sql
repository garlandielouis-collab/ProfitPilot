-- ═══════════════════════════════════════════════════════════════════════════════
-- Bootstrap Supabase-compatible pour rejouer les migrations ProfitPilot sur un
-- PostgreSQL 17 local NU (sans la plateforme Supabase).
--
-- À exécuter UNE FOIS sur une base jetable AVANT le dossier migrations/.
-- Idempotent : relançable sans erreur.
--
-- Ce bootstrap ne crée AUCUNE table métier : il fournit uniquement les rôles,
-- le schéma `auth` minimal et les fonctions d'identité référencés par les
-- migrations (auth.uid(), auth.role()), ainsi que les extensions contrib.
-- ═══════════════════════════════════════════════════════════════════════════════

-- ── Extensions ────────────────────────────────────────────────────────────────
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "pgcrypto";
CREATE EXTENSION IF NOT EXISTS "pg_trgm";
CREATE EXTENSION IF NOT EXISTS "unaccent";

-- ── Rôles Supabase (NOLOGIN : utilisés comme cibles de GRANT, pas pour se connecter) ─
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    CREATE ROLE anon NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
    CREATE ROLE authenticated NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
    CREATE ROLE service_role NOLOGIN BYPASSRLS;
  END IF;
  -- Le rôle de migration local (postgres) a besoin des mêmes droits applicatifs.
  GRANT anon, authenticated, service_role TO CURRENT_USER;
END $$;

-- ── Schéma auth minimal ───────────────────────────────────────────────────────
CREATE SCHEMA IF NOT EXISTS auth;

CREATE TABLE IF NOT EXISTS auth.users (
  id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  instance_id         UUID,
  email               TEXT,
  encrypted_password  TEXT,
  email_confirmed_at  TIMESTAMPTZ,
  raw_app_meta_data   JSONB DEFAULT '{}'::jsonb,
  raw_user_meta_data  JSONB DEFAULT '{}'::jsonb,
  created_at          TIMESTAMPTZ DEFAULT NOW(),
  updated_at          TIMESTAMPTZ DEFAULT NOW()
);

-- Fonctions d'identité compatibles avec les politiques RLS des migrations.
-- En migration/replay, le réglage JWT est absent → auth.uid() = NULL, ce qui
-- correspond au comportement attendu pour la création des objets (les policies
-- ne sont pas évaluées pendant les DDL).
CREATE OR REPLACE FUNCTION auth.uid()
RETURNS UUID
LANGUAGE sql
STABLE
AS $$
  SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid;
$$;

CREATE OR REPLACE FUNCTION auth.role()
RETURNS TEXT
LANGUAGE sql
STABLE
AS $$
  SELECT COALESCE(NULLIF(current_setting('request.jwt.claim.role', true), ''), 'anon')::text;
$$;

-- Certaines migrations révoquent/accordent sur le schéma auth ; garder l'usage.
GRANT USAGE ON SCHEMA auth TO anon, authenticated, service_role;
GRANT SELECT ON auth.users TO anon, authenticated, service_role;
