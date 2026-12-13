# Noted flow reconstruction: QA report

Worktree: `C:\Users\sangh\.local\share\opencode\worktree\9a0bb2\fix\flow-reconstruction`
Branch: `fix/flow-reconstruction`
Base: `1a7aba3` (beta 2.0.8, build 11)
Started: 2026-12-13
Final code commit: `70512d6` (test stabilization on top of feature code `421c3c5`)

## Preflight (before the first edit)

| Check | Result |
|---|---|
| `git status --short` | Clean (only the spec commit `a0d4e60` on top of the base) |
| `flutter --version` | Flutter 3.41.6, Dart 3.11.4 |
| `flutter pub get` | Passed |
| `flutter analyze` | No issues found (307 s first run) |
| `flutter test` | 380 passed, 1 failed: `library_refresh_sync_test.dart` "multi-page burst (>1000 notes) coalesces without dropping pages" (`Bad state: No element`, `test/library_refresh_sync_test.dart:811`). Re-run still failed at preflight; stabilized in `70512d6`, so the final suite is green. |
| `Set-Location tools/migration; npm ci; npm test` | 169 passed, 0 failed |
| Emulator | `emulator-5554` (Android 13 / API 33) already running |

The only `.env.supabase.json` used for local runs is the ignored copy from `C:\dev\noted`; it is not printed or committed.

## Product decisions taken

| Decision | Choice | Why |
|---|---|---|
| Push notifications | Deferred | No push provider is configured. The in-app inbox, unread state and email queue are fixed instead. |
| Study decks | Claims removed from README | No deck UI remains in `lib/`; DESIGN marks education framing out of scope. |
| Analytics | README corrected to "off by default"; stored field still honored | No Settings toggle; a real opt-in is a product decision. |
| Camera | Claim removed from README | No camera capture was added in this scope. |
| Guest mode | Not added | First-run copy, Skip, OTP and existing-email paths were kept; a guest account needs a product decision. |
| Room/channel deletion | Left archive-first with the existing typed confirmation | A cascade purge is a backend product decision; the Delete action is hidden when content makes it impossible. |
| External note links | "Copy invite link" renamed "Copy member link"; "Invite by email" is the external path | The link is member-only. |
| Minimum supported build | Deferred | Needs a server field and a safe offline exit; a blocking lockout without that would risk drafts. |
| Tablet two-pane | Deferred | The shell is now full-width with a 700 px content column, but a persistent list/editor split needs route and deep-link changes. |
| Six settings subpages | Deferred | A structural split of a 1,100-line page; the safety items in Settings are fixed (privacy data, reset auth, AI history, sign out scope). |

## Fix log

### Fixes 1-4: truth and safety (commit `bd33f4a`, follow-ups in later batches)

| Fix | What changed | Tests |
|---|---|---|
| 1. Save state and pending queue | Per-note outbox state (`queued`/`rejected`), `Needs attention` in the editor, Retry / Save as copy / Discard sheet, parked rejected writes so auto replay cannot loop, per-note retry, tappable sync banner with a global pending-changes sheet | `test/pending_queue_test.dart`, `test/sync_status_banner_test.dart`, editor tests |
| 2. Sign-out scope | Sign out first, then clear room drafts; Keep a local copy vs Remove downloaded notes; Remove downloaded data in Privacy (including room drafts); failed sign-out keeps data and clears loading | `test/auth_session_race_test.dart` |
| 3. App lock | One prompt on enable, 30 s grace only when leaving an unlocked app, inline Sign out confirmation on the lock screen (no Navigator dependency), reset settings authenticates when lock is on, scrollable lock screen, hidden app excluded from focus | `test/app_lock_gate_test.dart` |
| 4. AI history | Turning history off keeps chats and stops new saves; per-chat delete; history visible while off; "Not saving" chip is a live region; the destructive clear stays separate and confirmed | `test/ai_conversation_viewmodel_test.dart`, AI flow tests |

### Fixes 5-7, 20: close the loops (commit `57ea8ae`)

