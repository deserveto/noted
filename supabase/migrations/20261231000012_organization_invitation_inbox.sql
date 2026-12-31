-- Recipients can review and answer an invitation from Activity by its ID.
-- The code functions now delegate here, so both paths share every check.
CREATE FUNCTION public.organization_invitation_is_authorized(p_invitation public.organization_invitations)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT coalesce(CASE
    WHEN p_invitation.scope_channel_id IS NOT NULL THEN
      public.organization_invitation_scope_name(
        p_invitation.organization_id, p_invitation.scope_channel_id, p_invitation.scope_room_id,
        p_invitation.inviter_id, p_invitation.scope_role
      ) IS NOT NULL
    ELSE (
      SELECT inviter.role = 'owner' OR (inviter.role = 'admin' AND p_invitation.role <> 'admin')
      FROM (SELECT public.organization_role_for(p_invitation.organization_id, p_invitation.inviter_id) AS role) inviter
    )
  END, false)
$$;

CREATE FUNCTION public.preview_organization_invitation_by_id(p_invitation_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog
AS $$
DECLARE
  actor uuid := auth.uid();
  organization public.organizations%ROWTYPE;
  invitation public.organization_invitations%ROWTYPE;
  verified_email text;
  member_role text;
  scope_role text;
  proposed_role text;
  existing_role text;
  role_conflict boolean := false;
  already_granted boolean := false;
  inviter_name text;
  channel_name text;
  room_name text;
  scope_kind text;
BEGIN
  IF actor IS NULL THEN
    RAISE EXCEPTION 'Invitation is unavailable.' USING ERRCODE = '42501';
  END IF;
  PERFORM public.audit_assert_account_active(actor);

  SELECT * INTO invitation
  FROM public.organization_invitations i
  WHERE i.id = p_invitation_id;

  SELECT * INTO organization
  FROM public.organizations o
  WHERE o.id = invitation.organization_id;

  SELECT lower(btrim(u.email)) INTO verified_email
  FROM auth.users u
  WHERE u.id = actor AND u.email_confirmed_at IS NOT NULL;

  IF invitation.id IS NULL
     OR organization.id IS NULL
     OR invitation.status <> 'pending'
     OR invitation.expires_at <= clock_timestamp()
     OR organization.archived_at IS NOT NULL
     OR verified_email IS DISTINCT FROM invitation.email
     OR (invitation.recipient_id IS NOT NULL AND invitation.recipient_id <> actor)
     OR (invitation.recipient_id IS NULL AND EXISTS (
       SELECT 1 FROM auth.users u
       WHERE u.id <> actor AND lower(btrim(u.email)) = invitation.email
     ))
     OR NOT public.organization_invitation_is_authorized(invitation) THEN
    RAISE EXCEPTION 'Invitation is unavailable.' USING ERRCODE = '42501';
  END IF;

  member_role := public.organization_role_for(organization.id, actor);
  IF invitation.scope_channel_id IS NULL THEN
    proposed_role := invitation.role;
    existing_role := member_role;
    role_conflict := (member_role IS NOT NULL AND member_role <> invitation.role);
    already_granted := (member_role IS NOT NULL AND member_role = invitation.role);
    scope_kind := 'organization';
  ELSE
    proposed_role := invitation.scope_role;
    scope_role := public.organization_scope_role_for(
      invitation.scope_channel_id,
      invitation.scope_room_id,
      actor
    );
    existing_role := coalesce(
      scope_role,
      CASE WHEN member_role = 'viewer' THEN 'viewer' ELSE NULL END
    );
    role_conflict := (
      (member_role IS NOT DISTINCT FROM 'viewer' AND invitation.scope_role <> 'viewer')
      OR (scope_role IS NOT NULL AND scope_role <> invitation.scope_role)
    );
    already_granted := (
      NOT role_conflict
      AND scope_role IS NOT NULL
      AND scope_role = invitation.scope_role
    );
    scope_kind := CASE
      WHEN invitation.scope_room_id IS NOT NULL THEN 'room'
      ELSE 'channel'
    END;
  END IF;

  SELECT coalesce(nullif(btrim(p.name), ''), 'Workspace manager') INTO inviter_name
  FROM public.profiles p
  WHERE p.id = invitation.inviter_id;
  inviter_name := coalesce(inviter_name, 'Workspace manager');

  IF invitation.scope_channel_id IS NOT NULL THEN
    SELECT c.name INTO channel_name
    FROM public.organization_channels c
    WHERE c.id = invitation.scope_channel_id;
  END IF;

  IF invitation.scope_room_id IS NOT NULL THEN
    SELECT r.name INTO room_name
    FROM public.organization_rooms r
    WHERE r.id = invitation.scope_room_id;
  END IF;

  RETURN jsonb_build_object(
    'organization_id', organization.id,
    'organization_name', organization.name,
    'channel_id', invitation.scope_channel_id,
    'channel_name', channel_name,
    'room_id', invitation.scope_room_id,
    'room_name', room_name,
    'scope_kind', scope_kind,
    'role', proposed_role,
    'inviter_name', inviter_name,
    'expires_at', invitation.expires_at,
    'role_conflict', role_conflict,
    'current_role', existing_role,
    'already_granted', already_granted
  );
END;
$$;

CREATE FUNCTION public.respond_to_organization_invitation_by_id(p_invitation_id uuid, p_accept boolean)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  actor uuid := auth.uid();
  organization public.organizations%ROWTYPE;
  invitation public.organization_invitations%ROWTYPE;
  verified_email text;
  member_role text;
  join_role text;
  scope_role text;
  result text := CASE WHEN p_accept THEN 'accepted' ELSE 'declined' END;
BEGIN
  IF actor IS NULL OR p_accept IS NULL THEN
    RAISE EXCEPTION 'Invitation is unavailable.' USING ERRCODE = '42501';
  END IF;
  PERFORM pg_advisory_xact_lock_shared(hashtextextended('noted-account:' || actor::text, 0));
  PERFORM public.audit_assert_account_active(actor);

  SELECT o.* INTO organization
  FROM public.organizations o
  JOIN public.organization_invitations i ON i.organization_id = o.id
  WHERE i.id = p_invitation_id FOR UPDATE OF o;

  SELECT lower(btrim(u.email)) INTO verified_email
  FROM auth.users u WHERE u.id = actor AND u.email_confirmed_at IS NOT NULL FOR SHARE;
  SELECT * INTO invitation FROM public.organization_invitations
  WHERE organization_id = organization.id AND id = p_invitation_id FOR UPDATE;
  IF invitation.id IS NULL OR invitation.status <> 'pending' OR invitation.expires_at <= clock_timestamp()
     OR organization.archived_at IS NOT NULL OR verified_email IS DISTINCT FROM invitation.email
     OR (invitation.recipient_id IS NOT NULL AND invitation.recipient_id <> actor)
     OR (invitation.recipient_id IS NULL AND EXISTS (
       SELECT 1 FROM auth.users u WHERE u.id <> actor AND lower(btrim(u.email)) = invitation.email
     ))
     OR NOT public.organization_invitation_is_authorized(invitation) THEN
    RAISE EXCEPTION 'Invitation is unavailable.' USING ERRCODE = '42501';
  END IF;

  IF p_accept THEN
    member_role := public.organization_role_for(organization.id, actor);
    IF member_role IS NULL THEN
      join_role := invitation.role;
      -- Joining as an organization viewer would block their other writable
      -- offers. An explicit organization-level offer still decides the role.
      IF invitation.scope_channel_id IS NOT NULL AND invitation.role = 'viewer' THEN
        SELECT i.role INTO join_role
        FROM public.organization_invitations i
        WHERE i.organization_id = organization.id AND i.email = invitation.email
          AND i.role IN ('member', 'viewer')
          AND i.status = 'pending' AND i.expires_at > clock_timestamp()
          AND (i.recipient_id IS NULL OR i.recipient_id = actor)
          AND public.organization_invitation_is_authorized(i)
        ORDER BY i.scope_channel_id IS NULL DESC, i.role = 'member' DESC
        LIMIT 1;
      END IF;
      INSERT INTO public.organization_members (organization_id, user_id, role)
      VALUES (organization.id, actor, join_role);
    ELSIF invitation.scope_channel_id IS NULL AND member_role <> invitation.role THEN
      RAISE EXCEPTION 'This invitation conflicts with your current role.' USING ERRCODE = 'P8701';
    END IF;

    IF invitation.scope_channel_id IS NOT NULL THEN
      scope_role := public.organization_scope_role_for(invitation.scope_channel_id, invitation.scope_room_id, actor);
      IF (member_role = 'viewer' AND invitation.scope_role <> 'viewer')
         OR (scope_role IS NOT NULL AND scope_role <> invitation.scope_role) THEN
        RAISE EXCEPTION 'This invitation conflicts with your current role.' USING ERRCODE = 'P8701';
      END IF;
      -- Matching inherited access should expire with its source grant.
      IF scope_role IS NULL THEN
        IF invitation.scope_room_id IS NULL THEN
          INSERT INTO public.organization_channel_members (organization_id, channel_id, user_id, role)
          VALUES (organization.id, invitation.scope_channel_id, actor, invitation.scope_role);
        ELSE
          INSERT INTO public.organization_room_members (organization_id, room_id, user_id, role)
          VALUES (organization.id, invitation.scope_room_id, actor, invitation.scope_role);
        END IF;
      END IF;
    END IF;
  END IF;
  UPDATE public.organization_invitations SET status = result, responded_at = now()
  WHERE id = invitation.id;
  RETURN result;
END;
$$;

CREATE OR REPLACE FUNCTION public.preview_organization_invitation(p_token text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE invitation_id uuid;
BEGIN
  IF auth.uid() IS NULL OR p_token IS NULL OR p_token !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'Invitation is unavailable.' USING ERRCODE = '42501';
  END IF;
  SELECT i.id INTO invitation_id FROM public.organization_invitations i
  WHERE i.token_hash = encode(sha256(convert_to(p_token, 'UTF8')), 'hex');
  RETURN public.preview_organization_invitation_by_id(invitation_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.respond_to_organization_invitation(p_token text, p_accept boolean)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE invitation_id uuid;
BEGIN
  IF auth.uid() IS NULL OR p_token IS NULL OR p_token !~ '^[0-9a-f]{64}$' OR p_accept IS NULL THEN
    RAISE EXCEPTION 'Invitation is unavailable.' USING ERRCODE = '42501';
  END IF;
  SELECT i.id INTO invitation_id FROM public.organization_invitations i
  WHERE i.token_hash = encode(sha256(convert_to(p_token, 'UTF8')), 'hex');
  RETURN public.respond_to_organization_invitation_by_id(invitation_id, p_accept);
END;
$$;

-- The notification ID is derived from the invitation and recipient, so calling
-- this more than once keeps a single Activity entry.
CREATE FUNCTION public.notify_organization_invitation(p_invitation_id uuid, p_recipient uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE invitation public.organization_invitations%ROWTYPE;
BEGIN
  SELECT * INTO invitation FROM public.organization_invitations i WHERE i.id = p_invitation_id;
  PERFORM public.emit_organization_activity(p_recipient,invitation.inviter_id,invitation.organization_id,
    invitation.scope_channel_id,invitation.scope_room_id,'invitation',invitation.id,'0','Organization invitation',
    'Open to review and respond, or use your invitation code.',false);
END;
$$;

CREATE OR REPLACE FUNCTION public.record_organization_invitation_activity()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE recipient uuid;
BEGIN
  IF TG_OP = 'INSERT' THEN
    SELECT u.id INTO recipient FROM auth.users u
    WHERE lower(btrim(u.email)) = NEW.email AND u.email_confirmed_at IS NOT NULL
    ORDER BY u.id LIMIT 1;
    PERFORM public.notify_organization_invitation(NEW.id, recipient);
  ELSIF NEW.status = 'accepted' AND OLD.status <> 'accepted' THEN
    PERFORM public.emit_organization_activity(NEW.inviter_id,auth.uid(),NEW.organization_id,
      NEW.scope_channel_id,NEW.scope_room_id,'membership_accepted',NEW.id,'0','Invitation accepted',
      'A member joined.',false);
  END IF;
  RETURN NULL;
END;
$$;

CREATE FUNCTION public.notify_verified_organization_invitee()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE invitation_id uuid;
BEGIN
  IF TG_OP = 'UPDATE' AND OLD.email_confirmed_at IS NOT NULL
     AND lower(btrim(NEW.email)) IS NOT DISTINCT FROM lower(btrim(OLD.email)) THEN
    RETURN NULL;
  END IF;
  FOR invitation_id IN
    SELECT i.id FROM public.organization_invitations i
    WHERE i.email = lower(btrim(NEW.email)) AND i.status = 'pending'
  LOOP
    PERFORM public.notify_organization_invitation(invitation_id, NEW.id);
  END LOOP;
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN
  -- A missing Activity entry must not stop someone from confirming their email.
  RAISE WARNING 'Could not record invitation activity (%).', SQLSTATE;
  RETURN NULL;
END;
$$;

-- Same-event triggers fire by name. This one must follow profile creation and
-- the revocation of invitations sent to the previous address.
CREATE TRIGGER organization_invitation_verified
AFTER INSERT OR UPDATE OF email, email_confirmed_at ON auth.users
FOR EACH ROW WHEN (NEW.email_confirmed_at IS NOT NULL)
EXECUTE FUNCTION public.notify_verified_organization_invitee();

REVOKE ALL ON FUNCTION
  public.organization_invitation_is_authorized(public.organization_invitations),
  public.notify_organization_invitation(uuid, uuid),
  public.notify_verified_organization_invitee(),
  public.preview_organization_invitation_by_id(uuid),
  public.respond_to_organization_invitation_by_id(uuid, boolean)
FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION
  public.preview_organization_invitation_by_id(uuid),
  public.respond_to_organization_invitation_by_id(uuid, boolean)
TO authenticated;

UPDATE public.notifications n
SET body = replace(n.body, 'Enter the code from your invitation email to respond.',
  'Open to review and respond, or use your invitation code.')
FROM public.organization_invitations i
WHERE n.organization_event = 'invitation' AND n.entity_id = i.id AND i.status = 'pending';

DO $$
DECLARE pending record;
BEGIN
  FOR pending IN
    SELECT i.id, u.id AS recipient
    FROM public.organization_invitations i
    JOIN auth.users u ON lower(btrim(u.email)) = i.email AND u.email_confirmed_at IS NOT NULL
    WHERE i.status = 'pending'
  LOOP
    PERFORM public.notify_organization_invitation(pending.id, pending.recipient);
  END LOOP;
END;
$$;
