# Changelog

## Unreleased

## 2.1.0 beta, build 15 (2027-01-02)

- New first screens: one welcome screen instead of a three-page tour, and sign-in, sign-up and code pages that look like coloured note paper. Sign-up asks for your password once, a complete email code submits by itself, and the main button stays above the keyboard.
- The tabs are now a larger capsule that floats over the page. The open tab unfolds to show its name.
- Noted AI has a companion, drawn in one line like the logo. It reads along while you wait. The screen starts near your thumb with six first steps.
- Noted AI takes the initiative. Its companion points out one thing worth doing, such as a late task or a note with open items, and every answer suggests what to ask next. Nothing is sent or created until you tap.
- The button below an answer fits the answer: turn action items into tasks in a room, share a status update, or add a summary to its note, with Undo. Copy is beside it, and the rest is in one menu. Answers are plain text now, without a box around them.
- Asking is one slim field. Tap + to choose the notes it should read, in one sheet with a search. Chosen notes show in the field, each with a cross.
- Note cards show what is inside: the first photo, a checklist, or the wave of a voice memo. Hold a card to add it to favorites, move it or delete it.
- An open note keeps its colour, with the title first. Finished checklist items are crossed out.
- Home puts everything that waits for you in one list: tasks, notes people sent you, and requests to connect. The week is easier to read, and a day opens the calendar.
- Notes starts with your notes. Sorting, the list view, finding by date and Recently deleted are in one menu, and filters are inside the search field.
- A note someone sent you is one line with Review. Accept and Decline are on its preview.
- Teams shows how far each organization is and how many tasks are late. Notes you write together are cards. Invite people from the People list or right inside Share.
- A room shows its tasks with due dates and people, and its notes as cards.
- Settings is a short overview. Each group opens on its own page, and search looks through all of them.
- Lists lie open on the page instead of in boxes, every page starts with a large title, and questions before deleting appear near your thumb.
- A new note hidden by a search or by an Edited date filter now shows up correctly after Show note.
- The line you are writing stays above the keyboard.
- Much less data: a save or a refresh now downloads only the notes that changed instead of your whole library. Typing in a shared note no longer reconnects with every key, and switching tabs, searching and typing do far less work.
- A voice memo or drawing that could not upload keeps its Retry while you write, and Noted asks before you leave without it.
- A task that could not be saved keeps everything you typed, and leaving the form asks first. Creating a task in a room says so.
- Tapping twice quickly no longer adds an AI answer twice, saves it twice or opens two pages.
- Deleting a note says so only when it happened, and a note someone shared with you no longer offers it.
- Exported notes keep their links. A restored room note is back in its list right away.
- After switching accounts, nothing the last person typed is left.
- Fixed buttons and labels that did not fit small phones, very large text or a phone on its side.
- Noted AI from the Notes tab starts from a search. Choose notes inside Noted AI for everything else. Activity is behind the bell on Home and Teams.
- Teams opens on your organizations. Create one or enter an invitation code right there, without an extra list page.
- Finish a task where you see it: on Home, on Teams, in a room and in its task list. A pen stroke crosses it out, and Undo brings it back. Every list updates at once.
- A room has New task and New note on its own page, and a task names its room and takes you there.
- Home shows your tasks even before you have written a note.
- A note opens out of its card and returns to it when you close it. Reduce motion turns this off.
- Every screen is quieter: one title per page, far fewer descriptions, icons and boxes, and the same buttons, rows, menus and sheets everywhere.
- Your profile, workspaces and settings are now one page. Tap your picture on Home. The Profile tab and its writing statistics are gone.
- The + button is black. Black marks the main action; green means done, on or live.
- Every sheet has a title and a close button, and messages no longer hide behind an open sheet.
- Archiving a task happens right away with Undo. Transferring ownership has a red button, because only the new owner can reverse it.
- Error messages are easier to read in dark mode.
- Photos in a note: a picked photo shows right away while it uploads, and you can keep writing. Hold a photo to drag it, with a line that shows where it will land, or tap it for Move up and Move down.
- Text no longer jumps when a photo loads. Photos added from this version on keep their exact space; older ones keep a close estimate.
- A photo that could not upload stays in the note with Retry, and Noted asks before you leave without it. Viewing a photo fills the screen and has a close button.
- Notes stays fast with a large library: only the cards near the screen are built, and the regular refresh no longer redraws notes that did not change.
- Organization, room and member pages keep their content on screen while they refresh.
- A voice recording or drawing is no longer lost by swiping the sheet down or pressing Back; Noted asks first.
- Deleting your own note happens right away with Undo. Deleting a shared note asks first, because it disappears for everyone in it.
- Delete account, Delete workspace, Clear AI history and Reset settings have red buttons.
- Opening a Noted AI answer with Reduce motion on no longer fails.
- New Noted logo: an "n" written in one line. Inside the app it follows the light or dark theme. The app icon now fits every Android icon shape, supports themed icons, and has a matching launch screen.

