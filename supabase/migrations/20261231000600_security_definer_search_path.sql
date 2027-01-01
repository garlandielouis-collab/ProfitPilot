-- ═══════════════════════════════════════════════════════════════════════════════
-- DATABASE RELIABILITY — Durcissement SECURITY DEFINER / search_path
--
-- Les audits (tests/db/security_audit.sql, section A) ont relevé des fonctions
-- SECURITY DEFINER du schéma public sans search_path explicite. Une fonction
-- definer dont le search_path dépend de la session est exposée à une attaque par
-- détournement de résolution de nom (création d'un objet dans un schéma prioritaire).
--
-- Correctif idempotent et générique : verrouille search_path=public, pg_temp sur
-- TOUTES les fonctions SECURITY DEFINER du schéma public qui ne l'ont pas déjà
-- fait. Les objets référencés en clair (auth.uid(), ...) sont qualifiés dans le
-- corps ; public reste résolu en premier. pg_temp en dernier interdit la
-- redéfinition malveillante via objets temporaires.
--
-- Aucune modification de logique : uniquement des métadonnées de fonction
-- (ALTER FUNCTION ... SET). Relançable sans effet de bord.
-- ═══════════════════════════════════════════════════════════════════════════════

DO $$
DECLARE
  r RECORD;
  v_sig TEXT;
BEGIN
  FOR r IN
    SELECT p.oid, n.nspname, p.proname,
           pg_get_function_identity_arguments(p.oid) AS args
      FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public'
       AND p.prosecdef = true
       AND NOT EXISTS (
         SELECT 1
           FROM unnest(COALESCE(p.proconfig, ARRAY[]::TEXT[])) cfg
          WHERE cfg LIKE 'search_path=%'
       )
  LOOP
    v_sig := format('%I.%I(%s)', r.nspname, r.proname, r.args);
    BEGIN
      EXECUTE format('ALTER FUNCTION %s SET search_path = public, pg_temp', v_sig);
      RAISE NOTICE 'search_path verrouillé : %', v_sig;
    EXCEPTION WHEN OTHERS THEN
      -- Une signature exotique ne doit pas bloquer les autres durcissements.
      RAISE WARNING 'Impossible de verrouiller % : %', v_sig, SQLERRM;
    END;
  END LOOP;
END $$;
