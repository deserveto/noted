-- A save whose response is lost is retried by the client. Without a record of
-- the first attempt the retry merges the same edit into the note a second time.
-- Each commit now records the client's operation id, and a repeat returns the
-- current note instead of applying the edit again.

-- No foreign key to notes: the legacy import rollback refuses tables that
-- depend on them. Receipts of deleted notes expire with the rest.
CREATE TABLE public.note_commit_receipts (
  note_id text NOT NULL,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  operation_id text NOT NULL CHECK (char_length(operation_id) BETWEEN 8 AND 64),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (note_id, user_id, operation_id)
);
CREATE INDEX note_commit_receipts_user_idx
  ON public.note_commit_receipts (user_id, created_at);

CREATE TABLE public.organization_room_note_commit_receipts (
  note_id uuid NOT NULL REFERENCES public.organization_room_notes(note_id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  operation_id text NOT NULL CHECK (char_length(operation_id) BETWEEN 8 AND 64),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (note_id, user_id, operation_id)
);
CREATE INDEX organization_room_note_commit_receipts_user_idx
  ON public.organization_room_note_commit_receipts (user_id);

ALTER TABLE public.note_commit_receipts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.organization_room_note_commit_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.note_commit_receipts, public.organization_room_note_commit_receipts
  FROM PUBLIC, anon, authenticated;

-- Dropped rather than overloaded: PostgREST cannot choose between two versions
-- that both accept the nine arguments installed apps send.
DROP FUNCTION public.commit_note_revision(text, int, text, text, text, text, boolean, jsonb, timestamptz);

CREATE FUNCTION public.commit_note_revision(
  p_note_id TEXT,
  p_expected_revision INT,
  p_title TEXT,
  p_content TEXT,
  p_category TEXT,
  p_color TEXT,
  p_is_favorite BOOLEAN,
  p_attachments JSONB DEFAULT '[]'::jsonb,
  p_created_at TIMESTAMPTZ DEFAULT NULL,
  p_operation_id TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_current public.notes%ROWTYPE;
  v_updated public.notes%ROWTYPE;
  v_is_owner BOOLEAN;
  v_is_editor BOOLEAN;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '28000';
  END IF;

  SELECT * INTO v_current
    FROM public.notes
   WHERE note_id = p_note_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Note no longer exists.' USING ERRCODE = 'P0002';
  END IF;

  v_is_owner := (v_current.user_id = v_uid);
  v_is_editor := (
    v_current.deleted_at IS NULL
    AND v_uid = ANY(v_current.live_member_ids)
    AND (v_current.live_roles ->> (v_uid::text)) = 'edit'
  );

  IF NOT v_is_owner AND NOT v_is_editor THEN
    RAISE EXCEPTION 'Editing permission denied for this note.' USING ERRCODE = '42501';
  END IF;

  IF v_current.deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'Cannot edit a note in Recently Deleted.' USING ERRCODE = '42501';
  END IF;

  IF p_operation_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.note_commit_receipts r
     WHERE r.note_id = p_note_id AND r.user_id = v_uid AND r.operation_id = p_operation_id
  ) THEN
    RETURN jsonb_build_object('committed', true, 'note', to_jsonb(v_current));
  END IF;

  IF v_current.revision <> p_expected_revision THEN
    RETURN jsonb_build_object(
      'committed', false,
      'remote', to_jsonb(v_current)
    );
  END IF;

  PERFORM set_config('noted.privileged_op', 'on', true);

  UPDATE public.notes
     SET title = COALESCE(p_title, ''),
         content = COALESCE(p_content, ''),
         category = COALESCE(p_category, 'Personal'),
         color = COALESCE(p_color, v_current.color),
         is_favorite = v_current.is_favorite,
         attachments = COALESCE(p_attachments, '[]'::jsonb),
         created_at = COALESCE(p_created_at, v_current.created_at),
         revision = v_current.revision + 1,
         last_edited_by = v_uid,
         updated_at = now()
   WHERE note_id = p_note_id
  RETURNING * INTO v_updated;

  PERFORM set_config('noted.privileged_op', 'off', true);

  IF p_operation_id IS NOT NULL THEN
    INSERT INTO public.note_commit_receipts (note_id, user_id, operation_id)
    VALUES (p_note_id, v_uid, p_operation_id);
    DELETE FROM public.note_commit_receipts r
     WHERE r.user_id = v_uid AND r.created_at < now() - interval '30 days';
  END IF;

  RETURN jsonb_build_object(
    'committed', true,
    'note', to_jsonb(v_updated)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.commit_note_revision(text, int, text, text, text, text, boolean, jsonb, timestamptz, text)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.commit_note_revision(text, int, text, text, text, text, boolean, jsonb, timestamptz, text)
  TO authenticated;

-- Room notes keep their existing function for validation and authorization.
-- This entry point adds the receipt around it.
CREATE FUNCTION public.commit_organization_room_note_once(
  p_room_id uuid, p_note_id uuid, p_expected_revision int, p_draft jsonb, p_operation_id text
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  current_note public.organization_room_notes%ROWTYPE;
  result jsonb;
BEGIN
  IF p_operation_id IS NULL OR char_length(p_operation_id) NOT BETWEEN 8 AND 64 THEN
    RAISE EXCEPTION 'Invalid operation.' USING ERRCODE = '22023';
  END IF;
  PERFORM public.lock_organization_room(p_room_id);
  IF coalesce(public.organization_room_content_role(p_room_id), '') NOT IN ('member', 'manager') THEN
    RAISE EXCEPTION 'You cannot edit notes in this room.' USING ERRCODE = '42501';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.organization_room_note_commit_receipts r
    WHERE r.note_id = p_note_id AND r.user_id = auth.uid() AND r.operation_id = p_operation_id
  ) THEN
    SELECT * INTO current_note FROM public.organization_room_notes n
    WHERE n.room_id = p_room_id AND n.note_id = p_note_id AND n.archived_at IS NULL;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Note is unavailable.' USING ERRCODE = '42501';
    END IF;
    RETURN jsonb_build_object('note', to_jsonb(current_note));
  END IF;

  result := public.commit_organization_room_note(p_room_id, p_note_id, p_expected_revision, p_draft);
  IF result ? 'note' THEN
    INSERT INTO public.organization_room_note_commit_receipts (note_id, user_id, operation_id)
    VALUES (p_note_id, auth.uid(), p_operation_id);
    DELETE FROM public.organization_room_note_commit_receipts r
    WHERE r.note_id = p_note_id AND r.user_id = auth.uid()
      AND r.created_at < now() - interval '30 days';
  END IF;
  RETURN result;
END;
$$;

REVOKE ALL ON FUNCTION public.commit_organization_room_note_once(uuid, uuid, int, jsonb, text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.commit_organization_room_note_once(uuid, uuid, int, jsonb, text)
  TO authenticated;