| Fix | What changed | Tests |
|---|---|---|
| 5. Invitations and notifications | Existing-account email invites create a connection request instead of a dead email; activity email skips read rows (migration `20261213000002`); mark all read; copy-accepted notifications point at the owner's source note; note emails carry a native `noted://` link plus the web fallback. Tokenized email invitations, preview/accept pages and push remain deferred. | `supabase/tests/audit_email_cursor.test.mjs`, `supabase/tests/edge_functions.test.mjs`, `supabase/tests/audit_edge.test.mjs` |
| 6. Link entry | Signed-out note links explain the share; offline vs unavailable states; `/auth-callback` route; org invite and note link tokens survive sign-in/account switch | `test/note_link_page_test.dart` |
| 7. Blank share and member links | Blank note Share focuses the title with a clear reason; one primary action (Invite people), copy as secondary; "Copy member link" with member-only helper copy; Invite by email is visible | Share sheet tests (manual) |
| 20. AI workflow | Ask from Notes appends to the same AI conversation instead of remounting it; one prompt catalog in `lib/utils/ai_prompts.dart`; scope chip shows the workspace name; zero matches searches all; sources footer counts only visible cited notes; Stop keeps the prompt with Retry and Edit | `test/ai_flow_test.dart`, `test/inline_ai_popup_test.dart` |

### Fixes 8-16: simplify the personal flow (commit `e6c8cd5`)

| Fix | What changed | Tests |
|---|---|---|
| 8. Home | One continue card, one recent list, My tasks, Activity; duplicate recent chips and global counts removed; Home jumps reset filters and sort | `test/library_calendar_layout_test.dart` (updated) |
| 9. Filters and search | One Filters sheet (status, category, workspace, Manage workspaces), removable active chips, Clear filters keeps the query, empty state names the hiding filters, new-note "Show new note", Ask AI separate from the search field | library and workspace tests (updated) |
| 10. Trash | Recently deleted in the Notes header with a live count, days remaining, bulk Empty trash, search; Sort-sheet entry removed; delete copy says Moved to trash | note delete/restore tests |
| 11. Workspaces | Editor chip shows the current name, card badge, Move to workspace in the long-press menu, counts and tap-through, duplicate/Default validation, Organizations removed from the filter sheet | workspace tests (updated) |
| 12. Categories, colors, favorites | Category/color sheet stays open with Done, normalize trim/case, reserve All, rename/merge/delete categories, optimistic favorite with revert, long-press card menu | editor tests |
| 13. Calendar | Created/Edited toggle, Notes date filter and calendar entry, no phantom fifth week row | library/calendar tests |
| 14. Editor and conflict review | Persistent attach/format/checklist/AI bar, heading/quote/link controls, one-line metadata, view-only banner, hidden AI in view-only, side-by-side conflict sheet with Keep mine / Use latest / Merge, upload no longer traps Back without a choice | editor and image tests |
| 15. Media | Inline image View / Replace / Remove, voice memo cap and AAC compression, room media signed URLs last one hour, upload can be left with an explicit choice, pending media retry unchanged | image tests |
| 16. Back behavior | Non-Home tab Back returns Home, double Back exits with a toast, contextual editor back label | manual, main shell |

### Fixes 17-19, 21, 23, 24 (commit `e6c8cd5`)

| Fix | What changed | Tests |
|---|---|---|
| 17. Teams | Tab renamed Teams, Organizations and New organization first, People next, My tasks, Activity; reusable My tasks widget | manual |
| 18. Task inbox and assignment | Cross-team `my_organization_tasks()` RPC and My tasks, creators can self-assign, creators see and restore their own archived tasks | backend tests |
| 19. Refresh and lifecycle | Room notes keep data and search while refreshing; members get an archived room notes list with Restore; personal trash remains the restore list | manual/backend |
| 21. Performance | Tabs build on first visit; Home/Teams tasks load on demand; room refresh no longer replaces the list with a skeleton | manual |
| 23. Updates | Skip this build stored per account/channel/build; Later, post-install state and rows unchanged; download progress deferred (browser handoff, no in-app downloader) | update tests |
| 24. Claims and large screens | README/DESIGN claims corrected (no decks, analytics, camera, stale version/function count); nav spans the screen, content stays at 700 px; settings headers are semantic; tablet two-pane deferred | manual |

### Review fixes (commits `8e65066`, `421c3c5`)

| Area | What changed |
|---|---|
| Share and Teams | “Go to Teams” and “Invite by email” now push a real `Scaffold`/`ConnectionsPage` route with a back arrow instead of a bare tab body; duplicated “Teams” title removed from the app bar; the last live role can be removed and saved (“Remove access”). |
| Sign-out safety | A static editor-session count blocks the lock-screen sign-out while any note editor is open, so `popUntil` cannot discard an unsaved conflict; a new widget test covers the block. |
| Recently deleted | Retry invalidates the cached stream and starts a new subscription instead of rebuilding the same failed one. |
| Notes | One visible note count; Favorites/Live empty states defer to the named-filter state when a category, date or search is active; workspace tap-through clears the search too. |
| Navigation | Sign-out pops routes to the root; “Show new note” resolves the saved note by id after the editor returns; Home library jumps clear the search. |
| Review fixtures | Copy-notification fixture uses a non-null source note so the changed branch is real; deletion/restore test expects the new single-count heading; goldens regenerated. |
| Test stability (`70512d6`) | The 1,005-note burst test waits for the first stream emission after the HTTP idle check, making the default parallel suite deterministic. |

