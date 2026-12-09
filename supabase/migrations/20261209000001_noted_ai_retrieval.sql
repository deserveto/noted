-- Narrow Noted AI retrieval before ranking with scope-aware indexes and service-role RPCs.

GRANT ALL ON public.personal_workspaces, public.personal_workspace_notes TO service_role;

CREATE INDEX IF NOT EXISTS idx_personal_workspace_notes_user_workspace
  ON public.personal_workspace_notes (user_id, workspace_id, note_id);

CREATE INDEX IF NOT EXISTS idx_notes_owner_active_fav
  ON public.notes (user_id, updated_at DESC, note_id)
  WHERE deleted_at IS NULL AND is_favorite = true;

CREATE INDEX IF NOT EXISTS idx_notes_owner_active_category
  ON public.notes (user_id, category, updated_at DESC, note_id)
  WHERE deleted_at IS NULL;

-- Extracts searchable plain text equivalent to _shared/policy.ts:plainTextFromContent(raw)
-- for [a-z0-9_]+ prompt-term matching without redundant whitespace-collapsing regex passes.
CREATE OR REPLACE FUNCTION public.noted_ai_search_text(p_raw text)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path = public, pg_catalog
AS $$
DECLARE
  s text := COALESCE(p_raw, '');
  -- ECMAScript trimLeft whitespace and line terminators.
  trimmed text := ltrim(s, U&'\0009\000A\000B\000C\000D\0020\00A0\1680\2000\2001\2002\2003\2004\2005\2006\2007\2008\2009\200A\2028\2029\202F\205F\3000\FEFF');
  parsed jsonb;
  ops jsonb;
  extracted text;
BEGIN
  IF left(trimmed, 1) = '{' THEN
    BEGIN
      parsed := trimmed::jsonb;
      IF jsonb_typeof(parsed) = 'object' AND jsonb_typeof(parsed->'ops') = 'array' THEN
        ops := parsed->'ops';
        IF jsonb_array_length(ops) = 1
          AND jsonb_typeof(ops->0) = 'object'
          AND jsonb_typeof(ops->0->'insert') = 'string' THEN
          RETURN ops->0->>'insert';
        END IF;
        SELECT string_agg(
          CASE
            WHEN jsonb_typeof(elem) = 'object' AND jsonb_typeof(elem->'insert') = 'string'
              THEN elem->>'insert'
            ELSE ' '
          END,
          '' ORDER BY ord
        )
        INTO extracted
        FROM jsonb_array_elements(ops) WITH ORDINALITY AS t(elem, ord);
        RETURN COALESCE(extracted, '');
      END IF;
    EXCEPTION WHEN others THEN
      -- Fall through to legacy text cleanup
    END;
  END IF;

  IF strpos(s, '<') > 0 THEN
    s := regexp_replace(s, '<[^>]+>', ' ', 'g');
  END IF;
  RETURN translate(s, '*_`~>#-', '       ');
END;
$$;

