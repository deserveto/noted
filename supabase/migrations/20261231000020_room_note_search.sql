-- Room note search (#88). Note bodies can reach 2 MB, so the list never sends
-- them to the client; the text match has to happen here.

-- The text a person sees in a room note, without the JSON envelope, formatting
-- attributes or image paths. Mirrors DocumentCodec.toPlainText in the app.
CREATE FUNCTION public.organization_room_note_text(p_content text)
RETURNS text LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
  document jsonb;
BEGIN
  IF left(ltrim(p_content), 1) IS DISTINCT FROM '{' THEN
    RETURN coalesce(p_content, '');
  END IF;
  BEGIN
    document := p_content::jsonb;
  EXCEPTION WHEN invalid_text_representation OR untranslatable_character THEN
    RETURN '';
  END;
  IF jsonb_typeof(document->'ops') IS DISTINCT FROM 'array' THEN
    RETURN '';
  END IF;
  RETURN coalesce((
    SELECT string_agg(op.value->>'insert', '' ORDER BY op.ordinality)
    FROM jsonb_array_elements(document->'ops') WITH ORDINALITY op
    WHERE jsonb_typeof(op.value->'insert') = 'string'
  ), '');
END;
$$;

-- SECURITY INVOKER: the room note SELECT policy decides which rows are read.
-- Returns one array so PostgREST's row limit cannot cut the result short.
CREATE FUNCTION public.search_organization_room_notes(p_room_id uuid, p_query text)
RETURNS uuid[] LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
  SELECT coalesce(array_agg(n.note_id), '{}')
  FROM public.organization_room_notes n
  CROSS JOIN (SELECT lower(btrim(p_query)) AS needle) q
  WHERE n.room_id = p_room_id AND q.needle <> ''
    AND CASE
      WHEN strpos(lower(n.title), q.needle) > 0 OR strpos(lower(n.category), q.needle) > 0 THEN true
      ELSE strpos(lower(public.organization_room_note_text(n.content)), q.needle) > 0
    END
$$;

REVOKE ALL ON FUNCTION public.organization_room_note_text(text),
  public.search_organization_room_notes(uuid, text)
FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.organization_room_note_text(text),
  public.search_organization_room_notes(uuid, text)
TO authenticated;
