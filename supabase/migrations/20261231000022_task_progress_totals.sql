-- Task progress totals (#90) and the organization-wide summary (#100).
-- Completion is completed active tasks / total active tasks everywhere.

-- p_status stays in the signature for existing callers but no longer filters:
-- counting only completed tasks would always report 100%.
CREATE OR REPLACE FUNCTION public.organization_channel_progress(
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
  FROM public.list_organization_channel_tasks(p_channel_id,p_room_id,p_assignee_id,NULL)
$$;

-- Dropped and recreated, not overloaded: two candidates that both accept the
-- six arguments sent by installed clients would make PostgREST reject the call.
DROP FUNCTION public.organization_channel_dashboard(uuid,uuid,uuid,text,integer,integer);
CREATE FUNCTION public.organization_channel_dashboard(
  p_channel_id uuid, p_room_id uuid, p_assignee_id uuid, p_status text, p_start integer, p_limit integer,
  p_today date DEFAULT NULL
)
RETURNS jsonb LANGUAGE sql STABLE
SECURITY INVOKER SET search_path = pg_catalog AS $$
  WITH scoped AS MATERIALIZED (
    SELECT * FROM public.list_organization_channel_tasks(p_channel_id, p_room_id, p_assignee_id, NULL)
  ), per_room AS (
    SELECT
      room_id,
      count(*)::int AS total,
      count(*) FILTER (WHERE status = 'completed')::int AS completed,
      count(*) FILTER (WHERE status <> 'completed' AND due_on < coalesce(p_today, current_date))::int AS overdue
    FROM scoped
    GROUP BY room_id
  )
  SELECT jsonb_build_object(
    'progress', public.organization_channel_progress(p_channel_id, p_room_id, p_assignee_id, NULL),
    'overdue', (SELECT coalesce(sum(overdue), 0)::int FROM per_room),
    'room_summary', coalesce((
      SELECT jsonb_agg(to_jsonb(s) ORDER BY s.room_id) FROM per_room s
    ), '[]'::jsonb),
    -- Size of the filtered list, for paging; progress.total ignores p_status.
    'task_count', (SELECT count(*)::int FROM scoped WHERE p_status IS NULL OR status = p_status),
    'tasks', coalesce((
      SELECT jsonb_agg(to_jsonb(t) ORDER BY t.due_on NULLS LAST, t.id)
      FROM (
        SELECT * FROM scoped
        WHERE p_status IS NULL OR status = p_status
        ORDER BY due_on NULLS LAST, id
        LIMIT least(greatest(coalesce(p_limit, 50), 1), 100)
        OFFSET greatest(coalesce(p_start, 0), 0)
      ) t
    ), '[]'::jsonb)
  )
$$;

-- SECURITY DEFINER so access is checked once per room instead of once per
-- task. organization_room_content_role is the same test the task and note
-- policies use; it excludes archived rooms, channels and organizations.
CREATE FUNCTION public.organization_task_overview(p_organization_id uuid, p_today date DEFAULT NULL)
RETURNS jsonb LANGUAGE sql STABLE
SECURITY DEFINER SET search_path = pg_catalog AS $$
  WITH rooms AS MATERIALIZED (
    SELECT r.id, r.name, c.name AS channel_name
    FROM public.organization_rooms r
    JOIN public.organization_channels c ON c.id = r.channel_id
    WHERE r.organization_id = p_organization_id
      AND public.organization_room_content_role(r.id) IS NOT NULL
  ), per_room AS (
    SELECT
      r.id AS room_id, r.name, r.channel_name,
      count(*)::int AS total,
      count(*) FILTER (WHERE t.status = 'todo')::int AS todo,
      count(*) FILTER (WHERE t.status = 'in_progress')::int AS in_progress,
      count(*) FILTER (WHERE t.status = 'completed')::int AS completed,
      count(*) FILTER (WHERE t.status <> 'completed' AND t.due_on < coalesce(p_today, current_date))::int AS overdue
    FROM rooms r
    JOIN public.organization_tasks t ON t.room_id = r.id AND t.archived_at IS NULL
    GROUP BY r.id, r.name, r.channel_name
  ), totals AS (
    SELECT
      coalesce(sum(total), 0)::int AS total,
      coalesce(sum(todo), 0)::int AS todo,
      coalesce(sum(in_progress), 0)::int AS in_progress,
      coalesce(sum(completed), 0)::int AS completed,
      coalesce(sum(overdue), 0)::int AS overdue
    FROM per_room
  )
  SELECT jsonb_build_object(
    'progress', jsonb_build_object(
      'total', total, 'todo', todo, 'in_progress', in_progress, 'completed', completed,
      'completion_percent', coalesce(round(100.0 * completed / nullif(total, 0), 1), 0)
    ),
    'overdue', overdue,
    'room_count', (SELECT count(*)::int FROM rooms),
    -- Rooms that need attention first.
    'rooms', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'room_id', p.room_id, 'name', p.name, 'channel_name', p.channel_name,
        'total', p.total, 'completed', p.completed, 'overdue', p.overdue
      ) ORDER BY p.overdue DESC, p.total - p.completed DESC, p.name, p.room_id)
      FROM per_room p
    ), '[]'::jsonb)
  )
  FROM totals
$$;

REVOKE ALL ON FUNCTION public.organization_channel_progress(uuid,uuid,uuid,text),
  public.organization_channel_dashboard(uuid,uuid,uuid,text,integer,integer,date),
  public.organization_task_overview(uuid,date)
FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.organization_channel_progress(uuid,uuid,uuid,text),
  public.organization_channel_dashboard(uuid,uuid,uuid,text,integer,integer,date),
  public.organization_task_overview(uuid,date)
TO authenticated;
