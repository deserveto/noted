-- Follow-up hardening for the four migrations already applied on 2026-12-13.
-- The definitions below match what is deployed except for a tighter search_path
-- and the removal of service_role EXECUTE from user-scoped archived-list RPCs.
-- This file is intentionally NOT applied by the PR review.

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
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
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
REVOKE ALL ON FUNCTION public.my_organization_tasks() FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.my_organization_tasks() TO authenticated;

REVOKE ALL ON FUNCTION public.save_organization_task(uuid,uuid,jsonb),
  public.list_archived_organization_tasks(uuid) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.save_organization_task(uuid,uuid,jsonb),
  public.list_archived_organization_tasks(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.list_archived_organization_room_notes(uuid)
  FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.list_archived_organization_room_notes(uuid)
  TO authenticated;
