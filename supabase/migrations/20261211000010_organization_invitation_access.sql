-- Older pending codes have no record of intervening access or address changes.
UPDATE public.organization_invitations
SET status = CASE WHEN expires_at <= clock_timestamp() THEN 'expired' ELSE 'revoked' END,
    responded_at = now()
WHERE status = 'pending';

ALTER TABLE public.organization_invitations ADD COLUMN recipient_id uuid
  REFERENCES auth.users(id) ON DELETE SET NULL;

CREATE INDEX organization_invitations_pending_address_idx
  ON public.organization_invitations(email) WHERE status = 'pending';

CREATE FUNCTION public.bind_invited_organization_account()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE accounts uuid[];
BEGIN
  accounts := ARRAY(
    SELECT id FROM auth.users WHERE lower(btrim(email)) = NEW.email ORDER BY id FOR SHARE
  );
  IF cardinality(accounts) > 1 THEN
    RAISE EXCEPTION 'Choose an unambiguous account email.' USING ERRCODE = '22023';
  END IF;
  NEW.recipient_id := accounts[1];
  RETURN NEW;
END;
$$;

CREATE TRIGGER organization_invitation_address BEFORE INSERT ON public.organization_invitations
FOR EACH ROW EXECUTE FUNCTION public.bind_invited_organization_account();

CREATE FUNCTION public.invalidate_organization_invitations_at_old_email()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
  IF TG_OP = 'UPDATE' AND lower(btrim(NEW.email)) IS NOT DISTINCT FROM lower(btrim(OLD.email)) THEN
    RETURN NULL;
  END IF;
  UPDATE public.organization_invitations SET status = 'revoked', responded_at = now()
  WHERE email = lower(btrim(OLD.email)) AND status = 'pending'
    AND (recipient_id IS NULL OR recipient_id = OLD.id);
  RETURN NULL;
END;
$$;

CREATE TRIGGER organization_invitation_address_changed AFTER UPDATE OF email OR DELETE ON auth.users
FOR EACH ROW EXECUTE FUNCTION public.invalidate_organization_invitations_at_old_email();

CREATE FUNCTION public.invalidate_organization_access_invitations()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  channel uuid;
  room uuid;
  recipient text;
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.role = OLD.role THEN
    RETURN NULL;
  END IF;
  IF TG_TABLE_NAME = 'organization_channel_members' THEN
    channel := OLD.channel_id;
  ELSIF TG_TABLE_NAME = 'organization_room_members' THEN
    room := OLD.room_id;
  END IF;
  SELECT lower(btrim(email)) INTO recipient FROM auth.users WHERE id = OLD.user_id;
  UPDATE public.organization_invitations SET status = 'revoked', responded_at = now()
  WHERE organization_id = OLD.organization_id AND status = 'pending'
    AND (recipient_id = OLD.user_id OR (recipient_id IS NULL AND email = recipient) OR inviter_id = OLD.user_id)
    AND (channel IS NULL OR scope_channel_id = channel)
    AND (room IS NULL OR scope_room_id = room);
  RETURN NULL;
END;
$$;

CREATE TRIGGER organization_member_invitations AFTER DELETE OR UPDATE OF role ON public.organization_members
FOR EACH ROW EXECUTE FUNCTION public.invalidate_organization_access_invitations();
CREATE TRIGGER organization_channel_member_invitations AFTER DELETE OR UPDATE OF role ON public.organization_channel_members
FOR EACH ROW EXECUTE FUNCTION public.invalidate_organization_access_invitations();
CREATE TRIGGER organization_room_member_invitations AFTER DELETE OR UPDATE OF role ON public.organization_room_members
FOR EACH ROW EXECUTE FUNCTION public.invalidate_organization_access_invitations();

REVOKE ALL ON FUNCTION public.bind_invited_organization_account(),
  public.invalidate_organization_invitations_at_old_email(),
  public.invalidate_organization_access_invitations() FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.respond_to_organization_invitation(p_token text, p_accept boolean)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  actor uuid := auth.uid();
  digest text;
  organization public.organizations%ROWTYPE;
  invitation public.organization_invitations%ROWTYPE;
  verified_email text;
  inviter_role text;
  member_role text;
  scope_role text;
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

  SELECT lower(btrim(u.email)) INTO verified_email
  FROM auth.users u WHERE u.id = actor AND u.email_confirmed_at IS NOT NULL FOR SHARE;
  SELECT * INTO invitation FROM public.organization_invitations
  WHERE organization_id = organization.id AND token_hash = digest FOR UPDATE;
  inviter_role := public.organization_role_for(organization.id, invitation.inviter_id);
  IF invitation.id IS NULL OR invitation.status <> 'pending' OR invitation.expires_at <= clock_timestamp()
     OR organization.archived_at IS NOT NULL OR verified_email IS DISTINCT FROM invitation.email
     OR (invitation.recipient_id IS NOT NULL AND invitation.recipient_id <> actor)
     OR (invitation.recipient_id IS NULL AND EXISTS (
       SELECT 1 FROM auth.users u WHERE u.id <> actor AND lower(btrim(u.email)) = invitation.email
     ))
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

  IF p_accept THEN
    member_role := public.organization_role_for(organization.id, actor);
    IF member_role IS NULL THEN
      INSERT INTO public.organization_members (organization_id, user_id, role)
      VALUES (organization.id, actor, invitation.role);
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
