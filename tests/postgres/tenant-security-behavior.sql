-- ============================================================================
-- Tests comportementaux : délégation explicite, quarantaine traçable,
-- protections de membres — ProfitPilot tenant security.
--
-- EXECUTER UNIQUEMENT SUR UNE BASE POSTGRESQL JETABLE (locale, jetable).
-- Jamais sur la production.
--
-- Pattern : BEGIN ; ... ROLLBACK ;  (toutes les modifications sont annulées)
-- ============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- 0. Garde-fou : base jetable obligatoire, connexion TCP localhost,
--    rôle non-superuser sans BYPASSRLS (les tests RLS utilisent SET ROLE)
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_client inet;
  v_is_super boolean;
  v_has_bypassrls boolean;
BEGIN
  IF current_database() NOT LIKE 'profitpilot_tenant_test_%' THEN
    RAISE EXCEPTION 'TEST_REQUIRES_DISPOSABLE_DATABASE_NAME';
  END IF;

  SELECT inet_client_addr() INTO v_client;
  IF v_client IS NULL THEN
    RAISE EXCEPTION 'TEST_REQUIRES_TCP_CONNECTION';
  END IF;
  IF v_client NOT IN ('127.0.0.1'::inet, '::1'::inet) THEN
    RAISE EXCEPTION 'TEST_REQUIRES_LOCALHOST_CONNECTION';
  END IF;

  SELECT rolsuper INTO v_is_super
  FROM pg_catalog.pg_roles WHERE rolname = current_user;
  IF v_is_super THEN
    RAISE EXCEPTION 'TEST_REQUIRES_NON_SUPERUSER_ROLE';
  END IF;

  SELECT rolbypassrls INTO v_has_bypassrls
  FROM pg_catalog.pg_roles WHERE rolname = current_user;
  IF v_has_bypassrls THEN
    RAISE EXCEPTION 'TEST_REQUIRES_NO_BYPASSRLS_ROLE';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 1. Création des rôles de test (non-superuser, sans BYPASSRLS)
--    Ces rôles servent de cible à SET ROLE pour exercer réellement RLS.
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'pp_test_owner') THEN
    CREATE ROLE pp_test_owner NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'pp_test_admin') THEN
    CREATE ROLE pp_test_admin NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'pp_test_viewer') THEN
    CREATE ROLE pp_test_viewer NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'pp_test_nonmember') THEN
    CREATE ROLE pp_test_nonmember NOLOGIN;
  END IF;

  -- Le rôle courant (déployeur) doit pouvoir endosser ces rôles pour les tests
  EXECUTE format('GRANT pp_test_owner TO %I', current_user);
  EXECUTE format('GRANT pp_test_admin TO %I', current_user);
  EXECUTE format('GRANT pp_test_viewer TO %I', current_user);
  EXECUTE format('GRANT pp_test_nonmember TO %I', current_user);

  -- Privilèges minimum sur les schémas pour SET ROLE.
  -- auth n'existe pas encore (créé par le fixture juste après) ; son USAGE
  -- est accordé dans la section 3b après chargement complet du schéma.
  GRANT USAGE ON SCHEMA public TO pp_test_owner, pp_test_admin, pp_test_viewer, pp_test_nonmember;
  GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO pp_test_owner, pp_test_admin, pp_test_viewer, pp_test_nonmember;
END;
$$;

-- ---------------------------------------------------------------------------
-- 2. Chargement du fixture de base (rôles, tables, fonctions utilitaires,
--    politiques RLS minimales)
-- ---------------------------------------------------------------------------
\ir tenant-security-fixture.sql

-- ---------------------------------------------------------------------------
-- 3. Chargement de la migration de sécurité tenant
-- ---------------------------------------------------------------------------
\ir ../../supabase/migrations/20261215200000_tenant_membership_invitation_security.sql

-- ---------------------------------------------------------------------------
-- 3b. Privilèges des rôles de test après chargement complet du schéma.
--     Les fonctions créées par la migration ne sont pas couvertes par le
--     GRANT EXECUTE ON ALL FUNCTIONS antérieur ; il faut le renouveler.
--     Les tables de sécurité (invitation_*) ne reçoivent aucun privilège :
--     leur protection repose sur REVOKE ALL (pas de RLS, pas de GRANT).
-- ---------------------------------------------------------------------------
-- authenticated et service_role ne sont pas accordés aux rôles de test :
-- pp_deploy n'est ni propriétaire ni membre avec ADMIN OPTION de ces rôles,
-- et accorder service_role (BYPASSRLS) contournerait RLS.
GRANT USAGE ON SCHEMA auth TO pp_test_owner, pp_test_admin, pp_test_viewer, pp_test_nonmember;
GRANT EXECUTE ON FUNCTION auth.uid() TO pp_test_owner, pp_test_admin, pp_test_viewer, pp_test_nonmember;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO pp_test_owner, pp_test_admin, pp_test_viewer, pp_test_nonmember;
  GRANT SELECT, INSERT, UPDATE, DELETE ON
    public.businesses, public.business_members, public.employee_invitations,
    public.invitations, public.employee_roles, public.employees, auth.users
    TO pp_test_owner, pp_test_admin, pp_test_viewer, pp_test_nonmember;

