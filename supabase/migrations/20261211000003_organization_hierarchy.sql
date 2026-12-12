CREATE TABLE public.organization_channels (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT,
  name text NOT NULL CHECK (char_length(btrim(name)) BETWEEN 1 AND 100),
  archived_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (organization_id, id)
);

CREATE TABLE public.organization_rooms (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  channel_id uuid NOT NULL,
  name text NOT NULL CHECK (char_length(btrim(name)) BETWEEN 1 AND 100),
  archived_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (organization_id, id),
  FOREIGN KEY (organization_id, channel_id)
    REFERENCES public.organization_channels(organization_id, id) ON DELETE RESTRICT
);

CREATE INDEX organization_rooms_channel_idx ON public.organization_rooms(organization_id, channel_id);

CREATE TABLE public.organization_channel_members (
  organization_id uuid NOT NULL,
  channel_id uuid NOT NULL,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  role text NOT NULL CHECK (role IN ('manager', 'member', 'viewer')),
  PRIMARY KEY (channel_id, user_id),
  FOREIGN KEY (organization_id, channel_id)
    REFERENCES public.organization_channels(organization_id, id) ON DELETE CASCADE
);

CREATE TABLE public.organization_room_members (
  organization_id uuid NOT NULL,
  room_id uuid NOT NULL,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  role text NOT NULL CHECK (role IN ('manager', 'member', 'viewer')),
  PRIMARY KEY (room_id, user_id),
  FOREIGN KEY (organization_id, room_id)
    REFERENCES public.organization_rooms(organization_id, id) ON DELETE CASCADE
);

CREATE INDEX organization_channel_members_user_idx ON public.organization_channel_members(user_id, organization_id);
CREATE INDEX organization_room_members_user_idx ON public.organization_room_members(user_id, organization_id);

ALTER TABLE public.organization_channels ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.organization_rooms ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.organization_channel_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.organization_room_members ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.organization_channels, public.organization_rooms,
  public.organization_channel_members, public.organization_room_members FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.organization_channels, public.organization_rooms,
  public.organization_channel_members, public.organization_room_members TO authenticated;

CREATE FUNCTION public.organization_scope_role_for(p_channel_id uuid, p_room_id uuid, p_user_id uuid)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT CASE
    WHEN roles.organization_role IS NULL THEN NULL
    WHEN roles.organization_role IN ('owner', 'admin') THEN 'manager'
    WHEN roles.organization_role = 'viewer' THEN
      CASE WHEN channel_member.role IS NOT NULL OR room_member.role IS NOT NULL THEN 'viewer' END
    WHEN 'manager' IN (channel_member.role, room_member.role) THEN 'manager'
    WHEN 'member' IN (channel_member.role, room_member.role) THEN 'member'
    WHEN 'viewer' IN (channel_member.role, room_member.role) THEN 'viewer'
  END
  FROM public.organization_channels c
  JOIN public.organizations o ON o.id = c.organization_id
  LEFT JOIN public.organization_rooms r ON r.channel_id = c.id AND r.id = p_room_id
  LEFT JOIN public.organization_channel_members channel_member
    ON channel_member.channel_id = c.id AND channel_member.user_id = p_user_id
  LEFT JOIN public.organization_room_members room_member
    ON room_member.room_id = r.id AND room_member.user_id = p_user_id
  CROSS JOIN LATERAL (
    SELECT public.organization_role_for(o.id, p_user_id) AS organization_role
  ) roles
  WHERE c.id = p_channel_id AND o.archived_at IS NULL
    AND (p_room_id IS NULL OR (r.id IS NOT NULL AND c.archived_at IS NULL))
$$;

CREATE FUNCTION public.organization_scope_role(p_channel_id uuid, p_room_id uuid DEFAULT NULL)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT public.organization_scope_role_for(p_channel_id, p_room_id, auth.uid())
$$;

CREATE FUNCTION public.can_view_organization_channel(p_channel_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.organization_channels c
    WHERE c.id = p_channel_id AND (
      public.organization_scope_role(c.id) = 'manager'
      OR (c.archived_at IS NULL AND (
        public.organization_scope_role(c.id) IS NOT NULL
        OR (public.organization_role(c.organization_id) IS NOT NULL AND EXISTS (
          SELECT 1 FROM public.organization_rooms r
          JOIN public.organization_room_members m ON m.room_id = r.id AND m.user_id = auth.uid()
          WHERE r.channel_id = c.id
            AND (r.archived_at IS NULL OR public.organization_scope_role(c.id, r.id) = 'manager')
            AND public.organization_scope_role(c.id, r.id) IS NOT NULL
        ))
      ))
    )
  )
$$;

CREATE POLICY organization_channels_select ON public.organization_channels FOR SELECT TO authenticated
  USING (public.can_view_organization_channel(id));
