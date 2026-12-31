-- Channels are optional groups (#100). An organization with one channel reads as
-- Organization > Rooms, so its channel stays in the data but out of sight.
-- Access rules do not change.

CREATE FUNCTION public.organization_shows_channels(p_organization_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT count(*) > 1 FROM (
    SELECT 1 FROM public.organization_channels c
    WHERE c.organization_id = p_organization_id AND c.archived_at IS NULL LIMIT 2
  ) active
$$;

CREATE FUNCTION public.organization_area_path(p_organization_id uuid, p_channel_id uuid, p_room_id uuid)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT concat_ws(' / ', o.name,
    CASE WHEN public.organization_shows_channels(o.id) THEN c.name END, r.name)
  FROM public.organizations o
  LEFT JOIN public.organization_channels c ON c.id = p_channel_id
  LEFT JOIN public.organization_rooms r ON r.id = p_room_id
  WHERE o.id = p_organization_id
$$;

-- Creates a room in one step. Without a channel, an owner or admin gets the
-- organization's only active channel, or a new one when there is none yet. The
-- organization row lock keeps two people from creating it twice.
CREATE FUNCTION public.create_organization_room(p_organization_id uuid, p_channel_id uuid, p_name text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  channel uuid := p_channel_id;
  active uuid[];
BEGIN
  PERFORM 1 FROM public.organizations o
  WHERE o.id = p_organization_id AND o.archived_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Organization is unavailable.' USING ERRCODE = '42501';
  END IF;

  IF channel IS NULL THEN
    IF coalesce(public.organization_role(p_organization_id), '') NOT IN ('owner', 'admin') THEN
      RAISE EXCEPTION 'You cannot create rooms in this organization.' USING ERRCODE = '42501';
    END IF;
    SELECT array_agg(c.id) INTO active FROM public.organization_channels c
    WHERE c.organization_id = p_organization_id AND c.archived_at IS NULL;
    IF cardinality(active) > 1 THEN
      RAISE EXCEPTION 'Choose a channel for this room.' USING ERRCODE = '22023';
    END IF;
    channel := coalesce(active[1], public.manage_organization_scope(
      p_organization_id, NULL, NULL, 'channel', 'save', 'General'));
  END IF;

  RETURN jsonb_build_object(
    'channel_id', channel,
    'room_id', public.manage_organization_scope(p_organization_id, channel, NULL, 'room', 'save', p_name)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.emit_organization_activity(
  p_recipient uuid,p_actor uuid,p_org uuid,p_channel uuid,p_room uuid,
  p_event text,p_entity uuid,p_version text,p_title text,p_body text,p_email boolean
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  actor_name text;
  title text := p_title;
  body text := p_body;
BEGIN
  IF p_recipient IS NULL OR p_actor IS NULL OR p_recipient = p_actor
    OR NOT public.organization_activity_access(p_recipient,p_org,p_channel,p_room,p_event,p_entity) THEN
    RETURN;
  END IF;
  SELECT left(p.name,200) INTO actor_name FROM public.profiles p WHERE p.id = p_actor;
  IF p_event = 'channel_member_assigned' AND NOT public.organization_shows_channels(p_org) THEN
    title := 'Room access updated';
    body := 'You received access to all rooms.';
  END IF;

  INSERT INTO public.notifications(
    id,user_id,type,title,body,actor_id,actor_name,email_dispatched,
    organization_id,channel_id,room_id,organization_event,entity_id
  )
  VALUES (
    md5(concat_ws(':','organization',p_event,p_recipient,p_entity,p_version)),p_recipient,
    'organization',title,concat(body,' ',public.organization_area_path(p_org,p_channel,p_room)),
    p_actor,actor_name,NOT p_email,
    p_org,p_channel,p_room,p_event,p_entity
  ) ON CONFLICT (id) DO NOTHING;
END;
$$;

CREATE OR REPLACE FUNCTION public.refresh_organization_room_note_activity(p_note_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
  -- enforce_notification_update_rules rejects body changes made in a client session.
  PERFORM set_config('noted.privileged_op', 'on', true);
  UPDATE public.notifications n SET body = latest.body
  FROM (
    SELECT concat(coalesce(nullif(btrim(note.title), ''), 'Untitled note'), ' ',
      public.organization_area_path(r.organization_id, r.channel_id, r.id)) AS body
    FROM public.organization_room_notes note
    JOIN public.organization_rooms r ON r.id = note.room_id
    WHERE note.note_id = p_note_id
  ) latest
  WHERE n.organization_event = 'room_note_published' AND n.entity_id = p_note_id
    AND n.body IS DISTINCT FROM latest.body
    -- The account deletion barrier rejects writes for these recipients, which
    -- would fail the author's save.
    AND public.audit_account_active(n.user_id);
  PERFORM set_config('noted.privileged_op', 'off', true);
END;
$$;

CREATE OR REPLACE FUNCTION public.organization_activity_location(p_id text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT jsonb_build_object(
    'event', n.organization_event, 'organization', o.name,
    'channel', CASE WHEN public.organization_shows_channels(o.id) THEN c.name END,
    'room', r.name
  )
  FROM public.notifications n
  JOIN public.organizations o ON o.id = n.organization_id
  LEFT JOIN public.organization_channels c ON c.id = n.channel_id
  LEFT JOIN public.organization_rooms r ON r.id = n.room_id
  WHERE n.id = p_id AND public.can_deliver_organization_activity(n.id)
$$;

CREATE OR REPLACE FUNCTION public.prepare_organization_scoped_invitation(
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
  -- A lone channel covers the whole organization, so the email leaves it out.
  IF p_room_id IS NULL AND NOT public.organization_shows_channels(p_organization_id) THEN
    scope_name := NULL;
  END IF;
  RETURN jsonb_build_object('id', invitation_id, 'organizationName', org_name, 'scopeName', scope_name);
END;
$$;

-- The preview says whether the organization uses channels, because someone who
-- has not joined yet cannot look that up. Every check stays in the original.
ALTER FUNCTION public.preview_organization_invitation_by_id(uuid)
  RENAME TO organization_invitation_preview;
CREATE FUNCTION public.preview_organization_invitation_by_id(p_invitation_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT p.preview || jsonb_build_object('shows_channels',
    public.organization_shows_channels((p.preview->>'organization_id')::uuid))
  FROM (SELECT public.organization_invitation_preview(p_invitation_id) AS preview) p
$$;

REVOKE ALL ON FUNCTION
  public.organization_shows_channels(uuid),
  public.organization_area_path(uuid, uuid, uuid),
  public.create_organization_room(uuid, uuid, text),
  public.organization_invitation_preview(uuid),
  public.preview_organization_invitation_by_id(uuid)
FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION
  public.create_organization_room(uuid, uuid, text),
  public.preview_organization_invitation_by_id(uuid)
TO authenticated;
