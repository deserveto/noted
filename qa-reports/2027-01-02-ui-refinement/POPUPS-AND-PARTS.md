# Component inventory: C:\dev\noted, branch feat/one-line-logo

**Basis.** I read the working tree, including uncommitted edits in app_lock_gate, home_page, welcome_page and noted_ui. Nothing was run, so visual claims come from code. Counts come from a Python regex over `lib/**/*.dart`, skipping comment lines and declarations. Flutter defaults were read from the installed SDK source. Paths are relative to `C:\dev\noted\lib\`.

**Main findings**
1. There are 92 pop-up call sites and 101 toast call sites. 15 sheets bypass `notedSheet`, 4 confirmations are hand-built dialogs, and 2 more are hand-built sheets.
2. `notedSheet` has no title, close or footer parameter. Its `label` is for screen readers only, so every caller builds its own header.
3. The most dangerous action, "Delete account", has a normal black button (settings_page:1155).
4. 15 toasts fire while a sheet or the inline AI pop-up is open. Those have no Scaffold, so the toast should appear behind them (inferred).
5. Rows are the largest duplication: 51 raw `ListTile`s against 39 uses of the shared row.

## A. Pop-ups

Counts: `notedSheet` 20, raw `showModalBottomSheet` 15, `showDialog` 16, `notedConfirm` 23, `PopupMenuButton` 11, `DropdownButtonFormField` 5, date picker 2, `showGeneralDialog` 1 (93 with the dead one, 92 live). There is no MaterialBanner, OverlayEntry, showMenu or MenuAnchor.

**Defaults used in the tables**
- **notedSheet (NS):** drag handle, max width 600, keyboard inset handled. `useSafeArea` does not cover the bottom edge.
- **Raw sheet (RS):** none of that, unless noted.
- "fit" means content height. "TL" means a titleLarge title, "TM" titleMedium.

### A1. Sheets

| For | file:line | Built | Title; close; primary; height; keyboard | Problem | New form |
|---|---|---|---|---|---|
| Pending changes (editor) | views/add_edit_note_page:1294 | RS | TL; X; Retry per card; 70%; no fields | Same content is 85% from the banner | Tall sheet |
| Merge category | add_edit_note_page:2129 | RS | ListTile as title; none; none; fit, capped at 9/16; n/a | Sheet over sheet; Column does not scroll | Picker |
| Category and colour | add_edit_note_page:2173 | RS | TL; "Done" text top right; none; fit, scrolls; handled by hand | Opens 3 more pop-ups; also manages categories | Form sheet; move management to a page |
| Share note | add_edit_note_page:2371 | RS | TL; none; black, full width, bottom; fit, scrolls; no fields | Mode switch is a text button; 2 confirms on top | Form sheet |
| Doodle | add_edit_note_page:2653 | RS | TM; X; black "Add" in the tool row; fit; n/a | Only X asks before discarding; barrier, drag and back lose the drawing | Sheet with close guard |
| Record audio | add_edit_note_page:2662 | RS | TM centred; "Discard"; black right half; fit; n/a | Barrier is off but drag still closes it and loses the recording | Sheet with close guard |
| Collaborators | add_edit_note_page:2333 | NS | TL; none; none; fit; n/a | Does not scroll; no avatars | Sheet |
| Noted AI in editor | add_edit_note_page:2467 | NS tall | TM; X; sage send; 85%; handled | Opens the scope sheet and confirms on top | Tall sheet |
| Image actions | add_edit_note_page:2523 | NS | **No title**; none; rows; fit; n/a | Remove is not red | Action sheet |
| Review conflict | add_edit_note_page:2976 | NS tall | TL; X and "Keep reviewing"; black first of 6 buttons; 85%; n/a | Two closes, six choices | Full page |
| AI scope | views/ai_page:816 | NS tall | TL; X; black, bottom, step 2 only; 85%; n/a | Over the AI sheet; then opens the workspace picker | Picker |
| Chat history | ai_page:942 | NS tall | TL; none; none; 85%; n/a | Rename and delete dialogs on top | Tall sheet, row menu |
| Remove connection | views/connections_page:125 | NS | TL; Cancel half; red half; fit; n/a | A confirm built as a sheet | Confirm |
| Activity (5 openers) | connections_page:414, home_page:346, home_page:372, organization_workspaces_page:671, widgets/activity_sheet:46 | NS tall | TL; X "Close Activity"; none; 85%; n/a | A Home row opens the list, not its item | Tall sheet; Home rows open the item |
| Note card actions | views/notes_page:381 | NS | **No title**; none; rows; fit; n/a | Trash is not red | Action sheet |
| Filters | notes_page:436 | NS tall | TL; "Done" black, bottom; 85%; n/a | Changes apply live, so Done only closes | Sheet |
| Sort notes | notes_page:560 | NS | TL; none; radios; fit; n/a | Room notes use a menu for the same task | Menu |
| Progress filter (3 uses) | views/organization_channel_progress_page:180 | NS | TL; none; check rows; fit, scrolls; n/a | None | Picker |
| Calendar | widgets/calendar_sheet:16 | NS tall | Month as title; none; sage plus; 85%; n/a | Home and Notes get this; date fields get Material's picker | Tall sheet |
| Share invitation | widgets/organization_invite_dialog:137 | NS | TL; X; black, full width; fit, scrolls; n/a | None | Sheet |
| Pending changes (banner) | widgets/sync_status_banner:37 | NS tall | As above; 85% | Duplicate entry | Tall sheet |
| Workspace filter | widgets/workspace_filter_bar:143 | NS | TL; none; rows; fit; n/a | **Dead code:** no use in lib or test | Delete file |
| Setting choice (11 settings) | views/settings_page:170 | RS | TL; none; rows; fit; n/a | Column does not scroll; many categories can overflow | Picker |
| Log out | settings_page:841 | RS | TL; "Cancel" as a list row; rows; fit, scrolls; n/a | Removing local notes looks normal | Action sheet |
| Clear AI history, Reset settings | settings_page:902 | RS | TL; Cancel half; black half; fit; n/a | Permanent deletion with a normal button | Confirm, red |
| Change password | settings_page:934 | RS | TL; none; black, full width; fit, scrolls; handled by hand | No visible close | Form sheet |
| Delete account | settings_page:942 | RS | TL in red; none; **black** "Delete account"; same | Destructive styled as normal | Form sheet, red primary |
| Edit profile | settings_page:967 | RS | TL; none; black; same | Shows no avatar preview | Form sheet |
| Password recovery | settings_page:975 | RS, locked | TL; "Keep current password"; black; same | None, locked on purpose | Form sheet |
| Reset link | views/sign_in_page:196 | RS | TL; none; black `CustomButton`; fit, scrolls; handled by hand | No visible close | Form sheet |
| Choose workspace (3 uses) | views/workspaces_page:20 | RS | ListTile as title; none; rows; capped at 9/16, scrolls; n/a | Title looks like a row | Picker |

### A2. Dialogs and inline AI

All are hand-built. The title is titleLarge, height fits content, and Flutter moves dialogs above the keyboard. Unless noted, Cancel is a sage text button and the primary is black on the right.

| For | file:line | Notes and problem | New form |
|---|---|---|---|
| Unsaved changes | add_edit_note_page:1092 | "Discard changes" is plain text; black "Keep writing" | Confirm, red discard |
| Rename category | add_edit_note_page:2084 | Over the category sheet | Inline rename |
| View image | add_edit_note_page:2549 | No title, no close button | Full-screen viewer |
| Delete or archive note | add_edit_note_page:2908 | Confirm **and** Undo; DESIGN.md says undo only | Undo toast |
| Rename chat | ai_page:994 | Over the history sheet | Inline rename |
| New or renamed channel/room | organization_hierarchy_page:243 | `OrgNameDialog` | Form sheet |
| Checklist item | organization_task_page:205 | One field | Inline |
| Invitation code | organization_workspaces_page:214 | One field | Form sheet |
| New room | organization_workspaces_page:302 | `OrgNameDialog`; dropdown inside a dialog | Form sheet |
| Organization profile | organization_workspaces_page:326 | Two fields | Form sheet |
| Partial export | settings_page:84 | Barrier locked | Confirm |
| Workspace name | workspaces_page:95 | Live validation | Form sheet |
| Delete workspace | workspaces_page:142 | **Black** Delete | Confirm, red |
| Invite member | widgets/organization_invite_dialog:29 | Segments, email, dropdown and notes in a dialog | Form sheet |
| Add link | widgets/rich_formatting_toolbar:49 | "Remove link" shows even with no link | Form sheet |
| Update / What's new | widgets/update_dialog:97 | Later, Skip and Update; "Done" for What's new | Sheet |
| Inline AI (`showGeneralDialog`) | add_edit_note_page:2416 | TM; X; **sage** Replace; max 55% or 440px | Anchored popover, kit buttons |

### A3. notedConfirm

Shared build: titleLarge, Cancel left, primary right (red only when `destructive`).

| For | file:line | Red? | Problem | New form |
|---|---|---|---|---|
| Empty trash | services/recently_deleted_page:92 | Yes | None | Confirm |
| Delete permanently | recently_deleted_page:323 | Yes | None | Confirm |
| Leave during upload | add_edit_note_page:1073 | Yes | None | Confirm |
| Delete category | add_edit_note_page:2154 | Yes | Over a sheet | Confirm on a page |
| New chat, history off | ai_page:219 | Yes | None | Confirm |
| Insert AI answer | ai_page:743 | No | Undo already exists | None (undo toast) |
| Delete chat | ai_page:1045 | Yes | Over a sheet | Confirm |
| Move note to trash | notes_page:418 | No | Undo already exists | None (undo toast) |
| Archive or delete area | organization_hierarchy_page:272 | Delete only | See archive note | Confirm |
| Revoke invitation | organization_hierarchy_page:331 | Yes | None | Confirm |
| Revoke invitation | organization_members_page:160 | Yes | None | Confirm |
| Remove member | organization_members_page:218 | Yes | None | Confirm |
| Transfer ownership | organization_members_page:230 | **No** | Cannot be reversed by the person doing it | Confirm, red |
| Change role | organization_members_page:253 | No | None | Confirm |
| Leave organization | organization_members_page:270 | Yes | None | Confirm |
| Archive task | organization_task_page:184 | Yes | Restorable | Undo toast |
| Archive organization | organization_workspaces_page:349 | No | See archive note | Confirm |
| Delete organization | organization_workspaces_page:368 | Yes | None | Confirm |
| Remove downloads | settings_page:818 | Yes | None | Confirm |
| Discard drawing | widgets/note_attachments:373 | Yes | Over a sheet; X only | Close guard |
| Remove access | widgets/note_share_sheet:217 | Yes | Only edits the draft until saved | None |
| Stop sharing | note_share_sheet:288 | Yes | Over a sheet | Confirm |
| Discard pending | widgets/pending_changes_sheet:156 | Yes | Over a sheet | Confirm |

Archive note: archiving a task is red; archiving a room, channel or organization is not.

### A4. Menus, dropdowns, date pickers

| For | file:line | Problem | New form |
|---|---|---|---|
| Editor More | add_edit_note_page:1414 | Delete is not red | Menu |
| Manage category | add_edit_note_page:2298 | In a sheet; default Material icon; Delete not red | Menu on a page |
| Trash item | recently_deleted_page:280 | "Delete permanently" is not red | Menu |
| Member access | organization_hierarchy_page:460 | Default icon; no check on current role | Picker |
| Manage area | organization_hierarchy_page:506 | None | Menu |
| Manage member | organization_members_page:505 | Default icon | Menu |
| Checklist item | organization_task_page:514 | None | Menu |
| Room note actions | views/room_notes_page:276 | **One item only** | Inline "Archived" row |
| Sort room notes | room_notes_page:435 | Personal notes use a sheet | Menu |
| Manage workspace | workspaces_page:227 | Default icon; Delete not red | Menu |
| Text style | rich_formatting_toolbar:184 | None | Menu |
| Dropdowns | organization_task_editor:154 and :180, organization_task_page:400, organization_invite_dialog:77, widgets/organization_ui:610 | Flutter's dropdown uses `canvasColor` (the page background) and no border or rounding, unlike popup menus | Picker field |
| Date picker | add_edit_note_page:2323, organization_task_editor:79 | Differs from the Noted calendar | Keep Material |

### A5. Toasts (101 sites)

| Purpose | Count | Problem | New form |
|---|---|---|---|
| Failure or unavailable | 46 | Disappears in 2.4 s with no retry | Inline error where a page or sheet is open |
| Success | 25 | Many repeat what the screen shows ("Room created", then the room opens) | Drop when visible |
| Undo | 11 (7 `notedUndoSnackBar`, 4 `undo:`) | None | Undo toast |
| Copied | 4 | 2 fire over an open pop-up | Change the button label |
| Instruction | 4 | None | Inline, except back-to-exit |
| Mixed success/failure wrappers | 3 (ai_page:209, connections_page:117, settings_page:54) | None | Split |
| Raw `showSnackBar` | 7 (add_edit_note_page:1648, 1657, 2378, 2900, 2954; settings_page:1241; utils/note_navigation:65) | They queue instead of replacing. The last has an action without `persist: false`, so it never times out | Toast |
| Share code | 1 (organization_invite_dialog:157) | None | Toast with action |

Fired over an open sheet or pop-up: ai_page:1035, 1061, 1089; activity_sheet:104, 116, 149, 177, 180, 277; inline_ai_popup:128, 227; note_share_sheet:242; pending_changes_sheet:149, 176; add_edit_note_page:2126.

### A6. Banners and overlays

| What | file:line | Look | New form |
|---|---|---|---|
| `OrgNoticeBanner` | 13 uses | Radius 14, soft fill, border | Notice |
| Editor error | add_edit_note_page:1498 | Full-width `errorContainer` strip | Notice |
| Move image | add_edit_note_page:1999 | Full-width `primaryContainer` strip | Notice with actions |
| Sync status | sync_status_banner:32 | Full-width strip above the nav bar | Notice, slim |
| Saved workspace data | notes_page:526 | Plain text and Retry | Notice |
| App lock | services/app_lock_gate:156 | Full-screen Stack; inline sign-out confirm, black | Keep |

### Cross-cutting flags
- **Nested:** category sheet (rename, merge, delete, menu); AI sheet (scope, insert, new chat); history (rename, delete); share (2 confirms); pending (discard); doodle (discard); dropdowns inside two dialogs.
- **Close wording:** X on 8 surfaces; "Done" on 3, in three positions; also "Keep writing", "Keep reviewing", "Later", "Discard" and a "Cancel" list row. About 15 sheets have no visible close.
- **Keyboard:** every sheet with a text field handles it. Three forms do so by hand.
- **Bottom edge:** several `notedSheet` bodies have no bottom SafeArea, so content can sit under the gesture bar. Examples: notes_page:436 and :560, ai_page:816 and :942, connections_page:125, ActivitySheet, CalendarSheet. Needs a device check.

## B. Duplicate components

| Concept | Shared (uses) | Hand-built equivalents | Visible difference |
|---|---|---|---|
| Row | `NotedListTile` 8 direct, `OrgNavTile` 31 (pure wrapper) | 51 `ListTile`, e.g. organization_members_page:182 and :490, organization_hierarchy_page:453 and :854, home_page:359, connections_page:352, activity_sheet:336. Built from Rows: home_page:282, connections_page:280, 377 and 464 | Vertical padding 0, 2, 4, 6 or 8; title weight; chevron colour |
| Card | `SurfacePanel` 26 direct, `OrgSectionCard` 31 | Panel plus manual dividers: home_page:197 and :351, widgets/my_tasks_section:79, connections_page:342, ai_page:645. Own container: settings_page:253, home_page:219 | Radius 16 or 18; divider indent |
| Button | Theme; `CustomButton` 4 | 47 Filled, 34 Outlined, 77 Text; 16 full-width `SizedBox` wrappers | Primary is black, but **sage** at connections_page:316, inline_ai_popup:199, ai_page:596 and calendar_sheet:290. Busy is a spinner or a "Sending…" label. Height 48 or 52 |
| Icon button | Theme (64 uses) | 3 filled, 4 tonal (rich_note_embed:120 and :128, note_attachments:173 and :183) | Tonal uses an unset colour; glyph sizes 14 to 24 |
| Chip, filter | `OrgFilterChip` 6 | 12 Material chips; AI scope button ai_page:512 | Category chips turn sage (add_edit_note_page:2227), others fill with text colour. Editor category chip has radius 8 (:1580) beside a stadium chip (:1606) |
| Segmented | Themed `SegmentedButton` 3 | Theme picker settings_page:351; share mode text button note_share_sheet:119 | Different patterns |
| Text field | `CustomTextField` 7, `OrgField` 5 (near copies) | 17 raw, 3 of them special (title, AI composer, OTP) | Label above, or floating inside |
| Search | None | notes_page:170, room_notes_page:399, settings_page:295, recently_deleted_page:198 | Icon 16 or 18; clear 16 or 18; one is dense |
| Avatar, stack | `NotedAvatar` 15, `LiveAvatarStack` 3 | Stack at profile_page:158 | 4px gap instead of overlap |
| Badge | `OrgRolePill` 7, `OrgStatusBadge` 3, `OrgDueDateChip` 3, `LiveBadge` 2 | widgets/note_card:105, ai_page:564; live label widgets/live_metadata | Padding 10/4, 8/5, 6/2 |
| Empty | `EmptyState` 30 | Plain text: organization_hierarchy_page:403 and :845, organization_members_page:426, organization_workspaces_page:546 and :806, room_tasks_page:491, organization_room_overview:196, settings_page:778 | Tilted-cards box against one line |
| Error | `InlineError` 36 | note_attachments:192 and :311, update_dialog:53, pending_share_actions:53, inline_ai_popup:454, add_edit_note_page:1757 and :2256 | Bare red text, no retry |
| Loading | `NoteSkeleton` 5 | 21 block spinners, 5 small ones; text at organization_room_overview:188 and room_notes_page:508 | Activity rows load as note cards |
| Page header | `PageHeading` 18, `AppBar` 24 | home_page:84, ai_page:395, sign_in_page:62, sign_up_page:66, verify_email_page:168 | AI title is 20px, others 32. "Organizations" appears twice (organization_workspaces_page:425 and :502). The 700px wrapper appears about 22 times |
| Section header | `SectionHeader` 35 | settings_page:235, organization_workspaces_page:838, notes_page:458, ai_page:902, add_edit_note_page:2292 | Uppercase, 20, 16 or 15px |
| Progress | None | organization_progress:93 and :146, organization_task_page:466, profile_page:135, settings_page:1127 | Height 8, 5, 6, 8, 4; the last has a different track |
| Note card | `NoteCard` through `NotesMasonry` (1 use) | room_notes_page:525, connections_page:252, home_page:212 and :275, calendar_sheet:318, notes_page:595 | Room notes have no preview or star. Calendar edge is sage, not the note's colour |
| Task row | None | room_tasks_page:350, organization_channel_progress_page:403, my_tasks_section:87, organization_room_overview:135, room_tasks_page:500 | Card with badges, row with badges, or plain text |
| Menu | None | See A4 | Icon, red, surface |

## C. Styling outside the theme

Counts exclude app_theme, app_tokens and app_colors, except EdgeInsets and SizedBox (all of lib).

| Pattern | Count | Worst files |
|---|---|---|
| `BorderRadius.circular(n)` | 22 | inline_ai_popup 3, welcome_capture_scene 3, then settings_page, empty_state, note_attachments, welcome_find_scene 2 each. Radius 14 (5 uses) has no token |
| `EdgeInsets` with a non-zero literal | 206 of 294 | settings_page 19, add_edit_note_page 18, ai_page 16, connections_page 11 |
| `SizedBox` literal gaps | 312 | 17 values, including 5, 7, 9, 14, 18 |
| `TextStyle(` | 37 | add_edit_note_page 10, rich_formatting_toolbar 6 |
| `Color(0x` | 12 | note_attachments 6 (ink colours), settings_page 4, inline_ai_popup 2 |
| `Duration(milliseconds` | 25 | 10 are debounces. 12 are animations: welcome files 8, app:223, main_shell:34, ai_page:174, note_card:61. 3 are in noted_ui |
| `BoxShadow` | 2 | welcome_scenes:124, welcome_find_scene:48 |

**Roles app_theme never sets.** `ColorScheme.fromSeed` derives these from sage, so they are off-palette tints:
- `primaryContainer`, `onPrimaryContainer`: add_edit_note_page:2000, 2009, 2016.
- `errorContainer`, `onErrorContainer`: add_edit_note_page:1499 and 1509; sync_status_banner:34, 48, 61, 67.
- `secondaryContainer`, used by Flutter itself: the 4 tonal icon buttons, the slider track (settings_page:459), and progress tracks with no background (add_edit_note_page:1520, settings_page:1127, note_attachments:60 and :82, rich_note_embed:91).

## D. Recommended kit (12)

| # | Component | Parameters | Replaces | Sites |
|---|---|---|---|---|
| 1 | `NotedPage` | title, subtitle, breadcrumb, actions, child | AppBar, PageHeading, width wrapper | 24 AppBars, 18 headings, 5 hand-built |
| 2 | `NotedSection` | title, action, rows or child | SectionHeader, OrgSectionCard, SurfacePanel, settings group | 92 + 1 |
| 3 | `NotedRow` | title, subtitle, leading, trailing, badges, onTap, danger, enabled | NotedListTile, OrgNavTile, ListTile, task rows | about 65 |
| 4 | `NoteCard` | note, style (grid, list, feature), author, onTap, onStar | The 6 note variants | 7 |
| 5 | `NotedButton` | label, kind (primary, secondary, quiet, danger), icon, busy, expand | CustomButton, full-width wrappers, `styleFrom` overrides | at least 20; 158 if all move |
| 6 | `NotedField` | label, controller, hint, error, secret, maxLength, lines; `.search`; `.picker` | CustomTextField, OrgField, raw fields, dropdowns | 26 + 5 |
| 7 | `NotedChip` | label, icon, selected, tone, onTap, onRemove | All chips, pills, badges | about 36 |
| 8 | `NotedStatus` | kind (loading, empty, error, notice), title, message, action | EmptyState, InlineError, OrgNoticeBanner, spinners, skeleton | about 105 |
| 9 | `showNotedSheet` | title, child, primary, size (fit, tall), canClose | Sheets and form dialogs | about 35 |
| 10 | `showNotedOptions` | title, items (label, icon, selected, danger, enabled), anchor | Menus, action sheets, pickers; anchored if `anchor` is set | 19 |
| 11 | `notedConfirm` | title, message, action, danger | Its 23 uses and 6 hand-built ones | 29; about 25 after undo-only changes |
| 12 | `notedToast` | text, actionLabel, onAction | All snackbars | 101; far fewer after removals |

**Keep outside the kit:** `NotedAvatar`, `LiveAvatarStack`, `ReferenceIcon`, `NotedMark`, `AiBlocks`, themed `SegmentedButton`.

**Fix in the theme, with no component:** set the four container roles, add progress bar height, radius and track, and add a 14px radius or retire it.

**Suggested order:** 9 to 12 first, since they fix the unsafe and hidden pop-ups. Then 3, 2 and 8, which cover the most sites. Then the rest.

## Not verified
- Toasts behind sheets, bottom-edge overlap and the overflow cases are inferred from code.
- Whether the doodle canvas fights the sheet's drag gesture.
- "About" counts include my judgement on which raw rows, chips and sheets belong to each component.
- Flutter Quill's own pop-ups and system pickers were not inspected.
