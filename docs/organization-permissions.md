# Organization permissions

Phase 1 exposes organization metadata to the owner and active members of an active organization. Its owner can update the profile, archive and restore it, and permanently delete an archived organization with no other members. Archived workspaces are visible to their owner. The authenticated client has read privileges constrained by RLS. It uses authorized RPCs for every mutation. Anonymous access is disabled.

## Target roles for subsequent phases

| Operation | Owner | Admin | Channel manager | Room manager | Member | Viewer |
| --- | --- | --- | --- | --- | --- | --- |
| Transfer ownership, manage admins, archive organization | Yes | — | — | — | — | — |
| Manage organization members and create channels | Yes | Yes | — | — | — | — |
| Manage channels | All | All | Assigned | — | — | — |
| Create and manage rooms | All | All | Assigned channel | Manage assigned room | — | — |
| Invite into a scope and grant member or viewer access | All | All | Assigned channel | Assigned room | — | — |
| View notes, tasks and progress | All | All | Assigned channel | Assigned room | Granted scope | Granted scope |
| Create notes and tasks and edit room notes | All | All | Assigned channel | Assigned room | Granted writable scope | — |
| Assign tasks or change task metadata | All | All | Assigned channel | Assigned room | Own task drafts | — |
| Update status and checklist completion | All | All | Assigned channel | Assigned room | Assigned task | — |

Organization roles and scoped grants are independent. A channel grant applies to its active rooms. A room-only grant enables ancestor navigation and access to that room only. A manager assignment delegates management within its scope. Organization viewers remain read-only. Revoking organizational membership removes scoped grants. Account deletion clears attribution or assignments while retaining organization-owned content. Archive and revoke checks apply at the database boundary.
