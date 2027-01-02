# Noted UX flow audit (read-only, no files changed)

Paths are under `C:\dev\noted\lib\`. Short names after first use:
- `shell` = views/main_shell.dart
- `home` = views/home_page.dart
- `notes` = views/notes_page.dart
- `teams` = views/connections_page.dart (the Teams tab)
- `orgs` = views/organization_workspaces_page.dart (directory and organization page)
- `area` = views/organization_hierarchy_page.dart (channels, channel, room)
- `editor` = views/add_edit_note_page.dart
- `activity` = widgets/activity_sheet.dart
- `share` = widgets/note_share_sheet.dart
- `mytasks` = widgets/my_tasks_section.dart

I did not run the app. Tap counts come from code; typing and scrolling are noted separately. **[I]** = inferred.

## Verdict

Personal writing is short and sound. The unclear part is Teams:
- Every organization job crosses an extra list page.
- Creating anything in a room is hidden behind "All tasks" or "All notes".
- Tasks on Home go stale.
- Three flows open a second copy of Teams on top of what you were doing.

Most of this is fixable without backend work.

## 1. Navigation map

| Destination | Routes in | Flag |
|---|---|---|
| Home, Notes, AI, Profile tabs | Bar shell:88-95. Notes also: Home "See all" home:196, opening a workspace workspaces_page:166-171. AI also: Ask AI in Notes notes:81-117. Profile also: avatar home:73-80 | Avatar and Profile tab are on the same screen |
| **Teams** | Tab; My tasks "See all" home:193; personal Activity items activity:182-191; "Writing with" profile_page:174; pushed from Share share:87-95 (two buttons, :139 and :257) | 3+ entries. Exists as a tab **and** as pushed copies |
| **Organizations directory** | Teams "Organizations" teams:191; Teams "New organization" teams:201; Workspaces "Shared spaces" workspaces_page:252 | 3 entries, two of them identical. Mostly leads to another list |
| **Organization page** | Directory orgs:164; Continue orgs:210; after create orgs:336; Activity activity:139; accepted invite organization_invitation_page:112; breadcrumbs area:595 | 3+ |
| **Room** | Organization orgs:782; progress by room orgs:280; Continue orgs:189; channel area:193; Activity activity:132; invite; after create orgs:321 | 3+ |
| Channels list | Administration orgs:694-700; "Open channels" when archived orgs:817 | Managers only. Leads to another list. Intentional (2.0.11) |
| Channel page | Channels list; channel heading orgs:796; Activity; invite; breadcrumb | Mostly a menu |
| Task progress | Organization "View tasks", only with exactly one channel orgs:647; channel page area:764 | With 2+ channels, only reachable per channel |
| **Task** | My tasks mytasks:101; room area:228; room tasks; progress list; Activity activity:120 | 3+ |
| Room tasks, Room notes | One each: "All tasks" area:739, "All notes" area:749 | **Only home of New task and New room note** |
| Archived room notes | Overflow in Room notes, room_notes_page:276-291 | One obscure entry |
| Members | Organization page orgs:679 | Single entry, clear |
| **Note editor** | Home, Notes, Teams live notes, calendar, AI sources, Activity, link, room, task | 3+, expected |
| Share | Editor overflow editor:1429; collaborators avatar on live notes editor:1391 | Overflow only, until a note is live |
| Shared copy preview | Any `openNote` on a pending copy, utils/note_navigation:12-22 | Fine |
| **Activity** | Bell home:72; Home "See all" and each Home row home:344-377; Teams teams:409; organization orgs:665 | 3+; three on Home alone |
| **Calendar** | Home button and 7 day cells home:114,149; Notes notes:156 | 3+ |
| **Workspaces** | Profile profile_page:93; Notes filters notes:540; workspace picker workspaces_page:40 | 3+ |
| Recently deleted | Notes header notes:160; Settings settings_page:682 | Fine |
| Settings | Profile profile_page:98 | One entry. Named `/settings` route app:273 has no caller |
| Edit profile | Profile, Settings header settings_page:327 | Duplicate |
| Updates, Release history | Settings settings_page:757-775 | Same page, two modes |

Dead code:
- `WorkspaceFilterBar` has no users in lib or test.
- Home only ever calls `onNavigate('All')`, so the Favorites and Live branches at shell:70-81 never run.

## 2. Jobs from Home

| Job | Steps | Taps | Decisions and notes |
|---|---|---|---|
| New note | + | 1 | None. Keep |
| Continue last note | Continue card | 1 | None. Keep |
| Find by text | Notes, field, type, note | 3 | Search combines with filters (note_viewmodel:114-128) |
| Filter to one workspace | Notes, Filters, workspace, Done | 4 + scroll | Workspace is the third group, notes:485-515. Profile, Workspaces, name is 3 |
| Add a photo | Note, image, pick photo | 3 | Lands at the caret editor:2641-2644. If you never tapped in the text, likely the end **[I]** |
| Move it lower | (in note) target icon, tap text, Move here | 3, +1 from Home | See friction |
| Share live, connected | Note, More, Share, person, Invite | 5 | Live or copy; role |
| Share, not connected | Note, More, Share, Invite a connection, email, Invite; wait; reopen note and share again | 6 + wait + 5 | Broken loop |
| Accept a copy | Notes, Accept copy | 2 | Via bell: 3 |
| See and complete a task | Task, Status, Completed | 3 | Seeing it is 0 taps. Result is stale on return |
| Create a task in a room | Teams, Organizations, org, room, All tasks, New task, Create | 7 + title | Too deep |
| Open a room note | Teams, Organizations, org, room, note | 5 | Continue shortcut makes it 4, but is memory only, organization_ui:140-145 |
| Create org and first room | Teams, New organization, New organization again, Create, New room, Create | 6 + 2 names | The second tap repeats the first |
| Invite a teammate | Teams, Organizations, org, Members, Invite member, Create invitation | 6 + email | Direct or email; role. Direct also opens a code sheet |
| Ask AI about one note | Note, sparkle, action | 3 | None |
| Change theme | Profile, Settings, option | 3 | None |
| Restore a deleted note | Notes, trash, row menu, Restore | 4 | Only two menu items |
| Sign out | Profile, Settings, Log out, choice | 4 + full scroll | Last item, settings_page:787-793; hidden while searching |

## 3. Friction

**Dead ends and broken promises**
- **"New organization" does not create one.** It opens the same directory as the row above it (teams:191-206). You must find + again.
- **Task page does not name or link its room or organization** (organization_task_page:340-396). Opened from Home, there is no way to its room.
- **My tasks loads once.** The future is set only in `initState` (mytasks:23-26) and tabs stay alive (shell:134). A completed task stays listed until restart or an error retry **[I]**.
- **No personal notes means no tasks or activity on Home.** Both sit in the branch that needs notes (home:183-207). An invited teammate sees "A blank page".
- **"See all" tasks lands at the top of Teams.** Tasks are near the bottom (teams:407), and capped at 20 with no further link.
- **Sharing with someone new ends outside the note.** The share sheet closes and pushes Teams (share:87-95). "Connection accepted" notifications carry no note id, so they open Teams too (migration 20261027000004:106-113, activity:182-186).
- **"Show new note" clears filters but not the search** (note_navigation:70, note_viewmodel:238). The new note can stay hidden.
- **The hidden-note check always uses created date**, even under an Edited filter (note_viewmodel:165 vs :126). Small bug.

**Duplicate routes**
- Activity opened from Teams gets no callback (teams:417), so a connection item pushes a second Teams page, titled "Connections" in the bar and "Teams" in the body (activity:187-190).
- From that pushed Teams copy, a live note can open the note you are already editing a second time (teams:270) **[I]**. AI source buttons in the editor sheet can do the same (ai_page:728-730) **[I]**.
- Home Activity rows look like items, but all open the same sheet (home:372-377), so each item takes a second tap.
- New room note appears three times when a room is empty or nearly so: app bar + and tile (room_notes_page:269-274, 383-391), plus the empty state **[I]**. Invite member appears twice (organization_members_page:403-425).

**Back behaviour**
- The editor always says "Back to notes", even from Home, Teams or AI (editor:1382).
- Back from a non-Home tab goes Home, not to the previous tab (shell:106-110). Intentional; leave it.

**Hidden actions**
- Share, favorite and duplicate are in the editor overflow (editor:1418-1445).
- Workspace, favorite and trash for a card are long-press only (notes:276, 379).

**Image move**
- The "target" icon does not read as "move", and Move is missing from the image's own action sheet (widgets/rich_note_embed:115-134, editor:2522-2541).
- Starting a move focuses the body (editor:363), which raises the keyboard and shrinks the note **[I]**.
- It reads the existing caret at once (editor:364), so "Move here" can appear before you choose a place.
- You then tap text and confirm in a banner at the top. There is no drag.

**Confirmations that should be Undo** (DESIGN.md: reversible actions complete immediately)
- Move to trash, in both places: notes:418 and editor:2907-2922. Both already show Undo afterwards, so people are asked twice.
- Insert AI answer: ai_page:743-751. Also confirm plus Undo.
- Archive task: organization_task_page:184-198. Restorable, but asks and offers no Undo.

**Loading replaces content**
- Organization, room, channel and member pages show a full spinner whenever the future is not done: orgs:442, area:558, organization_members_page:307.
- They refetch on app resume, on every return from a child page (orgs:175,275; area:211), and after every action. Scroll position is likely lost **[I]**.
- Room tasks and Task pages already keep old data (room_tasks_page:237, organization_task_page:304).
- A room load makes many requests one after another (area:110-189).

**Results not confirmed**
- Copy text: silent (editor:2877-2881).
- Changing task status: no message (organization_task_page:415-420).
- "Note duplicated" and "Copy added to your notes" offer no Open (editor:2900, pending_share_actions:44).
- With existing members, the share button reads "Invite 2 people" and stays active when nothing changed (share:265-278).

**Naming**

| Thing | Names in use |
|---|---|
| People area | Teams tab, "2 connections · organizations first" (teams:183), "Connections" bar (activity:189), "Go to Teams" / "Invite a connection" (share:140, 259) |
| Organizations | Correct mostly, but "organization workspaces" at orgs:488, which DESIGN.md forbids |
| Notifications | "Notifications" tooltip, "Activity" sheet (activity:45-47) |
| Deleting | "Delete note", "Move to trash", "Recently deleted", "Nothing in trash". In rooms, "Delete note" means Archive (editor:1444, 2911) |
| Invite | Connection, live access and organization membership all say "Invite" |

"Workspaces" (private folders) beside "Organizations" is explained, but the Workspaces page also links to Organizations under "Shared spaces", which blurs them again.

## 4. Eight changes, ranked

| # | Change | Before | After | Files | Size and risk |
|---|---|---|---|---|---|
| 1 | **Teams lists organizations directly.** "New organization" opens its dialog. Move Continue, Enter invitation code and Archived here | Org: 3 taps. First org and room: 6. Room note: 5 | 2, 5 and 4 | teams, orgs (extract create, join and list), workspaces_page, organization_invitation_page:304 (copy names the old path) | M. Medium: adds a load to the tab. Keep the directory page as a fallback |
| 2 | **New task and New note on the room page**, as section actions | Task: 7 taps. Room note: 6 before writing | 6 and 5; with #1, 5 and 4 | area, widgets/organization_room_overview, room_notes_page (share its create helper) | S. Low: hide for viewers |
| 3 | **Tasks that finish.** Checkbox in My tasks with Undo; reload on return; show on Home even without notes; uncapped list; Task page links to its room | 3 taps, then stale | 1 tap, current | mytasks, home, organization_task_page, teams | M. Medium: only assignees and managers may complete (organization_task_page:143-146) |
| 4 | **Move images directly.** Long-press drag, plus Move up, Move down and Move to in the action sheet. In tap mode, the tap places it and offers Undo | 3 taps, keyboard, banner | 1 drag, or 2 taps per step | rich_note_embed, editor:333-500, 1990-2036, 2522 | M to L. Highest risk: live edits and drag inside scroll. Ship the sheet actions first |
| 5 | **Keep content on screen while refreshing** organization pages | Blank spinner on each return | Old content stays, updates in place | orgs:442, area:558, organization_members_page:307 | S. Low: must still clear on account change or lost access |
| 6 | **Invite by email inside the Share sheet.** Show "Waiting for them to accept" | 6 taps, leaves the note | 5 taps, stays in the note | share, connection_viewmodel | M. Low for the field. Access still needs an accepted connection, so granting it automatically needs backend work |
| 7 | **Undo instead of asking** for trash, AI insert and archive task | Confirm, then Undo | Act, then Undo | notes:417, editor:2907, ai_page:743, organization_task_page:183 | S. Low. Keep confirmation if a live note's deletion affects others |
| 8 | **One Teams, one tap to an activity item.** Switch tabs instead of pushing copies; Home rows open their item | Item: 2 taps; possible second Teams | 1 tap; no copies | activity, home:372, teams:417, share | S. Low: `MainShell.tabRequests` exists (shell:23). Never pop an unsaved editor to switch |

**Suggested order:** 5, 7, 2 and 8 first (small), then 1 and 3 together since both change Teams, then 6, then 4 in two steps.

**Worth adding if cheap:** Log out in the Settings Account group; workspace first in Filters; "Copied" and "Open" on silent results; rename the "Notifications" tooltip to Activity.

## Against recent intentional changes

- **#1 extends 2.0.9**, which put organizations first in Teams. It removes a layer, not the decision.
- **#8 completes a listed intent.** The flow reconstruction page says to delete the extra Connections copies used by Activity, Profile and Share.
- **#7 follows DESIGN.md**, but removes confirmations that exist today.
- **Nothing here undoes 2.0.11.** Progress first, rooms direct and channels under Administration all stay.
- **Not proposed:** a Share button in the editor bar. It would save a tap, but the reconstruction deliberately moved Share into More. That is the owner's call.

## Not verified

- Real load times, scroll loss and keyboard behaviour need a device.
- I viewed five of the rendered screens: Home, Teams, Organization, Room and Share, plus the editor. The rest is from code only.
- Whether trashing a live note removes access for collaborators at once; check before applying #7 to live notes.
