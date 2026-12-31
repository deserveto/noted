-- Channel and room invitations for the Members page. Archived areas are
-- included because their own pages no longer list invitations.
CREATE FUNCTION public.list_organization_area_invitations(p_organization_id uuid)
RETURNS TABLE (
  id uuid, email text, scope_role text, status text, expires_at timestamptz, created_at timestamptz,
  channel_name text, room_name text, area_archived boolean
)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT i.id, i.email, i.scope_role,
    CASE WHEN i.status = 'pending' AND i.expires_at <= now() THEN 'expired' ELSE i.status END,
    i.expires_at, i.created_at, c.name, r.name,
    c.archived_at IS NOT NULL OR r.archived_at IS NOT NULL
  FROM public.organization_invitations i
  JOIN public.organization_channels c ON c.id = i.scope_channel_id
  LEFT JOIN public.organization_rooms r ON r.id = i.scope_room_id
  WHERE i.organization_id = p_organization_id
    AND public.organization_role(p_organization_id) IN ('owner', 'admin')
$$;

-- RLS hides channel grants from someone who manages only a room. This returns
-- what those grants give in that room, and nothing else about the channel.
CREATE FUNCTION public.list_organization_room_inherited_access(p_room_id uuid)
RETURNS TABLE (user_id uuid, role text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT m.user_id, CASE WHEN member.role = 'viewer' THEN 'viewer' ELSE m.role END
  FROM public.organization_rooms r
  JOIN public.organization_channel_members m ON m.channel_id = r.channel_id
  CROSS JOIN LATERAL (
    SELECT public.organization_role_for(r.organization_id, m.user_id) AS role
  ) member
  WHERE r.id = p_room_id AND member.role IN ('member', 'viewer')
    AND public.organization_room_content_role(r.id) = 'manager'
$$;

-- Restrictive foreign keys refuse to delete a channel with rooms or a room with
-- notes or tasks, archived ones included. NULL means the caller cannot manage it.
CREATE FUNCTION public.organization_area_has_content(p_channel_id uuid, p_room_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT CASE
    WHEN public.organization_scope_role(p_channel_id, p_room_id) IS DISTINCT FROM 'manager' THEN NULL
    WHEN p_room_id IS NULL THEN EXISTS (
      SELECT 1 FROM public.organization_rooms r WHERE r.channel_id = p_channel_id)
    ELSE EXISTS (SELECT 1 FROM public.organization_room_notes n WHERE n.room_id = p_room_id)
      OR EXISTS (SELECT 1 FROM public.organization_tasks t WHERE t.room_id = p_room_id)
  END
$$;

REVOKE ALL ON FUNCTION public.list_organization_area_invitations(uuid),
  public.list_organization_room_inherited_access(uuid),
  public.organization_area_has_content(uuid, uuid)
FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.list_organization_area_invitations(uuid),
  public.list_organization_room_inherited_access(uuid),
  public.organization_area_has_content(uuid, uuid)
TO authenticated;
