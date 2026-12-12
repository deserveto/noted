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
| #91 | 7 | Implemented organization activity, access-checked destinations and eligible email delivery through existing maintenance. |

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
- Phases 4–7 below add room content, tasks, progress, and activity.

## Staging verification and release order

1. Apply the nine organization migrations in order to a disposable local or linked staging database. For a linked staging project, inspect the pending list with `supabase db push --dry-run` before applying with `supabase db push`.
2. Deploy the `account`, `organization-invitations`, `organization-media`, and `scheduled-maintenance` functions to the same staging project. Configure the existing `RESEND_API_KEY` and `NOTED_EMAIL_FROM` secrets there. Build and launch Flutter using the matching staging Supabase URL and publishable key.
3. Owner walkthrough. Create two organizations, edit one profile, create a channel and room, then archive and restore the channel. Confirm that personal notes, workspace filters and sharing still work.
4. Membership walkthrough. Invite a second verified account into one room, redeem the emailed code there, and confirm that sibling rooms are hidden. Try the code from another account, replay it, and confirm that both attempts fail. Revoke access and reopen the room. Repeat as Viewer and Room Manager to check their UI controls.
5. Ownership walkthrough. Confirm that deleting the owner account stops before cleanup. Use separate PostgreSQL sessions to submit competing ownership transfers, then verify that exactly one transfer succeeded and the new owner is protected.

## Phase 4 checkpoint

- Added room-owned notes with revision checks, category filters, and archive with Undo. The room repository feeds the existing rich editor without using the personal library, offline outbox, export, sharing, or AI entry points.
- Notes retain their contents when contributor attribution is removed. Membership and parent archival gate each read, write, and upload. Room media lives in a private bucket with server-side signing capped at five minutes. Already-issued links remain valid until expiry. Scheduled maintenance removes detached or abandoned uploads after a 24-hour grace period.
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

## Phase 7 checkpoint

- Organization events use the existing notifications table, activity bell, filtered organization Activity sheet, notification preferences and scheduled Resend worker. In-app events cover invitations, acceptance, channel and room access, assignments, reassignments, status, completion and published notes.
- Record and read paths check the recipient's tenant and room access. Tapping an activity row resolves its destination on the server before opening the target route. Scheduled email checks current access and pulls the verified Auth email before sending. Targeted assignment and access emails reuse the existing collaboration email preference, quiet hours and provider idempotency keys.
- Added SQL tests for revoked activity, hidden destinations, assignment deduplication and all event categories. Added a simulated provider delivery test and a Flutter regression for tapping a revoked notification.
- Fresh migration reset succeeded on isolated Supabase. Live Storage upload, signer authorization, contributor deletion and retained assets passed. A separate PostgreSQL session held one ownership transfer open while a competing API transfer ran. Exactly one owner remained and the stale request was denied.
- Device and staging checks. Capture an image, drawing and voice memo in a room note. Revoke the viewer's room grant and confirm that the activity destination and new signatures are denied. Verify provider delivery and quiet hours in staging using the configured Resend account.
- Final validation passed with 348 Flutter tests, 158 backend tests, clean analysis, and Deno checks for all eight entry points. Changed Dart files pass format. Whole-tree formatting reports eight untouched files.
- The Android debug APK built using local settings. The release build stopped at the repository's production signing check because this checkout has no ignored android/key.properties. No production deployment or live email send was performed.

### Review follow-up

- Added reference-aware media signing and a cleanup lease, validated room note document and attachment shapes, and polled the visible note library for changes in access.
- Preserved archived room-note links when editing unrelated task fields. Direct channel grants now emit activity using the existing notifications pipeline.
- Reset the isolated database with all nine migrations. Live API checks passed for task creation, progress, and revoked activity links. Storage checks passed for referenced-only signing, attachment detachment, competing cleanup claims, and deletion of the stored bytes.

## PR #92 review and acceptance coverage

The source reviewed was f7e4758 on top of 522ad9d. The original nine migrations were exercised locally by the contributor. Remote migration history was not verified. Apply outstanding migrations in order before deploying the matching functions and client. Migration 10 closes all older pending codes because past revocations cannot be reconstructed. Reissue needed invitations. Migration 11 adds the confirmed purge RPC. Verify the scheduled maintenance job can remove room-media objects and finish cleanup leases.

The test names below refer to files in supabase/tests (organization_*.test.mjs) and test (*_test.dart).

| Issue | Acceptance criteria and implementation | Automated evidence | Staging checks |
| --- | --- | --- | --- |
| #85 | Create, edit, switch between and isolate organizations. Workspaces page and repository use owner RPCs and membership RLS. Sole owners can purge after archiving. | workspaces, purge, organization_workspaces, personal workspace and sharing suites | Switch between two accounts and organizations. Confirm cancellation, purge and account deletion. |
| #86 | Navigate multiple channels and rooms. Manage names, archive, restore and delete within scope. Composite keys and scope RPCs enforce parentage. | hierarchy, organization_workspaces, purge | Check nested navigation and archived children on mobile. |
| #87 | Invite by email, choose a role, accept, decline, expire or revoke. Enforce direct and inherited roles, manager creation, transfer and removal at the database. | membership, hierarchy, invitation_email, invitation_access. PostgreSQL 15.20 also exercised both orders of concurrent removal and redemption for all three scopes. | Verify email delivery, account changes and role conflict guidance with two devices. |
| #88 | Room collections and categories, rich editing, revision checks, private attachments and links from tasks. RoomNoteRepository bypasses personal persistence. | room_notes, media, rich_editor_layout, organization_workspaces and personal offline, AI and export suites | Capture audio, images and drawings. Check signing after revocation, draft recovery and cleanup retries against real Storage. |
| #89 | Independent tasks with title, description, assignee, deadline, three statuses, linked note, checklist and archive. Managers assign. Creators edit details. Assignees update progress. | tasks, organization_workspaces, purge | Verify concurrent updates, date boundaries and reconnects. |
| #90 | Aggregate active tasks across accessible rooms, count each status and compute completed percentage. Filter by room, assignee and status, open details and refresh on a timer. | channel_progress, organization_workspaces | Check task drill-down and refresh after remote edits and removal. |
| #91 | Record invitations, grants, assignments, status, completion and note publication. Existing feed shows actor, scope and time. Delivery and navigation recheck access. | activity, invitation_email, edge_functions, activity_connection_refresh | Verify real Resend delivery, quiet hours, opt-out and revoked destinations. |

Run device checks at 360, 390 and 430 logical pixels in both themes with enlarged text and a screen reader. The Windows CI SDK setup retains the pinned Flutter version and verifies the archive digest before extraction. Both original PR checks passed. No CI changes are required for these fixes.

Local review verification on 12 December 2026 passed 165 backend tests, 355 Flutter tests including goldens, static analysis, formatting for 29 changed Dart files, all eight CI Deno entry points and the Android release build. The first Flutter run failed in the 1,005-note refresh test while Gradle was running. The full suite passed with two workers after the build, without changes to that test. PGlite covered a fresh schema and an upgrade with a populated organization and pending code. Native PostgreSQL used simulated Auth and Storage schemas. No hosted deployment, device tests or external email delivery occurred.
