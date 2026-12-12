CREATE TABLE public.organization_tasks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.organization_rooms(id) ON DELETE RESTRICT,
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  assignee_id uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  note_id uuid,
  title text NOT NULL CHECK (char_length(btrim(title)) BETWEEN 1 AND 200),
  description text NOT NULL DEFAULT '' CHECK (char_length(description) <= 10000),
  status text NOT NULL DEFAULT 'todo' CHECK (status IN ('todo','in_progress','completed')),
  due_on date,
  archived_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  revision integer NOT NULL DEFAULT 0,
  FOREIGN KEY (room_id,note_id)
    REFERENCES public.organization_room_notes(room_id,note_id) ON DELETE SET NULL (note_id)
);

CREATE INDEX organization_tasks_room_active_idx ON public.organization_tasks(room_id, status, id)
WHERE archived_at IS NULL;
CREATE INDEX organization_tasks_assignee_idx ON public.organization_tasks(assignee_id, room_id);
CREATE INDEX organization_tasks_creator_idx ON public.organization_tasks(created_by);
CREATE INDEX organization_tasks_note_idx ON public.organization_tasks(room_id, note_id) WHERE note_id IS NOT NULL;

CREATE TABLE public.organization_task_checklist (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  task_id uuid NOT NULL REFERENCES public.organization_tasks(id) ON DELETE CASCADE,
  title text NOT NULL CHECK (char_length(btrim(title)) BETWEEN 1 AND 200),
  completed boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX organization_task_checklist_task_idx ON public.organization_task_checklist(task_id,created_at,id);

ALTER TABLE public.organization_tasks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.organization_task_checklist ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.organization_tasks, public.organization_task_checklist FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.organization_tasks, public.organization_task_checklist TO authenticated;

CREATE POLICY organization_tasks_select ON public.organization_tasks FOR SELECT TO authenticated
  USING (archived_at IS NULL AND public.organization_room_content_role(room_id) IS NOT NULL);
CREATE POLICY organization_task_checklist_select ON public.organization_task_checklist FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.organization_tasks t WHERE t.id = task_id));

CREATE FUNCTION public.lock_organization_task(p_task_id uuid)
RETURNS public.organization_tasks LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE current_task public.organization_tasks%ROWTYPE;
BEGIN
  SELECT * INTO current_task FROM public.organization_tasks WHERE id = p_task_id AND archived_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Task is unavailable.' USING ERRCODE = '42501'; END IF;
  PERFORM public.lock_organization_room(current_task.room_id);
  SELECT * INTO current_task FROM public.organization_tasks WHERE id = p_task_id AND archived_at IS NULL;
  IF NOT FOUND OR public.organization_room_content_role(current_task.room_id) IS NULL THEN
    RAISE EXCEPTION 'Task is unavailable.' USING ERRCODE = '42501';
  END IF;
  RETURN current_task;
END;
$$;

CREATE FUNCTION public.save_organization_task(p_room_id uuid,p_task_id uuid,p_fields jsonb)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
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
  IF next_assignee IS DISTINCT FROM current_task.assignee_id AND (
    actor_role <> 'manager'
    OR (next_assignee IS NOT NULL AND coalesce(public.organization_room_content_role_for(p_room_id,next_assignee),'') NOT IN ('manager','member'))
  ) THEN
    RAISE EXCEPTION 'You cannot assign this task to that account.' USING ERRCODE = '42501';
  END IF;
  IF p_fields->>'note_id' IS NOT NULL AND (linked_note IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.organization_room_notes n
    WHERE n.room_id = p_room_id AND n.note_id = linked_note AND n.archived_at IS NULL
  )) THEN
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