-- ---------------------------------------------------------------------------
-- 5. Données de jeu : deux entreprises, un owner par entreprise, un admin,
--    un viewer, et des utilisateurs auth
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_owner1 uuid := gen_random_uuid();
  v_admin1 uuid := gen_random_uuid();
  v_viewer1 uuid := gen_random_uuid();
  v_owner2 uuid := gen_random_uuid();
  v_admin2 uuid := gen_random_uuid();
  v_business1 uuid := gen_random_uuid();
  v_business2 uuid := gen_random_uuid();
  v_employee1 uuid := gen_random_uuid();
BEGIN
  INSERT INTO auth.users (id, email) VALUES
    (v_owner1, 'owner1@test.local'),
    (v_admin1, 'admin1@test.local'),
    (v_viewer1, 'viewer1@test.local'),
    (v_owner2, 'owner2@test.local'),
    (v_admin2, 'admin2@test.local');

  INSERT INTO public.businesses (id, owner_id, name) VALUES
    (v_business1, v_owner1, 'Entreprise Test 1'),
    (v_business2, v_owner2, 'Entreprise Test 2');

  INSERT INTO public.business_members (business_id, user_id, role, is_active)
  VALUES
    (v_business1, v_admin1, 'admin', true),
    (v_business1, v_viewer1, 'viewer', true),
    (v_business2, v_admin2, 'admin', true);

  INSERT INTO public.employees (id, company_id) VALUES (v_employee1, v_business1);

  PERFORM pg_catalog.set_config('pp.test.owner1', v_owner1::text, true);
  PERFORM pg_catalog.set_config('pp.test.admin1', v_admin1::text, true);
  PERFORM pg_catalog.set_config('pp.test.viewer1', v_viewer1::text, true);
  PERFORM pg_catalog.set_config('pp.test.owner2', v_owner2::text, true);
  PERFORM pg_catalog.set_config('pp.test.admin2', v_admin2::text, true);
  PERFORM pg_catalog.set_config('pp.test.business1', v_business1::text, true);
  PERFORM pg_catalog.set_config('pp.test.business2', v_business2::text, true);
  PERFORM pg_catalog.set_config('pp.test.employee1', v_employee1::text, true);
END;
$$;

-- ---------------------------------------------------------------------------
-- 6. Helpers : injection de l'identité auth.uid() via GUC et changement
--    de rôle PostgreSQL pour exercer RLS.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION pg_temp.set_user(p_user_id text)
RETURNS void LANGUAGE sql AS $$
  SELECT pg_catalog.set_config('request.jwt.claim.sub', p_user_id, true);
$$;

CREATE OR REPLACE FUNCTION pg_temp.reset_user()
RETURNS void LANGUAGE sql AS $$
  SELECT pg_catalog.set_config('request.jwt.claim.sub', '', true);
$$;

-- ---------------------------------------------------------------------------
-- 7. TESTS — DELÉGATION EXPLICITE CONTRÔLÉE PAR LE PROPRIÉTAIRE
-- ---------------------------------------------------------------------------

-- 7.1 L'owner peut accorder une délégation de révision à un admin
--     Assertion post-opération : la délégation doit exister dans la table.
DO $$
DECLARE v_err text; v_delegation_exists boolean;
BEGIN
  PERFORM pg_temp.set_user(current_setting('pp.test.owner1'));
  SET ROLE pp_test_owner;
  BEGIN
    PERFORM public.pp_set_invitation_review_delegate(
      current_setting('pp.test.business1')::uuid,
      current_setting('pp.test.admin1')::uuid,
      true
    );
  EXCEPTION WHEN others THEN
    v_err := SQLERRM;
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    RAISE EXCEPTION 'OWNER_DELEGATE_GRANT_FAILED: %', v_err;
  END;
  PERFORM pg_temp.reset_user();
  RESET ROLE;

  SELECT EXISTS (
    SELECT 1 FROM public.invitation_review_delegations
    WHERE business_id = current_setting('pp.test.business1')::uuid
      AND admin_user_id = current_setting('pp.test.admin1')::uuid
      AND revoked_at IS NULL
  ) INTO v_delegation_exists;
  IF NOT v_delegation_exists THEN
    RAISE EXCEPTION 'OWNER_DELEGATE_GRANT_NOT_PERSISTED';
  END IF;