REVOKE ALL ON FUNCTION public.noted_ai_search_text(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.noted_ai_search_text(text) TO service_role;

-- Returns up to p_limit authorized, in-scope active notes ranked identically to rankNotesForPrompt.
CREATE OR REPLACE FUNCTION public.audit_retrieve_ai_notes(
  p_user_id uuid,
  p_scope jsonb DEFAULT '{"kind":"all"}'::jsonb,
  p_terms text[] DEFAULT ARRAY[]::text[],
  p_limit int DEFAULT 8
)
RETURNS TABLE (
  note_id text,
  user_id uuid,
  title text,
  content text,
  category text,
  updated_at timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_catalog
AS $$
DECLARE
  v_kind text := COALESCE(p_scope->>'kind', 'all');
  v_limit int := LEAST(GREATEST(COALESCE(p_limit, 8), 0), 100);
  v_terms text[] := COALESCE(p_terms, ARRAY[]::text[]);
  v_has_terms boolean := COALESCE(array_length(v_terms, 1), 0) > 0;
  v_cat text;
  v_ws_raw text;
  v_ws_id uuid;
  v_ids text[];
BEGIN
  IF NOT public.is_privileged_context() THEN
    RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
  END IF;
  IF p_user_id IS NULL THEN
    RAISE EXCEPTION 'Invalid user' USING ERRCODE = '22023';
  END IF;
  IF v_limit = 0 THEN
    RETURN;
  END IF;

  IF v_kind = 'notes' THEN
    IF jsonb_typeof(p_scope->'ids') <> 'array' THEN
      RETURN;
    END IF;
    SELECT ARRAY(
      SELECT DISTINCT elem #>> '{}'
      FROM (
        SELECT elem
        FROM jsonb_array_elements(p_scope->'ids') WITH ORDINALITY AS t(elem, ord)
        WHERE ord <= 100
      ) bounded
      WHERE elem IS NOT NULL AND jsonb_typeof(elem) <> 'null'
    ) INTO v_ids;
    IF COALESCE(array_length(v_ids, 1), 0) = 0 THEN
      RETURN;
    END IF;

    IF NOT v_has_terms THEN
      RETURN QUERY
      SELECT n.note_id, n.user_id, COALESCE(n.title, ''), COALESCE(n.content, ''), COALESCE(n.category, 'Personal'), n.updated_at
      FROM public.notes n
      WHERE n.note_id = ANY(v_ids)
        AND n.deleted_at IS NULL
        AND n.deletion_started_at IS NULL
        AND (n.user_id = p_user_id OR n.live_member_ids @> ARRAY[p_user_id])
        AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id)
      ORDER BY n.updated_at DESC, (n.user_id <> p_user_id) ASC, n.note_id ASC
      LIMIT v_limit;
      RETURN;
    END IF;

    RETURN QUERY
    SELECT n.note_id, n.user_id, COALESCE(n.title, ''), COALESCE(n.content, ''), COALESCE(n.category, 'Personal'), n.updated_at
    FROM public.notes n
    CROSS JOIN LATERAL (
      SELECT lower(
        COALESCE(n.title, '') || ' ' ||
        public.noted_ai_search_text(n.content) || ' ' ||
        COALESCE(n.category, 'Personal')
      ) AS hay
    ) h
    WHERE n.note_id = ANY(v_ids)
      AND n.deleted_at IS NULL
      AND n.deletion_started_at IS NULL
      AND (n.user_id = p_user_id OR n.live_member_ids @> ARRAY[p_user_id])
      AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id)
    ORDER BY (
      SELECT count(*)::int FROM unnest(v_terms) AS term WHERE strpos(h.hay, term) > 0
    ) DESC, n.updated_at DESC, (n.user_id <> p_user_id) ASC, n.note_id ASC
    LIMIT v_limit;
    RETURN;
  END IF;

  IF v_kind = 'workspace' THEN
    IF jsonb_typeof(p_scope->'id') <> 'string' THEN
      RETURN;
    END IF;
    v_ws_raw := p_scope->>'id';
    IF v_ws_raw = 'default' THEN
      IF NOT v_has_terms THEN
        RETURN QUERY
        WITH scoped AS (
          SELECT n.note_id, n.user_id, n.title, n.content, n.category, n.updated_at
          FROM public.notes n
          WHERE n.user_id = p_user_id
            AND n.deleted_at IS NULL
            AND n.deletion_started_at IS NULL
            AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id)
            AND NOT EXISTS (
              SELECT 1 FROM public.personal_workspace_notes pwn
              WHERE pwn.user_id = p_user_id AND pwn.note_id = n.note_id
            )
          UNION ALL
          SELECT n.note_id, n.user_id, n.title, n.content, n.category, n.updated_at
          FROM public.notes n
          WHERE n.live_member_ids @> ARRAY[p_user_id]
            AND n.user_id <> p_user_id
            AND n.deleted_at IS NULL
            AND n.deletion_started_at IS NULL
            AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id)
            AND NOT EXISTS (
              SELECT 1 FROM public.personal_workspace_notes pwn
              WHERE pwn.user_id = p_user_id AND pwn.note_id = n.note_id
            )
        )
        SELECT s.note_id, s.user_id, COALESCE(s.title, ''), COALESCE(s.content, ''), COALESCE(s.category, 'Personal'), s.updated_at
        FROM scoped s
        ORDER BY s.updated_at DESC, (s.user_id <> p_user_id) ASC, s.note_id ASC
        LIMIT v_limit;
        RETURN;
      END IF;

      RETURN QUERY
      WITH scoped AS (
        SELECT n.note_id, n.user_id, n.title, n.content, n.category, n.updated_at
        FROM public.notes n
        WHERE n.user_id = p_user_id
          AND n.deleted_at IS NULL
          AND n.deletion_started_at IS NULL
          AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id)
          AND NOT EXISTS (
            SELECT 1 FROM public.personal_workspace_notes pwn
            WHERE pwn.user_id = p_user_id AND pwn.note_id = n.note_id
          )
        UNION ALL
        SELECT n.note_id, n.user_id, n.title, n.content, n.category, n.updated_at
        FROM public.notes n
        WHERE n.live_member_ids @> ARRAY[p_user_id]
          AND n.user_id <> p_user_id
          AND n.deleted_at IS NULL
          AND n.deletion_started_at IS NULL
          AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id)
          AND NOT EXISTS (
            SELECT 1 FROM public.personal_workspace_notes pwn
            WHERE pwn.user_id = p_user_id AND pwn.note_id = n.note_id
          )
      )
      SELECT s.note_id, s.user_id, COALESCE(s.title, ''), COALESCE(s.content, ''), COALESCE(s.category, 'Personal'), s.updated_at
      FROM scoped s
      CROSS JOIN LATERAL (
        SELECT lower(
          COALESCE(s.title, '') || ' ' ||
          public.noted_ai_search_text(s.content) || ' ' ||
          COALESCE(s.category, 'Personal')
        ) AS hay
      ) h
      ORDER BY (
        SELECT count(*)::int FROM unnest(v_terms) AS term WHERE strpos(h.hay, term) > 0
      ) DESC, s.updated_at DESC, (s.user_id <> p_user_id) ASC, s.note_id ASC
      LIMIT v_limit;
      RETURN;
    END IF;

    IF v_ws_raw !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
      RETURN;
    END IF;
    v_ws_id := v_ws_raw::uuid;

    IF NOT v_has_terms THEN
      RETURN QUERY
      SELECT n.note_id, n.user_id, COALESCE(n.title, ''), COALESCE(n.content, ''), COALESCE(n.category, 'Personal'), n.updated_at
      FROM public.personal_workspace_notes pwn
      JOIN public.notes n ON n.note_id = pwn.note_id
      WHERE pwn.user_id = p_user_id
        AND pwn.workspace_id = v_ws_id
        AND n.deleted_at IS NULL
        AND n.deletion_started_at IS NULL
        AND (n.user_id = p_user_id OR n.live_member_ids @> ARRAY[p_user_id])
        AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id)
      ORDER BY n.updated_at DESC, (n.user_id <> p_user_id) ASC, n.note_id ASC
      LIMIT v_limit;
      RETURN;
    END IF;

    RETURN QUERY
    SELECT n.note_id, n.user_id, COALESCE(n.title, ''), COALESCE(n.content, ''), COALESCE(n.category, 'Personal'), n.updated_at
    FROM public.personal_workspace_notes pwn
    JOIN public.notes n ON n.note_id = pwn.note_id
    CROSS JOIN LATERAL (
      SELECT lower(
        COALESCE(n.title, '') || ' ' ||
        public.noted_ai_search_text(n.content) || ' ' ||
        COALESCE(n.category, 'Personal')
      ) AS hay
    ) h
    WHERE pwn.user_id = p_user_id
      AND pwn.workspace_id = v_ws_id
      AND n.deleted_at IS NULL
      AND n.deletion_started_at IS NULL
      AND (n.user_id = p_user_id OR n.live_member_ids @> ARRAY[p_user_id])
      AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id)
    ORDER BY (
      SELECT count(*)::int FROM unnest(v_terms) AS term WHERE strpos(h.hay, term) > 0
    ) DESC, n.updated_at DESC, (n.user_id <> p_user_id) ASC, n.note_id ASC
    LIMIT v_limit;
    RETURN;
  END IF;

  IF v_kind = 'fav' THEN
    IF NOT v_has_terms THEN
      RETURN QUERY
      WITH scoped AS (
        SELECT n.note_id, n.user_id, n.title, n.content, n.category, n.updated_at
        FROM public.notes n
        WHERE n.user_id = p_user_id
          AND n.is_favorite = true
          AND n.deleted_at IS NULL
          AND n.deletion_started_at IS NULL
          AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id)
        UNION ALL
        SELECT n.note_id, n.user_id, n.title, n.content, n.category, n.updated_at
        FROM public.user_favorites uf
        JOIN public.notes n ON n.note_id = uf.note_id
        WHERE uf.user_id = p_user_id
          AND n.user_id <> p_user_id
          AND n.live_member_ids @> ARRAY[p_user_id]
          AND n.deleted_at IS NULL
          AND n.deletion_started_at IS NULL
          AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id)
      )
      SELECT s.note_id, s.user_id, COALESCE(s.title, ''), COALESCE(s.content, ''), COALESCE(s.category, 'Personal'), s.updated_at
      FROM scoped s
      ORDER BY s.updated_at DESC, (s.user_id <> p_user_id) ASC, s.note_id ASC
      LIMIT v_limit;
      RETURN;
    END IF;

    RETURN QUERY
    WITH scoped AS (
      SELECT n.note_id, n.user_id, n.title, n.content, n.category, n.updated_at
      FROM public.notes n
      WHERE n.user_id = p_user_id
        AND n.is_favorite = true
        AND n.deleted_at IS NULL
        AND n.deletion_started_at IS NULL
        AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id)
      UNION ALL
      SELECT n.note_id, n.user_id, n.title, n.content, n.category, n.updated_at
      FROM public.user_favorites uf
      JOIN public.notes n ON n.note_id = uf.note_id
      WHERE uf.user_id = p_user_id
        AND n.user_id <> p_user_id
        AND n.live_member_ids @> ARRAY[p_user_id]
        AND n.deleted_at IS NULL
        AND n.deletion_started_at IS NULL
        AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id)
    )
    SELECT s.note_id, s.user_id, COALESCE(s.title, ''), COALESCE(s.content, ''), COALESCE(s.category, 'Personal'), s.updated_at
    FROM scoped s
    CROSS JOIN LATERAL (
      SELECT lower(
        COALESCE(s.title, '') || ' ' ||
        public.noted_ai_search_text(s.content) || ' ' ||
        COALESCE(s.category, 'Personal')
      ) AS hay
    ) h
    ORDER BY (
      SELECT count(*)::int FROM unnest(v_terms) AS term WHERE strpos(h.hay, term) > 0
    ) DESC, s.updated_at DESC, (s.user_id <> p_user_id) ASC, s.note_id ASC
    LIMIT v_limit;
    RETURN;
  END IF;

  IF v_kind = 'cat' THEN
    IF jsonb_typeof(p_scope->'cat') <> 'string' THEN
      RETURN;
    END IF;
    v_cat := p_scope->>'cat';

    IF NOT v_has_terms THEN
      RETURN QUERY
      WITH scoped AS (
        SELECT n.note_id, n.user_id, n.title, n.content, n.category, n.updated_at
        FROM public.notes n
        WHERE n.user_id = p_user_id
          AND n.category = v_cat
          AND n.deleted_at IS NULL
          AND n.deletion_started_at IS NULL
          AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id)
        UNION ALL
        SELECT n.note_id, n.user_id, n.title, n.content, n.category, n.updated_at
        FROM public.notes n
        WHERE n.live_member_ids @> ARRAY[p_user_id]
          AND n.user_id <> p_user_id
          AND n.category = v_cat
          AND n.deleted_at IS NULL
          AND n.deletion_started_at IS NULL
          AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id)
      )
      SELECT s.note_id, s.user_id, COALESCE(s.title, ''), COALESCE(s.content, ''), COALESCE(s.category, 'Personal'), s.updated_at
      FROM scoped s
      ORDER BY s.updated_at DESC, (s.user_id <> p_user_id) ASC, s.note_id ASC
      LIMIT v_limit;
      RETURN;
    END IF;

    RETURN QUERY
    WITH scoped AS (
      SELECT n.note_id, n.user_id, n.title, n.content, n.category, n.updated_at
      FROM public.notes n
      WHERE n.user_id = p_user_id
        AND n.category = v_cat
        AND n.deleted_at IS NULL
        AND n.deletion_started_at IS NULL
        AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id)
      UNION ALL
      SELECT n.note_id, n.user_id, n.title, n.content, n.category, n.updated_at
      FROM public.notes n
      WHERE n.live_member_ids @> ARRAY[p_user_id]
        AND n.user_id <> p_user_id
        AND n.category = v_cat
        AND n.deleted_at IS NULL
        AND n.deletion_started_at IS NULL
        AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id)
    )
    SELECT s.note_id, s.user_id, COALESCE(s.title, ''), COALESCE(s.content, ''), COALESCE(s.category, 'Personal'), s.updated_at
    FROM scoped s
    CROSS JOIN LATERAL (
      SELECT lower(
        COALESCE(s.title, '') || ' ' ||
        public.noted_ai_search_text(s.content) || ' ' ||
        COALESCE(s.category, 'Personal')
      ) AS hay
    ) h
    ORDER BY (
      SELECT count(*)::int FROM unnest(v_terms) AS term WHERE strpos(h.hay, term) > 0
    ) DESC, s.updated_at DESC, (s.user_id <> p_user_id) ASC, s.note_id ASC
    LIMIT v_limit;
    RETURN;
  END IF;

  -- Broad ('all' or unrecognized scope kind fallback matching scopedNotes).
  IF NOT v_has_terms THEN
    RETURN QUERY
    WITH scoped AS (
      (
        SELECT n.note_id, n.user_id, n.title, n.content, n.category, n.updated_at
        FROM public.notes n
        WHERE n.user_id = p_user_id
          AND n.deleted_at IS NULL
          AND n.deletion_started_at IS NULL
          AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id)
        ORDER BY n.updated_at DESC, n.note_id ASC
        LIMIT v_limit
      )
      UNION ALL
      (
        SELECT n.note_id, n.user_id, n.title, n.content, n.category, n.updated_at
        FROM public.notes n
        WHERE n.live_member_ids @> ARRAY[p_user_id]
          AND n.user_id <> p_user_id
          AND n.deleted_at IS NULL
          AND n.deletion_started_at IS NULL
          AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id)
        ORDER BY n.updated_at DESC, n.note_id ASC
        LIMIT v_limit
      )
    )
    SELECT s.note_id, s.user_id, COALESCE(s.title, ''), COALESCE(s.content, ''), COALESCE(s.category, 'Personal'), s.updated_at
    FROM scoped s
    ORDER BY s.updated_at DESC, (s.user_id <> p_user_id) ASC, s.note_id ASC
    LIMIT v_limit;
    RETURN;
  END IF;

  RETURN QUERY
  WITH scoped AS (
    SELECT n.note_id, n.user_id, n.title, n.content, n.category, n.updated_at
    FROM public.notes n
    WHERE n.user_id = p_user_id
      AND n.deleted_at IS NULL
      AND n.deletion_started_at IS NULL
      AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id)
    UNION ALL
    SELECT n.note_id, n.user_id, n.title, n.content, n.category, n.updated_at
    FROM public.notes n
    WHERE n.live_member_ids @> ARRAY[p_user_id]
      AND n.user_id <> p_user_id
      AND n.deleted_at IS NULL
      AND n.deletion_started_at IS NULL
      AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id)
  )
  SELECT s.note_id, s.user_id, COALESCE(s.title, ''), COALESCE(s.content, ''), COALESCE(s.category, 'Personal'), s.updated_at
  FROM scoped s
  CROSS JOIN LATERAL (
    SELECT lower(
      COALESCE(s.title, '') || ' ' ||
      public.noted_ai_search_text(s.content) || ' ' ||
      COALESCE(s.category, 'Personal')
    ) AS hay
  ) h
  ORDER BY (
    SELECT count(*)::int FROM unnest(v_terms) AS term WHERE strpos(h.hay, term) > 0
  ) DESC, s.updated_at DESC, (s.user_id <> p_user_id) ASC, s.note_id ASC
  LIMIT v_limit;
