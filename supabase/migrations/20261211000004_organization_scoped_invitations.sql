ALTER TABLE public.organization_rooms ADD UNIQUE (organization_id, channel_id, id);

ALTER TABLE public.organization_invitations
  ADD COLUMN scope_channel_id uuid,
  ADD COLUMN scope_room_id uuid,
  ADD COLUMN scope_role text,
  ADD CHECK (
    (scope_channel_id IS NULL AND scope_room_id IS NULL AND scope_role IS NULL)
    OR (scope_channel_id IS NOT NULL AND scope_role IS NOT NULL
      AND scope_role IN ('manager', 'member', 'viewer')
      AND role = CASE WHEN scope_role = 'viewer' THEN 'viewer' ELSE 'member' END)
  ),
  ADD FOREIGN KEY (organization_id, scope_channel_id)
    REFERENCES public.organization_channels(organization_id, id) ON DELETE CASCADE,
  ADD FOREIGN KEY (organization_id, scope_channel_id, scope_room_id)
    REFERENCES public.organization_rooms(organization_id, channel_id, id) ON DELETE CASCADE;

CREATE INDEX organization_invitations_scope_idx
  ON public.organization_invitations(organization_id, scope_channel_id, scope_room_id);

CREATE FUNCTION public.organization_invitation_scope_name(
  p_organization_id uuid, p_channel_id uuid, p_room_id uuid, p_actor_id uuid, p_role text
)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT coalesce(r.name, c.name)
  FROM public.organization_channels c
  LEFT JOIN public.organization_rooms r ON r.channel_id = c.id AND r.id = p_room_id
  WHERE c.organization_id = p_organization_id AND c.id = p_channel_id AND c.archived_at IS NULL
    AND (p_room_id IS NULL OR (r.id IS NOT NULL AND r.archived_at IS NULL))
    AND public.organization_scope_role_for(c.id, p_room_id, p_actor_id) = 'manager'
    AND (p_role IN ('member', 'viewer') OR (
      p_role = 'manager' AND (
        (p_room_id IS NOT NULL AND public.organization_scope_role_for(c.id, NULL, p_actor_id) = 'manager')
        OR public.organization_role_for(p_organization_id, p_actor_id) IN ('owner', 'admin')
      )
    ))
$$;