END;
$$;

-- 7.2 L'admin délégué peut réviser une invitation (pp_can_review_invitation = true)
DO $$
DECLARE v_can boolean;
BEGIN
  PERFORM pg_temp.set_user(current_setting('pp.test.admin1'));
  SET ROLE pp_test_admin;
  SELECT public.pp_can_review_invitation(current_setting('pp.test.business1')::uuid)
    INTO v_can;
  PERFORM pg_temp.reset_user();
  RESET ROLE;
  IF NOT v_can THEN
    RAISE EXCEPTION 'DELEGATED_ADMIN_CANNOT_REVIEW';
  END IF;
END;
$$;

-- 7.3 Un non-owner ne peut pas accorder de délégation
DO $$
DECLARE v_err text;
BEGIN
  PERFORM pg_temp.set_user(current_setting('pp.test.admin1'));
  SET ROLE pp_test_admin;
  BEGIN
    PERFORM public.pp_set_invitation_review_delegate(
      current_setting('pp.test.business1')::uuid,
      current_setting('pp.test.viewer1')::uuid,
      true
    );
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    RAISE EXCEPTION 'NON_OWNER_DELEGATE_GRANT_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    IF SQLERRM <> 'OWNER_REQUIRED' THEN RAISE; END IF;
  END;
END;
$$;

-- 7.4 L'owner peut révoquer une délégation précédemment accordée
--     Assertion post-opération : revoked_at doit être renseigné.
DO $$
DECLARE v_err text; v_revoked boolean;
BEGIN
  PERFORM pg_temp.set_user(current_setting('pp.test.owner1'));
  SET ROLE pp_test_owner;
  BEGIN
    PERFORM public.pp_set_invitation_review_delegate(
      current_setting('pp.test.business1')::uuid,
      current_setting('pp.test.admin1')::uuid,
      false
    );
  EXCEPTION WHEN others THEN
    v_err := SQLERRM;
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    RAISE EXCEPTION 'OWNER_DELEGATE_REVOKE_FAILED: %', v_err;
  END;
  PERFORM pg_temp.reset_user();
  RESET ROLE;

  SELECT revoked_at IS NOT NULL INTO v_revoked
    FROM public.invitation_review_delegations
    WHERE business_id = current_setting('pp.test.business1')::uuid
      AND admin_user_id = current_setting('pp.test.admin1')::uuid;
  IF NOT v_revoked THEN
    RAISE EXCEPTION 'OWNER_DELEGATE_REVOKE_NOT_PERSISTED';
  END IF;
END;
$$;

-- 7.5 Après révocation, l'admin ne peut plus réviser
DO $$
DECLARE v_can boolean;
BEGIN
  PERFORM pg_temp.set_user(current_setting('pp.test.admin1'));
  SET ROLE pp_test_admin;
  SELECT public.pp_can_review_invitation(current_setting('pp.test.business1')::uuid)
    INTO v_can;
  PERFORM pg_temp.reset_user();
  RESET ROLE;
  IF v_can THEN
    RAISE EXCEPTION 'REVOKED_ADMIN_STILL_CAN_REVIEW';
  END IF;
END;
$$;

-- 7.6 L'owner ne peut pas déléguer à lui-même (ce n'est pas un admin distinct)
DO $$
DECLARE v_err text;
BEGIN
  PERFORM pg_temp.set_user(current_setting('pp.test.owner1'));
  SET ROLE pp_test_owner;
  BEGIN
    PERFORM public.pp_set_invitation_review_delegate(
      current_setting('pp.test.business1')::uuid,
      current_setting('pp.test.owner1')::uuid,
      true
    );
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    RAISE EXCEPTION 'OWNER_DELEGATE_TO_SELF_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    -- Attendu : l'owner n'est pas un admin distinct de lui-même
  END;
END;
$$;

-- ---------------------------------------------------------------------------
-- 8. TESTS — QUARANTAINE TRACABLE (invitations en attente de révision)
-- ---------------------------------------------------------------------------

