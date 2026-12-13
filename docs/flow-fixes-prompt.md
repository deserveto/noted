# Noted flow reconstruction: implementation prompt

Paste this entire file into a new agent session started in the worktree below. It is written as an instruction to the implementing agent, not as a summary.

## Workspace

- Worktree: `C:\Users\sangh\.local\share\opencode\worktree\9a0bb2\fix\flow-reconstruction`
- Branch: `fix/flow-reconstruction`
- Base: `1a7aba3` (beta 2.0.8, build 11)
- Do not edit the main checkout at `C:\dev\noted`.
- Do not push, open a pull request, publish an APK, deploy a migration, or touch signing unless the user asks in the session.
- Commit in small batches on the branch. Leave every batch reviewable.

If the worktree does not exist:

```powershell
Set-Location C:\dev\noted
git fetch origin
git worktree add C:\Users\sangh\.local\share\opencode\worktree\9a0bb2\fix\flow-reconstruction -b fix/flow-reconstruction origin/main
```

## Read first

1. `docs/noted-flow-reconstruction.html` is the before-and-after specification. It is copied into this worktree.
2. `AGENTS.md`, `DESIGN.md`, `README.md`, and `docs/agent-workflow.md`.
3. The current code for each fix area. Do not assume the audit is still accurate. Verify against the tree.
4. `qa-reports/2026-12-13-ui-ux-audit/AUDIT.md` only as background. It is from an older build and several items are already fixed.

The HTML is the design intent. The code is the truth. When they disagree, stop and record the disagreement in the QA report before changing behavior.

## Mission

Implement all 24 fixes in the reconstruction, in phase order, using an implement, review, fix loop. Reach a robust state, not a first draft. Finish with emulator screenshots that show the changed screens.

The core loop is:

```text
preflight
for each batch in phase order:
  plan the smallest complete change
  implement code, tests, and copy
  self-review the diff
  run independent reviews in parallel
  fix every P0 and P1 finding
  re-run tests and analyze
  repeat review until two consecutive rounds are clean
  commit the batch
  run the changed flow on the emulator
  capture screenshots
  update the QA report
stop only when the final gate passes
```

## Non-negotiables

- Preserve the one-tap capture, 650 ms autosave, save-before-back guard, undo, private media, per-account offline cache, and the existing design tokens.
- No data loss. No silent destructive action. No dead control. No raw exception text in the UI.
- Every new state has empty, loading, error, and offline behavior where the flow can reach them.
- Keep 44 px targets, reduced-motion handling, semantic labels, and light and dark parity.
- No new heavyweight dependency without a written reason and a size or maintenance check.
- No production backend calls, no real email sends, no real user data in tests or screenshots.
- Do not implement features that the reconstruction says to remove. Removing a claim is a valid fix.
- Do not rename unrelated files. Do not reformat whole files. Keep diffs reviewable.
- If a fix needs a schema change, add a versioned migration and a test. Do not run it against a deployed project.

## Product decisions

Use these defaults so the loop does not stall. Log each one in the QA report.

- Push notifications: defer. Fix the in-app inbox, unread state, and email queue. Mark push as a follow-up, not a hidden gap.
- Study decks: remove the README and export claims. Do not rebuild the feature.
- Analytics: remove the unused `analytics` field and its claims, or add a real opt-in row only if telemetry already exists. Prefer removal.
- Camera: remove the acceptance-doc claim. Do not add camera capture in this scope.
- Guest mode: skip a full guest account. Fix the first-run copy, Skip behavior, OTP, and existing-email paths.
- Room and channel deletion: prefer archive-only if a cascade or purge is risky. Remove a Delete action that cannot work. Never promise "remove the content" without a path.
- External note links: rename "Copy invite link" to "Copy member link" if it remains members-only. Keep email as the external path.
- Minimum supported build: implement the client prompt and the server field, but do not force a lockout until offline data safety is proven. A blocking prompt with an explicit safe exit is enough for this pass.
- Tablet two-pane: implement a simple list and editor split at 840 px or wider if it does not destabilize the phone layout. Otherwise record it as deferred with a screenshot of the current behavior.

## Definition of robust

A batch is robust only when all of these are true:

