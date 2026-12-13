-- Creators can assign a task to themselves, and members can see and restore
-- their own archived tasks. Managers keep the wider assignment rights.
CREATE OR REPLACE FUNCTION public.save_organization_task(
  p_room_id uuid, p_task_id uuid, p_fields jsonb
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  current_task public.organization_tasks%ROWTYPE;
  actor_role text;
  next_assignee uuid;
  linked_note uuid := public.try_parse_uuid(p_fields->>'note_id');
  due date;
  result uuid;
BEGIN
  PERFORM public.lock_organization_room(p_room_id);
  actor_role := public.organization_room_content_role(p_room_id);
  IF coalesce(actor_role,'') NOT IN ('manager','member') THEN
    RAISE EXCEPTION 'You cannot edit tasks in this room.' USING ERRCODE = '42501';
  END IF;
  IF p_task_id IS NOT NULL THEN
    SELECT * INTO current_task FROM public.organization_tasks
    WHERE id = p_task_id AND room_id = p_room_id AND archived_at IS NULL;
    IF NOT FOUND OR (actor_role <> 'manager' AND current_task.created_by IS DISTINCT FROM auth.uid()) THEN
      RAISE EXCEPTION 'Task is unavailable.' USING ERRCODE = '42501';
    END IF;
  END IF;

  next_assignee := CASE WHEN p_fields ? 'assignee_id'
    THEN public.try_parse_uuid(p_fields->>'assignee_id') ELSE current_task.assignee_id END;
  IF p_fields->>'assignee_id' IS NOT NULL AND next_assignee IS NULL THEN
    RAISE EXCEPTION 'Invalid assignee.' USING ERRCODE = '22023';
  END IF;
  IF next_assignee IS DISTINCT FROM current_task.assignee_id THEN
    IF actor_role = 'manager' THEN
      IF next_assignee IS NOT NULL AND coalesce(
          public.organization_room_content_role_for(p_room_id,next_assignee),''
        ) NOT IN ('manager','member') THEN
        RAISE EXCEPTION 'You cannot assign this task to that account.' USING ERRCODE = '42501';
      END IF;
    ELSIF NOT (
      actor_role = 'member'
      AND next_assignee = auth.uid()
      AND (p_task_id IS NULL OR current_task.created_by = auth.uid())
    ) THEN
      RAISE EXCEPTION 'You can only assign a task to yourself.' USING ERRCODE = '42501';
    END IF;
  END IF;
  IF p_fields->>'note_id' IS NOT NULL AND (linked_note IS NULL OR (
    linked_note IS DISTINCT FROM current_task.note_id AND NOT EXISTS (
    SELECT 1 FROM public.organization_room_notes n
    WHERE n.room_id = p_room_id AND n.note_id = linked_note AND n.archived_at IS NULL
  ))) THEN
    RAISE EXCEPTION 'The linked note is unavailable in this room.' USING ERRCODE = '42501';
  END IF;
  IF coalesce(char_length(btrim(p_fields->>'title')),0) NOT BETWEEN 1 AND 200
     OR char_length(coalesce(p_fields->>'description','')) > 10000
     OR (p_fields->>'due_on' IS NOT NULL AND p_fields->>'due_on' !~ '^\d{4}-\d{2}-\d{2}$') THEN
    RAISE EXCEPTION 'Invalid task fields.' USING ERRCODE = '22023';
  END IF;
  due := (p_fields->>'due_on')::date;

  IF p_task_id IS NULL THEN
    INSERT INTO public.organization_tasks(room_id,created_by,assignee_id,note_id,title,description,due_on)
    VALUES (p_room_id,auth.uid(),next_assignee,linked_note,btrim(p_fields->>'title'),coalesce(p_fields->>'description',''),due)
    RETURNING id INTO result;
  ELSE
    IF p_fields ? 'expected_revision' AND current_task.revision IS DISTINCT FROM (p_fields->>'expected_revision')::integer THEN
      RAISE EXCEPTION 'This task changed. Reload it before editing.' USING ERRCODE = '40001';
    END IF;
    UPDATE public.organization_tasks
    SET assignee_id = next_assignee, note_id = linked_note, title = btrim(p_fields->>'title'),
        description = coalesce(p_fields->>'description',''), due_on = due,
        updated_at = now(), revision = revision + 1
    WHERE id = p_task_id RETURNING id INTO result;
  END IF;
  RETURN result;
END;
$$;

CREATE OR REPLACE FUNCTION public.list_archived_organization_tasks(p_room_id uuid)
RETURNS SETOF public.organization_tasks
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT t.* FROM public.organization_tasks t
  WHERE t.room_id = p_room_id AND t.archived_at IS NOT NULL
    AND (
      public.organization_room_content_role(p_room_id) = 'manager'
      OR (public.organization_room_content_role(p_room_id) = 'member'
          AND t.created_by = auth.uid())
    )
$$;

REVOKE ALL ON FUNCTION public.save_organization_task(uuid,uuid,jsonb),
  public.list_archived_organization_tasks(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_organization_task(uuid,uuid,jsonb),
  public.list_archived_organization_tasks(uuid) TO authenticated, service_role;
