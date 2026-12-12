CREATE TABLE public.organization_room_media (
  path text PRIMARY KEY,
  note_id uuid NOT NULL REFERENCES public.organization_room_notes(note_id) ON DELETE RESTRICT,
  unused_since timestamptz,
  cleanup_claimed_at timestamptz
);
CREATE INDEX organization_room_media_note_idx ON public.organization_room_media(note_id);
CREATE INDEX organization_room_media_cleanup_idx ON public.organization_room_media(unused_since,path)
WHERE unused_since IS NOT NULL;
ALTER TABLE public.organization_room_media ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.organization_room_media FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.organization_room_media_paths(p_content text,p_attachments jsonb)
RETURNS SETOF text LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
  document jsonb;
  prefix constant text := 'noted-media://room-media/';
BEGIN
  RETURN QUERY SELECT a->>'path' FROM jsonb_array_elements(p_attachments) a;
  BEGIN
    document := nullif(p_content,'')::jsonb;
  EXCEPTION WHEN invalid_text_representation THEN
    RETURN;
  END;
  IF document->>'notedDocument' = '1' AND jsonb_typeof(document->'ops') = 'array' THEN
    RETURN QUERY SELECT substr(op->'insert'->>'image',length(prefix)+1)
    FROM jsonb_array_elements(document->'ops') op
    WHERE left(op->'insert'->>'image',length(prefix)) = prefix;
  END IF;
END;
$$;

INSERT INTO public.organization_room_media(path,note_id,unused_since)
SELECT s.name,n.note_id,CASE WHEN s.name IN (
  SELECT public.organization_room_media_paths(n.content,n.attachments)
) THEN NULL ELSE now() END
FROM storage.objects s JOIN public.organization_room_notes n
  ON n.note_id = public.try_parse_uuid(split_part(s.name,'/',2))
WHERE s.bucket_id = 'room-media'
  AND public.valid_organization_room_media_path(s.name,n.room_id,n.note_id);

CREATE FUNCTION public.track_organization_room_upload()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
  INSERT INTO public.organization_room_media(path,note_id,unused_since)
  VALUES (NEW.name,public.try_parse_uuid(split_part(NEW.name,'/',2)),now());
  RETURN NULL;
END;
$$;

CREATE TRIGGER track_organization_room_upload AFTER INSERT ON storage.objects
FOR EACH ROW WHEN (NEW.bucket_id = 'room-media') EXECUTE FUNCTION public.track_organization_room_upload();

CREATE FUNCTION public.sync_organization_room_media()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE document jsonb;
BEGIN
  IF NEW.content <> '' THEN
    BEGIN
      document := NEW.content::jsonb;
    EXCEPTION WHEN invalid_text_representation THEN
      RAISE EXCEPTION 'Use a rich-text document for a room note.' USING ERRCODE = '22023';
    END;
    IF document->>'notedDocument' IS DISTINCT FROM '1'
       OR jsonb_typeof(document->'ops') IS DISTINCT FROM 'array' THEN
      RAISE EXCEPTION 'Invalid rich-text document.' USING ERRCODE = '22023';
    END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(document->'ops') op
      WHERE CASE jsonb_typeof(op->'insert')
        WHEN 'string' THEN false
        WHEN 'object' THEN NOT ((op->'insert' ? 'image') AND ((op->'insert') - 'image'::text) = '{}'::jsonb)
        ELSE true
      END
    ) THEN
      RAISE EXCEPTION 'Unsupported document attachment.' USING ERRCODE = '22023';
    END IF;
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(NEW.attachments) a
    WHERE coalesce(a->>'type','') NOT IN ('image','audio','doodle')
       OR (a ? 'name' AND jsonb_typeof(a->'name') IS DISTINCT FROM 'string')
       OR CASE
            WHEN NOT a ? 'duration' THEN false
            WHEN jsonb_typeof(a->'duration') = 'number'
              THEN (a->>'duration')::numeric NOT BETWEEN 0 AND 86400
            ELSE true
          END
  ) OR EXISTS (
    SELECT 1 FROM public.organization_room_media_paths(NEW.content,NEW.attachments) r(path)
    WHERE NOT EXISTS (
      SELECT 1 FROM public.organization_room_media m
      WHERE m.path = r.path AND m.note_id = NEW.note_id AND m.cleanup_claimed_at IS NULL
    )
  ) THEN
    RAISE EXCEPTION 'An attachment is invalid or unavailable.' USING ERRCODE = '22023';
  END IF;

  WITH refs AS MATERIALIZED (
    SELECT public.organization_room_media_paths(NEW.content,NEW.attachments) AS path
  )
  UPDATE public.organization_room_media m
  SET unused_since = CASE WHEN m.path IN (SELECT path FROM refs) THEN NULL ELSE coalesce(m.unused_since,now()) END
  WHERE m.note_id = NEW.note_id AND (m.unused_since IS NULL) IS DISTINCT FROM (m.path IN (SELECT path FROM refs));
  RETURN NULL;