1. `flutter analyze` reports 0 issues.
2. `flutter test` passes, including new tests for the changed behavior.
3. `Set-Location tools/migration; npm test` passes when the batch touches Supabase, RLS, Edge Functions, or migrations.
4. No P0 or P1 finding remains from the latest independent review.
5. Two consecutive review rounds have no new P0, P1, or P2 finding in the changed area.
6. Every changed control is reachable and has real behavior. No silent no-op.
7. The changed screens hold at 360 px, 390 px, 2x text, light, dark, and reduced motion.
8. The changed flow has an emulator screenshot or a recorded reason why it cannot be captured.
9. The QA report names the fix ID, commit, tests, screenshots, review rounds, and residual risk.
10. The final gate below passes.

If three review rounds still produce the same P0 or P1, stop and report the blocker. Do not self-certify around it.

## Review panel

Use the available subagent tool. Reviewers are read-only. Give each one the diff, the fix IDs, and the acceptance criteria. Ask for findings with severity and file:line. They must not edit.

Run at least these three roles in parallel after each batch:

- Data and code safety. Correctness, error paths, offline queue, sign-out, conflicts, RLS, migrations, destructive actions, privacy.
- UX and flow. Compare with `docs/noted-flow-reconstruction.html`. Check tap counts, empty, loading, error, copy, dead controls, and whether the loop actually finishes.
- Accessibility and responsive. 360 and 390 widths, 2x text, light and dark, semantics, keyboard, reduced motion, 44 px targets, contrast.

Add a backend reviewer when the batch touches SQL, RLS, Edge Functions, email, or migrations.

After fixes, run a verification round with the same roles. The loop ends when the stop condition in "Definition of robust" is met.

If the subagent tool is unavailable, run the same three reviews as separate passes and say so in the report. Do not skip them.

## Backlog

The HTML has the full before and after. This is the acceptance checklist.

### Phase 1: truth and safety

1. Save state and pending queue.
   Acceptance: status shows Saved only after server acknowledgment, Waiting to sync while queued, Needs attention when rejected. Tapping opens Retry, Save as copy, Discard. Media notes get the same recovery path. No infinite retry.
   Likely files: `lib/repositories/note_repository.dart`, `lib/services/offline_note_store.dart`, `lib/views/add_edit_note_page.dart`, `lib/widgets/sync_status_banner.dart`.

2. Sign-out scope.
   Acceptance: a choice between Keep a local copy and Remove downloaded notes. Room drafts clear only after auth sign-out succeeds. Failure keeps them. Privacy has Remove downloaded data. Copy states what stays and what leaves.
   Likely files: `lib/repositories/auth_repository.dart`, `lib/views/settings_page.dart`, `lib/services/offline_note_store.dart`, `lib/services/room_draft_store.dart`.

3. App lock.
   Acceptance: one authentication prompt on enable. Lock screen offers device PIN and Sign out. Reset settings requires authentication. A grace period avoids locking on a gallery pick or notification shade.
   Likely files: `lib/services/app_lock_gate.dart`, `lib/views/settings_page.dart`, `lib/services/account_services.dart`.

4. AI history.
   Acceptance: turning history off stops new saves and keeps existing chats. A separate confirmed action clears them. Per-chat delete exists. Inline chats are labeled and scoped. The composer shows when chats are not saved.
   Likely files: `lib/views/settings_page.dart`, `lib/views/ai_page.dart`, `lib/viewmodels/ai_conversation_viewmodel.dart`, `lib/repositories/ai_repository.dart`.

### Phase 2: close the loops

5. Invitations and notifications.
   Acceptance: tokenized email invite with Pending, Accepted, Expired. Existing accounts create a connection request. Copy accepted links to the owner's source note. Email sends only unread activity. Mark all read. In-app inbox is complete. Push is documented as deferred.
   Likely files: `supabase/functions/connections/handler.ts`, `supabase/functions/note-sharing/handler.ts`, `supabase/functions/scheduled-maintenance/handler.ts`, migrations for `user_invitations` and the email queue, `lib/widgets/activity_sheet.dart`, `lib/repositories/connection_repository.dart`.

6. Link entry.
   Acceptance: signed-out note link shows "A note was shared with you" with Sign in and Create account. Offline, revoked, and not-a-member have distinct states. `/auth-callback` has a route. Org invites work with the app link or a redirect. A wrong account can switch without losing the token.
   Likely files: `lib/app.dart`, `lib/views/note_link_page.dart`, `lib/views/organization_invitation_page.dart`, `android/app/src/main/AndroidManifest.xml`, `supabase/functions/organization-invitations/handler.ts`.