CREATE POLICY organization_rooms_select ON public.organization_rooms FOR SELECT TO authenticated
  USING (
    public.organization_scope_role(channel_id, id) = 'manager'
    OR (archived_at IS NULL AND public.organization_scope_role(channel_id, id) IS NOT NULL)
  );
CREATE POLICY organization_channel_members_select ON public.organization_channel_members FOR SELECT TO authenticated
  USING (public.organization_scope_role(channel_id) = 'manager');
CREATE POLICY organization_room_members_select ON public.organization_room_members FOR SELECT TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.organization_rooms r
    WHERE r.id = room_id AND public.organization_scope_role(r.channel_id, r.id) = 'manager'
  ));

CREATE FUNCTION public.manage_organization_scope(
  p_organization_id uuid, p_channel_id uuid, p_room_id uuid,
  p_kind text, p_action text, p_name text
)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  channel public.organization_channels%ROWTYPE;
  room public.organization_rooms%ROWTYPE;
  result uuid;
  archived boolean;
BEGIN
  IF p_kind IS NULL OR p_kind NOT IN ('channel', 'room')
     OR p_action IS NULL OR p_action NOT IN ('save', 'archive', 'restore', 'delete')
     OR (p_kind = 'channel' AND p_room_id IS NOT NULL) THEN
    RAISE EXCEPTION 'Invalid channel or room action.' USING ERRCODE = '22023';
  END IF;
  PERFORM id FROM public.organizations WHERE id = p_organization_id AND archived_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Organization is unavailable.' USING ERRCODE = '42501';
  END IF;
  IF p_action = 'save' AND (p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 100) THEN
    RAISE EXCEPTION 'Enter a name of up to 100 characters.' USING ERRCODE = '22023';
  END IF;

  IF p_kind = 'channel' AND p_channel_id IS NULL AND p_action = 'save' THEN
    IF coalesce(public.organization_role(p_organization_id), '') NOT IN ('owner', 'admin') THEN
      RAISE EXCEPTION 'You cannot create channels in this organization.' USING ERRCODE = '42501';
    END IF;
    INSERT INTO public.organization_channels(organization_id, name)
    VALUES (p_organization_id, btrim(p_name)) RETURNING id INTO result;
    RETURN result;
  END IF;

  SELECT * INTO channel FROM public.organization_channels
  WHERE organization_id = p_organization_id AND id = p_channel_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Channel is unavailable.' USING ERRCODE = '42501';
  END IF;
  IF p_kind = 'room' AND p_room_id IS NULL AND p_action = 'save' THEN
    IF channel.archived_at IS NOT NULL OR public.organization_scope_role(p_channel_id) IS DISTINCT FROM 'manager' THEN
      RAISE EXCEPTION 'You cannot create rooms in this channel.' USING ERRCODE = '42501';
    END IF;
    INSERT INTO public.organization_rooms(organization_id, channel_id, name)
    VALUES (p_organization_id, p_channel_id, btrim(p_name)) RETURNING id INTO result;
    INSERT INTO public.organization_room_members(organization_id, room_id, user_id, role)
    VALUES (p_organization_id, result, auth.uid(), 'manager');
    RETURN result;
  END IF;

  IF p_kind = 'room' THEN
    SELECT * INTO room FROM public.organization_rooms
    WHERE organization_id = p_organization_id AND channel_id = p_channel_id AND id = p_room_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Room is unavailable.' USING ERRCODE = '42501';
    END IF;
    archived := room.archived_at IS NOT NULL;
  ELSE
    archived := channel.archived_at IS NOT NULL;
  END IF;

  IF public.organization_scope_role(p_channel_id, p_room_id) IS DISTINCT FROM 'manager' THEN
    RAISE EXCEPTION 'You cannot manage this channel or room.' USING ERRCODE = '42501';
  END IF;
  IF p_action = 'delete' AND NOT archived THEN
    RAISE EXCEPTION 'Archive this channel or room before deleting it.' USING ERRCODE = '55000';
  END IF;

  IF p_kind = 'room' THEN
    IF p_action = 'delete' THEN
      DELETE FROM public.organization_rooms WHERE id = p_room_id;
    ELSE
      UPDATE public.organization_rooms SET
        name = CASE WHEN p_action = 'save' THEN btrim(p_name) ELSE name END,
        archived_at = CASE WHEN p_action = 'restore' THEN NULL
          WHEN p_action = 'archive' THEN coalesce(archived_at, now()) ELSE archived_at END,
        updated_at = now()
      WHERE id = p_room_id;
    END IF;
    RETURN p_room_id;
  END IF;

  IF p_action = 'delete' THEN
    DELETE FROM public.organization_channels WHERE id = p_channel_id;
  ELSE
    UPDATE public.organization_channels SET
      name = CASE WHEN p_action = 'save' THEN btrim(p_name) ELSE name END,
      archived_at = CASE WHEN p_action = 'restore' THEN NULL
        WHEN p_action = 'archive' THEN coalesce(archived_at, now()) ELSE archived_at END,
      updated_at = now()
    WHERE id = p_channel_id;
  END IF;
  RETURN p_channel_id;
