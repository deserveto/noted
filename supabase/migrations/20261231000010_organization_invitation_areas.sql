-- One pending invitation per address and area, so a person can be invited to
-- several channels or rooms at once.
CREATE UNIQUE INDEX organization_invitations_pending_area_idx
  ON public.organization_invitations (
    organization_id, email,
    coalesce(scope_channel_id, '00000000-0000-0000-0000-000000000000'::uuid),
    coalesce(scope_room_id, '00000000-0000-0000-0000-000000000000'::uuid)
  ) WHERE status = 'pending';
DROP INDEX public.organization_invitations_pending_email_idx;
