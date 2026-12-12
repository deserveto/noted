ALTER TABLE public.notifications
  DROP CONSTRAINT notifications_type_check,
  ADD CONSTRAINT notifications_type_check CHECK (type IN ('request','copy','live','system','organization')),
  ADD COLUMN organization_id uuid REFERENCES public.organizations(id) ON DELETE CASCADE,
  ADD COLUMN channel_id uuid,
  ADD COLUMN room_id uuid,
  ADD COLUMN entity_id uuid,
  ADD COLUMN organization_event text,
  ADD CONSTRAINT notifications_organization_event_check CHECK (
    (type <> 'organization' AND organization_id IS NULL AND channel_id IS NULL AND room_id IS NULL
      AND entity_id IS NULL AND organization_event IS NULL)
    OR (type = 'organization' AND organization_id IS NOT NULL AND entity_id IS NOT NULL
      AND organization_event IS NOT NULL AND organization_event IN (
        'invitation','membership_accepted','room_member_assigned','task_assigned',
        'task_reassigned','task_status_changed','task_completed','room_note_published'
      ))
  );
CREATE INDEX notifications_organization_recipient_idx
  ON public.notifications(organization_id,user_id,created_at DESC) WHERE organization_id IS NOT NULL;

-- A client may still mark notifications read. Destination and context are server-owned.
REVOKE UPDATE ON public.notifications FROM authenticated;
GRANT UPDATE(read) ON public.notifications TO authenticated;

CREATE FUNCTION public.organization_activity_access(
  p_user uuid,p_org uuid,p_channel uuid,p_room uuid,p_event text,p_entity uuid
)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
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
        AND i.status = 'pending' AND i.expires_at > now();
    IF NOT FOUND OR NOT EXISTS (
      SELECT 1 FROM auth.users u WHERE u.id = p_user AND u.email_confirmed_at IS NOT NULL
        AND lower(btrim(u.email)) = invitation.email
    ) THEN
      RETURN false;
    END IF;
    IF p_channel IS NOT NULL THEN
      RETURN public.organization_invitation_scope_name(p_org,p_channel,p_room,
        invitation.inviter_id,invitation.scope_role) IS NOT NULL;
    END IF;
    inviter_role := public.organization_role_for(p_org,invitation.inviter_id);
    RETURN coalesce(inviter_role = 'owner' OR (inviter_role = 'admin' AND invitation.role <> 'admin'),false);
  END IF;

  IF p_room IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.organization_rooms r WHERE r.id = p_room
      AND r.channel_id = p_channel AND r.organization_id = p_org)
      OR public.organization_room_content_role_for(p_room,p_user) IS NULL THEN
      RETURN false;
    END IF;
    IF p_event = 'room_note_published' THEN
      RETURN EXISTS (SELECT 1 FROM public.organization_room_notes n
        WHERE n.room_id = p_room AND n.note_id = p_entity AND n.archived_at IS NULL);
    END IF;
    IF p_event IN ('task_assigned','task_reassigned','task_status_changed','task_completed') THEN
      RETURN EXISTS (SELECT 1 FROM public.organization_tasks t
        WHERE t.room_id = p_room AND t.id = p_entity AND t.archived_at IS NULL);
    END IF;
  ELSIF p_channel IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.organization_channels c WHERE c.id = p_channel
      AND c.organization_id = p_org AND c.archived_at IS NULL)
      OR public.organization_scope_role_for(p_channel,NULL,p_user) IS NULL THEN
      RETURN false;
    END IF;
  END IF;

  RETURN public.organization_role_for(p_org,p_user) IS NOT NULL;
END;
$$;

CREATE FUNCTION public.can_read_organization_activity(p_id text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.notifications n WHERE n.id = p_id AND n.user_id = auth.uid()
      AND n.type = 'organization'
      AND public.organization_activity_access(n.user_id,n.organization_id,n.channel_id,
        n.room_id,n.organization_event,n.entity_id)
  )
$$;

CREATE POLICY organization_activity_select ON public.notifications AS RESTRICTIVE FOR SELECT TO authenticated
  USING (type <> 'organization' OR public.can_read_organization_activity(id));