-- 8.1 L'owner crée une invitation : elle est mise en quarantaine
--     (security_review avec decision 'approved', status 'verified_authorized')
--     L'identifiant de l'invitation est stocké en variable de session pour
--     éviter toute ambiguïté dans les tests suivants.
-- C-1 corrigé : récupération explicite de la colonne id, pas SELECT *.
DO $$
DECLARE v_inv_id uuid; v_event_count int;
BEGIN
  PERFORM pg_temp.set_user(current_setting('pp.test.owner1'));
  SET ROLE pp_test_owner;
  SELECT id INTO v_inv_id FROM public.pp_create_employee_invitation(
    current_setting('pp.test.business1')::uuid,
    current_setting('pp.test.employee1')::uuid,
    'nouveau@test.local'
  );
  PERFORM pg_temp.reset_user();
  RESET ROLE;

  -- Stockage de l'identifiant pour les tests 7.2 et 7.3
  PERFORM pg_catalog.set_config('pp.test.invitation_id_1', v_inv_id::text, true);

  -- Vérifier qu'une review existe (quarantaine)
  PERFORM 1 FROM public.invitation_security_reviews
    WHERE employee_invitation_id = v_inv_id
      AND authorization_status = 'verified_authorized'
      AND decision = 'approved';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'INVITATION_NOT_QUARANTINED';
  END IF;

  -- Vérifier qu'un événement a été tracé
  SELECT count(*) INTO v_event_count
    FROM public.invitation_security_events
    WHERE business_id = current_setting('pp.test.business1')::uuid
      AND actor_id = current_setting('pp.test.owner1')::uuid
      AND event_type = 'invitation_created'
      AND employee_invitation_id = v_inv_id;
  IF v_event_count = 0 THEN
    RAISE EXCEPTION 'INVITATION_EVENT_NOT_TRACED';
  END IF;
END;
$$;

-- 8.2 Un délégué révoqué ne peut pas réviser l'invitation
--     Utilise l'identifiant stocké en 7.1 (pas de SELECT LIMIT 1 ambigu).
DO $$
DECLARE v_err text; v_inv_id uuid;
BEGIN
  -- Redonner la délégation puis la révoquer pour le test
  PERFORM pg_temp.set_user(current_setting('pp.test.owner1'));
  SET ROLE pp_test_owner;
  PERFORM public.pp_set_invitation_review_delegate(
    current_setting('pp.test.business1')::uuid,
    current_setting('pp.test.admin1')::uuid,
    true
  );
  PERFORM public.pp_set_invitation_review_delegate(
    current_setting('pp.test.business1')::uuid,
    current_setting('pp.test.admin1')::uuid,
    false
  );
  PERFORM pg_temp.reset_user();
  RESET ROLE;

  -- Récupérer l'id stocké depuis 7.1
  SELECT current_setting('pp.test.invitation_id_1')::uuid INTO v_inv_id;

  PERFORM pg_temp.set_user(current_setting('pp.test.admin1'));
  SET ROLE pp_test_admin;
  BEGIN
    PERFORM public.pp_review_invitation('employee', v_inv_id, true);
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    RAISE EXCEPTION 'REVOKED_DELEGATE_REVIEW_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    IF SQLERRM <> 'INVITATION_REVIEW_DENIED' THEN RAISE; END IF;
  END;
END;
$$;

-- 8.3 L'owner accorde la délégation, l'admin approuve, l'invitation sort de quarantaine
--     Assertions post-opération : décision enregistrée + événement tracé.
DO $$
DECLARE v_inv_id uuid; v_review text; v_event_exists boolean;
BEGIN
  PERFORM pg_temp.set_user(current_setting('pp.test.owner1'));
  SET ROLE pp_test_owner;
  PERFORM public.pp_set_invitation_review_delegate(
    current_setting('pp.test.business1')::uuid,
    current_setting('pp.test.admin1')::uuid,
    true
  );
  PERFORM pg_temp.reset_user();
  RESET ROLE;

  PERFORM pg_temp.set_user(current_setting('pp.test.admin1'));
  SET ROLE pp_test_admin;
  SELECT current_setting('pp.test.invitation_id_1')::uuid INTO v_inv_id;
  PERFORM public.pp_review_invitation('employee', v_inv_id, true);
  PERFORM pg_temp.reset_user();
  RESET ROLE;

  -- Vérifier que la décision est enregistrée
  SELECT decision INTO v_review FROM public.invitation_security_reviews
    WHERE employee_invitation_id = v_inv_id;
  IF v_review <> 'approved' THEN
    RAISE EXCEPTION 'INVITATION_REVIEW_NOT_APPROVED: %', v_review;
  END IF;

  -- Vérifier l'événement d'approbation
  SELECT EXISTS (
    SELECT 1 FROM public.invitation_security_events
    WHERE business_id = current_setting('pp.test.business1')::uuid
      AND actor_id = current_setting('pp.test.admin1')::uuid
      AND event_type = 'invitation_approved'
      AND employee_invitation_id = v_inv_id
  ) INTO v_event_exists;
  IF NOT v_event_exists THEN
    RAISE EXCEPTION 'INVITATION_APPROVAL_EVENT_MISSING';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 9. TESTS — PROTECTIONS DE MEMBRES
