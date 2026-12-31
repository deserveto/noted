# Organization permissions

The organization foundation exposes organization metadata to the owner and active members of an active organization. Its owner can update the profile, archive and restore it, and permanently delete an archived organization with no other members. The owner must confirm deletion of its contents. The older empty-organization operation still rejects populated workspaces. Archived workspaces are visible to their owner. The authenticated client has read privileges constrained by RLS. It uses authorized RPCs for every mutation. Anonymous access is disabled.

## Organization, channel and room roles

| Operation | Owner | Admin | Channel manager | Room manager | Member | Viewer |
| --- | --- | --- | --- | --- | --- | --- |
| Transfer ownership, manage admins, archive organization | Yes | — | — | — | — | — |
| Manage organization members and create channels | Yes | Yes | — | — | — | — |
| Manage channels | All | All | Assigned | — | — | — |
| Create and manage rooms | All | All | Assigned channel | Manage assigned room | — | — |
| Invite into a scope | All | All | Assigned channel | Assigned room | — | — |
| Grant direct channel access | All | All | — | — | — | — |
| Grant direct room access | All | All | Assigned channel | Assigned room | — | — |
| View notes, tasks and progress | All | All | Assigned channel | Assigned room | Granted scope | Granted scope |
| Create notes and tasks and edit room notes | All | All | Assigned channel | Assigned room | Granted writable scope | — |
| Assign or reassign tasks | All | All | Assigned channel | Assigned room | — | — |
| Edit task details and checklist text | All | All | Assigned channel | Assigned room | Tasks they created | — |
| Update status and checklist completion | All | All | Assigned channel | Assigned room | Assigned task | — |

When an organization has one channel, a grant on it reads as "Access to all rooms". `create_organization_room` without a channel is limited to owners and admins; a Channel Manager names the channel they manage. It refuses to guess when there are several.

Organization roles and scoped grants are independent. A channel grant applies to its active rooms. A room-only grant enables ancestor navigation and access to that room only. A manager assignment delegates management within its scope. Organization viewers remain read-only. Revoking organizational membership removes scoped grants. Account deletion clears attribution or assignments while retaining organization-owned content. Archive and revoke checks apply at the database boundary.

## Invitation acceptance and revocation

A code grants its stated role in an area where the recipient has no access. If the recipient already has that effective role, acceptance consumes the code and preserves the source of their access, including an inherited channel grant. A different effective role requires a role change through the access-management screen. Acceptance reports the conflict and leaves the code pending so the recipient can decline or the inviter can revoke it. A person can hold one pending invitation per organization, channel and room. Someone who joins through a Viewer invitation to a channel or room becomes an organization Member when another valid pending invitation offers Member access, unless a pending organization invitation sets their role. Organization viewers must receive a writable organization role before they can take a writable scoped role.

Removal or a change of role invalidates pending codes sent to or issued by that member in the affected organization, channel subtree or room. A channel invitation is a separate offer: removing a direct room grant does not revoke it. Transferring ownership keeps both accounts' tasks and pending invitations, except Admin invitations sent by the former owner, who can no longer offer that role. Issuance, redemption and access changes serialize on the organization row. Issuance binds an existing account by ID. Redemption requires the current verified Auth email, and an invitation issued before signup requires an unambiguous address. Changing the account’s email address or deleting the account invalidates pending codes addressed to its old email. A manager can issue a fresh code after a removal or an address change.

Migration `20261211000010` closes pre-upgrade pending invitations because their earlier role and address changes cannot be reconstructed. Managers can reissue those invitations after migration.

Migration `20261212000001` adds `public.preview_organization_invitation(p_token text)`, which applies the exact same recipient `user_id`, verified Auth email, expiry, status, and inviter-authority checks as redemption before returning organization/channel/room context, inviter name, proposed role, `role_conflict`, `current_role`, and `already_granted` without mutating invitation state or exposing metadata to unauthorized accounts. It also updates `public.organization_activity_access(...)` to require recipient identity binding (`recipient_id IS NULL OR recipient_id = actor`) when checking pending invitation activity visibility, adds additive `overdue` and `room_summary` aggregates inside `organization_channel_dashboard`, and ensures the eight organization tables are registered in the `supabase_realtime` publication.

Owners and admins see channel and room invitations on the Members page through `list_organization_area_invitations`, including those for archived areas. `list_organization_room_inherited_access` shows a room manager which members inherit access to that room without exposing the channel's other grants. A channel with rooms, or a room with notes or tasks, can be archived but not deleted; `organization_area_has_content` tells a manager which case applies.
