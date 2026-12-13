-- Room members can see and restore their own archived room notes. Managers
-- keep the full list.
CREATE OR REPLACE FUNCTION public.list_archived_organization_room_notes(p_room_id uuid)
RETURNS SETOF public.organization_room_notes
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT n.* FROM public.organization_room_notes n
  WHERE n.room_id = p_room_id AND n.archived_at IS NOT NULL
    AND (
      public.organization_room_content_role(p_room_id) = 'manager'
      OR (public.organization_room_content_role(p_room_id) = 'member'
          AND n.created_by = auth.uid())
    )
$$;
REVOKE ALL ON FUNCTION public.list_archived_organization_room_notes(uuid)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_archived_organization_room_notes(uuid)
  TO authenticated, service_role;
