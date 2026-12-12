CREATE TABLE public.organization_room_notes (
  note_id uuid PRIMARY KEY,
  room_id uuid NOT NULL REFERENCES public.organization_rooms(id) ON DELETE RESTRICT,
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  title text NOT NULL CHECK (char_length(title) <= 200),
  content text NOT NULL CHECK (octet_length(content) <= 2097152),
  category text NOT NULL CHECK (char_length(category) BETWEEN 1 AND 100),
  color text NOT NULL CHECK (color IN ('blue','pink','mint','yellow','peach','lav')),
  attachments jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(attachments) = 'array'),
  revision integer NOT NULL DEFAULT 0 CHECK (revision >= 0),
  archived_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (room_id,note_id)
);
CREATE INDEX organization_room_notes_room_idx ON public.organization_room_notes(room_id,updated_at DESC,note_id);
CREATE INDEX organization_room_notes_author_idx ON public.organization_room_notes(created_by);

CREATE FUNCTION public.organization_room_content_role_for(p_room_id uuid, p_actor uuid)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT public.organization_scope_role_for(r.channel_id, r.id, p_actor)
  FROM public.organization_rooms r
  WHERE r.id = p_room_id AND r.archived_at IS NULL
$$;

CREATE FUNCTION public.organization_room_content_role(p_room_id uuid)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT public.organization_room_content_role_for(p_room_id, auth.uid())
$$;

