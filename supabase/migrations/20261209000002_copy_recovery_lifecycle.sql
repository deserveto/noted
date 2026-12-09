-- Consolidate copy cleanup retries, fair batch rotation, and account-deletion coordination.
ALTER TABLE public.audit_copy_cleanup_reservations
  ADD COLUMN IF NOT EXISTS last_attempted_at timestamptz;

CREATE OR REPLACE FUNCTION public.audit_claim_copy_cleanup(
  p_note_id text,
  p_older_than timestamptz
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_catalog AS $$
DECLARE
  r public.audit_copy_cleanup_reservations%ROWTYPE;
  committed_owner uuid;
BEGIN
  IF NOT public.is_privileged_context() THEN
    RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO r
  FROM public.audit_copy_cleanup_reservations
  WHERE note_id = p_note_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('claimed', false);
  END IF;

  IF r.status <> 'cleaning' AND (p_older_than IS NULL OR r.created_at > p_older_than) THEN
    RETURN jsonb_build_object('claimed', false);
  END IF;

  SELECT user_id INTO committed_owner FROM public.notes WHERE note_id = r.note_id;
  IF FOUND THEN
    DELETE FROM public.audit_copy_cleanup_reservations WHERE note_id = r.note_id;
    IF committed_owner = r.user_id THEN
      RETURN jsonb_build_object('claimed', false, 'committed', true, 'userId', r.user_id);
    END IF;
    RETURN jsonb_build_object('claimed', false);
  END IF;

  INSERT INTO public.note_deletion_tombstones(note_id, owner_id)
  VALUES (r.note_id, r.user_id)
  ON CONFLICT (note_id) DO NOTHING;

  UPDATE public.audit_copy_cleanup_reservations
  SET status = 'cleaning', last_attempted_at = clock_timestamp()
  WHERE note_id = r.note_id;

  RETURN jsonb_build_object('claimed', true, 'userId', r.user_id);
END $$;

CREATE OR REPLACE FUNCTION public.audit_list_copy_cleanup(
  p_older_than timestamptz,
  p_limit int
) RETURNS TABLE(note_id text, user_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_catalog AS $$
BEGIN
  IF NOT public.is_privileged_context() THEN
    RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
  END IF;
  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 1000 THEN
    RAISE EXCEPTION 'Invalid limit' USING ERRCODE = '22023';
  END IF;

  RETURN QUERY
  SELECT r.note_id, r.user_id
  FROM public.audit_copy_cleanup_reservations r
  WHERE r.status = 'cleaning'
     OR (p_older_than IS NOT NULL AND r.created_at <= p_older_than)
  ORDER BY r.last_attempted_at ASC NULLS FIRST, r.created_at, r.note_id
  LIMIT p_limit;
END $$;

CREATE OR REPLACE FUNCTION public.audit_begin_account_deletion(p_user_id uuid)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_catalog AS $$
DECLARE
  pending integer;
BEGIN
  IF NOT public.is_privileged_context() THEN
    RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
  END IF;
  IF p_user_id IS NULL THEN
    RAISE EXCEPTION 'Invalid user' USING ERRCODE = '22023';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('noted-account:' || p_user_id::text, 0));
  LOCK TABLE auth.users, storage.objects, public.profiles, public.user_settings, public.notes, public.user_favorites, public.note_presence, public.connection_requests, public.user_invitations, public.notifications, public.ai_requests, public.ai_chats, public.ai_messages, public.rate_limits IN SHARE ROW EXCLUSIVE MODE;

  INSERT INTO public.deleting_accounts(user_id)
  VALUES (p_user_id)
  ON CONFLICT DO NOTHING;

  DELETE FROM public.audit_copy_cleanup_reservations r
  WHERE r.user_id = p_user_id
    AND EXISTS (
      SELECT 1 FROM public.notes n
      WHERE n.note_id = r.note_id AND n.user_id = r.user_id
    );

  SELECT count(*) INTO pending
  FROM public.audit_copy_cleanup_reservations
  WHERE user_id = p_user_id;

  RETURN jsonb_build_object('started', true, 'pendingCopies', pending);
END $$;

CREATE OR REPLACE FUNCTION public.audit_accept_note_copy(
  p_note_id text,
  p_actor_id uuid,
  p_expected_revision int,
  p_copy jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_catalog AS $$
DECLARE
  n public.notes%ROWTYPE;
  copied public.notes%ROWTYPE;
BEGIN
  IF NOT public.is_privileged_context() THEN
    RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
  END IF;
  PERFORM pg_advisory_xact_lock_shared(hashtextextended('noted-account:' || p_actor_id::text, 0));
  PERFORM public.audit_assert_account_active(p_actor_id);

  SELECT * INTO n FROM public.notes WHERE note_id = p_note_id FOR UPDATE;
  IF NOT FOUND
     OR n.deleted_at IS NOT NULL
     OR n.deletion_started_at IS NOT NULL
     OR p_actor_id IS NULL
     OR NOT p_actor_id = ANY(n.pending_shared_with_user_ids) THEN
    RAISE EXCEPTION 'No pending copy' USING ERRCODE = '42501';
  END IF;

  PERFORM pg_advisory_xact_lock_shared(hashtextextended('noted-account:' || n.user_id::text, 0));
  PERFORM public.audit_assert_account_active(n.user_id);

  IF n.revision IS DISTINCT FROM p_expected_revision THEN
    RAISE EXCEPTION 'Source changed; retry copy' USING ERRCODE = '40001';
  END IF;

  INSERT INTO public.notes(
    note_id, user_id, owner_name, owner_email, title, content, category, color,
    is_favorite, source_owner_id, source_note_id, attachments, last_edited_by
  )
  VALUES (
    p_copy->>'note_id',
    p_actor_id,
    COALESCE(p_copy->>'owner_name', ''),
    COALESCE(p_copy->>'owner_email', ''),
    n.title,
    COALESCE(p_copy->>'content', ''),
    n.category,
    n.color,
    false,
    COALESCE(n.source_owner_id, n.user_id),
    COALESCE(n.source_note_id, n.note_id),
    COALESCE(p_copy->'attachments', '[]'::jsonb),
    p_actor_id
  )
  RETURNING * INTO copied;

  UPDATE public.notes
  SET pending_shared_with_user_ids = array_remove(pending_shared_with_user_ids, p_actor_id)
  WHERE note_id = p_note_id;

  RETURN jsonb_build_object('note', to_jsonb(copied));
END $$;

CREATE OR REPLACE FUNCTION public.audit_duplicate_note(
  p_note_id text,
  p_actor_id uuid,
  p_expected_revision int,
  p_copy jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_catalog AS $$
DECLARE
  n public.notes%ROWTYPE;
  copied public.notes%ROWTYPE;
BEGIN
  IF NOT public.is_privileged_context() THEN
    RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
  END IF;
  PERFORM pg_advisory_xact_lock_shared(hashtextextended('noted-account:' || p_actor_id::text, 0));
  PERFORM public.audit_assert_account_active(p_actor_id);

  SELECT * INTO n FROM public.notes WHERE note_id = p_note_id FOR SHARE;
  IF NOT FOUND
     OR n.deleted_at IS NOT NULL
     OR n.deletion_started_at IS NOT NULL
     OR NOT (n.user_id = p_actor_id OR p_actor_id = ANY(n.live_member_ids)) THEN
    RAISE EXCEPTION 'Source access changed' USING ERRCODE = '42501';
  END IF;

  PERFORM pg_advisory_xact_lock_shared(hashtextextended('noted-account:' || n.user_id::text, 0));
  PERFORM public.audit_assert_account_active(n.user_id);

  IF n.revision IS DISTINCT FROM p_expected_revision THEN
    RAISE EXCEPTION 'Source changed; retry copy' USING ERRCODE = '40001';
  END IF;

  INSERT INTO public.notes(
    note_id, user_id, owner_name, owner_email, title, content, category, color,
    is_favorite, source_owner_id, source_note_id, attachments, last_edited_by
  )
  VALUES (
    p_copy->>'note_id',
    p_actor_id,
    COALESCE(p_copy->>'owner_name', ''),
    COALESCE(p_copy->>'owner_email', ''),
    COALESCE(p_copy->>'title', ''),
    COALESCE(p_copy->>'content', ''),
    COALESCE(p_copy->>'category', 'Personal'),
    COALESCE(p_copy->>'color', 'blue'),
    false,
    NULLIF(p_copy->>'source_owner_id', '')::uuid,
    NULLIF(p_copy->>'source_note_id', ''),
    COALESCE(p_copy->'attachments', '[]'::jsonb),
    p_actor_id
  )
  RETURNING * INTO copied;

  RETURN jsonb_build_object('note', to_jsonb(copied));
END $$;

REVOKE ALL ON FUNCTION
  public.audit_claim_copy_cleanup(text, timestamptz),
  public.audit_list_copy_cleanup(timestamptz, int),
  public.audit_begin_account_deletion(uuid),
  public.audit_accept_note_copy(text, uuid, int, jsonb),
  public.audit_duplicate_note(text, uuid, int, jsonb)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION
  public.audit_claim_copy_cleanup(text, timestamptz),
  public.audit_list_copy_cleanup(timestamptz, int),
  public.audit_begin_account_deletion(uuid),
  public.audit_accept_note_copy(text, uuid, int, jsonb),
  public.audit_duplicate_note(text, uuid, int, jsonb)
TO service_role;
