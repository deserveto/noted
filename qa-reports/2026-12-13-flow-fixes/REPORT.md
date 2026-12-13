# Noted flow reconstruction: QA report

Worktree: `C:\Users\sangh\.local\share\opencode\worktree\9a0bb2\fix\flow-reconstruction`
Branch: `fix/flow-reconstruction`
Base: `1a7aba3` (beta 2.0.8, build 11)
Started: 2026-12-13

## Preflight (before the first edit)

| Check | Result |
|---|---|
| `git status --short` | Clean (only the spec commit `a0d4e60` on top of the base) |
| `flutter --version` | Flutter 3.41.6, Dart 3.11.4 |
| `flutter pub get` | Passed |
| `flutter analyze` | No issues found (307 s first run) |
| `flutter test` | 380 passed, 1 failed: `library_refresh_sync_test.dart` "multi-page burst (>1000 notes) coalesces without dropping pages" (`Bad state: No element`, `test/library_refresh_sync_test.dart:811`). Re-run still fails in this environment. Not caused by this branch. |
| `Set-Location tools/migration; npm ci; npm test` | 169 passed, 0 failed |
| Emulator | `emulator-5554` (Android 13 / API 33) already running |

The only `.env.supabase.json` used for local runs is the ignored copy from `C:\dev\noted`; it is not printed or committed.

## Product decisions taken

| Decision | Choice | Why |
|---|---|---|
| Push notifications | Deferred | No push provider is configured. The in-app inbox, unread state and email queue are fixed instead. |
| Study decks | Claims removed from README | No deck UI remains in `lib/`; DESIGN marks education framing out of scope. |
| Analytics | README claim removed; field left unused | Removing the model field and service touches settings sync and tests; a real opt-in is a product decision. |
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

### Fixes 5-7, 20: close the loops

| Fix | What changed | Tests |
|---|---|---|
| 5. Invitations and notifications | Existing-account email invites create a connection request instead of a dead email; activity email skips read rows (migration `20261213000002`); mark all read; copy-accepted notifications point at the owner's source note; note emails carry a native `noted://` link plus the web fallback. Tokenized email invitations, preview/accept pages and push remain deferred. | `supabase/tests/audit_email_cursor.test.mjs`, `supabase/tests/edge_functions.test.mjs`, `supabase/tests/audit_edge.test.mjs` |
| 6. Link entry | Signed-out note links explain the share; offline vs unavailable states; `/auth-callback` route; org invite and note link tokens survive sign-in/account switch | `test/note_link_page_test.dart` |
| 7. Blank share and member links | Blank note Share focuses the title with a clear reason; one primary action (Invite people), copy as secondary; "Copy member link" with member-only helper copy; Invite by email is visible | Share sheet tests (manual) |
| 20. AI workflow | Ask from Notes appends to the same AI conversation instead of remounting it; one prompt catalog in `lib/utils/ai_prompts.dart`; scope chip shows the workspace name; zero matches searches all; sources footer counts only visible cited notes; Stop keeps the prompt with Retry and Edit | `test/ai_flow_test.dart`, `test/inline_ai_popup_test.dart` |

### Fixes 8-16: simplify the personal flow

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

### Fixes 17-19, 21, 23, 24

| Fix | What changed | Tests |
|---|---|---|
| 17. Teams | Tab renamed Teams, Organizations and New organization first, People next, My tasks, Activity; reusable My tasks widget | manual |
| 18. Task inbox and assignment | Cross-team `my_organization_tasks()` RPC and My tasks, creators can self-assign, creators see and restore their own archived tasks | backend tests (to run) |
| 19. Refresh and lifecycle | Room notes keep data and search while refreshing; members get an archived room notes list with Restore; personal trash remains the restore list | manual/backend |
| 21. Performance | Tabs build on first visit; Home/Teams tasks load on demand; room refresh no longer replaces the list with a skeleton | manual |
| 23. Updates | Skip this build stored per account/channel/build; Later, post-install state and rows unchanged; download progress deferred (browser handoff, no in-app downloader) | update tests |
| 24. Claims and large screens | README/DESIGN claims corrected (no decks, analytics, camera, stale version/function count); nav spans the screen, content stays at 700 px; settings headers are semantic; tablet two-pane deferred | manual |

### Deferred

| Item | Reason |
|---|---|
| Fix 5 tokenized email invites, preview/accept UI, push | Needs a new invitation token schema, RPCs, an Edge Function endpoint and email delivery changes; not safe to land without staging delivery. Existing-account invites and the email read filter are fixed. |
| Fix 22 six settings subpages, change email, analytics removal | A structural rewrite of the 1,100-line Settings page. Safety items are fixed in Phase 1; the IA split needs its own review and golden pass. |
| Fix 23 download progress and minimum supported build | The updater hands off to the browser; in-app progress needs a downloader dependency, and a minimum build prompt needs the server field plus a safe offline exit. |
| Fix 24 tablet two-pane | Needs a persistent list/editor route model and deep-link changes; the shell large-screen width fix is in. |
| Fix 15 upload background survival and true progress | Supabase Storage upload has no progress callback or cross-route queue; uploads now have cancel-by-back with an explicit choice and pending bytes retry in-session. |

## Review rounds

(Recorded after the implementation batches.)

## Commands and results

(Recorded at the final gate.)

## Screenshots

(Recorded after the emulator pass.)