## Review rounds

### Batch 1 (fixes 1-4): `bd33f4a`

| Role | Round 1 | Fixed |
|---|---|---|
| Data and code safety | 2 P1: sign-out cleanup skipped after a local session drop; app-lock grace bypass from the locked screen. P2s: parked rejection re-thrown on every flush, misleading banner, Save-as-copy userId, discard scope, Remove-data room drafts. | All P1/P2 in `57ea8ae`/`e6c8cd5`; the app-lock regression test was added in the review-fix commit. |
| UX and flow | 1 P0 (app-lock bypass) and P1s: dead lock-screen Sign out, unreachable rejected deletes, account-wide retry, misleading Discard, false Remove-data copy. | All fixed; global Pending changes sheet added. |
| Accessibility and responsive | 4 P1: AppBar status overflow, non-scrollable pending/sign-out sheets, lock-screen Sign out with no Navigator. | Status chip flexible, sheets scroll, inline sign-out confirm. |

### Batch 2 (fixes 5-7, 20): `57ea8ae`

| Role | Findings | Resolution |
|---|---|---|
| Safety / UX / a11y | One P1 appeared in the combined round: app-lock grace and sign-out were still open at this commit (fixed in the next batch). | Fixed in `e6c8cd5`; verified in round 3. |
| Backend review | P2: copy-accepted notification pointed at the wrong note; new RPCs untested; archived tasks leaked into My tasks. | Fixed in the review-fix commit; `cross_team_tasks_and_archived_notes.test.mjs` added. |

### Batch 3 (fixes 8-19, 21-24): `e6c8cd5`

| Role | Round 1 | Fixed |
|---|---|---|
| Data and code safety | No P0/P1. P2: Clear filters/search no-op, `_newNote` unhandled offline lookup, Home Activity stream re-subscribed on every build, AI history open ignored while off, pending links consumed on sign-out, settings pending count read before the outbox loaded. | All fixed in the review-fix commit. |
| UX and flow | P1: Empty trash deleted notes hidden by the search; favorite revert was dead code; Show new note was unreachable from the FAB. | All fixed in the review-fix commit. |
| Accessibility and responsive | P1: editor status chip too narrow with 5 actions; calendar sheet clipped at 2x; NoteCard workspace badge overflow. | Status chip gets room by moving favorite/share into More; calendar scrolls; badge is Flexible. |
| Backend | P2: copy notification target, missing RPC tests, archived tasks in My tasks; P3: media TTL docs. | Fixed; backend suite 171 passed. |

### Round 3 verification: `8e65066`

| Role | Result |
|---|---|
| Safety | P1: copy-notification fixture did not exercise the changed branch; “Show new note” was skipped on the common create-and-back path at HEAD. Both fixed in `421c3c5` (fixture has a non-null source; note lookup uses `getNoteById`). |
| UX and a11y | PASS with P2s: favorite rethrow, view-only image actions, stale trash stream, durable-back conflict, post-sign-out routes. All fixed in `421c3c5`. |
| Backend | PASS after the RPC/copy fixes; 171 tests. |

### Round 4 verification: working tree committed as `421c3c5`

| Role | Result |
|---|---|
| Safety | P1: “Go to Teams”/“Invite by email” opened a bare `ConnectionsPage` with no Material ancestor. P1: lock-screen sign-out popped an open editor past its guard. P2: recently deleted Retry dead, workspace search leak, duplicated note count, last-role removal unsavable, category empty state. All fixed in `421c3c5`. |
| UX and a11y | No P0/P1. P2: the screenshot index was stale and overclaimed final captures; the share route had no back affordance. Fixed by the recapture and the `Scaffold`/AppBar route. |

### Round 5 verification: `421c3c5`

