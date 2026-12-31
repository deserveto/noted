-- Undo for a removed checklist item (#89). Removing used to delete the row, so
-- Undo could only add a new, unchecked item at the end. Removal now marks the
-- row and 'restore' clears the mark, which keeps the original state and order
-- without trusting the client to describe them.
ALTER TABLE public.organization_task_checklist ADD COLUMN deleted_at timestamptz;

ALTER POLICY organization_task_checklist_select ON public.organization_task_checklist
  USING (deleted_at IS NULL AND EXISTS (SELECT 1 FROM public.organization_tasks t WHERE t.id = task_id));

CREATE OR REPLACE FUNCTION public.manage_organization_task_checklist(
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
  IF p_action IS NULL OR p_action NOT IN ('save','toggle','delete','restore') THEN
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
    -- Undo is offered for a few seconds, so an hour is ample.
    DELETE FROM public.organization_task_checklist
    WHERE task_id = p_task_id AND deleted_at < now() - interval '1 hour';
    UPDATE public.organization_task_checklist SET deleted_at = now(), updated_at = now()
    WHERE id = p_item_id AND task_id = p_task_id AND deleted_at IS NULL RETURNING id INTO result;
  ELSIF p_action = 'restore' THEN
    UPDATE public.organization_task_checklist SET deleted_at = NULL, updated_at = now()
    WHERE id = p_item_id AND task_id = p_task_id AND deleted_at IS NOT NULL RETURNING id INTO result;
  ELSIF p_action = 'toggle' THEN
    UPDATE public.organization_task_checklist SET completed = p_completed, updated_at = now()
    WHERE id = p_item_id AND task_id = p_task_id AND deleted_at IS NULL RETURNING id INTO result;
  ELSIF p_item_id IS NULL THEN
    INSERT INTO public.organization_task_checklist(task_id,title)
    VALUES(p_task_id,btrim(p_title)) RETURNING id INTO result;
  ELSE
    UPDATE public.organization_task_checklist SET title = btrim(p_title), updated_at = now()
    WHERE id = p_item_id AND task_id = p_task_id AND deleted_at IS NULL RETURNING id INTO result;
  END IF;
  IF result IS NULL THEN RAISE EXCEPTION 'Checklist item is unavailable.' USING ERRCODE = '42501'; END IF;
  UPDATE public.organization_tasks SET updated_at = now() WHERE id = p_task_id;
  RETURN result;
END;
$$;

REVOKE ALL ON FUNCTION public.manage_organization_task_checklist(uuid,uuid,text,text,boolean)
  FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.manage_organization_task_checklist(uuid,uuid,text,text,boolean)
  TO authenticated;