CREATE FUNCTION public.lock_organization_room(p_room_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
  IF public.organization_room_content_role(p_room_id) IS NULL THEN
    RAISE EXCEPTION 'Room is unavailable.' USING ERRCODE = '42501';
  END IF;
  PERFORM o.id FROM public.organizations o
  JOIN public.organization_rooms r ON r.organization_id = o.id
  WHERE r.id = p_room_id FOR UPDATE OF o;
END;
$$;

ALTER TABLE public.organization_room_notes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.organization_room_notes FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.organization_room_notes TO authenticated;
CREATE POLICY organization_room_notes_select ON public.organization_room_notes FOR SELECT TO authenticated
  USING (archived_at IS NULL AND public.organization_room_content_role(room_id) IS NOT NULL);

CREATE FUNCTION public.valid_organization_room_media_path(p_path text, p_room uuid, p_note uuid)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
  SELECT coalesce(
    p_path ~ ('^' || p_room::text || '/' || p_note::text || '/[A-Za-z0-9_][A-Za-z0-9._-]{0,199}$'),
    false
  )
$$;

CREATE FUNCTION public.commit_organization_room_note(p_room_id uuid, p_note_id uuid, p_expected_revision int, p_draft jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  current_note public.organization_room_notes%ROWTYPE;
  media jsonb := coalesce(p_draft->'attachments','[]'::jsonb);
  document jsonb;
  body text := p_draft->>'content';
  prefix constant text := 'noted-media://room-media/';
BEGIN
  PERFORM public.lock_organization_room(p_room_id);
  IF coalesce(public.organization_room_content_role(p_room_id),'') NOT IN ('member','manager') THEN
    RAISE EXCEPTION 'You cannot edit notes in this room.' USING ERRCODE = '42501';
  END IF;

  IF p_note_id IS NULL OR p_expected_revision < 0 OR body IS NULL OR octet_length(body) > 2097152
     OR coalesce(char_length(p_draft->>'title'), 201) > 200
     OR coalesce(char_length(btrim(p_draft->>'category')),0) NOT BETWEEN 1 AND 100
     OR coalesce(p_draft->>'color','') NOT IN ('blue','pink','mint','yellow','peach','lav')
     OR jsonb_typeof(media) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'Invalid note fields.' USING ERRCODE = '22023';
  END IF;
  IF jsonb_array_length(media) > 100 OR EXISTS (
    SELECT 1 FROM jsonb_array_elements(media) a
    WHERE jsonb_typeof(a) <> 'object'
      OR NOT public.valid_organization_room_media_path(a->>'path',p_room_id,p_note_id)
      OR (a->>'url') IS DISTINCT FROM (prefix || (a->>'path'))
  ) THEN
    RAISE EXCEPTION 'Invalid note attachment.' USING ERRCODE = '22023';
  END IF;

  IF left(ltrim(body),1) = '{' THEN
    BEGIN
      document := body::jsonb;
    EXCEPTION WHEN invalid_text_representation THEN
      document := NULL;
    END;
    IF document->>'notedDocument' = '1' AND jsonb_typeof(document->'ops') = 'array'
       AND EXISTS (
         SELECT 1 FROM jsonb_array_elements(document->'ops') op
         WHERE op->'insert' ? 'image' AND (
           left(op->'insert'->>'image',length(prefix)) IS DISTINCT FROM prefix
           OR NOT public.valid_organization_room_media_path(
             substr(op->'insert'->>'image',length(prefix)+1), p_room_id, p_note_id)
         )
       ) THEN
      RAISE EXCEPTION 'Invalid note image.' USING ERRCODE = '22023';
    END IF;
  END IF;

  SELECT * INTO current_note FROM public.organization_room_notes
  WHERE room_id = p_room_id AND note_id = p_note_id AND archived_at IS NULL;
  IF p_expected_revision IS NULL THEN
    IF NOT FOUND THEN
      INSERT INTO public.organization_room_notes(note_id,room_id,created_by,title,content,category,color,attachments)
      VALUES(p_note_id,p_room_id,auth.uid(),p_draft->>'title',body,btrim(p_draft->>'category'),p_draft->>'color',media)
      ON CONFLICT(note_id) DO NOTHING RETURNING * INTO current_note;
      IF NOT FOUND THEN RAISE EXCEPTION 'Note is unavailable.' USING ERRCODE = '42501'; END IF;
    ELSIF current_note.created_by IS DISTINCT FROM auth.uid() THEN
      RAISE EXCEPTION 'Note is unavailable.' USING ERRCODE = '42501';
    ELSIF (current_note.title,current_note.content,current_note.category,current_note.color,current_note.attachments)
          IS DISTINCT FROM (p_draft->>'title',body,btrim(p_draft->>'category'),p_draft->>'color',media) THEN
      RETURN jsonb_build_object('remote',to_jsonb(current_note));
    END IF;
  ELSE
    IF NOT FOUND THEN RAISE EXCEPTION 'Note is unavailable.' USING ERRCODE = '42501'; END IF;
    IF current_note.revision <> p_expected_revision THEN
      RETURN jsonb_build_object('remote',to_jsonb(current_note));
    END IF;
    UPDATE public.organization_room_notes
    SET title = p_draft->>'title', content = body, category = btrim(p_draft->>'category'),
        color = p_draft->>'color', attachments = media, revision = revision + 1, updated_at = now()
    WHERE note_id = p_note_id RETURNING * INTO current_note;
  END IF;
  RETURN jsonb_build_object('note',to_jsonb(current_note));
END;
$$;

CREATE FUNCTION public.set_organization_room_note_archived(p_room_id uuid, p_note_id uuid, p_archived boolean)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE role text;
BEGIN
  PERFORM public.lock_organization_room(p_room_id);
  role := public.organization_room_content_role(p_room_id);
  UPDATE public.organization_room_notes
    SET archived_at = CASE WHEN p_archived THEN coalesce(archived_at,now()) END,
        revision = revision + 1, updated_at = now()
  WHERE note_id = p_note_id AND room_id = p_room_id AND p_archived IS NOT NULL
    AND (role = 'manager' OR (role = 'member' AND created_by = auth.uid()));
  IF NOT FOUND THEN RAISE EXCEPTION 'Note is unavailable.' USING ERRCODE = '42501'; END IF;
END;
$$;

INSERT INTO storage.buckets (id,name,public,file_size_limit,allowed_mime_types)
VALUES ('room-media','room-media',false,20971520,ARRAY['image/*','audio/*']);

CREATE FUNCTION public.can_sign_organization_room_media(p_actor uuid,p_path text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.organization_room_notes n
    WHERE n.note_id = public.try_parse_uuid(split_part(p_path,'/',2))
      AND n.archived_at IS NULL
      AND public.valid_organization_room_media_path(p_path,n.room_id,n.note_id)
      AND public.organization_room_content_role_for(n.room_id,p_actor) IS NOT NULL
  )
$$;

CREATE FUNCTION public.guard_organization_room_upload()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  room uuid := public.try_parse_uuid(split_part(NEW.name,'/',1));
  note uuid := public.try_parse_uuid(split_part(NEW.name,'/',2));
  actor uuid := coalesce(auth.uid(), public.try_parse_uuid(to_jsonb(NEW)->>'owner_id'), NEW.owner);
BEGIN
  PERFORM o.id FROM public.organizations o
  JOIN public.organization_rooms r ON r.organization_id = o.id
  WHERE r.id = room FOR UPDATE OF o;
  IF coalesce(public.organization_room_content_role_for(room,actor),'') NOT IN ('manager','member')
     OR NOT public.valid_organization_room_media_path(NEW.name,room,note)
     OR NOT EXISTS (
       SELECT 1 FROM public.organization_room_notes n
       WHERE n.room_id = room AND n.note_id = note AND n.archived_at IS NULL
     ) THEN
    RAISE EXCEPTION 'Note is unavailable for uploads.' USING ERRCODE = '42501';
  END IF;
  RETURN jsonb_populate_record(NEW, '{"owner":null,"owner_id":null}'::jsonb);
END;
$$;

CREATE TRIGGER guard_organization_room_upload BEFORE INSERT ON storage.objects
FOR EACH ROW WHEN (NEW.bucket_id = 'room-media')
EXECUTE FUNCTION public.guard_organization_room_upload();

CREATE POLICY organization_room_media_insert ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (bucket_id = 'room-media' AND public.audit_account_active(auth.uid()));

REVOKE ALL ON FUNCTION public.organization_room_content_role_for(uuid,uuid),
  public.organization_room_content_role(uuid), public.lock_organization_room(uuid),
  public.valid_organization_room_media_path(text,uuid,uuid),
  public.commit_organization_room_note(uuid,uuid,int,jsonb),
  public.set_organization_room_note_archived(uuid,uuid,boolean),
  public.can_sign_organization_room_media(uuid,text), public.guard_organization_room_upload()
FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.organization_room_content_role(uuid),
  public.commit_organization_room_note(uuid,uuid,int,jsonb),
  public.set_organization_room_note_archived(uuid,uuid,boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_sign_organization_room_media(uuid,text) TO service_role;