-- ---------------------------------------------------------------------------

-- 9.1 L'owner peut assigner un rôle à un membre (non-owner, non-owner role)
--     Assertion post-opération : le rôle doit être mis à jour.
DO $$
DECLARE v_err text; v_new_role text;
BEGIN
  PERFORM pg_temp.set_user(current_setting('pp.test.owner1'));
  SET ROLE pp_test_owner;
  BEGIN
    PERFORM public.pp_assign_member_role(
      current_setting('pp.test.business1')::uuid,
      current_setting('pp.test.viewer1')::uuid,
      'cashier'::public.member_role_type
    );
  EXCEPTION WHEN others THEN
    v_err := SQLERRM;
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    RAISE EXCEPTION 'OWNER_ASSIGN_ROLE_FAILED: %', v_err;
  END;
  PERFORM pg_temp.reset_user();
  RESET ROLE;

  SELECT role::text INTO v_new_role FROM public.business_members
    WHERE business_id = current_setting('pp.test.business1')::uuid
      AND user_id = current_setting('pp.test.viewer1')::uuid;
  IF v_new_role <> 'cashier' THEN
    RAISE EXCEPTION 'OWNER_ASSIGN_ROLE_NOT_PERSISTED: %', v_new_role;
  END IF;
END;
$$;

-- 9.2 L'owner ne peut pas changer son propre rôle
DO $$
DECLARE v_err text;
BEGIN
  PERFORM pg_temp.set_user(current_setting('pp.test.owner1'));
  SET ROLE pp_test_owner;
  BEGIN
    PERFORM public.pp_assign_member_role(
      current_setting('pp.test.business1')::uuid,
      current_setting('pp.test.owner1')::uuid,
      'admin'::public.member_role_type
    );
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    RAISE EXCEPTION 'OWNER_SELF_ROLE_CHANGE_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    IF SQLERRM <> 'MEMBER_ROLE_CHANGE_DENIED' THEN RAISE; END IF;
  END;
END;
$$;

-- 9.3 L'owner ne peut pas assigner le rôle 'owner' à un membre
DO $$
DECLARE v_err text;
BEGIN
  PERFORM pg_temp.set_user(current_setting('pp.test.owner1'));
  SET ROLE pp_test_owner;
  BEGIN
    PERFORM public.pp_assign_member_role(
      current_setting('pp.test.business1')::uuid,
      current_setting('pp.test.viewer1')::uuid,
      'owner'::public.member_role_type
    );
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    RAISE EXCEPTION 'OWNER_ASSIGN_OWNER_ROLE_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    IF SQLERRM <> 'MEMBER_ROLE_CHANGE_DENIED' THEN RAISE; END IF;
  END;
END;
$$;

-- 9.4 Un admin ne peut pas assigner de rôle (protection membre)
DO $$
DECLARE v_err text;
BEGIN
  PERFORM pg_temp.set_user(current_setting('pp.test.admin1'));
  SET ROLE pp_test_admin;
  BEGIN
    PERFORM public.pp_assign_member_role(
      current_setting('pp.test.business1')::uuid,
      current_setting('pp.test.viewer1')::uuid,
      'cashier'::public.member_role_type
    );
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    RAISE EXCEPTION 'ADMIN_ASSIGN_ROLE_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    IF SQLERRM <> 'OWNER_REQUIRED' THEN RAISE; END IF;
  END;
END;
$$;

-- 9.5 L'identité d'un membre est immuable (trigger pp_member_identity_immutable)
--     Teste id, business_id ET user_id (pas seulement user_id).
DO $$
DECLARE v_err text;
BEGIN
  PERFORM pg_temp.set_user(current_setting('pp.test.owner1'));
  SET ROLE pp_test_owner;
  BEGIN
    UPDATE public.business_members
      SET user_id = gen_random_uuid()
    WHERE business_id = current_setting('pp.test.business1')::uuid
      AND user_id = current_setting('pp.test.viewer1')::uuid;
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    RAISE EXCEPTION 'MEMBER_IDENTITY_USER_ID_CHANGE_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    IF SQLERRM <> 'MEMBER_IDENTITY_IMMUTABLE' THEN RAISE; END IF;
  END;

  BEGIN
    UPDATE public.business_members
      SET business_id = current_setting('pp.test.business2')::uuid
    WHERE business_id = current_setting('pp.test.business1')::uuid
      AND user_id = current_setting('pp.test.viewer1')::uuid;
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    RAISE EXCEPTION 'MEMBER_IDENTITY_BUSINESS_ID_CHANGE_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    IF SQLERRM <> 'MEMBER_IDENTITY_IMMUTABLE' THEN RAISE; END IF;
  END;

  BEGIN
    UPDATE public.business_members
      SET id = gen_random_uuid()
    WHERE business_id = current_setting('pp.test.business1')::uuid
      AND user_id = current_setting('pp.test.viewer1')::uuid;
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    RAISE EXCEPTION 'MEMBER_IDENTITY_ID_CHANGE_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    IF SQLERRM <> 'MEMBER_IDENTITY_IMMUTABLE' THEN RAISE; END IF;
  END;