END;
$$;

CREATE FUNCTION public.set_organization_scope_member(
  p_organization_id uuid, p_channel_id uuid, p_room_id uuid, p_user_id uuid, p_role text
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  target_role text;
  old_role text;
  broad_manager boolean;
BEGIN
  PERFORM id FROM public.organizations WHERE id = p_organization_id AND archived_at IS NULL FOR UPDATE;
  IF NOT FOUND OR NOT EXISTS (
    SELECT 1 FROM public.organization_channels c WHERE c.id = p_channel_id
      AND c.organization_id = p_organization_id AND c.archived_at IS NULL
  ) OR public.organization_scope_role(p_channel_id, p_room_id) IS DISTINCT FROM 'manager'
    OR p_user_id = auth.uid() THEN
    RAISE EXCEPTION 'You cannot manage access to this channel or room.' USING ERRCODE = '42501';
  END IF;

  target_role := public.organization_role_for(p_organization_id, p_user_id);
  IF coalesce(target_role, '') NOT IN ('member', 'viewer')
     OR (target_role = 'viewer' AND p_role IN ('manager', 'member')) THEN
    RAISE EXCEPTION 'Choose an organization member and an eligible role.' USING ERRCODE = '42501';
  END IF;
  IF p_role IS NOT NULL AND p_role NOT IN ('manager', 'member', 'viewer') THEN
    RAISE EXCEPTION 'Choose a valid scope role.' USING ERRCODE = '22023';
  END IF;

  IF p_room_id IS NULL THEN
    IF coalesce(public.organization_role(p_organization_id), '') NOT IN ('owner', 'admin') THEN
      RAISE EXCEPTION 'Only owners and admins can manage channel access.' USING ERRCODE = '42501';
    END IF;
    IF p_role IS NULL THEN
      DELETE FROM public.organization_channel_members WHERE channel_id = p_channel_id AND user_id = p_user_id;
    ELSE
      INSERT INTO public.organization_channel_members(organization_id, channel_id, user_id, role)
      VALUES (p_organization_id, p_channel_id, p_user_id, p_role)
      ON CONFLICT (channel_id, user_id) DO UPDATE SET role = excluded.role;
    END IF;
    RETURN;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.organization_rooms r WHERE r.id = p_room_id
      AND r.channel_id = p_channel_id AND r.archived_at IS NULL
  ) THEN
    RAISE EXCEPTION 'Room is unavailable.' USING ERRCODE = '42501';
  END IF;
  SELECT role INTO old_role FROM public.organization_room_members
  WHERE room_id = p_room_id AND user_id = p_user_id;
  broad_manager := public.organization_scope_role(p_channel_id) IS NOT DISTINCT FROM 'manager';
  IF NOT broad_manager AND (p_role = 'manager' OR old_role = 'manager') THEN
    RAISE EXCEPTION 'Only channel managers can delegate room management.' USING ERRCODE = '42501';
  END IF;

  IF p_role IS NULL THEN
    DELETE FROM public.organization_room_members WHERE room_id = p_room_id AND user_id = p_user_id;
  ELSE
    INSERT INTO public.organization_room_members(organization_id, room_id, user_id, role)
    VALUES (p_organization_id, p_room_id, p_user_id, p_role)
    ON CONFLICT (room_id, user_id) DO UPDATE SET role = excluded.role;
  END IF;
END;
$$;

CREATE FUNCTION public.clear_organization_scope_memberships()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
  DELETE FROM public.organization_channel_members
  WHERE organization_id = OLD.organization_id AND user_id = OLD.user_id;
  DELETE FROM public.organization_room_members
  WHERE organization_id = OLD.organization_id AND user_id = OLD.user_id;
  RETURN OLD;
END;
$$;

CREATE TRIGGER organization_scope_members_cleanup AFTER DELETE ON public.organization_members
FOR EACH ROW EXECUTE FUNCTION public.clear_organization_scope_memberships();

REVOKE ALL ON FUNCTION public.organization_scope_role_for(uuid, uuid, uuid),
  public.organization_scope_role(uuid, uuid), public.can_view_organization_channel(uuid),
  public.manage_organization_scope(uuid, uuid, uuid, text, text, text),
  public.set_organization_scope_member(uuid, uuid, uuid, uuid, text),
  public.clear_organization_scope_memberships() FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION public.organization_scope_role(uuid, uuid),
  public.can_view_organization_channel(uuid),
  public.manage_organization_scope(uuid, uuid, uuid, text, text, text),
  public.set_organization_scope_member(uuid, uuid, uuid, uuid, text)
TO authenticated;