7. Blank share and member links.
   Acceptance: Share on a blank note saves it first or shows a clear disabled reason. "Copy member link" is named honestly. Email invite is visible as the external path. No silent no-op.
   Likely files: `lib/views/add_edit_note_page.dart`, `lib/widgets/note_share_sheet.dart`.

20. AI workflow.
   Acceptance: one AI tab is the conversation. Ask from Notes or the editor prefills query and scope and appends or asks before starting a new chat. One prompt catalog. Scope chip shows the exact scope. Zero matches searches all or disables with an explanation. Answers stream. Stop keeps the prompt with Retry and Edit. Sources footer is honest. No deck claim.
   Likely files: `lib/views/ai_page.dart`, `lib/views/notes_page.dart`, `lib/views/add_edit_note_page.dart`, `lib/viewmodels/ai_conversation_viewmodel.dart`, `lib/repositories/ai_repository.dart`, `supabase/functions/noted-ai/handler.ts`.

### Phase 3: simplify the personal flow

8. Home.
   Acceptance: one continue card, one recent list, my tasks, activity. No duplicate chips or global counts. Every jump from Home resets all filters. The FAB stays.
   Likely files: `lib/views/home_page.dart`, `lib/views/main_shell.dart`, `lib/viewmodels/note_viewmodel.dart`.

9. Filters and search.
   Acceptance: global search. One Filters sheet with removable active chips. Clear filters does not clear the query. A new note that a filter would hide offers Show new note. Empty results name the hiding filter.
   Likely files: `lib/views/notes_page.dart`, `lib/viewmodels/note_viewmodel.dart`, `lib/utils/note_navigation.dart`, `lib/widgets/workspace_filter_bar.dart`.

10. Trash.
    Acceptance: Recently deleted in the Notes header overflow with a count. Days remaining. Bulk empty. Search and filter. Delete copy says Moved to trash. The 30-day statement stays.
    Likely files: `lib/views/notes_page.dart`, `lib/services/recently_deleted_page.dart`, `lib/views/add_edit_note_page.dart`.

11. Workspaces.
    Acceptance: editor chip shows the current name. Cards show a badge. Move to workspace from the card menu. Workspaces page has counts and tap-through. Default opens filtered Notes. Duplicate names and Default are rejected. The filter sheet filters only, with Manage workspaces. Organizations leave the filter sheet.
    Likely files: `lib/views/workspaces_page.dart`, `lib/views/add_edit_note_page.dart`, `lib/widgets/workspace_filter_bar.dart`, `lib/viewmodels/note_viewmodel.dart`, `lib/repositories/workspace_repository.dart`, `lib/widgets/note_card.dart`.

12. Categories, colors, favorites.
    Acceptance: the category and color sheet stays open until Done. Rename, delete, merge. Normalize trim and case. Reserve All. Favorite is optimistic with revert on failure. Long-press card menu works.
    Likely files: `lib/views/add_edit_note_page.dart`, `lib/viewmodels/note_viewmodel.dart`, `lib/widgets/note_card.dart`, `lib/widgets/category_chips.dart`.

13. Calendar.
    Acceptance: Created or Edited toggle, visibly labeled. Date filter in Notes. Calendar reachable from Notes. No phantom fifth row.
    Likely files: `lib/widgets/calendar_sheet.dart`, `lib/views/home_page.dart`, `lib/views/notes_page.dart`.

14. Editor and conflict review.
    Acceptance: persistent attach, format, checklist, AI bar. Heading and quote controls. Link in a sheet. Metadata collapses to one line. View-only banner and hidden AI. Upload no longer traps Back. Conflict review is a side-by-side diff with Keep mine, Use latest, and Merge non-overlapping changes.
    Likely files: `lib/views/add_edit_note_page.dart`, `lib/widgets/rich_formatting_toolbar.dart`, `lib/utils/document_codec.dart`, `lib/utils/note_draft_reconciliation.dart`.

15. Media.
    Acceptance: remove the camera claim or add camera. Tap an inline image to View, Remove, Replace. Upload has progress, cancel, timeout, and survives leaving with a draft. Pending media is stored and retried. Voice memos have a cap and compression. Mic denial has an Open settings path. Room media URLs do not expire mid-play.
    Likely files: `lib/widgets/note_attachments.dart`, `lib/services/attachment_service.dart`, `lib/services/media_url_resolver.dart`, `lib/views/add_edit_note_page.dart`, `supabase/functions/organization-media/handler.ts`.