Backend: no changes.

## 2.0.11 beta, build 14 (2026-12-31)

- **Changed:** An organization now opens on its total task progress and its rooms, so you reach a room in one tap. Channel names appear only when you can see two or more channels.
- **Added:** Create a room from the organization page in one step. You no longer need to make a channel first.
- **Added:** A room's page shows its next tasks and latest notes below its task progress.
- **Changed:** If you manage channels, you now find them under Administration on the organization page.
- **Changed:** Activity and invitations leave out the channel name when the organization has only one channel.
- **Fixed:** Organizations, rooms, channels, workspaces and members are listed from A to Z, and tasks start with the earliest due date. They were in reverse order.
- **Fixed:** New checklist items go to the bottom of the list.

Backend: migration `20270101000001`.

## 2.0.10 beta, build 13 (2026-12-31)

- **Fixed:** Editing a note offline or on a weak connection no longer repeats or loses text when it syncs. This includes text you type during an upload and edits someone else makes at the same time.
- **Fixed:** Password reset links open the new password form again. It stays open until you save a new password or keep your current one. Links that no longer work now say why.
- **Added:** Undo after removing, replacing or moving an image in a note, without losing what you typed since. Undo is also at the top of the editor.
- **Added:** Invite people to an organization, channel or room directly in Noted or by email, and share the invitation code yourself. They can accept from Activity without typing the code.
- **Added:** Organizations and rooms show task progress, with overdue tasks and a breakdown by room. The totals count the rooms you can open.
- **Changed:** Searching room notes also finds words inside the notes. Before, it only checked titles and categories.
- **Fixed:** Filtering channel progress by status no longer changes the completion percentage. Room task cards show checklist progress, and Undo puts a removed checklist item back where it was.
- **Changed:** One person can be invited to several channels and rooms at once. Owners and admins see those invitations on the Members page.
- **Fixed:** Transferring an organization keeps assigned tasks and pending invitations. Pending Admin invitations from the previous owner are cancelled, because only the owner can offer that role.
- **Changed:** Organization emails have their own switch in Settings and say where to find the item in Noted. If you turned off emails for live notes, organization emails stay off too.
- **Fixed:** Unsaved room note drafts can be restored after the app closes, without repeating text or replacing changes from other people.
- **Fixed:** Inviting someone by email who already uses Noted sends them a connection request. Emails no longer link to a website that is not ready yet.

Backend: migrations `20261231000001` to `20261231000023`, and the `organization-invitations`, `connections` and `scheduled-maintenance` Edge Functions.

## 2.0.9 beta, build 12 (2026-12-14)

- **Fixed:** Notes now tell you whether a change is saved, waiting to sync, or needs attention. Pending changes can be retried, saved as a copy, or discarded from the editor or the sync banner.
- **Fixed:** Signing out or losing your session no longer closes an open note with an unsaved conflict. App lock keeps its short grace only for brief interruptions; after a real backgrounding it asks you to unlock again.
- **Changed:** Home has one continue card, one recent list, your tasks and activity. Notes has one Filters sheet, global search, a trash count, and a Show new note action when a new note is hidden by filters.
- **Changed:** The editor has a persistent action bar with formatting, heading, quote, link and AI controls, one-line metadata, and side-by-side conflict review with Keep mine, Use latest and Merge.
- **Added:** Teams brings organizations, people, your tasks and activity together. Task creators can assign themselves and restore their own archived tasks; members can restore their own archived room notes.
- **Fixed:** Shared note links explain the share when you are signed out and survive signing in or switching accounts. Blank notes refuse Share with a reason, member links are named honestly, and email invites remain the external path.
- **Changed:** Noted AI keeps one conversation, uses one prompt catalog, shows the exact scope, and keeps your prompt with Retry and Edit after Stop. Turning chat history off stops new saves.
- **Fixed:** Tapping an inline image offers View, Replace and Remove, and removing it also cleans up the attachment. Private room media links now last five minutes instead of an hour.
- **Changed:** The calendar's Created or Edited choice now drives the Notes date filter, navigation labels stay visible at large text sizes, and update prompts offer Skip this build.

## 2.0.8 beta, build 11 (2026-12-13)