CREATE FUNCTION public.set_organization_task_status(p_task_id uuid,p_status text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  task public.organization_tasks%ROWTYPE;
  actor_role text;
BEGIN
  task := public.lock_organization_task(p_task_id);
  actor_role := public.organization_room_content_role(task.room_id);
  IF NOT coalesce(actor_role = 'manager' OR (actor_role = 'member' AND task.assignee_id = auth.uid()), false) THEN
    RAISE EXCEPTION 'You cannot change this task status.' USING ERRCODE = '42501';
  END IF;
  IF p_status IS NULL OR p_status NOT IN ('todo','in_progress','completed') THEN
    RAISE EXCEPTION 'Choose a valid task status.' USING ERRCODE = '22023';
  END IF;
  UPDATE public.organization_tasks SET status = p_status, updated_at = now(), revision = revision + 1
  WHERE id = p_task_id AND status IS DISTINCT FROM p_status;
END;
$$;

CREATE FUNCTION public.archive_organization_task(p_task_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  task public.organization_tasks%ROWTYPE;
  actor_role text;
BEGIN
  task := public.lock_organization_task(p_task_id);
  actor_role := public.organization_room_content_role(task.room_id);
  IF NOT coalesce(actor_role = 'manager' OR (actor_role = 'member' AND task.created_by = auth.uid()), false) THEN
    RAISE EXCEPTION 'You cannot archive this task.' USING ERRCODE = '42501';
  END IF;
  UPDATE public.organization_tasks SET archived_at = now(),updated_at = now(),revision = revision + 1
  WHERE id = p_task_id;
END;
$$;

CREATE FUNCTION public.manage_organization_task_checklist(
  p_task_id uuid,p_item_id uuid,p_action text,p_title text,p_completed boolean
)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  task public.organization_tasks%ROWTYPE;
  actor_role text;
  result uuid;
BEGIN
  task := public.lock_organization_task(p_task_id);
  actor_role := public.organization_room_content_role(task.room_id);
  IF p_action IS NULL OR p_action NOT IN ('save','toggle','delete') THEN
    RAISE EXCEPTION 'Invalid checklist action.' USING ERRCODE = '22023';
  END IF;
  IF NOT coalesce(actor_role = 'manager' OR (actor_role = 'member' AND (
      (p_action = 'toggle' AND task.assignee_id = auth.uid())
      OR (p_action <> 'toggle' AND task.created_by = auth.uid())
    )),false) THEN
    RAISE EXCEPTION 'You cannot change this checklist.' USING ERRCODE = '42501';
  END IF;
  IF p_action = 'save' AND coalesce(char_length(btrim(p_title)),0) NOT BETWEEN 1 AND 200 THEN
    RAISE EXCEPTION 'Enter a checklist item title.' USING ERRCODE = '22023';
  END IF;
  IF p_action = 'toggle' AND p_completed IS NULL THEN
    RAISE EXCEPTION 'Choose whether the item is complete.' USING ERRCODE = '22023';
  END IF;

  IF p_action = 'delete' THEN
    DELETE FROM public.organization_task_checklist WHERE id = p_item_id AND task_id = p_task_id RETURNING id INTO result;
  ELSIF p_action = 'toggle' THEN
    UPDATE public.organization_task_checklist SET completed = p_completed, updated_at = now()
    WHERE id = p_item_id AND task_id = p_task_id RETURNING id INTO result;
  ELSIF p_item_id IS NULL THEN
    INSERT INTO public.organization_task_checklist(task_id,title)
    VALUES(p_task_id,btrim(p_title)) RETURNING id INTO result;
  ELSE
    UPDATE public.organization_task_checklist SET title = btrim(p_title), updated_at = now()
    WHERE id = p_item_id AND task_id = p_task_id RETURNING id INTO result;
  END IF;
  IF result IS NULL THEN RAISE EXCEPTION 'Checklist item is unavailable.' USING ERRCODE = '42501'; END IF;
  UPDATE public.organization_tasks SET updated_at = now() WHERE id = p_task_id;
  RETURN result;
END;
$$;

CREATE FUNCTION public.organization_task_assignees(p_room_id uuid)
RETURNS TABLE (user_id uuid,display_name text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT m.user_id,m.display_name
  FROM public.organization_rooms r
  CROSS JOIN LATERAL public.list_organization_members(r.organization_id) m
  WHERE r.id = p_room_id AND public.organization_room_content_role(r.id) = 'manager'
    AND public.organization_room_content_role_for(r.id,m.user_id) IN ('manager','member')
$$;

CREATE FUNCTION public.clear_unavailable_organization_task_assignee()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
  UPDATE public.organization_tasks t
  SET assignee_id = NULL,updated_at = now(),revision = revision + 1
  FROM public.organization_rooms r
  WHERE t.room_id = r.id AND r.organization_id = OLD.organization_id
    AND t.assignee_id = OLD.user_id
    AND coalesce(public.organization_room_content_role_for(r.id,OLD.user_id),'') NOT IN ('manager','member');
  RETURN NULL;
END;
$$;
CREATE TRIGGER organization_task_assignee_from_membership AFTER UPDATE OR DELETE ON public.organization_members
  FOR EACH ROW EXECUTE FUNCTION public.clear_unavailable_organization_task_assignee();
CREATE TRIGGER organization_task_assignee_from_channel AFTER UPDATE OR DELETE ON public.organization_channel_members
  FOR EACH ROW EXECUTE FUNCTION public.clear_unavailable_organization_task_assignee();
CREATE TRIGGER organization_task_assignee_from_room AFTER UPDATE OR DELETE ON public.organization_room_members
  FOR EACH ROW EXECUTE FUNCTION public.clear_unavailable_organization_task_assignee();

REVOKE ALL ON FUNCTION public.lock_organization_task(uuid), public.save_organization_task(uuid,uuid,jsonb),
  public.set_organization_task_status(uuid,text), public.archive_organization_task(uuid),
  public.manage_organization_task_checklist(uuid,uuid,text,text,boolean), public.organization_task_assignees(uuid),
  public.clear_unavailable_organization_task_assignee() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.save_organization_task(uuid,uuid,jsonb),
  public.set_organization_task_status(uuid,text), public.archive_organization_task(uuid),
  public.manage_organization_task_checklist(uuid,uuid,text,text,boolean),
  public.organization_task_assignees(uuid) TO authenticated;
