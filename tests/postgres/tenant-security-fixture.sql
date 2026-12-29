-- Rôles Supabase de base : création idempotente.
-- service_role (BYPASSRLS) est précréé par le superuser local à l'étape 0 ;
-- ce fixture vérifie seulement son existence et ses attributs.
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'anon') THEN
    CREATE ROLE anon NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'authenticated') THEN
    CREATE ROLE authenticated NOLOGIN;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_roles
    WHERE rolname = 'service_role' AND rolbypassrls = true
  ) THEN
    RAISE EXCEPTION 'FIXTURE_REQUIRES_SERVICE_ROLE_WITH_BYPASSRLS: service_role doit être précréé par le superuser local avec BYPASSRLS.';
  END IF;
END;
$$;
CREATE SCHEMA IF NOT EXISTS auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
GRANT USAGE ON SCHEMA public, auth TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION auth.uid() TO PUBLIC;

CREATE TYPE public.member_role_type AS ENUM
  ('owner', 'admin', 'accountant', 'cashier', 'inventory_manager', 'viewer', 'manager', 'employee');
CREATE TABLE auth.users (id uuid PRIMARY KEY, email text NOT NULL);
CREATE TABLE public.businesses (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), owner_id uuid NOT NULL REFERENCES auth.users(id),
  name text NOT NULL
);
CREATE TABLE public.business_members (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), business_id uuid NOT NULL REFERENCES public.businesses(id),
  user_id uuid NOT NULL REFERENCES auth.users(id), role public.member_role_type NOT NULL DEFAULT 'viewer',
  is_active boolean NOT NULL DEFAULT true, deleted_at timestamptz, joined_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(), UNIQUE (business_id, user_id)
);
CREATE TABLE public.onboarding_states (
  business_id uuid UNIQUE NOT NULL REFERENCES public.businesses(id), step text, completed jsonb
);
CREATE TABLE public.employees (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), company_id uuid NOT NULL REFERENCES public.businesses(id),
  deleted_at timestamptz
);
CREATE TABLE public.employee_invitations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), company_id uuid NOT NULL REFERENCES public.businesses(id),
  employee_id uuid REFERENCES public.employees(id), email text NOT NULL,
  role text NOT NULL DEFAULT 'cashier', token text UNIQUE NOT NULL DEFAULT gen_random_uuid()::text,
  invited_by uuid NOT NULL, accepted_at timestamptz, expires_at timestamptz NOT NULL DEFAULT now() + interval '7 days',
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE public.invitations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), business_id uuid NOT NULL REFERENCES public.businesses(id),
  email text NOT NULL, role public.member_role_type NOT NULL DEFAULT 'viewer',
  token text UNIQUE NOT NULL DEFAULT gen_random_uuid()::text, invited_by uuid NOT NULL,
  accepted_at timestamptz, expires_at timestamptz NOT NULL DEFAULT now() + interval '7 days',
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE public.employee_roles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), company_id uuid NOT NULL REFERENCES public.businesses(id),
  user_id uuid NOT NULL, role_name text NOT NULL, assigned_by uuid, assigned_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, user_id)
);
GRANT ALL ON public.businesses, public.business_members, public.employee_invitations,
  public.invitations, public.employee_roles, public.employees TO authenticated, service_role;
ALTER TABLE public.businesses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.business_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.employee_invitations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invitations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.employee_roles ENABLE ROW LEVEL SECURITY;

CREATE FUNCTION public.is_business_member(p_business_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER AS $$
  SELECT EXISTS (SELECT 1 FROM public.business_members
    WHERE business_id = p_business_id AND user_id = auth.uid()
      AND is_active = true AND deleted_at IS NULL)
$$;
CREATE FUNCTION public.is_business_owner(bid uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER AS $$
  SELECT EXISTS (SELECT 1 FROM public.businesses WHERE id = bid AND owner_id = auth.uid())
$$;
CREATE POLICY business_members_insert ON public.business_members FOR INSERT
  WITH CHECK (public.is_business_member(business_id) OR user_id = auth.uid());
CREATE POLICY business_members_update ON public.business_members FOR UPDATE
  USING (public.is_business_member(business_id)) WITH CHECK (public.is_business_member(business_id));
CREATE POLICY business_members_delete ON public.business_members FOR DELETE
  USING (public.is_business_member(business_id));
CREATE POLICY business_members_select ON public.business_members FOR SELECT
  USING (public.is_business_member(business_id) OR user_id = auth.uid());
CREATE POLICY bm_owner_manage ON public.business_members FOR ALL
  USING (public.is_business_owner(business_id));
CREATE POLICY businesses_owner_all ON public.businesses FOR ALL USING (owner_id = auth.uid());
CREATE POLICY businesses_member_view ON public.businesses FOR SELECT USING (public.is_business_member(id));
CREATE POLICY emp_inv_owner_all ON public.employee_invitations FOR ALL USING (public.is_business_owner(company_id));
CREATE POLICY invitations_access ON public.invitations FOR ALL USING (public.is_business_member(business_id))
  WITH CHECK (public.is_business_member(business_id));
CREATE POLICY employee_roles_owner_manage ON public.employee_roles FOR ALL USING (public.is_business_owner(company_id));

CREATE FUNCTION public.fn_on_business_create() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER AS $$
BEGIN
  INSERT INTO public.business_members (business_id, user_id, role) VALUES (NEW.id, NEW.owner_id, 'owner');
  INSERT INTO public.onboarding_states (business_id, step, completed) VALUES (NEW.id, 'business_info', '[]');
  RETURN NEW;
END;
$$;
CREATE TRIGGER trg_business_create AFTER INSERT ON public.businesses
  FOR EACH ROW EXECUTE FUNCTION public.fn_on_business_create();
