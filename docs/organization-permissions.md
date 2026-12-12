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

Organization roles and scoped grants are independent. A channel grant applies to its active rooms. A room-only grant enables ancestor navigation and access to that room only. A manager assignment delegates management within its scope. Organization viewers remain read-only. Revoking organizational membership removes scoped grants. Account deletion clears attribution or assignments while retaining organization-owned content. Archive and revoke checks apply at the database boundary.

## Invitation acceptance and revocation

A code grants its stated role in an area where the recipient has no access. If the recipient already has that effective role, acceptance consumes the code and preserves the source of their access, including an inherited channel grant. A different effective role requires a role change through the access-management screen. Acceptance reports the conflict and leaves the code pending so the recipient can decline or the inviter can revoke it. Organization viewers must receive a writable organization role before they can take a writable scoped role.

Removal or a change of role invalidates pending codes sent to or issued by that member in the affected organization, channel subtree or room. Issuance, redemption and access changes serialize on the organization row. Issuance binds an existing account by ID. Redemption requires the current verified Auth email, and an invitation issued before signup requires an unambiguous address. Changing the account’s email address or deleting the account invalidates pending codes addressed to its old email. A manager can issue a fresh code after a removal or an address change.

Migration `20261211000010` closes pre-upgrade pending invitations because their earlier role and address changes cannot be reconstructed. Managers can reissue those invitations after migration.
