-- "Room note published" activity (#91) is written once, on the first autosave
-- with any content, so it kept a half-typed title. The existing rows now follow
-- the note's title. No row is added, read state is kept, and these rows are
-- created with email_dispatched = true, so nothing reaches the email queue.

CREATE INDEX notifications_room_note_published_idx ON public.notifications(entity_id)
WHERE organization_event = 'room_note_published';

CREATE FUNCTION public.refresh_organization_room_note_activity(p_note_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
  -- enforce_notification_update_rules rejects body changes made in a client session.
  PERFORM set_config('noted.privileged_op', 'on', true);
  UPDATE public.notifications n SET body = latest.body
  FROM (
    SELECT concat(coalesce(nullif(btrim(note.title), ''), 'Untitled note'), ' ',
      concat_ws(' / ', o.name, c.name, r.name)) AS body
    FROM public.organization_room_notes note
    JOIN public.organization_rooms r ON r.id = note.room_id
    JOIN public.organization_channels c ON c.id = r.channel_id
    JOIN public.organizations o ON o.id = r.organization_id
    WHERE note.note_id = p_note_id
  ) latest
  WHERE n.organization_event = 'room_note_published' AND n.entity_id = p_note_id
    AND n.body IS DISTINCT FROM latest.body
    -- The account deletion barrier rejects writes for these recipients, which
    -- would fail the author's save.
    AND public.audit_account_active(n.user_id);
  PERFORM set_config('noted.privileged_op', 'off', true);
END;
$$;

CREATE OR REPLACE FUNCTION public.record_organization_room_note_activity()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  room public.organization_rooms%ROWTYPE;
  recipient uuid;
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.title IS DISTINCT FROM OLD.title THEN
    PERFORM public.refresh_organization_room_note_activity(NEW.note_id);
  END IF;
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

REVOKE ALL ON FUNCTION public.refresh_organization_room_note_activity(uuid),
  public.record_organization_room_note_activity()
FROM PUBLIC, anon, authenticated, service_role;

-- Repair the titles already frozen in people's feeds.
DO $$
BEGIN
  PERFORM public.refresh_organization_room_note_activity(e.entity_id)
  FROM (
    SELECT DISTINCT entity_id FROM public.notifications
    WHERE organization_event = 'room_note_published'
  ) e;
END;
$$;