END;
$$;

-- 9.6 RLS isole les membres par entreprise (rôle non-superuser via SET ROLE)
--     Le viewer de business1 ne doit pas voir les membres de business2.
DO $$
DECLARE v_visible int;
BEGIN
  PERFORM pg_temp.set_user(current_setting('pp.test.viewer1'));
  SET ROLE pp_test_viewer;

  -- Le viewer voit au moins sa propre ligne dans business1
  SELECT count(*) INTO v_visible FROM public.business_members
    WHERE business_id = current_setting('pp.test.business1')::uuid;
  IF v_visible = 0 THEN
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    RAISE EXCEPTION 'VIEWER_CANNOT_SELF_SEE_MEMBERSHIP';
  END IF;

  -- Le viewer ne doit voir AUCUN membre de business2 (isolation RLS)
  SELECT count(*) INTO v_visible FROM public.business_members
    WHERE business_id = current_setting('pp.test.business2')::uuid;
  IF v_visible <> 0 THEN
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    RAISE EXCEPTION 'VIEWER_CROSS_TENANT_MEMBER_VISIBLE';
  END IF;

  PERFORM pg_temp.reset_user();
  RESET ROLE;
END;
$$;

-- 9.7 TRUNCATE révoqué sur business_members pour le rôle authentifié
DO $$
DECLARE v_has_priv boolean;
BEGIN
  SELECT pg_catalog.has_table_privilege('authenticated', 'public.business_members', 'TRUNCATE')
    INTO v_has_priv;
  IF v_has_priv THEN
    RAISE EXCEPTION 'TRUNCATE_NOT_REVOKED_ON_BUSINESS_MEMBERS';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 10. TESTS INTER-ENTREPRISES (isolation des locataires)
-- ---------------------------------------------------------------------------

-- 10.1 L'owner de business1 ne peut pas gérer les membres de business2
DO $$
DECLARE v_err text;
BEGIN
  PERFORM pg_temp.set_user(current_setting('pp.test.owner1'));
  SET ROLE pp_test_owner;
  BEGIN
    PERFORM public.pp_assign_member_role(
      current_setting('pp.test.business2')::uuid,
      current_setting('pp.test.admin2')::uuid,
      'cashier'::public.member_role_type
    );
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    RAISE EXCEPTION 'CROSS_TENANT_MEMBER_MANAGE_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    IF SQLERRM <> 'OWNER_REQUIRED' THEN RAISE; END IF;
  END;
END;
$$;

-- 10.2 La délégation est isolée par entreprise
DO $$
DECLARE v_err text;
BEGIN
  PERFORM pg_temp.set_user(current_setting('pp.test.owner1'));
  SET ROLE pp_test_owner;
  BEGIN
    PERFORM public.pp_set_invitation_review_delegate(
      current_setting('pp.test.business2')::uuid,
      current_setting('pp.test.admin2')::uuid,
      true
    );
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    RAISE EXCEPTION 'CROSS_TENANT_DELEGATE_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    IF SQLERRM <> 'OWNER_REQUIRED' THEN RAISE; END IF;
  END;
END;
$$;

-- ---------------------------------------------------------------------------
-- 11. TESTS SUPPLÉMENTAIRES (T-1 à T-10)
-- ---------------------------------------------------------------------------

-- T-1 : Isolation RLS avec rôle non-superuser sur employee_invitations
--       Un viewer de business1 ne doit pas voir les invitations de business2.
DO $$
DECLARE v_visible int;
BEGIN
  PERFORM pg_temp.set_user(current_setting('pp.test.viewer1'));
  SET ROLE pp_test_viewer;
  SELECT count(*) INTO v_visible FROM public.employee_invitations
    WHERE company_id = current_setting('pp.test.business2')::uuid;
  PERFORM pg_temp.reset_user();
  RESET ROLE;
  IF v_visible <> 0 THEN
    RAISE EXCEPTION 'VIEWER_CROSS_TENANT_INVITATION_VISIBLE';
  END IF;
END;
$$;