16. Back behavior.
    Acceptance: Back on a non-Home tab returns Home. Double Back exits with a short toast. Editor back label is contextual.
    Likely files: `lib/views/main_shell.dart`, `lib/views/add_edit_note_page.dart`, `lib/app.dart`.

### Phase 4: teams

17. Teams tab and creation.
    Acceptance: Teams tab with Organizations first, then People, My tasks, Activity. One New sheet with org, channel, room pickers. About 4 to 5 taps. New room opens.
    Likely files: `lib/views/main_shell.dart`, `lib/views/connections_page.dart`, `lib/views/organization_workspaces_page.dart`, `lib/views/organization_hierarchy_page.dart`.

18. Task inbox and assignment.
    Acceptance: My tasks across teams, with assigned, created, due, overdue. Creators self-assign. Managers assign others. Disabled controls show the reason before the tap. Creators see and restore their own archived tasks.
    Likely files: `lib/views/room_tasks_page.dart`, `lib/views/organization_task_page.dart`, `lib/views/organization_task_editor.dart`, `lib/repositories/organization_task_repository.dart`, migrations and RPCs.

19. Refresh and lifecycle.
    Acceptance: room notes keep data, scroll, and search focus during refresh. Archived notes have a restore list. Room and channel deletion is archive-only or actually works after typed confirmation. Archived organizations stay visible read-only to members with Leave. A task linked to an archived note shows Restore or Relink.
    Likely files: `lib/views/room_notes_page.dart`, `lib/views/organization_hierarchy_page.dart`, `lib/views/organization_members_page.dart`, `lib/views/organization_task_page.dart`, `lib/repositories/room_note_repository.dart`, migrations and RLS tests.

### Phase 5: scale

21. Performance.
    Acceptance: lazy library list. No per-card 15 second timer when it is not needed. Cached plain text and previews. Tabs build on demand. Profile stats on demand. Search debounced and cached, with an isolate for large libraries if needed. Organization queries in parallel. Room refresh keeps data. AI streams. Export has progress. Upload runs in the background with cancel and timeout.
    Likely files: `lib/widgets/note_card.dart`, `lib/views/notes_page.dart`, `lib/views/main_shell.dart`, `lib/views/profile_page.dart`, `lib/viewmodels/note_viewmodel.dart`, `lib/views/organization_hierarchy_page.dart`, `lib/repositories/library_sync.dart`.

### Phase 6: polish and truth

22. Settings and profile.
    Acceptance: six subpages: Account, Appearance, Writing, Notifications, Privacy and data, About. Search matches descriptions and actions. Account actions at the top. Analytics is real or removed. Change email exists. Stats are labeled correctly and use the right denominator. Avatar uploads on Save.
    Likely files: `lib/views/settings_page.dart`, `lib/views/profile_page.dart`, `lib/repositories/auth_repository.dart`, `lib/models/settings_model.dart`, `lib/services/account_services.dart`.

23. Updates.
    Acceptance: update center with download progress and a post-install state. Later and Skip this build are explicit. Minimum supported build field and prompt. Rows only when the channel is enabled. One CTA, one set of notes.
    Likely files: `lib/views/updates_page.dart`, `lib/widgets/update_dialog.dart`, `lib/viewmodels/update_viewmodel.dart`, `lib/services/update_coordinator.dart`, `supabase/functions/app-updates/handler.ts`, `lib/models/app_release.dart`.

24. Claims, docs, large screens.
    Acceptance: README and DESIGN match the code. No deck, heading, analytics, or camera claims unless implemented. Version and function count correct. Nav spans the screen, content stays at 700 px. Two-pane Notes at tablet width if feasible. Editor holds at 2x text. Settings group headers have semantics.
    Likely files: `README.md`, `DESIGN.md`, `lib/views/main_shell.dart`, `lib/views/add_edit_note_page.dart`, `lib/views/settings_page.dart`.

## Preflight

Run before the first edit and record the result:

```powershell
git status --short
flutter --version
flutter pub get
flutter analyze
flutter test
Set-Location tools/migration
npm ci
npm test
Set-Location ../..
```

If the baseline is not green, record the exact failures. Do not hide them behind new work. If `.env.supabase.json` is missing, copy the ignored file from `C:\dev\noted\.env.supabase.json` for local runs only. Never print it, commit it, or put it in a screenshot.