CREATE FUNCTION public.prepare_organization_scoped_invitation(
  p_organization_id uuid, p_inviter_id uuid, p_email text, p_role text, p_token_hash text,
  p_channel_id uuid, p_room_id uuid
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  org_name text;
  scope_name text;
  recipient text := lower(btrim(p_email));
  invitation_id uuid;
BEGIN
  IF NOT public.is_privileged_context() THEN
    RAISE EXCEPTION 'Permission denied.' USING ERRCODE = '42501';
  END IF;
  SELECT o.name INTO org_name FROM public.organizations o WHERE id = p_organization_id FOR UPDATE;
  scope_name := public.organization_invitation_scope_name(
    p_organization_id, p_channel_id, p_room_id, p_inviter_id, p_role
  );
  IF scope_name IS NULL THEN
    RAISE EXCEPTION 'You cannot invite a member to this area.' USING ERRCODE = '42501';
  END IF;
  IF recipient IS NULL OR char_length(recipient) > 254 OR recipient !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'
     OR p_token_hash IS NULL OR p_token_hash !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'Invalid invitation.' USING ERRCODE = '22023';
  END IF;
  UPDATE public.organization_invitations SET status = 'expired'
  WHERE organization_id = p_organization_id AND email = recipient
    AND status = 'pending' AND expires_at <= clock_timestamp();
  INSERT INTO public.organization_invitations
    (organization_id, inviter_id, email, role, token_hash, scope_channel_id, scope_room_id, scope_role)
  VALUES (p_organization_id, p_inviter_id, recipient, CASE WHEN p_role = 'viewer' THEN 'viewer' ELSE 'member' END,
    p_token_hash, p_channel_id, p_room_id, p_role)
  RETURNING id INTO invitation_id;
  RETURN jsonb_build_object('id', invitation_id, 'organizationName', org_name, 'scopeName', scope_name);
END;
$$;

CREATE OR REPLACE FUNCTION public.respond_to_organization_invitation(p_token text, p_accept boolean)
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
     OR (
       invitation.scope_channel_id IS NULL
       AND (coalesce(inviter_role, '') NOT IN ('owner', 'admin')
         OR (inviter_role = 'admin' AND invitation.role = 'admin'))
     )
     OR (
       invitation.scope_channel_id IS NOT NULL
       AND public.organization_invitation_scope_name(
         organization.id, invitation.scope_channel_id, invitation.scope_room_id,
         invitation.inviter_id, invitation.scope_role
       ) IS NULL
     ) THEN
    RAISE EXCEPTION 'Invitation is unavailable.' USING ERRCODE = '42501';
  END IF;

  IF p_accept AND actor <> organization.owner_id THEN
    INSERT INTO public.organization_members (organization_id, user_id, role)
    VALUES (organization.id, actor, invitation.role)
    ON CONFLICT (organization_id, user_id) DO NOTHING;
    IF invitation.scope_channel_id IS NOT NULL THEN
      IF public.organization_role_for(organization.id, actor) = 'viewer'
         AND invitation.scope_role <> 'viewer' THEN
        RAISE EXCEPTION 'Invitation is unavailable.' USING ERRCODE = '42501';
      END IF;
      IF invitation.scope_room_id IS NOT NULL THEN
        INSERT INTO public.organization_room_members (organization_id, room_id, user_id, role)
        VALUES (organization.id, invitation.scope_room_id, actor, invitation.scope_role)
        ON CONFLICT (room_id, user_id) DO NOTHING;
      ELSE
        INSERT INTO public.organization_channel_members (organization_id, channel_id, user_id, role)
        VALUES (organization.id, invitation.scope_channel_id, actor, invitation.scope_role)
        ON CONFLICT (channel_id, user_id) DO NOTHING;
      END IF;
    END IF;
  END IF;
  UPDATE public.organization_invitations SET status = result, responded_at = now()
  WHERE id = invitation.id;
  RETURN result;
END;
$$;

CREATE OR REPLACE FUNCTION public.list_organization_invitations(p_organization_id uuid)
RETURNS TABLE (id uuid, email text, role text, status text, expires_at timestamptz, created_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT i.id, i.email, i.role,
    CASE WHEN i.status = 'pending' AND i.expires_at <= now() THEN 'expired' ELSE i.status END,
    i.expires_at, i.created_at
  FROM public.organization_invitations i
  WHERE i.organization_id = p_organization_id AND i.scope_channel_id IS NULL
    AND (
      public.organization_role(p_organization_id) = 'owner'
      OR (public.organization_role(p_organization_id) = 'admin' AND i.role <> 'admin')
    )
$$;

CREATE FUNCTION public.list_organization_scope_invitations(p_organization_id uuid, p_channel_id uuid, p_room_id uuid)
RETURNS TABLE (id uuid, email text, scope_role text, status text, created_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT i.id, i.email, i.scope_role,
    CASE WHEN i.status = 'pending' AND i.expires_at <= now() THEN 'expired' ELSE i.status END, i.created_at
  FROM public.organization_invitations i
  WHERE i.organization_id = p_organization_id AND i.scope_channel_id = p_channel_id
    AND i.scope_room_id IS NOT DISTINCT FROM p_room_id
    AND public.organization_invitation_scope_name(
      i.organization_id, i.scope_channel_id, i.scope_room_id, auth.uid(), i.scope_role
    ) IS NOT NULL
$$;

CREATE OR REPLACE FUNCTION public.revoke_organization_invitation(p_organization_id uuid, p_invitation_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE actor_role text;
BEGIN
  PERFORM id FROM public.organizations WHERE id = p_organization_id FOR UPDATE;
  actor_role := public.organization_role(p_organization_id);
  UPDATE public.organization_invitations SET status = 'revoked', responded_at = now()
  WHERE id = p_invitation_id AND organization_id = p_organization_id AND status = 'pending'
    AND expires_at > clock_timestamp()
    AND (
      actor_role = 'owner'
      OR (actor_role = 'admin' AND role <> 'admin')
      OR (scope_channel_id IS NOT NULL AND public.organization_invitation_scope_name(
        organization_id, scope_channel_id, scope_room_id, auth.uid(), scope_role
      ) IS NOT NULL)
    );
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Invitation is unavailable.' USING ERRCODE = '42501';
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.organization_invitation_scope_name(uuid, uuid, uuid, uuid, text),
  public.prepare_organization_scoped_invitation(uuid, uuid, text, text, text, uuid, uuid),
  public.list_organization_scope_invitations(uuid, uuid, uuid) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION public.prepare_organization_scoped_invitation(uuid, uuid, text, text, text, uuid, uuid)
  TO service_role;
GRANT EXECUTE ON FUNCTION public.list_organization_scope_invitations(uuid, uuid, uuid)
  TO authenticated;