CREATE FUNCTION public.organization_activity_destination(p_id text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT jsonb_build_object(
    'organization_id',n.organization_id,'channel_id',n.channel_id,'room_id',n.room_id,
    'event',n.organization_event,'entity_id',n.entity_id
  )
  FROM public.notifications n
  WHERE n.id = p_id AND public.can_read_organization_activity(n.id)
$$;

CREATE FUNCTION public.can_deliver_organization_activity(p_id text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.notifications n WHERE n.id = p_id AND n.type = 'organization'
      AND public.organization_activity_access(n.user_id,n.organization_id,n.channel_id,
        n.room_id,n.organization_event,n.entity_id)
  )
$$;

CREATE FUNCTION public.emit_organization_activity(
  p_recipient uuid,p_actor uuid,p_org uuid,p_channel uuid,p_room uuid,
  p_event text,p_entity uuid,p_version text,p_title text,p_body text,p_email boolean
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  actor_name text;
  area text;
BEGIN
  IF p_recipient IS NULL OR p_actor IS NULL OR p_recipient = p_actor
    OR NOT public.organization_activity_access(p_recipient,p_org,p_channel,p_room,p_event,p_entity) THEN
    RETURN;
  END IF;
  SELECT left(p.name,200) INTO actor_name FROM public.profiles p WHERE p.id = p_actor;
  SELECT concat_ws(' / ',o.name,c.name,r.name) INTO area FROM public.organizations o
    LEFT JOIN public.organization_channels c ON c.id = p_channel
    LEFT JOIN public.organization_rooms r ON r.id = p_room
    WHERE o.id = p_org;

  INSERT INTO public.notifications(
    id,user_id,type,title,body,actor_id,actor_name,email_dispatched,
    organization_id,channel_id,room_id,organization_event,entity_id
  )
  VALUES (
    md5(concat_ws(':','organization',p_event,p_recipient,p_entity,p_version)),p_recipient,
    'organization',p_title,concat(p_body,' ',area),p_actor,actor_name,NOT p_email,
    p_org,p_channel,p_room,p_event,p_entity
  ) ON CONFLICT (id) DO NOTHING;
END;
$$;

CREATE FUNCTION public.record_organization_invitation_activity()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE recipient uuid;
BEGIN
  IF TG_OP = 'INSERT' THEN
    SELECT u.id INTO recipient FROM auth.users u
    WHERE lower(btrim(u.email)) = NEW.email AND u.email_confirmed_at IS NOT NULL
    ORDER BY u.id LIMIT 1;
    PERFORM public.emit_organization_activity(recipient,NEW.inviter_id,NEW.organization_id,
      NEW.scope_channel_id,NEW.scope_room_id,'invitation',NEW.id,'0','Organization invitation',
      'Enter the code from your invitation email to respond.',false);
  ELSIF NEW.status = 'accepted' AND OLD.status <> 'accepted' THEN
    PERFORM public.emit_organization_activity(NEW.inviter_id,auth.uid(),NEW.organization_id,
      NEW.scope_channel_id,NEW.scope_room_id,'membership_accepted',NEW.id,'0','Invitation accepted',
      'A member joined.',false);
  END IF;
  RETURN NULL;
END;
$$;
CREATE TRIGGER organization_invitation_activity AFTER INSERT OR UPDATE OF status ON public.organization_invitations
FOR EACH ROW EXECUTE FUNCTION public.record_organization_invitation_activity();

CREATE FUNCTION public.record_organization_room_member_activity()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE channel uuid;
BEGIN
  IF TG_OP = 'UPDATE' AND OLD.role IS NOT DISTINCT FROM NEW.role THEN RETURN NULL; END IF;
  SELECT r.channel_id INTO channel FROM public.organization_rooms r WHERE r.id = NEW.room_id;
  PERFORM public.emit_organization_activity(NEW.user_id,auth.uid(),NEW.organization_id,
    channel,NEW.room_id,'room_member_assigned',NEW.room_id,
    concat_ws(':',txid_current(),NEW.role),'Room access updated','You received room access.',true);
  RETURN NULL;
END;
$$;
CREATE TRIGGER organization_room_members_activity AFTER INSERT OR UPDATE OF role ON public.organization_room_members
FOR EACH ROW EXECUTE FUNCTION public.record_organization_room_member_activity();

CREATE FUNCTION public.record_organization_task_activity()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  room public.organization_rooms%ROWTYPE;
  recipient uuid;
  actor uuid := auth.uid();
  event text;
  heading text;
BEGIN
  IF actor IS NULL THEN RETURN NULL; END IF;
  SELECT * INTO room FROM public.organization_rooms r WHERE r.id = NEW.room_id;
  IF NEW.assignee_id IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.assignee_id IS DISTINCT FROM OLD.assignee_id) THEN
    IF TG_OP = 'UPDATE' AND OLD.assignee_id IS NOT NULL THEN
      event := 'task_reassigned';
      heading := 'Task reassigned to you';
    ELSE
      event := 'task_assigned';
      heading := 'Task assigned to you';
    END IF;
    PERFORM public.emit_organization_activity(NEW.assignee_id,actor,room.organization_id,
      room.channel_id,room.id,event,NEW.id,NEW.revision::text,heading,NEW.title,true);
  END IF;
  IF TG_OP = 'UPDATE' AND NEW.status IS DISTINCT FROM OLD.status THEN
    event := CASE WHEN NEW.status = 'completed' THEN 'task_completed' ELSE 'task_status_changed' END;
    heading := CASE WHEN NEW.status = 'completed' THEN 'Task completed' ELSE 'Task status updated' END;
    FOR recipient IN SELECT DISTINCT u FROM unnest(ARRAY[NEW.assignee_id,NEW.created_by]) u WHERE u IS NOT NULL LOOP
      PERFORM public.emit_organization_activity(recipient,actor,room.organization_id,
        room.channel_id,room.id,event,NEW.id,NEW.revision::text,heading,NEW.title,false);
    END LOOP;
  END IF;
  RETURN NULL;
END;
$$;
CREATE TRIGGER organization_task_activity AFTER INSERT OR UPDATE OF assignee_id,status ON public.organization_tasks
FOR EACH ROW EXECUTE FUNCTION public.record_organization_task_activity();

CREATE FUNCTION public.record_organization_room_note_activity()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  room public.organization_rooms%ROWTYPE;
  recipient uuid;
BEGIN
  -- The editor creates a blank row before a first attachment upload.
  IF NEW.title = '' AND NEW.content = '' AND jsonb_array_length(NEW.attachments) = 0 THEN RETURN NULL; END IF;
  IF TG_OP = 'UPDATE' AND (
    OLD.title <> '' OR OLD.content <> '' OR jsonb_array_length(OLD.attachments) > 0
  ) THEN RETURN NULL; END IF;
  SELECT * INTO room FROM public.organization_rooms r WHERE r.id = NEW.room_id;
  FOR recipient IN
    SELECT o.owner_id FROM public.organizations o WHERE o.id = room.organization_id
    UNION
    SELECT m.user_id FROM public.organization_members m WHERE m.organization_id = room.organization_id
  LOOP
    PERFORM public.emit_organization_activity(recipient,auth.uid(),room.organization_id,
      room.channel_id,room.id,'room_note_published',NEW.note_id,'0','Room note published',
      coalesce(nullif(btrim(NEW.title),''),'Untitled note'),false);
  END LOOP;
  RETURN NULL;
END;
$$;
CREATE TRIGGER organization_room_note_activity AFTER INSERT OR UPDATE OF title,content,attachments
ON public.organization_room_notes FOR EACH ROW EXECUTE FUNCTION public.record_organization_room_note_activity();

REVOKE ALL ON FUNCTION public.organization_activity_access(uuid,uuid,uuid,uuid,text,uuid),
  public.can_read_organization_activity(text),public.organization_activity_destination(text),
  public.can_deliver_organization_activity(text),
  public.emit_organization_activity(uuid,uuid,uuid,uuid,uuid,text,uuid,text,text,text,boolean),
  public.record_organization_invitation_activity(),public.record_organization_room_member_activity(),
  public.record_organization_task_activity(),public.record_organization_room_note_activity()
FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.can_read_organization_activity(text),
  public.organization_activity_destination(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_deliver_organization_activity(text) TO service_role;

CREATE FUNCTION public.organization_activity_email_address(p_id text)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT u.email FROM public.notifications n JOIN auth.users u ON u.id = n.user_id
  WHERE n.id = p_id AND u.email_confirmed_at IS NOT NULL
    AND public.can_deliver_organization_activity(n.id)
$$;
REVOKE ALL ON FUNCTION public.organization_activity_email_address(text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.organization_activity_email_address(text) TO service_role;