- **Fixed:** Noted now opens in the theme you last used instead of flashing light mode before switching to dark. On Android 12 and later the launch screen matches your choice.
- **Changed:** Redesigned Noted AI for work, with a simpler header and quick actions for summaries, action items, decisions, risks and open questions, status updates and related notes. Study decks and flashcards have been removed.
- **Changed:** Text, buttons and spacing are more consistent across the app. Headings use DM Sans' real weights, text fields have clearer outlines, and the status and navigation bars follow the app theme.
- **Changed:** The editor's formatting toolbar fits small phones and adds Undo and Redo. View-only collaborators see "View only", and new notes show "Draft" until saved.
- **Added:** Removing an attachment or checklist item, and applying a Noted AI edit, can be undone. A banner shows when edits are saved on this device and waiting to sync.
- **Added:** Organizations: tappable breadcrumbs, a full-screen task editor, members can leave an organization, and room managers can view and restore archived tasks.
- **Fixed:** Error messages explain what went wrong in plain language instead of showing technical details.
- **Changed:** Settings groups Theme under Appearance, Recently deleted is reachable from Notes, and onboarding examples and sample content now reflect work use.

Backend: migration `20261213000001`.

## 2.0.7 beta, build 10 (2026-12-12)

- **Added:** Added organization workspaces with channels, rooms, scoped roles, and ownership transfer.
- **Added:** Added organization email invitations and invite link previews showing the workspace, scope, inviter, and role before you accept or decline.
- **Added:** Added shared room notes, private room attachments, room tasks with checklists, channel progress tracking, and organization activity notifications.
- **Changed:** Protected unsaved room note drafts across sync interruptions and app restarts while keeping organization data separate from personal notes.
- **Fixed:** Improved chip contrast, dropdown controls, and narrow-screen text scaling across organization screens.

## 2.0.6 beta, build 9 (2026-12-11)

- **Added:** Require a 6-digit email verification code when creating a new Noted account.
- **Added:** Add a confirm password field during sign-up and a show/hide password toggle on sign-in and sign-up.
- **Fixed:** Allow accounts with an unconfirmed email to jump directly from sign-in to 6-digit code verification.

## 2.0.5 beta, build 8 (2026-12-09)

- **Fixed:** Keep competing attachment edits available for review when two people edit a shared note.
- **Fixed:** Keep revoked notes out of the offline Library while preserving drafts, and keep the original Trash date when a delete retries.
- **Fixed:** Recover completed note copies when a database reply is interrupted, and clean up attachments left by failed copies.
- **Fixed:** Keep private media and open study decks scoped to the signed-in account.
- **Changed:** Improve how Noted AI finds notes in the selected scope and handles chat history and cancellation across account changes.
- **Fixed:** Accept study deck titles with emoji within the character limit and apply edits to the same deck in order.
- **Added:** Pause or resume the welcome tour animations at any time.
- **Fixed:** Keep Connections available when live updates temporarily fail.

## 2.0.4 beta, build 7 (2026-12-08)

- **Fixed:** Shared note previews no longer ask signed-in users to sign in again or reload after a brief interruption, such as tapping a picture-in-picture window.
- **Fixed:** The recording timer in the welcome tour stays on one line.

## 2.0.3 beta, build 6 (2026-12-08)

- **Changed:** Swipe through the new welcome tour to see how to capture notes, find content, and collaborate in real time.
- **Changed:** The welcome tour shows still examples when Reduce motion is enabled.
- **Changed:** DM Sans now appears throughout Noted, including headings and quotes.

## 2.0.2 beta, build 5 (2026-11-06)

- **Changed:** Explore sample notes, personal workspaces, and a cited Ask Noted answer on the welcome screen.
- **Changed:** The note library takes up less space above your notes, and Profile has shortcuts to editing your profile, workspaces, saved decks, and Settings.
- **Fixed:** Improved contrast for note details, favorite stars, errors, and controls. Improved large-text layouts, screen reader labels, and tap targets.
- **Fixed:** HTML exports preserve continuous numbered lists and label checklist items.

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
- Gmail Auth SMTP delivery/confirmation, the separate Resend sender, and physical-device acceptance remain open. See the [setup guide](docs/SUPABASE_SETUP_AND_CUTOVER.md) before public rollout.
- Android version is `2.0.0` (build `3`). The APK uses the configured Noted upload certificate. The 1.0.0 APK used a different debug certificate and cannot be upgraded in place; preserve local notes/drafts before changing installations.
- Local verification covers 99 backend tests, 150 Flutter tests, zero analysis issues, five Deno entry points, and a signed release APK. This is not a claim that the remaining live/device checks passed.

### Repository presentation

- Rebuilt the root README with light/dark vector banners, six paired app previews, architecture, quick start, verification, and release notes.
- Added backend/documentation landing pages and refreshed the migration and historical Firebase READMEs.
- Removed the fully merged feature branches after checking ancestry, worktrees, and stashes.

## [1.0.0](https://github.com/deserveto/noted/releases/tag/v1.0.0) — 2026-06-15

Previous published release. See its GitHub release page for the original notes and assets.
