-- Cross-team task inbox: the caller's assigned and created tasks with the
-- organization, channel and room names needed for an honest label.
CREATE OR REPLACE FUNCTION public.my_organization_tasks()
RETURNS TABLE(
  id uuid,
  room_id uuid,
  room_name text,
  channel_id uuid,
  channel_name text,
  organization_id uuid,
  organization_name text,
  title text,
  status text,
  due_on date,
  created_by uuid,
  assignee_id uuid,
  note_id uuid,
  archived_at timestamptz,
  updated_at timestamptz,
  revision integer
)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_catalog AS $$
  SELECT t.id, t.room_id, r.name, c.id, c.name, o.id, o.name,
         t.title, t.status, t.due_on, t.created_by, t.assignee_id, t.note_id,
         t.archived_at, t.updated_at, t.revision
    FROM public.organization_tasks t
    JOIN public.organization_rooms r ON r.id = t.room_id
    JOIN public.organization_channels c ON c.id = r.channel_id
    JOIN public.organizations o ON o.id = c.organization_id
   WHERE (t.assignee_id = auth.uid() OR t.created_by = auth.uid())
     AND t.archived_at IS NULL
     AND public.organization_room_content_role(t.room_id) IS NOT NULL
   ORDER BY t.due_on NULLS LAST, t.updated_at DESC;
$$;
REVOKE ALL ON FUNCTION public.my_organization_tasks() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_organization_tasks() TO authenticated;