Check the emulator early:

```powershell
flutter emulators
flutter devices
```

## Verification after each batch

```powershell
flutter analyze
flutter test
```

Run the backend suite when the batch touches Supabase, RLS, Edge Functions, migrations, email, or AI server behavior:

```powershell
Set-Location tools/migration
npm test
Set-Location ../..
```

Run the release build at the final gate, and after any Android manifest, dependency, signing, or plugin change:

```powershell
flutter build apk --release --dart-define-from-file=.env.supabase.json
```

Do not claim a pass without the command output. Paste the real result into the QA report.

## Emulator and screenshots

Use a dedicated test account and test data. Do not use a personal account or production content.

```powershell
flutter emulators
flutter emulators --launch Pixel_6_API_33
flutter devices
flutter run -d emulator-5554 --dart-define-from-file=.env.supabase.json
```

If `Pixel_6_API_33` is not the AVD name on this machine, use the available Pixel or API 33 emulator listed by `flutter emulators` and substitute its id. Do not skip the emulator step.

If the emulator has no fingerprint enrolled, test app lock manually or record the limitation. For offline screenshots, use airplane mode after the note and media exist. For light and dark, toggle the app theme.

Seed enough data for honest screenshots: at least 5 notes with two categories, one favorite, one live note, one personal workspace, one organization, one channel, one room, and three tasks. Use neutral test content, not real names or emails.

Capture after screenshots. The HTML holds the before state; the emulator holds the after state. If a before-and-after pair is needed, run the baseline build from `main` in a second emulator and capture it, or use the existing goldens and the HTML. Do not fake a before screenshot.

Capture with `adb` so binary output is reliable:

```powershell
New-Item -ItemType Directory -Force qa-reports\2026-12-13-flow-fixes\screens | Out-Null
adb shell screencap -p /sdcard/01-home-light.png
adb pull /sdcard/01-home-light.png qa-reports\2026-12-13-flow-fixes\screens\01-home-light.png
adb shell rm /sdcard/01-home-light.png
```

Required screenshots, light and dark where the screen supports both:

1. Home with one continue card, one recent list, my tasks.
2. Notes with active filter chips and a clear filters action.
3. Editor at rest with the persistent action bar.
4. Editor after an offline edit with Waiting to sync and the Pending changes sheet.
5. Teams with Organizations first and My tasks.
6. Share sheet with one primary action.
7. Settings with six subpages.
8. Update center with progress or the post-install state.
9. AI with a streamed answer and a visible scope chip.
10. 360 px Home and 360 px Editor, if the emulator can change width.
11. The specific screen for each fix that is visual and not covered above.

Save a screenshot index at `qa-reports/2026-12-13-flow-fixes/SCREENSHOTS.md` with path, screen, theme, width, and what changed. Do not commit large PNGs unless the user asks. Leave them in the worktree and report the absolute folder path.

## QA report

Create `qa-reports/2026-12-13-flow-fixes/REPORT.md` and update it after each batch:

```text
Fix ID:
Commit:
Files:
What changed:
Tests:
Review rounds:
  Round 1: P0/P1/P2, fixed
  Round 2: ...
Screenshots:
Residual risk:
Deferred:
```

End the report with:

- A fix ID to commit map.
- The exact commands and results.
- The review rounds and the final stop condition.
- The screenshot folder path.
- What is deferred, with the reason.
- What still needs a device, a real backend, or a product decision.

## Final gate

Do not close the session until all of these are true:

- All 24 fix IDs are implemented, removed as a claim, or explicitly deferred with a reason.
- `flutter analyze` is clean.
- `flutter test` passes.
- Backend tests pass for every backend change.
- The release APK builds, or the reason it cannot build is recorded.
- The three reviews have no open P0 or P1.
- Two consecutive review rounds are clean.
- The emulator screenshots exist and are reviewed by you.
- The QA report is complete.
- `git status` shows only intentional changes.
- No secrets, real user data, or generated binaries are staged by accident.

## Final answer to the user

Report in this order:

1. Branch and worktree path.
2. Commit list with fix IDs.
3. Tests and build results, with real command output summaries.
4. Screenshot folder and the index.
5. What was deferred and why.
6. Residual risks.
7. Anything the user must decide.

No release, no push, no deploy. Stop after the report unless the user asks for the next step.
