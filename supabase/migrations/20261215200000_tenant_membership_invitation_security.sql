-- Coordinate application and database deployment; validate the production
-- catalog and existing owner memberships before applying this migration.
-- No stock objects are changed.

DO $$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM public.business_members AS m
    JOIN public.businesses AS b ON b.id = m.business_id
    WHERE m.role::text = 'owner' AND m.user_id IS DISTINCT FROM b.owner_id
  ) THEN
    RAISE EXCEPTION 'OWNER_MEMBERSHIP_REVIEW_REQUIRED';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_user_business(p_owner_id uuid, p_name text)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE v_id uuid;
BEGIN
  IF auth.uid() IS NULL OR p_owner_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'BUSINESS_OWNER_MISMATCH' USING ERRCODE = '42501';
  END IF;
  INSERT INTO public.businesses (owner_id, name) VALUES (p_owner_id, p_name)
    RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.create_user_business(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_user_business(uuid, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.fn_get_role(p_business_id uuid)
RETURNS public.member_role_type
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE v_role public.member_role_type;
BEGIN
  SELECT m.role INTO v_role FROM public.business_members AS m
  WHERE m.business_id = p_business_id AND m.user_id = auth.uid()
    AND m.is_active = true AND m.deleted_at IS NULL
  LIMIT 1;
  RETURN v_role;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_has_role(
  p_business_id uuid, VARIADIC p_roles public.member_role_type[]
)
RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
  RETURN EXISTS (
    SELECT 1 FROM public.business_members AS m
    WHERE m.business_id = p_business_id AND m.user_id = auth.uid()
      AND m.role = ANY(p_roles) AND m.is_active = true AND m.deleted_at IS NULL
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_is_member(p_business_id uuid)
RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
  RETURN EXISTS (
    SELECT 1 FROM public.business_members AS m
    WHERE m.business_id = p_business_id AND m.user_id = auth.uid()
      AND m.is_active = true AND m.deleted_at IS NULL
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.is_business_member(p_business_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.business_members AS m
    WHERE m.business_id = p_business_id AND m.user_id = auth.uid()
      AND m.is_active = true AND m.deleted_at IS NULL
  )
$$;

CREATE OR REPLACE FUNCTION public.is_business_owner(bid uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.businesses AS b WHERE b.id = bid AND b.owner_id = auth.uid()
  )
$$;

CREATE OR REPLACE FUNCTION public.fn_on_business_create()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
  INSERT INTO public.business_members (business_id, user_id, role, is_active, joined_at)
  VALUES (NEW.id, NEW.owner_id, 'owner', true, pg_catalog.now())
  ON CONFLICT (business_id, user_id) DO UPDATE
    SET role = 'owner', is_active = true, updated_at = pg_catalog.now();
  INSERT INTO public.onboarding_states (business_id, step, completed)
  VALUES (NEW.id, 'business_info', '[]'::jsonb)
  ON CONFLICT (business_id) DO NOTHING;
  RETURN NEW;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.fn_on_business_create() FROM PUBLIC, anon, authenticated;

CREATE FUNCTION public.pp_member_identity_immutable()
RETURNS trigger LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
  IF NEW.id IS DISTINCT FROM OLD.id OR NEW.business_id IS DISTINCT FROM OLD.business_id
     OR NEW.user_id IS DISTINCT FROM OLD.user_id THEN
    RAISE EXCEPTION 'MEMBER_IDENTITY_IMMUTABLE' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER pp_member_identity_immutable
  BEFORE UPDATE ON public.business_members
  FOR EACH ROW EXECUTE FUNCTION public.pp_member_identity_immutable();

CREATE POLICY pp_members_insert_owner_guard ON public.business_members
  AS RESTRICTIVE FOR INSERT TO PUBLIC
  WITH CHECK (
    public.is_business_owner(business_id)
    AND ((user_id = auth.uid() AND role::text = 'owner')
      OR (user_id <> auth.uid() AND role::text <> 'owner'))
  );
CREATE POLICY pp_members_update_owner_guard ON public.business_members
  AS RESTRICTIVE FOR UPDATE TO PUBLIC
  USING (public.is_business_owner(business_id) AND user_id <> auth.uid() AND role::text <> 'owner')
  WITH CHECK (public.is_business_owner(business_id) AND user_id <> auth.uid() AND role::text <> 'owner');
CREATE POLICY pp_members_delete_owner_guard ON public.business_members
  AS RESTRICTIVE FOR DELETE TO PUBLIC
  USING (public.is_business_owner(business_id) AND user_id <> auth.uid() AND role::text <> 'owner');

CREATE POLICY pp_business_owner_update_guard ON public.businesses
  AS RESTRICTIVE FOR UPDATE TO PUBLIC
  USING (owner_id = auth.uid()) WITH CHECK (owner_id = auth.uid());

CREATE TABLE public.invitation_review_delegations (
  business_id uuid NOT NULL REFERENCES public.businesses(id),
  admin_user_id uuid NOT NULL,
  granted_by uuid NOT NULL,
  granted_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  revoked_at timestamptz,
  PRIMARY KEY (business_id, admin_user_id)
);

CREATE TABLE public.invitation_security_reviews (
  id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  employee_invitation_id uuid UNIQUE REFERENCES public.employee_invitations(id),
  invitation_id uuid UNIQUE REFERENCES public.invitations(id),
  authorization_status text NOT NULL DEFAULT 'authorization_unknown'
    CHECK (authorization_status IN ('authorization_unknown', 'verified_authorized', 'verified_unauthorized')),
  historical_status text NOT NULL DEFAULT 'historical_state_unknown'
    CHECK (historical_status IN ('historical_state_unknown', 'accepted_verified', 'cancelled_verified')),
  decision text NOT NULL CHECK (decision IN ('approved', 'rejected')),
  reviewed_by uuid NOT NULL,
  reviewed_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  CHECK ((employee_invitation_id IS NOT NULL) <> (invitation_id IS NOT NULL))
);

CREATE TABLE public.invitation_security_events (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id),
  actor_id uuid NOT NULL,
  event_type text NOT NULL CHECK (event_type IN (
    'delegate_granted', 'delegate_revoked', 'invitation_created',
    'invitation_approved', 'invitation_rejected', 'invitation_accepted'
  )),
  subject_user_id uuid,
  employee_invitation_id uuid REFERENCES public.employee_invitations(id),
  invitation_id uuid REFERENCES public.invitations(id),
  occurred_at timestamptz NOT NULL DEFAULT pg_catalog.now()
);

REVOKE ALL ON public.invitation_review_delegations, public.invitation_security_reviews,
  public.invitation_security_events FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.pp_can_review_invitation(p_business_id uuid)
RETURNS boolean LANGUAGE sql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
  SELECT auth.uid() IS NOT NULL AND (
    public.is_business_owner(p_business_id)
    OR EXISTS (
      SELECT 1 FROM public.invitation_review_delegations AS d
      JOIN public.business_members AS m
        ON m.business_id = d.business_id AND m.user_id = d.admin_user_id
      WHERE d.business_id = p_business_id AND d.admin_user_id = auth.uid()
        AND d.revoked_at IS NULL AND m.role::text = 'admin'
        AND m.is_active = true AND m.deleted_at IS NULL
    )
  )
$$;
REVOKE ALL ON FUNCTION public.pp_can_review_invitation(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.pp_can_review_invitation(uuid) TO authenticated;

CREATE FUNCTION public.pp_set_invitation_review_delegate(
  p_business_id uuid, p_admin_user_id uuid, p_grant boolean
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE v_owner uuid;
BEGIN
  SELECT b.owner_id INTO v_owner FROM public.businesses AS b
    WHERE b.id = p_business_id FOR UPDATE;
  IF auth.uid() IS NULL OR v_owner IS DISTINCT FROM auth.uid() OR p_grant IS NULL THEN
    RAISE EXCEPTION 'OWNER_REQUIRED' USING ERRCODE = '42501';
  END IF;
  IF p_grant AND NOT EXISTS (
    SELECT 1 FROM public.business_members AS m
    WHERE m.business_id = p_business_id AND m.user_id = p_admin_user_id
      AND m.user_id <> v_owner AND m.role::text = 'admin'
      AND m.is_active = true AND m.deleted_at IS NULL
  ) THEN
    RAISE EXCEPTION 'ACTIVE_ADMIN_REQUIRED' USING ERRCODE = '42501';
  END IF;
  IF p_grant THEN
    INSERT INTO public.invitation_review_delegations
      (business_id, admin_user_id, granted_by, granted_at, revoked_at)
    VALUES (p_business_id, p_admin_user_id, auth.uid(), pg_catalog.now(), NULL)
    ON CONFLICT (business_id, admin_user_id) DO UPDATE
      SET granted_by = EXCLUDED.granted_by, granted_at = EXCLUDED.granted_at, revoked_at = NULL;
  ELSE
    UPDATE public.invitation_review_delegations SET revoked_at = pg_catalog.now()
      WHERE business_id = p_business_id AND admin_user_id = p_admin_user_id AND revoked_at IS NULL;
    IF NOT FOUND THEN RAISE EXCEPTION 'DELEGATION_NOT_FOUND'; END IF;
  END IF;
  INSERT INTO public.invitation_security_events (business_id, actor_id, event_type, subject_user_id)
    VALUES (p_business_id, auth.uid(),
      CASE WHEN p_grant THEN 'delegate_granted' ELSE 'delegate_revoked' END, p_admin_user_id);
END;
$$;
REVOKE ALL ON FUNCTION public.pp_set_invitation_review_delegate(uuid, uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.pp_set_invitation_review_delegate(uuid, uuid, boolean) TO authenticated;

CREATE FUNCTION public.pp_review_invitation(p_source text, p_id uuid, p_approve boolean)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE v_business uuid; v_used timestamptz; v_expires timestamptz; v_role text; v_decision text;
BEGIN
  IF p_source = 'employee' THEN
    SELECT i.company_id, i.accepted_at, i.expires_at, i.role
      INTO v_business, v_used, v_expires, v_role
      FROM public.employee_invitations AS i WHERE i.id = p_id FOR UPDATE;
  ELSIF p_source = 'legacy' THEN
    SELECT i.business_id, i.accepted_at, i.expires_at, i.role::text
      INTO v_business, v_used, v_expires, v_role
      FROM public.invitations AS i WHERE i.id = p_id FOR UPDATE;
  ELSE
    RAISE EXCEPTION 'INVALID_INVITATION_SOURCE';
  END IF;
  IF v_business IS NULL OR p_approve IS NULL OR NOT public.pp_can_review_invitation(v_business) THEN
    RAISE EXCEPTION 'INVITATION_REVIEW_DENIED' USING ERRCODE = '42501';
  END IF;
  PERFORM 1 FROM public.businesses AS b WHERE b.id = v_business FOR UPDATE;
  PERFORM 1 FROM public.business_members AS m
    WHERE m.business_id = v_business AND m.user_id = auth.uid() FOR SHARE;
  IF NOT public.pp_can_review_invitation(v_business) THEN
    RAISE EXCEPTION 'INVITATION_REVIEW_DENIED' USING ERRCODE = '42501';
  END IF;
  IF p_approve AND (v_used IS NOT NULL OR v_expires <= pg_catalog.now() OR v_role = 'owner') THEN
    RAISE EXCEPTION 'INVITATION_NOT_ELIGIBLE';
  END IF;
  IF p_approve AND v_role = 'admin' AND NOT public.is_business_owner(v_business) THEN
    RAISE EXCEPTION 'OWNER_REQUIRED_FOR_ADMIN' USING ERRCODE = '42501';
  END IF;
  v_decision := CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END;
  IF p_source = 'employee' THEN
    INSERT INTO public.invitation_security_reviews (employee_invitation_id, decision, reviewed_by)
      VALUES (p_id, v_decision, auth.uid())
    ON CONFLICT (employee_invitation_id) DO UPDATE
      SET decision = EXCLUDED.decision, reviewed_by = EXCLUDED.reviewed_by, reviewed_at = pg_catalog.now();
  ELSE
    INSERT INTO public.invitation_security_reviews (invitation_id, decision, reviewed_by)
      VALUES (p_id, v_decision, auth.uid())
    ON CONFLICT (invitation_id) DO UPDATE
      SET decision = EXCLUDED.decision, reviewed_by = EXCLUDED.reviewed_by, reviewed_at = pg_catalog.now();
  END IF;
  INSERT INTO public.invitation_security_events
    (business_id, actor_id, event_type, employee_invitation_id, invitation_id)
  VALUES (v_business, auth.uid(),
    CASE WHEN p_approve THEN 'invitation_approved' ELSE 'invitation_rejected' END,
    CASE WHEN p_source = 'employee' THEN p_id END,
    CASE WHEN p_source = 'legacy' THEN p_id END);
END;
$$;
REVOKE ALL ON FUNCTION public.pp_review_invitation(text, uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.pp_review_invitation(text, uuid, boolean) TO authenticated;

CREATE FUNCTION public.pp_list_invitation_reviews(p_business_id uuid)
RETURNS TABLE(source text, invitation_id uuid, email text, invited_by uuid,
  created_at timestamptz, expires_at timestamptz, accepted_at timestamptz,
  authorization_status text, historical_status text, decision text, employee_id uuid, invited_role text)
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
  IF NOT public.pp_can_review_invitation(p_business_id) THEN
    RAISE EXCEPTION 'INVITATION_REVIEW_DENIED' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY
    SELECT 'employee'::text, i.id, i.email, i.invited_by, i.created_at, i.expires_at, i.accepted_at,
      COALESCE(r.authorization_status, 'authorization_unknown'),
      COALESCE(r.historical_status, 'historical_state_unknown'), COALESCE(r.decision, 'pending_review'),
      i.employee_id, i.role
    FROM public.employee_invitations AS i
    LEFT JOIN public.invitation_security_reviews AS r ON r.employee_invitation_id = i.id
    WHERE i.company_id = p_business_id
    UNION ALL
    SELECT 'legacy'::text, i.id, i.email, i.invited_by, i.created_at, i.expires_at, i.accepted_at,
      COALESCE(r.authorization_status, 'authorization_unknown'),
      COALESCE(r.historical_status, 'historical_state_unknown'), COALESCE(r.decision, 'pending_review'),
      NULL::uuid, i.role::text
    FROM public.invitations AS i
    LEFT JOIN public.invitation_security_reviews AS r ON r.invitation_id = i.id
    WHERE i.business_id = p_business_id;
END;
$$;
REVOKE ALL ON FUNCTION public.pp_list_invitation_reviews(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.pp_list_invitation_reviews(uuid) TO authenticated;

CREATE FUNCTION public.pp_list_invitation_review_delegates(p_business_id uuid)
RETURNS TABLE(user_id uuid, email text, granted boolean)
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
  IF NOT public.is_business_owner(p_business_id) THEN
    RAISE EXCEPTION 'OWNER_REQUIRED' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY
    SELECT m.user_id, u.email::text, d.revoked_at IS NULL AND d.admin_user_id IS NOT NULL
    FROM public.business_members AS m
    JOIN auth.users AS u ON u.id = m.user_id
    LEFT JOIN public.invitation_review_delegations AS d
      ON d.business_id = m.business_id AND d.admin_user_id = m.user_id
    WHERE m.business_id = p_business_id AND m.role::text = 'admin'
      AND m.is_active = true AND m.deleted_at IS NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.pp_list_invitation_review_delegates(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.pp_list_invitation_review_delegates(uuid) TO authenticated;

CREATE FUNCTION public.pp_invitation_seat_count(p_business_id uuid)
RETURNS bigint LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE v_count bigint;
BEGIN
  IF NOT public.is_business_owner(p_business_id) THEN
    RAISE EXCEPTION 'OWNER_REQUIRED' USING ERRCODE = '42501';
  END IF;
  SELECT
    (SELECT pg_catalog.count(*) FROM public.business_members AS m
      WHERE m.business_id = p_business_id AND m.is_active = true AND m.deleted_at IS NULL)
    +
    (SELECT pg_catalog.count(*) FROM public.employee_invitations AS i
      LEFT JOIN public.invitation_security_reviews AS r ON r.employee_invitation_id = i.id
      WHERE i.company_id = p_business_id AND i.accepted_at IS NULL
        AND i.expires_at > pg_catalog.now() AND COALESCE(r.decision, 'pending_review') <> 'rejected')
    INTO v_count;
  RETURN v_count;
END;
$$;
REVOKE ALL ON FUNCTION public.pp_invitation_seat_count(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.pp_invitation_seat_count(uuid) TO authenticated;

CREATE FUNCTION public.pp_create_employee_invitation(p_business_id uuid, p_employee_id uuid, p_email text)
RETURNS TABLE(id uuid, email text, token text, expires_at timestamptz)
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE v_inv public.employee_invitations%ROWTYPE; v_owner uuid;
BEGIN
  SELECT b.owner_id INTO v_owner FROM public.businesses AS b WHERE b.id = p_business_id FOR UPDATE;
  IF auth.uid() IS NULL OR v_owner IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'OWNER_REQUIRED' USING ERRCODE = '42501';
  END IF;
  IF p_email IS NULL OR pg_catalog.btrim(p_email) = '' THEN
    RAISE EXCEPTION 'EMAIL_REQUIRED';
  END IF;
  IF p_employee_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.employees AS e
    WHERE e.id = p_employee_id AND e.company_id = p_business_id AND e.deleted_at IS NULL
  ) THEN
    RAISE EXCEPTION 'EMPLOYEE_NOT_FOUND';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.employee_invitations AS i
    LEFT JOIN public.invitation_security_reviews AS r ON r.employee_invitation_id = i.id
    WHERE i.company_id = p_business_id
      AND pg_catalog.lower(pg_catalog.btrim(i.email)) = pg_catalog.lower(pg_catalog.btrim(p_email))
      AND i.accepted_at IS NULL AND i.expires_at > pg_catalog.now()
      AND COALESCE(r.decision, 'pending_review') <> 'rejected'
  ) THEN
    RAISE EXCEPTION 'INVITATION_ALREADY_PENDING';
  END IF;
  INSERT INTO public.employee_invitations (company_id, employee_id, email, invited_by)
    VALUES (p_business_id, p_employee_id, pg_catalog.lower(pg_catalog.btrim(p_email)), auth.uid())
    RETURNING * INTO v_inv;
  INSERT INTO public.invitation_security_reviews
    (employee_invitation_id, authorization_status, decision, reviewed_by)
    VALUES (v_inv.id, 'verified_authorized', 'approved', auth.uid());
  INSERT INTO public.invitation_security_events (business_id, actor_id, event_type, employee_invitation_id)
    VALUES (p_business_id, auth.uid(), 'invitation_created', v_inv.id);
  RETURN QUERY SELECT v_inv.id, v_inv.email, v_inv.token, v_inv.expires_at;
END;
$$;
REVOKE ALL ON FUNCTION public.pp_create_employee_invitation(uuid, uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.pp_create_employee_invitation(uuid, uuid, text) TO authenticated;

CREATE FUNCTION public.pp_reissue_invitation(p_source text, p_id uuid)
RETURNS TABLE(id uuid, email text, token text, expires_at timestamptz)
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE v_business uuid; v_email text; v_employee uuid;
BEGIN
  IF p_source = 'employee' THEN
    SELECT i.company_id, i.email, i.employee_id INTO v_business, v_email, v_employee
      FROM public.employee_invitations AS i WHERE i.id = p_id FOR UPDATE;
  ELSIF p_source = 'legacy' THEN
    SELECT i.business_id, i.email INTO v_business, v_email
      FROM public.invitations AS i WHERE i.id = p_id FOR UPDATE;
  ELSE
    RAISE EXCEPTION 'INVALID_INVITATION_SOURCE';
  END IF;
  IF v_business IS NULL OR NOT public.is_business_owner(v_business) THEN
    RAISE EXCEPTION 'OWNER_REQUIRED' USING ERRCODE = '42501';
  END IF;
  PERFORM public.pp_review_invitation(p_source, p_id, false);
  RETURN QUERY SELECT * FROM public.pp_create_employee_invitation(v_business, v_employee, v_email);
END;
$$;
REVOKE ALL ON FUNCTION public.pp_reissue_invitation(text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.pp_reissue_invitation(text, uuid) TO authenticated;

CREATE FUNCTION public.pp_invitation_review_status(p_source text, p_token text)
RETURNS text LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE v_status text;
BEGIN
  IF p_source = 'employee' THEN
    SELECT COALESCE(r.decision, 'pending_review') INTO v_status
    FROM public.employee_invitations AS i
    LEFT JOIN public.invitation_security_reviews AS r ON r.employee_invitation_id = i.id
    WHERE i.token = p_token;
  ELSIF p_source = 'legacy' THEN
    SELECT COALESCE(r.decision, 'pending_review') INTO v_status
    FROM public.invitations AS i
    LEFT JOIN public.invitation_security_reviews AS r ON r.invitation_id = i.id
    WHERE i.token = p_token;
  ELSE
    RAISE EXCEPTION 'INVALID_INVITATION_SOURCE';
  END IF;
  RETURN v_status;
END;
$$;
REVOKE ALL ON FUNCTION public.pp_invitation_review_status(text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.pp_invitation_review_status(text, text) TO service_role;

CREATE FUNCTION public.pp_accept_invitation(p_source text, p_token text, p_user_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
  v_id uuid; v_business uuid; v_email text; v_role text; v_used timestamptz;
  v_expires timestamptz; v_user_email text; v_decision text;
  v_member public.business_members%ROWTYPE;
BEGIN
  IF p_source = 'employee' THEN
    SELECT i.id, i.company_id, i.email, i.role, i.accepted_at, i.expires_at
      INTO v_id, v_business, v_email, v_role, v_used, v_expires
      FROM public.employee_invitations AS i WHERE i.token = p_token FOR UPDATE;
    SELECT r.decision INTO v_decision FROM public.invitation_security_reviews AS r
      WHERE r.employee_invitation_id = v_id;
  ELSIF p_source = 'legacy' THEN
    SELECT i.id, i.business_id, i.email, i.role::text, i.accepted_at, i.expires_at
      INTO v_id, v_business, v_email, v_role, v_used, v_expires
      FROM public.invitations AS i WHERE i.token = p_token FOR UPDATE;
    SELECT r.decision INTO v_decision FROM public.invitation_security_reviews AS r
      WHERE r.invitation_id = v_id;
  ELSE
    RAISE EXCEPTION 'INVALID_INVITATION_SOURCE';
  END IF;
  IF v_id IS NULL OR v_used IS NOT NULL OR v_expires <= pg_catalog.now() THEN
    RAISE EXCEPTION 'INVITATION_UNAVAILABLE';
  END IF;
  IF v_decision IS DISTINCT FROM 'approved' OR v_role = 'owner' THEN
    RAISE EXCEPTION 'INVITATION_REVIEW_REQUIRED' USING ERRCODE = '42501';
  END IF;
  SELECT u.email INTO v_user_email FROM auth.users AS u WHERE u.id = p_user_id;
  IF v_user_email IS NULL OR pg_catalog.lower(pg_catalog.btrim(v_email))
      IS DISTINCT FROM pg_catalog.lower(pg_catalog.btrim(v_user_email)) THEN
    RAISE EXCEPTION 'INVITATION_RECIPIENT_MISMATCH' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_member FROM public.business_members AS m
    WHERE m.business_id = v_business AND m.user_id = p_user_id FOR UPDATE;
  IF FOUND THEN
    IF v_member.is_active IS NOT TRUE OR v_member.deleted_at IS NOT NULL THEN
      RAISE EXCEPTION 'INACTIVE_MEMBERSHIP_REQUIRES_OWNER';
    END IF;
  ELSE
    INSERT INTO public.business_members (business_id, user_id, role, is_active)
      VALUES (v_business, p_user_id, v_role::public.member_role_type, true);
  END IF;
  IF p_source = 'employee' THEN
    UPDATE public.employee_invitations SET accepted_at = pg_catalog.now() WHERE id = v_id;
    UPDATE public.invitation_security_reviews SET historical_status = 'accepted_verified'
      WHERE employee_invitation_id = v_id;
  ELSE
    UPDATE public.invitations SET accepted_at = pg_catalog.now() WHERE id = v_id;
    UPDATE public.invitation_security_reviews SET historical_status = 'accepted_verified'
      WHERE invitation_id = v_id;
  END IF;
  INSERT INTO public.invitation_security_events
    (business_id, actor_id, event_type, employee_invitation_id, invitation_id)
  VALUES (v_business, p_user_id, 'invitation_accepted',
    CASE WHEN p_source = 'employee' THEN v_id END,
    CASE WHEN p_source = 'legacy' THEN v_id END);
END;
$$;
REVOKE ALL ON FUNCTION public.pp_accept_invitation(text, text, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.pp_accept_invitation(text, text, uuid) TO service_role;

CREATE FUNCTION public.pp_assign_member_role(p_business_id uuid, p_user_id uuid, p_role public.member_role_type)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE v_owner uuid; v_old_role public.member_role_type;
BEGIN
  SELECT b.owner_id INTO v_owner FROM public.businesses AS b WHERE b.id = p_business_id FOR UPDATE;
  IF auth.uid() IS NULL OR v_owner IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'OWNER_REQUIRED' USING ERRCODE = '42501';
  END IF;
  SELECT m.role INTO v_old_role FROM public.business_members AS m
    WHERE m.business_id = p_business_id AND m.user_id = p_user_id FOR UPDATE;
  IF NOT FOUND OR p_user_id = v_owner OR v_old_role::text = 'owner'
      OR p_role IS NULL OR p_role::text = 'owner' THEN
    RAISE EXCEPTION 'MEMBER_ROLE_CHANGE_DENIED' USING ERRCODE = '42501';
  END IF;
  UPDATE public.business_members SET role = p_role
    WHERE business_id = p_business_id AND user_id = p_user_id;
  INSERT INTO public.employee_roles (company_id, user_id, role_name, assigned_by)
    VALUES (p_business_id, p_user_id, p_role::text, auth.uid())
  ON CONFLICT (company_id, user_id) DO UPDATE
    SET role_name = EXCLUDED.role_name, assigned_by = EXCLUDED.assigned_by,
        assigned_at = pg_catalog.now();
END;
$$;
REVOKE ALL ON FUNCTION public.pp_assign_member_role(uuid, uuid, public.member_role_type) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.pp_assign_member_role(uuid, uuid, public.member_role_type) TO authenticated;

REVOKE INSERT, UPDATE, DELETE ON public.employee_invitations, public.invitations
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE INSERT, UPDATE, DELETE ON public.business_members FROM service_role;
REVOKE TRUNCATE ON public.business_members, public.businesses, public.employee_invitations,
  public.invitations, public.employee_roles FROM PUBLIC, anon, authenticated, service_role;

DO $$
DECLARE v_role text; v_table text;
BEGIN
  FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    FOREACH v_table IN ARRAY ARRAY['public.employee_invitations', 'public.invitations'] LOOP
      IF pg_catalog.has_table_privilege(v_role, v_table, 'INSERT,UPDATE,DELETE')
         OR pg_catalog.has_any_column_privilege(v_role, v_table, 'INSERT,UPDATE') THEN
        RAISE EXCEPTION 'INVITATION_WRITE_PRIVILEGE_REVIEW_REQUIRED: %, %', v_role, v_table;
      END IF;
    END LOOP;
    FOREACH v_table IN ARRAY ARRAY['public.business_members', 'public.businesses',
      'public.employee_invitations', 'public.invitations', 'public.employee_roles'] LOOP
      IF pg_catalog.has_table_privilege(v_role, v_table, 'TRUNCATE') THEN
        RAISE EXCEPTION 'TRUNCATE_PRIVILEGE_REVIEW_REQUIRED: %, %', v_role, v_table;
      END IF;
    END LOOP;
  END LOOP;
  IF pg_catalog.has_table_privilege('service_role', 'public.business_members', 'INSERT,UPDATE,DELETE')
     OR pg_catalog.has_any_column_privilege('service_role', 'public.business_members', 'INSERT,UPDATE') THEN
    RAISE EXCEPTION 'SERVICE_MEMBER_WRITE_PRIVILEGE_REVIEW_REQUIRED';
  END IF;
END;
$$;
