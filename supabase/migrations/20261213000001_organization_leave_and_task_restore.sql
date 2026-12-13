-- O-02: let a non-owner member remove their own organization membership.
-- `set_organization_member_role` intentionally refuses self-targeting
-- (p_user_id = auth.uid()), so this is a separate, narrower RPC. The
-- existing `organization_scope_members_cleanup` AFTER DELETE trigger on
-- organization_members already removes the departing member's channel and
-- room grants, so no extra cleanup is needed here.
CREATE FUNCTION public.leave_organization(p_organization_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  actor uuid := auth.uid();
BEGIN
  IF actor IS NULL THEN
    RAISE EXCEPTION 'Sign in required.' USING ERRCODE = '42501';
  END IF;
  PERFORM id FROM public.organizations WHERE id = p_organization_id FOR UPDATE;
  IF EXISTS (
    SELECT 1 FROM public.organizations WHERE id = p_organization_id AND owner_id = actor
  ) THEN
    RAISE EXCEPTION 'Transfer ownership or delete the organization instead of leaving.'
      USING ERRCODE = '42501';
  END IF;
  DELETE FROM public.organization_members
  WHERE organization_id = p_organization_id AND user_id = actor;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'You are not a member of this organization.' USING ERRCODE = '42501';
  END IF;
END;
$$;

-- O-07: the SELECT policy on organization_tasks requires archived_at IS
-- NULL, so archived tasks are otherwise invisible to every client. This
-- mirrors the read-only `list_organization_*` RPCs: a plain SQL function
-- that is itself the access check, returning nothing for a non-manager
-- instead of raising.
CREATE FUNCTION public.list_archived_organization_tasks(p_room_id uuid)
RETURNS SETOF public.organization_tasks
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT t.* FROM public.organization_tasks t
  WHERE t.room_id = p_room_id AND t.archived_at IS NOT NULL
    AND public.organization_room_content_role(p_room_id) = 'manager'
$$;

-- Mirrors archive_organization_task's own permission check (manager, or the
-- member who created the task).
CREATE FUNCTION public.restore_organization_task(p_task_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  task public.organization_tasks%ROWTYPE;
  actor_role text;
BEGIN
  SELECT * INTO task FROM public.organization_tasks WHERE id = p_task_id AND archived_at IS NOT NULL;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Task is unavailable.' USING ERRCODE = '42501';
  END IF;
  PERFORM public.lock_organization_room(task.room_id);
  SELECT * INTO task FROM public.organization_tasks WHERE id = p_task_id AND archived_at IS NOT NULL;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Task is unavailable.' USING ERRCODE = '42501';
  END IF;
  actor_role := public.organization_room_content_role(task.room_id);
  IF NOT coalesce(actor_role = 'manager' OR (actor_role = 'member' AND task.created_by = auth.uid()), false) THEN
    RAISE EXCEPTION 'You cannot restore this task.' USING ERRCODE = '42501';
  END IF;
  UPDATE public.organization_tasks SET archived_at = NULL, updated_at = now(), revision = revision + 1
  WHERE id = p_task_id;
END;
$$;

REVOKE ALL ON FUNCTION public.leave_organization(uuid), public.list_archived_organization_tasks(uuid),
  public.restore_organization_task(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.leave_organization(uuid), public.list_archived_organization_tasks(uuid),
  public.restore_organization_task(uuid) TO authenticated;
