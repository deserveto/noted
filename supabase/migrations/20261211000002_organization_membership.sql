CREATE TABLE public.organization_invitations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  inviter_id uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  email text NOT NULL CHECK (char_length(email) BETWEEN 3 AND 254 AND email = lower(btrim(email))),
  role text NOT NULL CHECK (role IN ('admin', 'member', 'viewer')),
  token_hash text NOT NULL UNIQUE CHECK (token_hash ~ '^[0-9a-f]{64}$'),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'accepted', 'declined', 'expired', 'revoked')),
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL DEFAULT now() + interval '7 days',
  responded_at timestamptz
);

CREATE UNIQUE INDEX organization_invitations_pending_email_idx
  ON public.organization_invitations (organization_id, email) WHERE status = 'pending';
CREATE INDEX organization_invitations_org_idx
  ON public.organization_invitations (organization_id, created_at DESC, id);
CREATE INDEX organization_invitations_inviter_idx ON public.organization_invitations (inviter_id);
ALTER TABLE public.organization_invitations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.organization_invitations FROM PUBLIC, anon, authenticated;

CREATE FUNCTION public.organization_role_for(p_organization_id uuid, p_user_id uuid)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT CASE WHEN o.owner_id = p_user_id THEN 'owner'
              WHEN o.archived_at IS NULL THEN m.role END
  FROM public.organizations o
  LEFT JOIN public.organization_members m ON m.organization_id = o.id AND m.user_id = p_user_id
  WHERE o.id = p_organization_id AND public.audit_account_active(p_user_id)
$$;

CREATE FUNCTION public.organization_role(p_organization_id uuid)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT public.organization_role_for(p_organization_id, auth.uid())
$$;

