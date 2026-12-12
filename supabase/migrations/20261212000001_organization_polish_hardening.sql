-- Forward migration: secure invitation preview, tightened activity access,
-- dashboard overdue/room summaries, and Supabase Realtime publication registration.

CREATE OR REPLACE FUNCTION public.preview_organization_invitation(p_token text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog
AS $$
DECLARE
  actor uuid := auth.uid();
  digest text;
  organization public.organizations%ROWTYPE;
  invitation public.organization_invitations%ROWTYPE;
  verified_email text;
  inviter_role text;
  member_role text;
  scope_role text;
  proposed_role text;
  existing_role text;
  role_conflict boolean := false;
  already_granted boolean := false;
  inviter_name text;
  channel_name text;
  room_name text;
  scope_kind text;
BEGIN
  IF actor IS NULL OR p_token IS NULL OR p_token !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'Invitation is unavailable.' USING ERRCODE = '42501';
  END IF;
  PERFORM public.audit_assert_account_active(actor);

  digest := encode(sha256(convert_to(p_token, 'UTF8')), 'hex');

  SELECT * INTO invitation
  FROM public.organization_invitations i
  WHERE i.token_hash = digest;

  IF invitation.id IS NULL THEN
    RAISE EXCEPTION 'Invitation is unavailable.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO organization
  FROM public.organizations o
  WHERE o.id = invitation.organization_id;

  SELECT lower(btrim(u.email)) INTO verified_email
  FROM auth.users u
  WHERE u.id = actor AND u.email_confirmed_at IS NOT NULL;

  inviter_role := public.organization_role_for(organization.id, invitation.inviter_id);

  IF organization.id IS NULL
     OR invitation.status <> 'pending'
     OR invitation.expires_at <= clock_timestamp()
     OR organization.archived_at IS NOT NULL
     OR verified_email IS DISTINCT FROM invitation.email
     OR (invitation.recipient_id IS NOT NULL AND invitation.recipient_id <> actor)
     OR (invitation.recipient_id IS NULL AND EXISTS (
       SELECT 1 FROM auth.users u
       WHERE u.id <> actor AND lower(btrim(u.email)) = invitation.email
     ))
     OR (
       invitation.scope_channel_id IS NULL
       AND (coalesce(inviter_role, '') NOT IN ('owner', 'admin')
         OR (inviter_role = 'admin' AND invitation.role = 'admin'))
     )
     OR (
       invitation.scope_channel_id IS NOT NULL
       AND public.organization_invitation_scope_name(
         organization.id,
         invitation.scope_channel_id,
         invitation.scope_room_id,
         invitation.inviter_id,
         invitation.scope_role
       ) IS NULL
     ) THEN
    RAISE EXCEPTION 'Invitation is unavailable.' USING ERRCODE = '42501';
  END IF;

  member_role := public.organization_role_for(organization.id, actor);
  IF invitation.scope_channel_id IS NULL THEN
    proposed_role := invitation.role;
    existing_role := member_role;
    role_conflict := (member_role IS NOT NULL AND member_role <> invitation.role);
    already_granted := (member_role IS NOT NULL AND member_role = invitation.role);
    scope_kind := 'organization';
  ELSE
    proposed_role := invitation.scope_role;
    scope_role := public.organization_scope_role_for(
      invitation.scope_channel_id,
      invitation.scope_room_id,
      actor
    );
    existing_role := coalesce(
      scope_role,
      CASE WHEN member_role = 'viewer' THEN 'viewer' ELSE NULL END
    );
    role_conflict := (
      (member_role IS NOT DISTINCT FROM 'viewer' AND invitation.scope_role <> 'viewer')
      OR (scope_role IS NOT NULL AND scope_role <> invitation.scope_role)
    );
    already_granted := (
      NOT role_conflict
      AND scope_role IS NOT NULL
      AND scope_role = invitation.scope_role
    );
    scope_kind := CASE
      WHEN invitation.scope_room_id IS NOT NULL THEN 'room'
      ELSE 'channel'
    END;
  END IF;

  SELECT coalesce(nullif(btrim(p.name), ''), 'Workspace manager') INTO inviter_name
  FROM public.profiles p
  WHERE p.id = invitation.inviter_id;
  inviter_name := coalesce(inviter_name, 'Workspace manager');

  IF invitation.scope_channel_id IS NOT NULL THEN
    SELECT c.name INTO channel_name
    FROM public.organization_channels c
    WHERE c.id = invitation.scope_channel_id;
  END IF;

  IF invitation.scope_room_id IS NOT NULL THEN
    SELECT r.name INTO room_name
    FROM public.organization_rooms r
    WHERE r.id = invitation.scope_room_id;
  END IF;

  RETURN jsonb_build_object(
    'organization_id', organization.id,
    'organization_name', organization.name,
    'channel_id', invitation.scope_channel_id,
    'channel_name', channel_name,
    'room_id', invitation.scope_room_id,
    'room_name', room_name,
    'scope_kind', scope_kind,
    'role', proposed_role,
    'inviter_name', inviter_name,
    'expires_at', invitation.expires_at,
    'role_conflict', role_conflict,
    'current_role', existing_role,
    'already_granted', already_granted
  );
END;
$$;

REVOKE ALL ON FUNCTION public.preview_organization_invitation(text)
  FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.preview_organization_invitation(text)
  TO authenticated;

CREATE OR REPLACE FUNCTION public.organization_activity_access(
  p_user uuid, p_org uuid, p_channel uuid, p_room uuid, p_event text, p_entity uuid
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog
AS $$
DECLARE
  invitation public.organization_invitations%ROWTYPE;
  inviter_role text;
BEGIN
  IF NOT public.audit_account_active(p_user) OR NOT EXISTS (
    SELECT 1 FROM public.organizations o WHERE o.id = p_org AND o.archived_at IS NULL
  ) THEN
    RETURN false;
  END IF;

  IF p_event = 'invitation' THEN
    SELECT * INTO invitation FROM public.organization_invitations i
      WHERE i.id = p_entity AND i.organization_id = p_org
        AND i.scope_channel_id IS NOT DISTINCT FROM p_channel
        AND i.scope_room_id IS NOT DISTINCT FROM p_room
        AND i.status = 'pending' AND i.expires_at > clock_timestamp();
    IF NOT FOUND OR NOT EXISTS (
      SELECT 1 FROM auth.users u WHERE u.id = p_user AND u.email_confirmed_at IS NOT NULL
        AND lower(btrim(u.email)) = invitation.email
    ) OR (invitation.recipient_id IS NOT NULL AND invitation.recipient_id <> p_user)
       OR (invitation.recipient_id IS NULL AND EXISTS (
         SELECT 1 FROM auth.users u2
         WHERE u2.id <> p_user AND lower(btrim(u2.email)) = invitation.email
       )) THEN
      RETURN false;
    END IF;
    IF p_channel IS NOT NULL THEN
      RETURN public.organization_invitation_scope_name(
        p_org, p_channel, p_room, invitation.inviter_id, invitation.scope_role
      ) IS NOT NULL;
    END IF;
    inviter_role := public.organization_role_for(p_org, invitation.inviter_id);
    RETURN coalesce(
      inviter_role = 'owner' OR (inviter_role = 'admin' AND invitation.role <> 'admin'),
      false
    );
  END IF;

  IF p_room IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.organization_rooms r WHERE r.id = p_room
      AND r.channel_id = p_channel AND r.organization_id = p_org)
      OR public.organization_room_content_role_for(p_room, p_user) IS NULL THEN
      RETURN false;
    END IF;
    IF p_event = 'room_note_published' THEN
      RETURN EXISTS (SELECT 1 FROM public.organization_room_notes n
        WHERE n.room_id = p_room AND n.note_id = p_entity AND n.archived_at IS NULL);
    END IF;
    IF p_event IN ('task_assigned', 'task_reassigned', 'task_status_changed', 'task_completed') THEN
      RETURN EXISTS (SELECT 1 FROM public.organization_tasks t
        WHERE t.room_id = p_room AND t.id = p_entity AND t.archived_at IS NULL);
    END IF;
  ELSIF p_channel IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.organization_channels c WHERE c.id = p_channel
      AND c.organization_id = p_org AND c.archived_at IS NULL)
      OR public.organization_scope_role_for(p_channel, NULL, p_user) IS NULL THEN
      RETURN false;
    END IF;
  END IF;

  RETURN public.organization_role_for(p_org, p_user) IS NOT NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.organization_activity_access(uuid, uuid, uuid, uuid, text, uuid)
  FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.organization_channel_dashboard(
  p_channel_id uuid, p_room_id uuid, p_assignee_id uuid, p_status text, p_start integer, p_limit integer
)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = pg_catalog
AS $$
  SELECT jsonb_build_object(
    'progress', public.organization_channel_progress(p_channel_id, p_room_id, p_assignee_id, p_status),
    'overdue', (
      SELECT count(*)::int
      FROM public.list_organization_channel_tasks(p_channel_id, p_room_id, p_assignee_id, p_status)
      WHERE status <> 'completed' AND due_on < current_date
    ),
    'room_summary', coalesce((
      SELECT jsonb_agg(
        jsonb_build_object(
          'room_id', s.room_id,
          'total', s.total,
          'completed', s.completed,
          'overdue', s.overdue
        )
        ORDER BY s.room_id
      )
      FROM (
        SELECT
          room_id,
          count(*)::int AS total,
          count(*) FILTER (WHERE status = 'completed')::int AS completed,
          count(*) FILTER (WHERE status <> 'completed' AND due_on < current_date)::int AS overdue
        FROM public.list_organization_channel_tasks(p_channel_id, p_room_id, p_assignee_id, p_status)
        GROUP BY room_id
      ) s
    ), '[]'::jsonb),
    'tasks', coalesce((
      SELECT jsonb_agg(to_jsonb(t) ORDER BY t.due_on NULLS LAST, t.id)
      FROM (
        SELECT * FROM public.list_organization_channel_tasks(p_channel_id, p_room_id, p_assignee_id, p_status)
        ORDER BY due_on NULLS LAST, id
        LIMIT least(greatest(coalesce(p_limit, 50), 1), 100)
        OFFSET greatest(coalesce(p_start, 0), 0)
      ) t
    ), '[]'::jsonb)
  )
$$;

DO $$
DECLARE
  v_table TEXT;
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    FOREACH v_table IN ARRAY ARRAY[
      'organization_room_notes',
      'organization_tasks',
      'organization_task_checklist',
      'organization_members',
      'organization_channel_members',
      'organization_room_members',
      'organization_channels',
      'organization_rooms'
    ] LOOP
      IF NOT EXISTS (
        SELECT 1
          FROM pg_publication_tables
         WHERE pubname = 'supabase_realtime'
           AND schemaname = 'public'
           AND tablename = v_table
      ) THEN
        EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', v_table);
      END IF;
    END LOOP;
  END IF;
END;
$$;