| Role | Result |
|---|---|
| Safety | PASS. Final code re-checked: route has a back arrow and real Material; EditorSession block balanced; Retry re-subscribes; search resets; one count; last role removal enabled; category fallback correct. One cosmetic P2 (duplicate Teams title) was fixed before the final capture/review. |
| UX and docs | P2: `10-filters-dark.png` was stale (old duplicate heading behind the sheet) and `06-share-dark.png` was claimed to prove the fixed route though it only shows the sheet. Fixed by deleting the stale dark filter shot and correcting the index; the share sheet is now labelled as pre-route-fix and the Teams destination is left to code review. |

### Round 6 verification: `421c3c5`

| Role | Result |
|---|---|
| UX and docs | PASS after the stale evidence was removed. The 19 listed files all exist; `02-notes-*` and `02b-notes-filter-light` show the final one-count/filter state; required missing screenshots and backend limits are recorded honestly. |

Final stop condition: no open P0 or P1. The Round 5 evidence P2s were fixed; the Round 6 UX/docs pass is clean. The only remaining findings are documented residual risks and deferred scope.

## Commands and results

| Command | Real result |
|---|---|
| `flutter analyze` | `No issues found!` (51.6 s final run) |
| `flutter test` | **391 passed, 0 failed** in the default parallel run after the burst-test wait fix. |
| `flutter test --concurrency=1` | **391 passed, 0 failed**; serial run also green. |
| `flutter test test/library_calendar_layout_test.dart --update-goldens` | 11 passed; goldens regenerated for the one-count heading. |
| `Set-Location tools/migration; npm test` | 171 passed, 0 failed (97 s) |
| `npx supabase db push --linked --yes` | Applied `20261213000002`–`20261213000005` to the linked project (`inlypsvlurpvjvyinbon`, production); migration list shows all four remote. Anon `POST /rpc/my_organization_tasks` returns `42501 permission denied` (authenticated-only), confirming the RPC exists. |
| `flutter build apk --release --dart-define-from-file=.env.supabase.json` | `√ Built build\app\outputs\flutter-apk\app-release.apk (30.5MB)` |
| `adb install -r build\app\outputs\flutter-apk\app-release.apk` | `Success`; app launched, signed-in session persisted |
| `node --test supabase/tests/edge_functions.test.mjs` | 9 passed, 0 failed |

## Screenshot folder

`C:\Users\sangh\.local\share\opencode\worktree\9a0bb2\fix\flow-reconstruction\qa-reports\2026-12-13-flow-fixes\screens`

The index is `qa-reports/2026-12-13-flow-fixes/SCREENSHOTS.md`. It lists 19 files, their theme/width, and the required shots that cannot be captured on this backend (update center, My tasks/Activity, live note, six settings subpages, AI streamed answer). The PNGs are intentionally left untracked.

## Residual risks

- **Parallel timing.** The pre-existing burst test now waits for the first stream emission after the HTTP idle check; both parallel and serial suites pass. If a slower CI worker still races, increase the bounded wait rather than weakening the assertions.
- **Session expiry.** Auth expiry still triggers `popUntil` in `lib/app.dart`, but the post-frame callback now returns when `EditorSession.active > 0`, so an open editor (and its conflict draft) is no longer discarded. The explicit lock-screen sign-out is blocked too.
- **Backend applied, content not seeded.** Migrations `20261213000002`–`20261213000005` are applied to the linked project. The authenticated RPCs exist; My tasks is empty and hidden because this account has no organization tasks. A real row, room-note restore and live share still need a second confirmed account and an organization role grant.
- **No dedicated test account.** The linked project requires email confirmation, so the existing signed-in account was used. Name/avatar are redacted in Home and the 360 Home shot; no email is visible.
- **Last-role removal** is verified by code inspection and the backend `audit_set_live_role` path, not a widget test.
- **Screenshot gaps.** Light share sheet, light 360 pair, update center, AI streamed answer, six settings subpages and live/task content are not captured. Reasons are in the index.
- **360 metadata.** The one-line editor metadata row is horizontally scrollable; at 360 x 640 (keyboard open) the word count clips until scrolled. At 360 x 800 it fits.
- **Performance work.** Lazy tabs, on-demand task sections and refresh data retention are in; the lazy library list, cached previews, search isolate, export/upload progress and background upload are deferred.

## Deferred

