# Changelog

## Unreleased

- Organizations list their rooms directly. Channels appear as headings only when there are two or more, and are managed under Administration. Creating the first room no longer needs a channel.
- Organizations, rooms, channels, workspaces and members are listed from A to Z, tasks start with the earliest due date, and new checklist items go to the bottom. They were listed in reverse.
- A room's page shows its next tasks and latest notes next to its progress. This needs the database migration `20270101000001` for one-step room creation and shorter paths in activity and email.

- Editing a note offline or on an unstable connection no longer duplicates or drops text when it syncs, including text typed while an upload is running and edits made by someone else in the meantime.
- Discard in Pending changes restores the note as it was, renaming a category keeps edits made on another device, and a recovered room draft no longer overwrites other people's changes.
- Password reset links open the new-password form again. The form stays open until you save or choose to keep your password, returns if the app closes, and links that expired or came from another device explain why they failed.
- Removing, replacing or moving an image in a note can be undone without losing later typing, and Undo is in the editor header. Replacing an image no longer leaves the attachment buttons disabled.
- Organization and room pages show task progress: percentage complete, status counts and overdue tasks. The organization total counts the rooms you can access and can be opened up by room.
- Searching room notes finds words inside the notes, not only in titles and categories. The New room note and Archived notes actions appear as soon as the page loads.
- Undo after removing a checklist item brings it back in its place with its checked state, and room task cards show checklist progress.
- Filtering channel progress by status no longer changes the completion percentage, and overdue tasks follow your local date.
- "Room note published" activity shows the note's current title instead of the first few letters typed.
- Invite people to an organization, channel or room directly in Noted or by email. Either way you can copy or share the code, and the confirmation says whether an email was sent.
- Open an invitation from Activity and accept it without typing a code. Invitation emails now show the code and where to use it instead of a button to a website that isn't live.
- One person can be invited to several channels and rooms at once. Owners and admins see all channel and room invitations on the Members page, including those for archived areas.
- Transferring ownership keeps assigned tasks and pending invitations. Pending Admin invitations sent by the former owner are revoked, because only an owner can offer that role.
- Room managers see which members inherit access from the channel. Archived channels and rooms that still hold content explain why they can't be deleted.
- Organization emails have their own switch in Settings and say where to find the item in Noted. Other emails no longer link to the website until it is live.
- These changes need the database migrations `20261231000001` to `20261231000023` and the `organization-invitations`, `connections` and `scheduled-maintenance` Edge Functions.

- Noted now opens in the theme you last used instead of flashing light mode before switching to dark. New accounts follow the device theme, and on Android 12 and later the launch screen matches your choice.
- Headings, buttons and labels now use DM Sans' real Medium, SemiBold and Bold weights instead of artificially thickened text. Text fields have clearer outlines, and the status and navigation bars follow the app theme.
- Redesigned Noted AI for work: a simpler header, and quick actions for summaries, action items, decisions, risks and open questions, status updates and related notes. Study decks and flashcards have been removed.
- Error messages explain what went wrong in plain language instead of showing technical details.
- The editor's formatting toolbar fits small phones and adds Undo and Redo. View-only collaborators see "View only", new notes show "Draft" until saved, and the page no longer jumps when you start typing.
- Removing an attachment or checklist item, and applying a Noted AI edit, can be undone. Stopping live sharing and discarding a drawing ask first. Retrying a failed upload re-sends the same file.
- A banner shows when edits are saved on this device and waiting to sync.
- Organizations: one consistent name, tappable breadcrumbs, a full-screen task editor, members can leave an organization, and room managers can view and restore archived tasks. This needs the new `20261213000001` database migration.
- Settings groups Theme under Appearance and drops duplicate entries. Profile has a page title. Sharing a note without connections links straight to Connections. Recently deleted is reachable from Notes and explains the 30-day retention.
- Onboarding examples, AI actions and sample content now reflect work use.

- Added invitation link onboarding (`https://` / `noted://app/org-invite`) with pre-acceptance role, scope, inviter, and conflict preview, plus persistent room drafts isolated from personal storage, Supabase Realtime invalidation for room notes, tasks, and progress, and UI, contrast, and 200% text-scale accessibility improvements across organization screens.
- Protected room drafts during sync failures, closed stale invitations after access changes, and added confirmed deletion of archived workspaces for sole owners. Organization activity now names the person who made the change.

- Added organization workspaces with channels and rooms, email invitations, scoped member roles, and ownership transfer.
- Added shared room notes and attachments, assigned tasks and checklists, channel progress, and organization activity.

- Preserve competing attachment changes for review whether a shared note updates live or changes while you save.

