-- Detached paths stay in the maintenance queue until Storage confirms removal.
ALTER TABLE public.organization_room_media
  ALTER COLUMN note_id DROP NOT NULL,
  ADD CONSTRAINT detached_room_media_requires_cleanup
    CHECK (note_id IS NOT NULL OR unused_since IS NOT NULL);

-- Keep the original empty-workspace RPC safe for clients with the old prompt.
CREATE FUNCTION public.purge_archived_organization(p_organization_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  archived timestamptz;
BEGIN
  PERFORM public.audit_assert_account_active(auth.uid());
  SELECT archived_at INTO archived FROM public.organizations
  WHERE id = p_organization_id AND owner_id = auth.uid() FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Organization unavailable.' USING ERRCODE = '42501';
  END IF;
  IF archived IS NULL OR EXISTS (
    SELECT 1 FROM public.organization_members WHERE organization_id = p_organization_id
  ) THEN
    RAISE EXCEPTION 'Archive the organization and remove other members first.' USING ERRCODE = '55000';
  END IF;

  UPDATE public.organization_room_media m
  SET note_id = NULL, unused_since = now() - interval '25 hours'
  FROM public.organization_room_notes n
  JOIN public.organization_rooms r ON r.id = n.room_id
  WHERE r.organization_id = p_organization_id AND n.note_id = m.note_id;

  DELETE FROM public.organization_tasks t USING public.organization_rooms r
  WHERE t.room_id = r.id AND r.organization_id = p_organization_id;
  DELETE FROM public.organization_room_notes n USING public.organization_rooms r
  WHERE n.room_id = r.id AND r.organization_id = p_organization_id;
  DELETE FROM public.organization_rooms WHERE organization_id = p_organization_id;
  DELETE FROM public.organization_channels WHERE organization_id = p_organization_id;
  DELETE FROM public.organizations WHERE id = p_organization_id;
END;
$$;

REVOKE ALL ON FUNCTION public.purge_archived_organization(uuid) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.purge_archived_organization(uuid) TO authenticated;