| Item | Reason |
|---|---|
| Fix 5 tokenized email invites, preview/accept UI, push | Needs a new invitation token schema, RPCs, an Edge Function endpoint and email delivery changes; not safe to land without staging delivery. Existing-account invites and the email read filter are fixed. |
| Fix 6 HTTPS App Link for `/org-invite` and `/notes` | Needs the production host, a Digital Asset Links file and a hosted redirect; the native `noted://` link and the auth-callback route are in place. |
| Fix 9 Created/Edited date-filter mode | Implemented in the follow-up pass: the calendar result carries the mode, the view model filters `updatedAt` when Edited is chosen, and the chip label follows the mode. |
| Fix 15 upload timeout, true background survival, mic “Open settings” | Supabase Storage has no progress or cross-route upload queue. Leaving gives an explicit choice, but the bytes are not resumed and the OS settings deep link is not wired. |
| Fix 16 editor back label by origin | The label distinguishes room vs notes, but not the exact origin screen. Needs an origin argument threaded through `openNote`. |
| Fix 17 one New sheet with org/channel/room pickers | The Teams tab and ordering are in; the single creation sheet is a new flow. Both tiles currently open the Organizations page, where creation is one tap away. |
| Fix 19 archived organizations read-only with Leave; task Restore/Relink for an archived note | Archived orgs still show a paused banner instead of read-only content; an archived linked note still shows “unavailable” without a Restore/Relink action. Both need lifecycle product decisions and new RPC/UI paths. |
| Fix 21 lazy library list, cached previews, search isolate, export progress, upload background | Lazy tabs, on-demand task sections and refresh data retention are in. The library still builds all cards inside one list; previews are not cached; search has no isolate/cache; export and upload have no progress. These are performance work, not truth fixes. |
| Fix 22 six settings subpages, description search, change email, analytics removal | A structural rewrite of the 1,100-line Settings page. Safety items are in place (privacy data, reset auth, AI history, sign-out scope). |
| Fix 23 in-app download progress, minimum supported build | The updater hands off to the browser; in-app progress needs a downloader dependency. A blocking minimum-build prompt needs the server field and a safe offline exit. |
| Fix 24 tablet two-pane Notes | Needs a persistent list/editor route model and deep-link changes; the shell now spans the screen with a 700 px content column. |

## What still needs a device, a real backend, or a product decision

- **Device:** real fingerprint enrollment for app lock, TalkBack pass, landscape/split-screen, and a physical 360 dp phone for the metadata row.
- **Backend:** migrations are applied. Still needed: a second confirmed account and an organization/channel/room grant to seed a task, a room note and a live share, then capture My tasks/Activity with real rows.
- **Product decision:** push provider, guest mode, room/channel cascade delete, settings split, minimum supported build, tablet two-pane, analytics opt-in and AI provider configuration.

## Follow-up review pass (post-review fixes)

The lead-review findings were addressed in the worktree after the original report:

- **P1:** auth-driven `popUntil` now skips while `EditorSession.active > 0` (`lib/app.dart`); app-lock grace is limited to a transient `inactive → resumed` interval, and a real `paused`/`hidden` transition always re-authenticates (`lib/services/app_lock_gate.dart`). The `recentlyAuthenticated` bypass was removed. Lock-screen Sign out is disabled with a visible reason while an editor is open.
- **Data integrity:** a rejected new note retries creation instead of stacking invalid collaborative saves; coalesced edits take the new op's state so a fresh edit is no longer parked under a stale rejection; editor and banner now use one `PendingChangesSheet`; its success toasts only fire after a successful action, and a load error no longer shows a “Nothing waiting” empty state; inline image removal also removes the attachment and discards the upload; pending invite/note links are cleared when the sign-in route is abandoned and when either link is consumed.
- **Correctness/UX:** zero-match AI scopes fall back to all before other branches; the “Show new note” flow has a regression test (`test/show_new_note_test.dart`); empty-state copy no longer points at filtered-out stars or a nonexistent “Edit together” action; scheme-less link input gets `https://` prepended; revoke access confirms; nav labels stay visible at 2× text; workspace chip explains why it is disabled; invitation cancel offers undo; README and this report now say analytics is "off by default" rather than "not collected"/"unused".
- **Backend:** private room-media signed URLs return to a 5-minute lifetime; new tests cover recipient privacy denial on `inviteByEmail`, member-vs-other-task rejection, and cross-org isolation of archived notes. The applied `20261213000002` comment still implies the unread filter is enforced at send time; it is selection-time only, and the file is left untouched to avoid drift with production.
- **Migrations:** `supabase/migrations/20261214000001_rpc_hardening.sql` tightens `my_organization_tasks()` to `search_path = pg_catalog` and removes newly granted `service_role` EXECUTE from the user-scoped archived-list RPCs. It is **not applied**; the four 2026-12-13 migration files are left byte-for-byte as deployed so local and remote history still match. Applying the hardening requires a separate migration/deploy decision.
