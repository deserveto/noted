-- `nOrganizations` controls organization emails. When unset, delivery falls
-- back to `nLive`, which controlled them before.
CREATE OR REPLACE FUNCTION public.audit_validate_preferences() RETURNS trigger
LANGUAGE plpgsql SET search_path = public AS $$
DECLARE k text; expected text;
BEGIN
  FOR k, expected IN SELECT key, value FROM jsonb_each_text(jsonb_build_object(
    'theme','string','textSize','number','density','string','reduceMotion','boolean',
    'defaultCat','string','defaultColor','string','spellcheck','boolean','wordCount','boolean',
    'defaultView','string','defaultSort','string','weekStart','string','calendarDots','boolean',
    'aiEnabled','boolean','aiSources','boolean','aiLength','string','aiTone','string','aiHistory','boolean',
    'requests','string','livePerm','string','presence','boolean','reshare','boolean','copies','boolean',
    'nLive','boolean','nOrganizations','boolean','nRequests','boolean','nCopies','boolean','nRecap','boolean',
    'quietHours','boolean','appLock','boolean','analytics','boolean')) LOOP
    IF NEW.preferences ? k AND jsonb_typeof(NEW.preferences -> k) <> expected
       AND (TG_OP = 'INSERT' OR NEW.preferences -> k IS DISTINCT FROM OLD.preferences -> k) THEN
      RAISE EXCEPTION 'Invalid type for preference %', k USING ERRCODE = '22023';
    END IF;
  END LOOP;
  RETURN NEW;
END $$;

CREATE FUNCTION public.organization_activity_location(p_id text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT jsonb_build_object(
    'event', n.organization_event, 'organization', o.name, 'channel', c.name, 'room', r.name
  )
  FROM public.notifications n
  JOIN public.organizations o ON o.id = n.organization_id
  LEFT JOIN public.organization_channels c ON c.id = n.channel_id
  LEFT JOIN public.organization_rooms r ON r.id = n.room_id
  WHERE n.id = p_id AND public.can_deliver_organization_activity(n.id)
$$;
REVOKE ALL ON FUNCTION public.organization_activity_location(text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.organization_activity_location(text) TO service_role;