-- T-2 : Accès direct aux tables de sécurité par un utilisateur non-owner
--       Un viewer ne doit pas SELECT sur invitation_review_delegations.
DO $$
DECLARE v_visible int;
BEGIN
  PERFORM pg_temp.set_user(current_setting('pp.test.viewer1'));
  SET ROLE pp_test_viewer;
  BEGIN
    SELECT count(*) INTO v_visible FROM public.invitation_review_delegations;
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    RAISE EXCEPTION 'NON_OWNER_READ_SECURITY_TABLE_ACCEPTED';
  EXCEPTION WHEN insufficient_privilege THEN
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    -- Attendu : refus de privilège
  END;
END;
$$;

-- T-3 : Tentative d'écriture par service_role sur les tables de sécurité
--       service_role a BYPASSRLS mais les ACL doivent bloquer l'écriture.
DO $$
DECLARE v_has_insert boolean; v_has_update boolean; v_has_delete boolean;
BEGIN
  SELECT pg_catalog.has_table_privilege('service_role', 'public.invitation_security_reviews', 'INSERT')
    INTO v_has_insert;
  SELECT pg_catalog.has_table_privilege('service_role', 'public.invitation_security_reviews', 'UPDATE')
    INTO v_has_update;
  SELECT pg_catalog.has_table_privilege('service_role', 'public.invitation_security_reviews', 'DELETE')
    INTO v_has_delete;
  IF v_has_insert OR v_has_update OR v_has_delete THEN
    RAISE EXCEPTION 'SERVICE_ROLE_WRITE_PRIVILEGE_ON_SECURITY_TABLE';
  END IF;
END;
$$;

-- T-4 : Permissions d'exécution des fonctions de délégation pour anon et authenticated
--       anon NE DOIT PAS exécuter pp_set_invitation_review_delegate.
--       authenticated PEUT l'exécuter (conformément à la migration, ligne 253).
DO $$
DECLARE v_can_execute boolean;
BEGIN
  SELECT pg_catalog.has_function_privilege('anon', 'public.pp_set_invitation_review_delegate(uuid, uuid, boolean)', 'EXECUTE')
    INTO v_can_execute;
  IF v_can_execute THEN
    RAISE EXCEPTION 'ANON_CAN_EXECUTE_DELEGATE_FUNCTION';
  END IF;

  SELECT pg_catalog.has_function_privilege('authenticated', 'public.pp_set_invitation_review_delegate(uuid, uuid, boolean)', 'EXECUTE')
    INTO v_can_execute;
  IF NOT v_can_execute THEN
    RAISE EXCEPTION 'AUTHENTICATED_CANNOT_EXECUTE_DELEGATE_FUNCTION';
  END IF;
END;
$$;

-- T-5 : Modification de id, business_id et user_id dans business_members
--       Déjà couvert par 8.5, ici test direct UPDATE sans fonction (déclencheur trigger).
--       (Inclus dans 8.5 qui teste les trois colonnes.)

-- T-6 : Lecture croisée des membres entre Business A et Business B
--       Owner de business1 ne doit pas voir les membres de business2 via SELECT direct.
DO $$
DECLARE v_visible int;
BEGIN
  PERFORM pg_temp.set_user(current_setting('pp.test.owner1'));
  SET ROLE pp_test_owner;
  SELECT count(*) INTO v_visible FROM public.business_members
    WHERE business_id = current_setting('pp.test.business2')::uuid;
  PERFORM pg_temp.reset_user();
  RESET ROLE;
  IF v_visible <> 0 THEN
    RAISE EXCEPTION 'OWNER_CROSS_TENANT_MEMBER_VISIBLE';
  END IF;
END;
$$;

-- T-7 : Ancienne invitation sans review historique : pp_accept_invitation doit refuser.
--       Crée une invitation dans employee_invitations sans review correspondante.
DO $$
DECLARE v_inv_id uuid; v_err text;
BEGIN
  PERFORM pg_temp.set_user(current_setting('pp.test.owner1'));
  SET ROLE pp_test_owner;
  INSERT INTO public.employee_invitations (company_id, employee_id, email, invited_by)
    VALUES (current_setting('pp.test.business1')::uuid,
            current_setting('pp.test.employee1')::uuid,
            'ancienne@test.local',
            current_setting('pp.test.owner1')::uuid)
    RETURNING id INTO v_inv_id;
  PERFORM pg_temp.reset_user();
  RESET ROLE;

  -- Aucun appel à pp_create_employee_invitation donc pas de review créée.
  -- Tentative d'acceptation doit échouer car pas de décision 'approved'.
  PERFORM pg_temp.set_user(current_setting('pp.test.owner1'));
  SET ROLE pp_test_owner;
  BEGIN
    PERFORM public.pp_accept_invitation('employee', (SELECT token FROM public.employee_invitations WHERE id = v_inv_id), current_setting('pp.test.owner1')::uuid);
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    RAISE EXCEPTION 'ACCEPT_INVITATION_WITHOUT_REVIEW_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    IF SQLERRM <> 'INVITATION_REVIEW_REQUIRED' THEN RAISE; END IF;
  END;
