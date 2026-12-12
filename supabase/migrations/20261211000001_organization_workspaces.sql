CREATE TABLE public.organizations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  name text NOT NULL CHECK (char_length(btrim(name)) BETWEEN 1 AND 100),
  description text NOT NULL DEFAULT '' CHECK (char_length(description) <= 1000),
  archived_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX organizations_owner_idx ON public.organizations (owner_id);

CREATE TABLE public.organization_members (
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  role text NOT NULL CHECK (role IN ('admin', 'member', 'viewer')),
  joined_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (organization_id, user_id)
);

CREATE INDEX organization_members_user_idx ON public.organization_members (user_id, organization_id);

ALTER TABLE public.organizations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.organization_members ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.organizations, public.organization_members FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.organizations TO authenticated;

CREATE FUNCTION public.is_organization_member(p_organization_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
  SELECT public.audit_account_active(auth.uid()) AND EXISTS (
    SELECT 1
    FROM public.organizations o
    JOIN public.organization_members m ON m.organization_id = o.id
    WHERE o.id = p_organization_id AND o.archived_at IS NULL AND m.user_id = auth.uid()
  );
$$;

CREATE POLICY organizations_select ON public.organizations FOR SELECT TO authenticated
  USING (
    (owner_id = auth.uid() AND public.audit_account_active(auth.uid()))
    OR public.is_organization_member(id)
  );

CREATE FUNCTION public.create_organization(p_name text, p_description text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  actor uuid := auth.uid();
  organization_id uuid;
BEGIN
  IF actor IS NULL THEN
    RAISE EXCEPTION 'Sign in to create an organization.' USING ERRCODE = '42501';
  END IF;
  PERFORM pg_advisory_xact_lock_shared(hashtextextended('noted-account:' || actor::text, 0));
  PERFORM public.audit_assert_account_active(actor);
  IF p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 100
     OR char_length(btrim(coalesce(p_description, ''))) > 1000 THEN
    RAISE EXCEPTION 'Enter an organization name and a description of at most 1,000 characters.' USING ERRCODE = '22023';
  END IF;
  INSERT INTO public.organizations (owner_id, name, description)
  VALUES (actor, btrim(p_name), btrim(coalesce(p_description, '')))
  RETURNING id INTO organization_id;
  RETURN organization_id;
END;
$$;

CREATE FUNCTION public.update_organization(p_organization_id uuid, p_name text, p_description text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
  PERFORM public.audit_assert_account_active(auth.uid());
  IF p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 100
     OR char_length(btrim(coalesce(p_description, ''))) > 1000 THEN
    RAISE EXCEPTION 'Enter an organization name and a description of at most 1,000 characters.' USING ERRCODE = '22023';
  END IF;
  UPDATE public.organizations
  SET name = btrim(p_name), description = btrim(coalesce(p_description, '')), updated_at = now()
  WHERE id = p_organization_id AND owner_id = auth.uid() AND archived_at IS NULL;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Organization is unavailable or you lack permission.' USING ERRCODE = '42501';
  END IF;
END;
$$;

CREATE FUNCTION public.set_organization_archived(p_organization_id uuid, p_archived boolean)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
  PERFORM public.audit_assert_account_active(auth.uid());
  IF p_archived IS NULL THEN
    RAISE EXCEPTION 'Choose whether to archive or restore the organization.' USING ERRCODE = '22023';
  END IF;
  UPDATE public.organizations
  SET archived_at = CASE WHEN p_archived THEN coalesce(archived_at, now()) END,
      updated_at = now()
  WHERE id = p_organization_id AND owner_id = auth.uid();
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Organization is unavailable or you lack permission.' USING ERRCODE = '42501';
  END IF;
END;
$$;

CREATE FUNCTION public.delete_archived_organization(p_organization_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  archived timestamptz;
BEGIN
  PERFORM public.audit_assert_account_active(auth.uid());
  SELECT archived_at INTO archived FROM public.organizations
  WHERE id = p_organization_id AND owner_id = auth.uid() FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Organization is unavailable or you lack permission.' USING ERRCODE = '42501';
  END IF;
  IF archived IS NULL OR EXISTS (
    SELECT 1 FROM public.organization_members WHERE organization_id = p_organization_id
  ) THEN
    RAISE EXCEPTION 'Only archived organizations without other members can be deleted.' USING ERRCODE = '55000';
  END IF;
  DELETE FROM public.organizations WHERE id = p_organization_id;
END;
$$;

CREATE FUNCTION public.block_organization_owner_account_deletion()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('noted-account:' || NEW.user_id::text, 0));
  IF EXISTS (SELECT 1 FROM public.organizations WHERE owner_id = NEW.user_id) THEN
    RAISE EXCEPTION 'Archive and delete your organizations or transfer ownership before deleting your account.'
      USING ERRCODE = 'P8501';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER organization_owner_account_deletion
BEFORE INSERT ON public.deleting_accounts
FOR EACH ROW EXECUTE FUNCTION public.block_organization_owner_account_deletion();

REVOKE ALL ON FUNCTION public.block_organization_owner_account_deletion() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION
  public.is_organization_member(uuid),
  public.create_organization(text, text),
  public.update_organization(uuid, text, text),
  public.set_organization_archived(uuid, boolean),
  public.delete_archived_organization(uuid)
FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION
  public.is_organization_member(uuid),
  public.create_organization(text, text),
  public.update_organization(uuid, text, text),
  public.set_organization_archived(uuid, boolean),
  public.delete_archived_organization(uuid)
TO authenticated;
