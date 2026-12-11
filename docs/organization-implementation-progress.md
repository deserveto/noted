# Organization collaboration progress

Reviewed issues #85–#91 and their comments. Each has zero comments. #90 declares dependencies on #86, #87 and #89. #85 delegates detailed member, channel and room management to #87 and #86.

| Issue | Phase | Status and acceptance scope |
| --- | --- | --- |
| #85 | 1 | Foundation implemented. Creation, profile editing, archive and restore, empty-organization deletion, personal navigation, multiple memberships at the schema level, and tenant isolation. Email-based joining is now available through the organization-wide portion of #87. |
| #87 | 2 and 3 | Organization-wide and scoped invitations, role changes, revocation, roster and ownership transfer wired through Flutter and Supabase. Staging email and independent PostgreSQL concurrency verification pending. |
| #86 | 3 | Hierarchy, scoped access, membership grants, navigation and channel/room management implemented and locally verified. |
| #88 | 4 | Room note library, shared editor, categories, revision checks and private attachments implemented. Tasks can link to a note from the same room. |
| #89 | 5 | Implemented independent room tasks, eligible assignee selection, due dates, status and checklists. |
| #90 | 6 | Implemented server-side totals, filtered task pages, detail navigation and automatic refresh. |
| #91 | 7 | Pending. Authorized activity and email delivery. |

See the architecture and permission documents for design decisions.

## Phase 1 checkpoint

- Schema and account lifecycle. Added the organization and membership tables, RLS, owner-only RPCs, and the account deletion trigger in the Phase 1 forward migration. The account Edge Function maps the ownership guard to a precondition error.
- Flutter. Added the organization model, repository, list, profile, and owner controls. Open Organizations from the existing Workspaces page.
- Coverage. Added the organization PGlite and Flutter tests and an account Edge Function regression.
- Validation. All 147 backend tests passed on Node 22. Flutter 3.41.6 analysis and the focused Flutter tests passed. Deno 2.9.6 checked the account entry point. Changed Dart files pass formatting. The full formatting check reported ten pre-existing files.
- Staging. A running local Supabase instance and backend configuration are needed for device and deployed API acceptance. Check the organization flow with two accounts, including archive/restore and account deletion. Use an isolated database and deploy the account Edge Function with the migration before distributing the matching Flutter build.

## Phase 2 checkpoint

- The Members route lists active members and their roles. Owners and admins can send email invitations and manage eligible members. Owners can transfer ownership to an active member and become an admin.
- The service-only invitation RPC persists a hash of a 256-bit code. The recipient enters the emailed code in Organizations. Redemption checks the current verified email in Auth, the inviter’s current authority, expiration, and invitation status while locking the organization. A failed or uncertain send leaves a pending record that an authorized manager can revoke.
- Updated the PGlite harness to model Auth email confirmation. Added membership, invitation delivery and Flutter repository tests. The viewer widget test opens the roster and verifies that invitation controls are absent.
- 149 backend tests and 343 Flutter tests passed. Phase 2 Dart files pass format, analysis is clean, and Deno checked the invitation entry point. The PGlite transfer test submits two competing requests and proves one succeeds in the harness. Independent concurrent production PostgreSQL sessions and delivery through a configured Resend account still require staging verification.

## Phase 3 checkpoint

- Added channels, rooms and scope grants with tenant-bound parent references. Managers can archive and restore their areas. Permanent deletion requires archiving first, and parent references protect child content. Room creation registers its creator as manager atomically.
- Added scoped invitation creation, listing, revocation and code redemption to the existing flow. Scope permissions and inviter authority are checked again when accepting an invitation. A room-only grant supports navigation through its channel and leaves sibling rooms inaccessible.
- Added Flutter routes for channels, rooms, access grants and scoped invitations. The viewer widget test navigates the hierarchy and verifies that creation and editing controls are hidden. The SQL tests cover cross-tenant parents, manager delegation limits, room-only inheritance, parent archival, grant revocation and invitation authority.
- Validation completed on the CI toolchains. 343 Flutter tests and 151 backend tests passed. Flutter analysis and Deno checks passed. The changed Dart files pass format. Whole-tree formatting still reports ten pre-existing files. A local Supabase stack was unavailable because the Docker daemon was stopped and this checkout has no Supabase client configuration.
- The next checkpoint is #88. Land room-note persistence and role-aware revision checks before wiring the shared editor and media. The attachment bucket, Storage signing and revocation behavior require a live local or staging Supabase check.