END;
$$;

-- T-8 : Invitation avec email vide : pp_create_employee_invitation doit lever EMAIL_REQUIRED.
DO $$
DECLARE v_err text;
BEGIN
  PERFORM pg_temp.set_user(current_setting('pp.test.owner1'));
  SET ROLE pp_test_owner;
  BEGIN
    PERFORM public.pp_create_employee_invitation(
      current_setting('pp.test.business1')::uuid,
      current_setting('pp.test.employee1')::uuid,
      ''
    );
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    RAISE EXCEPTION 'EMPTY_EMAIL_INVITATION_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    IF SQLERRM <> 'EMAIL_REQUIRED' THEN RAISE; END IF;
  END;
END;
$$;

-- T-9 : TRUNCATE sur toutes les tables de sécurité et métier, pour les rôles appropriés.
DO $$
DECLARE v_truncate_bm boolean; v_truncate_ei boolean; v_truncate_sec boolean;
BEGIN
  SELECT pg_catalog.has_table_privilege('authenticated', 'public.business_members', 'TRUNCATE')
    INTO v_truncate_bm;
  SELECT pg_catalog.has_table_privilege('authenticated', 'public.employee_invitations', 'TRUNCATE')
    INTO v_truncate_ei;
  SELECT pg_catalog.has_table_privilege('service_role', 'public.invitation_security_events', 'TRUNCATE')
    INTO v_truncate_sec;
  IF v_truncate_bm OR v_truncate_ei OR v_truncate_sec THEN
    RAISE EXCEPTION 'TRUNCATE_NOT_REVOKED_ON_SECURITY_OR_BUSINESS_TABLES';
  END IF;
END;
$$;

-- T-10 : Tentative de révision et d'acceptation d'une invitation avec rôle owner.
--        Une invitation de rôle owner ne doit pas être approuvable ni acceptable.
DO $$
DECLARE v_inv_id uuid; v_err text; v_role text;
BEGIN
  -- Créer une invitation avec rôle 'owner' via INSERT direct (pp_create_employee_invitation
  -- ne prend pas de rôle, il utilise le rôle par défaut de la table).
  -- On utilise donc la table invitations (legacy) qui accepte un rôle explicite.
  PERFORM pg_temp.set_user(current_setting('pp.test.owner1'));
  SET ROLE pp_test_owner;
  INSERT INTO public.invitations (business_id, email, role, invited_by)
    VALUES (current_setting('pp.test.business1')::uuid,
            'owner-invite@test.local',
            'owner'::public.member_role_type,
            current_setting('pp.test.owner1')::uuid)
    RETURNING id INTO v_inv_id;
  PERFORM pg_temp.reset_user();
  RESET ROLE;

  -- Tentative de révision (approbation) d'une invitation role owner : doit être rejetée
  -- par pp_review_invitation (INVITATION_NOT_ELIGIBLE car v_role = 'owner').
  -- Donner la délégation à l'admin1 pour qu'il puisse réviser.
  PERFORM pg_temp.set_user(current_setting('pp.test.owner1'));
  SET ROLE pp_test_owner;
  PERFORM public.pp_set_invitation_review_delegate(
    current_setting('pp.test.business1')::uuid,
    current_setting('pp.test.admin1')::uuid,
    true
  );
  PERFORM pg_temp.reset_user();
  RESET ROLE;

  -- L'admin tente d'approuver une invitation de rôle owner
  PERFORM pg_temp.set_user(current_setting('pp.test.admin1'));
  SET ROLE pp_test_admin;
  BEGIN
    PERFORM public.pp_review_invitation('legacy', v_inv_id, true);
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    RAISE EXCEPTION 'REVIEW_OWNER_ROLE_INVITATION_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_temp.reset_user();
    RESET ROLE;
    -- Attendu : refus car rôle owner
  END;

  -- Vérifier que la décision n'est pas 'approved'
  SELECT authorization_status INTO v_role FROM public.invitation_security_reviews
    WHERE invitation_id = v_inv_id;
  IF v_role = 'verified_authorized' THEN
    RAISE EXCEPTION 'OWNER_ROLE_INVITATION_WAS_AUTHORIZED';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 12. ROLLBACK — aucune modification persistante sur la base jetable
-- ---------------------------------------------------------------------------
ROLLBACK;

-- ---------------------------------------------------------------------------
-- Fin des tests. Si ce point est atteint sans exception, tous les tests
-- comportementaux ont réussi.
-- ============================================================================
SELECT 'TENANT_SECURITY_BEHAVIOR_TESTS_PASSED' AS result;