END;
$$;

CREATE TRIGGER sync_organization_room_media AFTER INSERT OR UPDATE OF content,attachments
ON public.organization_room_notes FOR EACH ROW EXECUTE FUNCTION public.sync_organization_room_media();

CREATE OR REPLACE FUNCTION public.can_sign_organization_room_media(p_actor uuid,p_path text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.organization_room_media m
    JOIN public.organization_room_notes n ON n.note_id = m.note_id
    WHERE m.path = p_path AND m.unused_since IS NULL AND m.cleanup_claimed_at IS NULL
      AND n.archived_at IS NULL AND public.organization_room_content_role_for(n.room_id,p_actor) IS NOT NULL
  )
$$;

CREATE FUNCTION public.list_organization_room_media_cleanup(p_limit integer)
RETURNS TABLE(path text) LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT m.path FROM public.organization_room_media m
  WHERE m.unused_since < now() - interval '1 day'
    AND (m.cleanup_claimed_at IS NULL OR m.cleanup_claimed_at < now() - interval '1 hour')
  ORDER BY m.unused_since,m.path LIMIT least(greatest(coalesce(p_limit,30),1),100)
$$;

CREATE FUNCTION public.claim_organization_room_media_cleanup(p_path text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
  PERFORM o.id FROM public.organization_room_media m
  JOIN public.organization_room_notes n ON n.note_id = m.note_id
  JOIN public.organization_rooms r ON r.id = n.room_id
  JOIN public.organizations o ON o.id = r.organization_id
  WHERE m.path = p_path FOR UPDATE OF o;
  UPDATE public.organization_room_media SET cleanup_claimed_at = now()
  WHERE path = p_path AND unused_since < now() - interval '1 day'
    AND (cleanup_claimed_at IS NULL OR cleanup_claimed_at < now() - interval '1 hour');
  RETURN FOUND;
END;
$$;

CREATE FUNCTION public.finish_organization_room_media_cleanup(p_path text)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog AS $$
  DELETE FROM public.organization_room_media m WHERE m.path = p_path AND m.cleanup_claimed_at IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM storage.objects s WHERE s.bucket_id = 'room-media' AND s.name = m.path)
$$;

REVOKE ALL ON FUNCTION public.organization_room_media_paths(text,jsonb),
  public.track_organization_room_upload(),public.sync_organization_room_media(),
  public.list_organization_room_media_cleanup(integer),public.claim_organization_room_media_cleanup(text),
  public.finish_organization_room_media_cleanup(text)
FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.list_organization_room_media_cleanup(integer),
  public.claim_organization_room_media_cleanup(text),public.finish_organization_room_media_cleanup(text)
TO service_role;

CREATE OR REPLACE FUNCTION public.save_organization_task(p_room_id uuid,p_task_id uuid,p_fields jsonb)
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

ALTER TABLE public.notifications DROP CONSTRAINT notifications_organization_event_check,
  ADD CONSTRAINT notifications_organization_event_check CHECK (
    (type <> 'organization' AND organization_id IS NULL AND channel_id IS NULL AND room_id IS NULL
      AND entity_id IS NULL AND organization_event IS NULL)
    OR (type = 'organization' AND organization_id IS NOT NULL AND entity_id IS NOT NULL
      AND organization_event IS NOT NULL AND organization_event IN (
        'invitation','membership_accepted','channel_member_assigned','room_member_assigned','task_assigned',
        'task_reassigned','task_status_changed','task_completed','room_note_published'
      ))
  );

CREATE FUNCTION public.record_organization_channel_member_activity()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
  IF TG_OP = 'UPDATE' AND OLD.role IS NOT DISTINCT FROM NEW.role THEN RETURN NULL; END IF;
  PERFORM public.emit_organization_activity(NEW.user_id,auth.uid(),NEW.organization_id,
    NEW.channel_id,NULL,'channel_member_assigned',NEW.channel_id,
    concat_ws(':',txid_current(),NEW.role),'Channel access updated','You received channel access.',true);
  RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.record_organization_channel_member_activity()
FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER organization_channel_members_activity AFTER INSERT OR UPDATE OF role ON public.organization_channel_members
FOR EACH ROW EXECUTE FUNCTION public.record_organization_channel_member_activity();
