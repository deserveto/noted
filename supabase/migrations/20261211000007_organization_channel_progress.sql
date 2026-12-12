CREATE INDEX organization_rooms_channel_active_idx ON public.organization_rooms(channel_id,id)
WHERE archived_at IS NULL;

CREATE FUNCTION public.list_organization_channel_tasks(
  p_channel_id uuid,p_room_id uuid,p_assignee_id uuid,p_status text
)
RETURNS SETOF public.organization_tasks LANGUAGE sql STABLE
SECURITY INVOKER SET search_path = pg_catalog AS $$
  SELECT t.* FROM public.organization_tasks t
  JOIN public.organization_rooms r ON r.id = t.room_id
  WHERE r.channel_id = p_channel_id AND r.archived_at IS NULL AND t.archived_at IS NULL
    AND (p_room_id IS NULL OR r.id = p_room_id)
    AND (p_assignee_id IS NULL OR t.assignee_id = p_assignee_id)
    AND (p_status IS NULL OR t.status = p_status)
$$;

CREATE FUNCTION public.organization_channel_progress(
  p_channel_id uuid,p_room_id uuid,p_assignee_id uuid,p_status text
)
RETURNS jsonb LANGUAGE sql STABLE
SECURITY INVOKER SET search_path = pg_catalog AS $$
  SELECT jsonb_build_object(
    'total',count(*),
    'todo',count(*) FILTER (WHERE status = 'todo'),
    'in_progress',count(*) FILTER (WHERE status = 'in_progress'),
    'completed',count(*) FILTER (WHERE status = 'completed'),
    'completion_percent',coalesce(
      round(100.0 * count(*) FILTER (WHERE status = 'completed') / nullif(count(*),0),1),0
    )
  )
  FROM public.list_organization_channel_tasks(p_channel_id,p_room_id,p_assignee_id,p_status)
$$;

CREATE FUNCTION public.organization_channel_dashboard(
  p_channel_id uuid,p_room_id uuid,p_assignee_id uuid,p_status text,p_start integer,p_limit integer
)
RETURNS jsonb LANGUAGE sql STABLE
SECURITY INVOKER SET search_path = pg_catalog AS $$
  SELECT jsonb_build_object(
    'progress',public.organization_channel_progress(p_channel_id,p_room_id,p_assignee_id,p_status),
    'tasks',coalesce((
      SELECT jsonb_agg(to_jsonb(t) ORDER BY t.due_on NULLS LAST,t.id)
      FROM (
        SELECT * FROM public.list_organization_channel_tasks(p_channel_id,p_room_id,p_assignee_id,p_status)
        ORDER BY due_on NULLS LAST,id
        LIMIT least(greatest(coalesce(p_limit,50),1),100)
        OFFSET greatest(coalesce(p_start,0),0)
      ) t
    ),'[]'::jsonb)
  )
$$;

REVOKE ALL ON FUNCTION public.list_organization_channel_tasks(uuid,uuid,uuid,text),
  public.organization_channel_progress(uuid,uuid,uuid,text),
  public.organization_channel_dashboard(uuid,uuid,uuid,text,integer,integer)
FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.list_organization_channel_tasks(uuid,uuid,uuid,text),
  public.organization_channel_progress(uuid,uuid,uuid,text),
  public.organization_channel_dashboard(uuid,uuid,uuid,text,integer,integer)
TO authenticated;