## Staging verification and release order

1. Apply the four organization migrations in order to a disposable local or linked staging database. For a linked staging project, inspect the pending list with `supabase db push --dry-run` before applying with `supabase db push`.
2. Deploy the `account` and `organization-invitations` functions to the same staging project. Configure the existing `RESEND_API_KEY` and `NOTED_EMAIL_FROM` secrets there. Build and launch Flutter using the matching staging Supabase URL and publishable key.
3. Owner walkthrough. Create two organizations, edit one profile, create a channel and room, then archive and restore the channel. Confirm that personal notes, workspace filters and sharing still work.
4. Membership walkthrough. Invite a second verified account into one room, redeem the emailed code there, and confirm that sibling rooms are hidden. Try the code from another account, replay it, and confirm that both attempts fail. Revoke access and reopen the room. Repeat as Viewer and Room Manager to check their UI controls.
5. Ownership walkthrough. Confirm that deleting the owner account stops before cleanup. Use separate PostgreSQL sessions to submit competing ownership transfers, then verify that exactly one transfer succeeded and the new owner is protected.

## Phase 4 checkpoint

- Added room-owned notes with revision checks, category filters, and archive with Undo. The room repository feeds the existing rich editor without using the personal library, offline outbox, export, sharing, or AI entry points.
- Notes retain their contents when contributor attribution is removed. Membership and parent archival gate each read, write, and upload. Room media lives in a private bucket with server-side signing capped at five minutes. Already-issued links remain valid until expiry. An interrupted upload may leave an unreferenced object for storage maintenance.
- The PGlite suite and Flutter repository test cover room isolation, revisions and retry-stable creation. The media Edge Function test covers authorization and the signing limit. The isolated Supabase Storage API accepted an authorized upload, rejected direct signing and uploads after revocation, and retained the shared asset when the contributor account was removed.
- Validation passed with 344 Flutter tests, 153 backend tests, clean analysis and a Deno check of the media entry point.
- Apply migration 20261211000005 and serve the organization-media function in the same isolated environment before testing the Flutter attachment route. Verify image, drawing and audio capture on a device. No production deployment was performed.

## Phase 5 checkpoint

- Room Tasks adds status filters, a task editor, an assignee picker, optional deadlines and room-note links, and a detail view with checklist progress.
- Managers can assign tasks to writable members of the room. Members can create and edit their own task metadata. Only the assignee and managers can update task status and toggle checklist items. Archival excludes the task and its checklist from active reads.
- Added PostgreSQL policy and RPC tests for viewer restrictions, note isolation, assignment revocation and checklist access. The Flutter tests cover a creator write without assignment and a viewer filtering the list without edit controls.
- The task migration applied to the isolated Supabase PostgreSQL instance. The authorization and workflow suite ran in PGlite.
- Validation passed with 346 Flutter tests, 154 backend tests, clean analysis and clean formatting for the changed Dart files.

## Phase 6 checkpoint

- Added the Task progress route to active channels. Room, assignee and status filters apply to the totals and paginated task list. Completion uses completed active tasks divided by matching active tasks, with zero for an empty result.
- The database computes counts and the current task page under the caller's RLS policies in one request. The dashboard refreshes every 20 seconds while open, when the app resumes, and when returning from a task. Revoked and archived rooms drop out of the aggregation.
- Added SQL coverage for zero totals, archived tasks, restricted sibling rooms, assignee/status filtering and unauthorized callers. A Flutter widget test verifies that a changed server total appears after the automatic refresh. The progress migration applied to isolated Supabase PostgreSQL.
- Validation passed with 347 Flutter tests, 155 backend tests, clean analysis and formatted changed Dart files.
