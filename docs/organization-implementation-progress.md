# Organization collaboration progress

Reviewed issues #85–#91 and their comments. Each has zero comments. #90 declares dependencies on #86, #87 and #89. #85 delegates detailed member, channel and room management to #87 and #86.

| Issue | Phase | Status and acceptance scope |
| --- | --- | --- |
| #85 | 1 | Foundation implemented. Creation, profile editing, archive and restore, empty-organization deletion, personal navigation, multiple memberships at the schema level, and tenant isolation. Users join through #87. |
| #87 | 2 and 3 | Pending. Verified email invitations, invitation lifecycle, role management, transfer and revocation. |
| #86 | 3 | Pending. Hierarchy, scoped access and room management. |
| #88 | 4 | Pending. Room note persistence, editor, media and task links. |
| #89 | 5 | Pending. Task assignments, due dates, status and checklists. |
| #90 | 6 | Pending. Filtered aggregates, task navigation and updates. |
| #91 | 7 | Pending. Authorized activity and email delivery. |

See the architecture and permission documents for design decisions.

## Phase 1 checkpoint

- Schema and account lifecycle. Added the organization and membership tables, RLS, owner-only RPCs, and the account deletion trigger in the Phase 1 forward migration. The account Edge Function maps the ownership guard to a precondition error.
- Flutter. Added the organization model, repository, list, profile, and owner controls. Open Organizations from the existing Workspaces page.
- Coverage. Added the organization PGlite and Flutter tests and an account Edge Function regression.
- Validation. All 147 backend tests passed on Node 22. Flutter 3.41.6 analysis and the focused Flutter tests passed. Deno 2.9.6 checked the account entry point. Changed Dart files pass formatting. The full formatting check reported ten pre-existing files.
- Staging. A running local Supabase instance and backend configuration are needed for device and deployed API acceptance. Check the organization flow with two accounts, including archive/restore and account deletion. Use an isolated database and deploy the account Edge Function with the migration before distributing the matching Flutter build.