- Added a swipeable welcome tour that shows how to capture notes, find content, and collaborate. The tour includes still examples when Reduce motion is enabled.
- Standardized app typography on DM Sans.
- Added a pause control for the welcome tour animations.
- Connections can load requests when live updates are temporarily unavailable.
- Fixed shared-note previews asking signed-in users to sign in again or reloading after a brief loss of focus, such as when tapping a picture-in-picture window on Android.
- Fixed revoked notes reappearing in the offline Library after restart. The Library now reports errors when saving a refreshed cache fails.
- Preserved the original deletion time when retrying a queued delete, so Trash keeps its order and retention period.

## 2.0.1 beta — build 4 — 2026-11-05

- Added open-enrollment Android beta updates for every signed-in Noted account, with changelogs and release history in Settings.
- Added private APK storage, authenticated short-lived download links and a verified publication process.
- Added safe-screen reminders and installed-build-based “What’s new”; Android installation remains user-controlled.
- Included the current main-branch workspace filtering, shared-note previews, inline image placement, connection refresh and delete/undo corrections.

Existing testers must manually install this first updater-enabled build using the same signing identity as version 2.0.0. See [the beta release runbook](docs/beta-releases.md). Physical-device replacement installation and persistence acceptance remain separate checks.

## [2.0.0](https://github.com/deserveto/noted/releases/tag/v2.0.0) — 2026-11-01

A complete interface rebuild and backend transition for Noted, merged in [PR #50](https://github.com/deserveto/noted/pull/50).

### A new space for your notes

- Rebuilt onboarding and the five-tab Home, Notes, AI, Connections, and Profile shell.
- Added a warm sage-and-paper visual system, bundled typography, light/dark themes, responsive layouts, and golden coverage.
- Added Quill rich-text writing, calendar organization, favorites, categories, note colors, trash/restore, and synced preferences.
- Added images, drawings, voice memos, profile photos, account export/deletion, and app lock.

### A Supabase foundation

- Replaced Flutter Firebase dependencies with Supabase Auth, PostgreSQL/RLS, Realtime, private Storage, and five Edge Functions.
- Added revision-checked collaborative editing, edit/view roles, expiring presence, member revocation, and independent copy sharing.
- Added per-account offline caching and an outbox that preserves recovery drafts and replays pending edits.
- Added note-scoped AI, validated sources, structured answers/flashcards, cancellation, feedback, and conversation history.
- Added personal workspaces, saved study decks, and selected-text AI editing. Prior chat context is restricted to the current note scope.
- Extended JSON exports to include workspaces, note assignments, and study decks when available. Attachment files and automatic restore are not included.
- Added in-app activity, quiet hours, email-provider integration, scheduled recaps, and claimed trash/media cleanup.
- Added optional read-only Firebase export, state-preserving import, parity validation, and guarded database-only rollback.

### Reliability corrections

- Prevented stale account/profile/logout results from replacing a newer session.
- Fixed deletion during a new note's pending save, library search reset/debounce, and delayed AI cancellation.
- Reauthorized duplication after access/revision changes and serialized AI history clearing against in-flight commits.
- Preserved legacy verified/disabled Auth states and corrected the legacy connection-request export path.

### Upgrade and deployment notes

- Configure a Supabase environment before running v2. The app does not continue using Firebase; historical user/data import is optional and requires the reviewed tooling.
- On November 1, the linked backend's migration history matched all 13 current migrations; the `noted-ai`, `note-sharing`, and `account` handlers were deployed and checked against this candidate. Authenticated end-to-end acceptance remains outstanding.
- Gmail Auth SMTP delivery/confirmation, the separate Resend sender, and physical-device acceptance remain open. See [release readiness](README.md#release-readiness) before public rollout.
- Android version is `2.0.0` (build `3`). The APK uses the configured Noted upload certificate. The 1.0.0 APK used a different debug certificate and cannot be upgraded in place; preserve local notes/drafts before changing installations.
- Local verification covers 99 backend tests, 150 Flutter tests, zero analysis issues, five Deno entry points, and a signed release APK. This is not a claim that the remaining live/device checks passed.

### Repository presentation

- Rebuilt the root README with light/dark vector banners, six paired app previews, architecture, quick start, verification, and release notes.
- Added backend/documentation landing pages and refreshed the migration and historical Firebase READMEs.
- Removed the fully merged feature branches after checking ancestry, worktrees, and stashes.

## [1.0.0](https://github.com/deserveto/noted/releases/tag/v1.0.0) — 2026-06-15

Previous published release. See its GitHub release page for the original notes and assets.