END;
$$;

REVOKE ALL ON FUNCTION public.audit_retrieve_ai_notes(uuid, jsonb, text[], int) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.audit_retrieve_ai_notes(uuid, jsonb, text[], int) TO service_role;

-- Checks a specific list of note IDs against accessibility AND the current AI scope without materializing note bodies.
CREATE OR REPLACE FUNCTION public.audit_filter_ai_scope_note_ids(
  p_user_id uuid,
  p_scope jsonb DEFAULT '{"kind":"all"}'::jsonb,
  p_note_ids text[] DEFAULT ARRAY[]::text[]
)
RETURNS TABLE (
  note_id text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_catalog
AS $$
DECLARE
  v_kind text := COALESCE(p_scope->>'kind', 'all');
  v_cat text;
  v_ws_raw text;
  v_ws_id uuid;
  v_scope_ids text[];
BEGIN
  IF NOT public.is_privileged_context() THEN
    RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
  END IF;
  IF p_user_id IS NULL THEN
    RAISE EXCEPTION 'Invalid user' USING ERRCODE = '22023';
  END IF;
  IF COALESCE(array_length(p_note_ids, 1), 0) = 0 THEN
    RETURN;
  END IF;

  IF v_kind = 'notes' THEN
    IF jsonb_typeof(p_scope->'ids') <> 'array' THEN
      RETURN;
    END IF;
    SELECT ARRAY(
      SELECT DISTINCT elem #>> '{}'
      FROM (
        SELECT elem
        FROM jsonb_array_elements(p_scope->'ids') WITH ORDINALITY AS t(elem, ord)
        WHERE ord <= 100
      ) bounded
      WHERE elem IS NOT NULL AND jsonb_typeof(elem) <> 'null'
    ) INTO v_scope_ids;
    IF COALESCE(array_length(v_scope_ids, 1), 0) = 0 THEN
      RETURN;
    END IF;

    RETURN QUERY
    SELECT n.note_id
    FROM public.notes n
    WHERE n.note_id = ANY(p_note_ids)
      AND n.note_id = ANY(v_scope_ids)
      AND n.deleted_at IS NULL
      AND n.deletion_started_at IS NULL
      AND (n.user_id = p_user_id OR n.live_member_ids @> ARRAY[p_user_id])
      AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id);
    RETURN;
  END IF;

  IF v_kind = 'workspace' THEN
    IF jsonb_typeof(p_scope->'id') <> 'string' THEN
      RETURN;
    END IF;
    v_ws_raw := p_scope->>'id';
    IF v_ws_raw = 'default' THEN
      RETURN QUERY
      SELECT n.note_id
      FROM public.notes n
      WHERE n.note_id = ANY(p_note_ids)
        AND n.deleted_at IS NULL
        AND n.deletion_started_at IS NULL
        AND (n.user_id = p_user_id OR n.live_member_ids @> ARRAY[p_user_id])
        AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id)
        AND NOT EXISTS (
          SELECT 1 FROM public.personal_workspace_notes pwn
          WHERE pwn.user_id = p_user_id AND pwn.note_id = n.note_id
        );
      RETURN;
    END IF;

    IF v_ws_raw !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
      RETURN;
    END IF;
    v_ws_id := v_ws_raw::uuid;

    RETURN QUERY
    SELECT n.note_id
    FROM public.notes n
    JOIN public.personal_workspace_notes pwn
      ON pwn.note_id = n.note_id
     AND pwn.user_id = p_user_id
     AND pwn.workspace_id = v_ws_id
    WHERE n.note_id = ANY(p_note_ids)
      AND n.deleted_at IS NULL
      AND n.deletion_started_at IS NULL
      AND (n.user_id = p_user_id OR n.live_member_ids @> ARRAY[p_user_id])
      AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id);
    RETURN;
  END IF;

  IF v_kind = 'fav' THEN
    RETURN QUERY
    SELECT n.note_id
    FROM public.notes n
    WHERE n.note_id = ANY(p_note_ids)
      AND n.deleted_at IS NULL
      AND n.deletion_started_at IS NULL
      AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id)
      AND (
        (n.user_id = p_user_id AND n.is_favorite = true)
        OR (
          n.user_id <> p_user_id
          AND n.live_member_ids @> ARRAY[p_user_id]
          AND EXISTS (
            SELECT 1 FROM public.user_favorites uf
            WHERE uf.user_id = p_user_id AND uf.note_id = n.note_id
          )
        )
      );
    RETURN;
  END IF;

  IF v_kind = 'cat' THEN
    IF jsonb_typeof(p_scope->'cat') <> 'string' THEN
      RETURN;
    END IF;
    v_cat := p_scope->>'cat';

    RETURN QUERY
    SELECT n.note_id
    FROM public.notes n
    WHERE n.note_id = ANY(p_note_ids)
      AND n.category = v_cat
      AND n.deleted_at IS NULL
      AND n.deletion_started_at IS NULL
      AND (n.user_id = p_user_id OR n.live_member_ids @> ARRAY[p_user_id])
      AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id);
    RETURN;
  END IF;

  -- Broad ('all' or unrecognized scope kind fallback).
  RETURN QUERY
  SELECT n.note_id
  FROM public.notes n
  WHERE n.note_id = ANY(p_note_ids)
    AND n.deleted_at IS NULL
    AND n.deletion_started_at IS NULL
    AND (n.user_id = p_user_id OR n.live_member_ids @> ARRAY[p_user_id])
    AND NOT EXISTS (SELECT 1 FROM public.deleting_accounts da WHERE da.user_id = n.user_id);
END;
$$;

REVOKE ALL ON FUNCTION public.audit_filter_ai_scope_note_ids(uuid, jsonb, text[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.audit_filter_ai_scope_note_ids(uuid, jsonb, text[]) TO service_role;