CREATE FUNCTION public.list_organization_members(p_organization_id uuid)
RETURNS TABLE (user_id uuid, display_name text, role text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT member.user_id, coalesce(nullif(btrim(p.name), ''), 'Noted member'), member.role
  FROM (
    SELECT o.owner_id AS user_id, 'owner'::text AS role
    FROM public.organizations o WHERE o.id = p_organization_id
    UNION ALL
    SELECT m.user_id, m.role
    FROM public.organization_members m WHERE m.organization_id = p_organization_id
  ) member
  LEFT JOIN public.profiles p ON p.id = member.user_id
  WHERE public.organization_role(p_organization_id) IS NOT NULL
    AND public.audit_account_active(member.user_id)
$$;

CREATE FUNCTION public.list_organization_invitations(p_organization_id uuid)
RETURNS TABLE (id uuid, email text, role text, status text, expires_at timestamptz, created_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT i.id, i.email, i.role,
    CASE WHEN i.status = 'pending' AND i.expires_at <= now() THEN 'expired' ELSE i.status END,
    i.expires_at, i.created_at
  FROM public.organization_invitations i
  WHERE i.organization_id = p_organization_id
    AND (
      public.organization_role(p_organization_id) = 'owner'
      OR (public.organization_role(p_organization_id) = 'admin' AND i.role <> 'admin')
    )
$$;

CREATE FUNCTION public.prepare_organization_invitation(
  p_organization_id uuid, p_inviter_id uuid, p_email text, p_role text, p_token_hash text
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  organization public.organizations%ROWTYPE;
  actor_role text;
  recipient text := lower(btrim(p_email));
  invitation_id uuid;
BEGIN
  IF NOT public.is_privileged_context() THEN
    RAISE EXCEPTION 'Permission denied.' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO organization FROM public.organizations WHERE id = p_organization_id FOR UPDATE;
  actor_role := public.organization_role_for(p_organization_id, p_inviter_id);
  IF NOT FOUND OR organization.archived_at IS NOT NULL
     OR coalesce(actor_role, '') NOT IN ('owner', 'admin')
     OR (actor_role = 'admin' AND p_role = 'admin') THEN
    RAISE EXCEPTION 'You cannot invite a member to this organization.' USING ERRCODE = '42501';
  END IF;
  IF recipient IS NULL OR char_length(recipient) > 254 OR recipient !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'
     OR p_role IS NULL OR p_role NOT IN ('admin', 'member', 'viewer')
     OR p_token_hash IS NULL OR p_token_hash !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'Invalid invitation.' USING ERRCODE = '22023';
  END IF;
  IF EXISTS (
    SELECT 1 FROM auth.users u
    WHERE lower(btrim(u.email)) = recipient
      AND (u.id = organization.owner_id OR EXISTS (
        SELECT 1 FROM public.organization_members m
        WHERE m.organization_id = p_organization_id AND m.user_id = u.id
      ))
  ) THEN
    RAISE EXCEPTION 'This address already belongs to a member.' USING ERRCODE = '23505';
  END IF;
  UPDATE public.organization_invitations SET status = 'expired'
  WHERE organization_id = p_organization_id AND email = recipient
    AND status = 'pending' AND expires_at <= clock_timestamp();

  INSERT INTO public.organization_invitations (organization_id, inviter_id, email, role, token_hash)
  VALUES (p_organization_id, p_inviter_id, recipient, p_role, p_token_hash)
  RETURNING id INTO invitation_id;
  RETURN jsonb_build_object('id', invitation_id, 'organizationName', organization.name);
END;
$$;

CREATE FUNCTION public.respond_to_organization_invitation(p_token text, p_accept boolean)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  actor uuid := auth.uid();
  digest text;
  organization public.organizations%ROWTYPE;
  invitation public.organization_invitations%ROWTYPE;
  verified_email text;
  inviter_role text;
  result text := CASE WHEN p_accept THEN 'accepted' ELSE 'declined' END;
BEGIN
  IF actor IS NULL OR p_token IS NULL OR p_token !~ '^[0-9a-f]{64}$' OR p_accept IS NULL THEN
    RAISE EXCEPTION 'Invitation is unavailable.' USING ERRCODE = '42501';
  END IF;
  PERFORM pg_advisory_xact_lock_shared(hashtextextended('noted-account:' || actor::text, 0));
  PERFORM public.audit_assert_account_active(actor);
  digest := encode(sha256(convert_to(p_token, 'UTF8')), 'hex');

  SELECT o.* INTO organization
  FROM public.organizations o
  JOIN public.organization_invitations i ON i.organization_id = o.id
  WHERE i.token_hash = digest FOR UPDATE OF o;

  SELECT * INTO invitation FROM public.organization_invitations
  WHERE organization_id = organization.id AND token_hash = digest;
  SELECT lower(btrim(u.email)) INTO verified_email
  FROM auth.users u WHERE u.id = actor AND u.email_confirmed_at IS NOT NULL FOR SHARE;
  inviter_role := public.organization_role_for(organization.id, invitation.inviter_id);
  IF invitation.id IS NULL OR invitation.status <> 'pending' OR invitation.expires_at <= clock_timestamp()
     OR organization.archived_at IS NOT NULL OR verified_email IS DISTINCT FROM invitation.email
     OR coalesce(inviter_role, '') NOT IN ('owner', 'admin')
     OR (inviter_role = 'admin' AND invitation.role = 'admin') THEN
    RAISE EXCEPTION 'Invitation is unavailable.' USING ERRCODE = '42501';
  END IF;

  IF p_accept AND actor <> organization.owner_id THEN
    INSERT INTO public.organization_members (organization_id, user_id, role)
    VALUES (organization.id, actor, invitation.role)
    ON CONFLICT (organization_id, user_id) DO NOTHING;
  END IF;
  UPDATE public.organization_invitations SET status = result, responded_at = now()
  WHERE id = invitation.id;
  RETURN result;
END;
$$;

CREATE FUNCTION public.revoke_organization_invitation(p_organization_id uuid, p_invitation_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE actor_role text;
BEGIN
  PERFORM id FROM public.organizations WHERE id = p_organization_id FOR UPDATE;
  actor_role := public.organization_role(p_organization_id);
  UPDATE public.organization_invitations SET status = 'revoked', responded_at = now()
  WHERE id = p_invitation_id AND organization_id = p_organization_id AND status = 'pending'
    AND expires_at > clock_timestamp()
    AND (actor_role = 'owner' OR (actor_role = 'admin' AND role <> 'admin'));
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Invitation is unavailable.' USING ERRCODE = '42501';
  END IF;
END;
$$;

CREATE FUNCTION public.set_organization_member_role(p_organization_id uuid, p_user_id uuid, p_role text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  actor_role text;
  target_role text;
BEGIN
  PERFORM id FROM public.organizations WHERE id = p_organization_id FOR UPDATE;
  actor_role := public.organization_role(p_organization_id);
  SELECT role INTO target_role FROM public.organization_members
  WHERE organization_id = p_organization_id AND user_id = p_user_id;
  IF NOT FOUND OR p_user_id = auth.uid() OR coalesce(actor_role, '') NOT IN ('owner', 'admin')
     OR (actor_role = 'admin' AND (target_role = 'admin' OR p_role = 'admin')) THEN
    RAISE EXCEPTION 'You cannot manage this member.' USING ERRCODE = '42501';
  END IF;

  IF p_role IS NULL THEN
    DELETE FROM public.organization_members WHERE organization_id = p_organization_id AND user_id = p_user_id;
  ELSIF p_role IN ('admin', 'member', 'viewer') THEN
    UPDATE public.organization_members SET role = p_role
    WHERE organization_id = p_organization_id AND user_id = p_user_id;
  ELSE
    RAISE EXCEPTION 'Choose a valid membership role.' USING ERRCODE = '22023';
  END IF;
END;
$$;

CREATE FUNCTION public.transfer_organization_ownership(p_organization_id uuid, p_user_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  actor uuid := auth.uid();
  owner_id_before uuid;
BEGIN
  IF actor IS NULL OR p_user_id IS NULL OR p_user_id = actor THEN
    RAISE EXCEPTION 'Choose another organization member.' USING ERRCODE = '42501';
  END IF;
  PERFORM pg_advisory_xact_lock_shared(hashtextextended('noted-account:' || least(actor, p_user_id)::text, 0));
  PERFORM pg_advisory_xact_lock_shared(hashtextextended('noted-account:' || greatest(actor, p_user_id)::text, 0));
  PERFORM public.audit_assert_account_active(actor);
  PERFORM public.audit_assert_account_active(p_user_id);
  SELECT o.owner_id INTO owner_id_before FROM public.organizations o
  WHERE o.id = p_organization_id FOR UPDATE;
  IF owner_id_before IS DISTINCT FROM actor THEN
    RAISE EXCEPTION 'Only the organization owner can transfer ownership.' USING ERRCODE = '42501';
  END IF;
  DELETE FROM public.organization_members WHERE organization_id = p_organization_id AND user_id = p_user_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Choose an active organization member.' USING ERRCODE = '42501';
  END IF;
  UPDATE public.organizations SET owner_id = p_user_id, updated_at = now()
  WHERE id = p_organization_id;
  INSERT INTO public.organization_members (organization_id, user_id, role)
  VALUES (p_organization_id, actor, 'admin');
END;
$$;

REVOKE ALL ON FUNCTION
  public.organization_role_for(uuid, uuid),
  public.prepare_organization_invitation(uuid, uuid, text, text, text),
  public.organization_role(uuid),
  public.list_organization_members(uuid),
  public.list_organization_invitations(uuid),
  public.respond_to_organization_invitation(text, boolean),
  public.revoke_organization_invitation(uuid, uuid),
  public.set_organization_member_role(uuid, uuid, text),
  public.transfer_organization_ownership(uuid, uuid)
FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.prepare_organization_invitation(uuid, uuid, text, text, text) TO service_role;
GRANT EXECUTE ON FUNCTION
  public.organization_role(uuid),
  public.list_organization_members(uuid),
  public.list_organization_invitations(uuid),
  public.respond_to_organization_invitation(text, boolean),
  public.revoke_organization_invitation(uuid, uuid),
  public.set_organization_member_role(uuid, uuid, text),
  public.transfer_organization_ownership(uuid, uuid)
TO authenticated;
