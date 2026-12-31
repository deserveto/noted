-- A transfer deletes the new owner's membership row. Ownership replaces it, so
-- the access-loss triggers must keep their tasks and pending invitations.
CREATE FUNCTION public.owns_organization(p_organization_id uuid, p_user_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.organizations o WHERE o.id = p_organization_id AND o.owner_id = p_user_id
  )
$$;
REVOKE ALL ON FUNCTION public.owns_organization(uuid, uuid)
  FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.clear_unavailable_organization_task_assignee()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
  IF public.owns_organization(OLD.organization_id, OLD.user_id) THEN
    RETURN NULL;
  END IF;
  UPDATE public.organization_tasks t
  SET assignee_id = NULL,updated_at = now(),revision = revision + 1
  FROM public.organization_rooms r
  WHERE t.room_id = r.id AND r.organization_id = OLD.organization_id
    AND t.assignee_id = OLD.user_id
    AND coalesce(public.organization_room_content_role_for(r.id,OLD.user_id),'') NOT IN ('manager','member');
  RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION public.invalidate_organization_access_invitations()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  channel uuid;
  room uuid;
  recipient text;
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.role = OLD.role THEN
    RETURN NULL;
  END IF;
  IF public.owns_organization(OLD.organization_id, OLD.user_id) THEN
    RETURN NULL;
  END IF;
  IF TG_TABLE_NAME = 'organization_channel_members' THEN
    channel := OLD.channel_id;
  ELSIF TG_TABLE_NAME = 'organization_room_members' THEN
    room := OLD.room_id;
  END IF;
  SELECT lower(btrim(email)) INTO recipient FROM auth.users WHERE id = OLD.user_id;
  UPDATE public.organization_invitations SET status = 'revoked', responded_at = now()
  WHERE organization_id = OLD.organization_id AND status = 'pending'
    AND (recipient_id = OLD.user_id OR (recipient_id IS NULL AND email = recipient) OR inviter_id = OLD.user_id)
    AND (channel IS NULL OR scope_channel_id = channel)
    AND (room IS NULL OR scope_room_id = room);
  RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION public.transfer_organization_ownership(p_organization_id uuid, p_user_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  actor uuid := auth.uid();
  owner_id_before uuid;
BEGIN
  IF actor IS NULL OR p_user_id IS NULL OR p_user_id = actor THEN
    RAISE EXCEPTION 'Choose another organization member.' USING ERRCODE = '42501';
  END IF;
  PERFORM pg_advisory_xact_lock_shared(hashtextextended('noted-account:' || least(actor, p_user_id)::text, 0));
  PERFORM pg_advisory_xact_lock_shared(hashtextextended('noted-account:' || greatest(actor, p_user_id)::text, 0));
  PERFORM public.audit_assert_account_active(actor);
  PERFORM public.audit_assert_account_active(p_user_id);
  SELECT o.owner_id INTO owner_id_before FROM public.organizations o
  WHERE o.id = p_organization_id FOR UPDATE;
  IF owner_id_before IS DISTINCT FROM actor THEN
    RAISE EXCEPTION 'Only the organization owner can transfer ownership.' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.organization_members m
    WHERE m.organization_id = p_organization_id AND m.user_id = p_user_id
  ) THEN
    RAISE EXCEPTION 'Choose an active organization member.' USING ERRCODE = '42501';
  END IF;

  UPDATE public.organizations SET owner_id = p_user_id, updated_at = now()
  WHERE id = p_organization_id;
  DELETE FROM public.organization_members WHERE organization_id = p_organization_id AND user_id = p_user_id;
  INSERT INTO public.organization_members (organization_id, user_id, role)
  VALUES (p_organization_id, actor, 'admin');

  -- An admin cannot offer the Admin role. Left pending, these could never be
  -- accepted and would block the new owner from inviting the same address.
  UPDATE public.organization_invitations SET status = 'revoked', responded_at = now()
  WHERE organization_id = p_organization_id AND inviter_id = actor
    AND status = 'pending' AND role = 'admin';
END;
$$;
