# Copy and decoration audit, C:\dev\noted (branch feat/one-line-logo)

**Coverage**
- I searched every listed file for text and read the layout code of the main screens. I did not read every line of all 23k. The search skipped lines containing `Key('...')`, so a string on such a line could be missing.
- I viewed 36 of the 49 light screenshots. Not viewed: 02, 03, 05, 06, 07, 12, 13b, 14, 18, 22, 24, 25, 34. No dark images viewed.
- Paths are under `C:\dev\noted\lib\`. V = views, W = widgets, S = services.
- "Cut?" means my judgment; the owner should decide.

## 1. Tables

### Getting in
| Element (exact text) | Where | Verdict | New text or reason |
|---|---|---|---|
| "Write and edit notes offline. Add checklists, sketches or voice memos." | V/welcome_page.dart:31 | Shorten | "Notes, checklists, sketches and voice memos, even offline." |
| "Invite people into a live note with edit or view access and watch ideas take shape in real time." | V/welcome_page.dart:45 | Shorten | "Share a live note and edit it at the same time." |
| "Continue →" | V/welcome_page.dart:305 | Shorten | "Continue" |
| Mock toolbar icons and second timer (0:14 appears twice) | V/welcome_capture_scene.dart:299, 368 | Cut | Decoration; repeats the memo row |
| "3 results"; "Example · Search results" | V/welcome_find_scene.dart:72, 91 | Cut first | Keep the "Example" label (DESIGN.md:74) |
| "Sign in to pick up where you left off." | V/sign_in_page.dart:64 | Cut | Filler |
| "Start your notebook" | V/sign_up_page.dart:65 | Shorten | "Create your account" |
| "It takes less than a minute." | V/sign_up_page.dart:68 | Cut | Filler |
| Hints "Your email address", "Your password", "Your name", "Re-enter your password" | V/sign_in_page.dart:77, 90; V/sign_up_page.dart:84, 100, 134 | Cut | Repeat the visible label. Keep "At least 8 characters" (:113) |
| "We’ll send a password reset link to your email." | V/sign_in_page.dart:248 | Cut | Button says "Send reset link" |
| "It may have expired, been used already or been replaced by a newer one. To reset your password, request a new link." | V/sign_in_page.dart:250 | Shorten | "It may have expired or been used. Request a new one." |
| "It may have been used already, or requested on another device. To reset your password here, request a new link." | V/sign_in_page.dart:252 | Shorten | "It may be used, or from another device. Request a new one here." |
| "Verification code" above the boxes | V/verify_email_page.dart:180 | Cut | Title and sentence already say it; semantic label stays (:214) |
| 36px lock icon under the logo | S/app_lock_gate.dart:171 | Cut | Two stacked symbols |
| "Use your fingerprint, face or device PIN to continue." | S/app_lock_gate.dart:179 | Cut | The button opens the system prompt |

Keep: errors, "Sign out? Downloaded notes stay…" (S/app_lock_gate.dart:195), tour pause control, Skip.

### Home
| Element | Where | Verdict | New text or reason |
|---|---|---|---|
| "SATURDAY, JANUARY 2" eyebrow | V/home_page.dart:84 | Cut | Week strip already marks today |
| "Good afternoon, Maya." | V/home_page.dart:88 | Keep | Only page title; drop the full stop |
| "5 notes this week" | V/home_page.dart:100-106 | Cut | Dots show it; Profile has a second count |
| Calendar icon beside "Calendar" | V/home_page.dart:120 | Cut | Label is enough |
| "Continue writing" over an empty state | V/home_page.dart:184 | Cut | Nothing to continue |
| "A blank page" / "Capture your first idea." | V/home_page.dart:186-187; V/notes_page.dart:288-289 | Shorten | "No notes yet", no message |
| "Projects · edited 12 min ago" | V/home_page.dart:249 | Shorten | "12 min ago"; optionally move below the title |
| Chevrons on the continue card and recent rows | V/home_page.dart:270, 312 | Cut | Whole card is clearly tappable |
| "My tasks · 1 open" | W/my_tasks_section.dart:73-74 | Shorten | "My tasks" |
| "Northwind Studio · Release checklist · Jan 4" | W/my_tasks_section.dart:93 | Shorten | "Release checklist · Jan 4" |
| Chevron on task rows | W/my_tasks_section.dart:100 | Cut | Same reason |
| Activity section: heading, bell on every row | V/home_page.dart:344-376 | Cut? | Header bell (:72) opens the same sheet; rows open the sheet, not the item (:373) |

Keep: live badge, recent colour dots, "See all".

### Notes, trash, calendar, previews
| Element | Where | Verdict | New text or reason |
|---|---|---|---|
| "Your notes" | V/notes_page.dart:155 | Shorten | "Notes", matches the tab |
| "Ask AI" on its own row | V/notes_page.dart:162-168 | Cut | AI has a tab; breaks DESIGN.md:64 (sparkle only on tab and editor button) |
| "6 notes" | V/notes_page.dart:144 | Cut when idle | Show only during search or filtering |
| Red count badge on trash | S/recently_deleted_page.dart:54-57 | Cut | Reads as an alert and covers the icon; keep the count in the tooltip |
| "Filters · 2" plus removable chips | V/notes_page.dart:222 | Shorten | "Filters" |
| "Shared with you · 1" | V/notes_page.dart:262 | Shorten | "Shared with you" |
| Workspace pill on cards | W/note_card.dart, beside the category (:94) | Cut? | Both truncate ("PROJE…", "Prod…"); DESIGN.md:74 requires it |
| "No content yet" | W/note_card.dart:147 | Cut | Blank is clear |
| "Show" label | V/notes_page.dart:458 | Cut | Segments explain themselves |
| Icons on workspace filter rows | V/notes_page.dart:491, 499, 509, 542 | Cut | Same icon repeated |
| "Assign a note to this workspace, or show every workspace." / "Notes assigned to another workspace stay out of Default." | V/notes_page.dart:297-298 | Cut | Button covers it |
| "Clear the Favorites filter, then tap the star on any note to keep it here." | V/notes_page.dart:312 | Shorten | "Tap the star on a note." |
| "Open a note, tap Share, and invite people to edit with you." | V/notes_page.dart:325 | Shorten | "Share a note to edit it together." |
| "Move to Recently deleted?" dialog | V/notes_page.dart:419-422; V/add_edit_note_page.dart:2911-2914 | Cut | Undo already exists; DESIGN.md:76 says no confirmation. Keep the room archive version, it affects others |
| "Deleted notes stay here for 30 days, then they are permanently deleted." | S/recently_deleted_page.dart:188 | Shorten | "Notes are permanently deleted after 30 days." |
| "Notes you delete show up here for 30 days before they are gone for good." | S/recently_deleted_page.dart:242 | Cut | Shown together with the line above |
| "Projects · 28 days left" | S/recently_deleted_page.dart:278 | Shorten | "28 days left" |
| "3 notes · 2 active days" | W/calendar_sheet.dart:130 | Cut | Statistic nobody acts on |
| "Show notes by" | W/calendar_sheet.dart:154 | Cut | "Created / Edited" is enough; keep as semantic label |
| Dot legend "1 note", "3+ notes" | W/calendar_sheet.dart:261-265 | Cut | Self-evident |
| "2 notes created" / "Nothing written" | W/calendar_sheet.dart:281-282 | Cut | List is directly below |
| "A quiet day. Tap + to write something for it." | W/calendar_sheet.dart:310 | Shorten | "No notes" |
| Sage bar on day rows | W/calendar_sheet.dart:~321 | Cut | Not the note's colour |
| "Shared note preview" | V/shared_note_preview_page.dart:77 | Shorten | "Preview" |
| "Read-only · Accept to save an independent copy" | V/shared_note_preview_page.dart:209 | Cut | Button says "Accept copy" |
| "A note was shared with you", eyebrow "Sign in to open it" | V/note_link_page.dart:78 | Cut eyebrow | Button and body repeat it |
| Eyebrow "Shared note" | V/note_link_page.dart:135 | Cut | Same as the app bar (:120) |
| "3 changes waiting to sync. Saved on this device and uploaded when you’re back online." | W/sync_status_banner.dart:57 | Shorten | "3 changes saved on this device, waiting to sync." |
| "2 changes need attention. Tap to review them." | W/sync_status_banner.dart:56 | Shorten | "2 changes need attention." |
| Clock icons | W/sync_status_banner.dart:45; W/pending_changes_sheet.dart:227 | Cut | Text already says waiting |
| WorkspaceFilterBar | W/workspace_filter_bar.dart | Remove | No references in lib |

Keep: saved-workspace-data notices (:530), all discard, delete and empty-trash wording.

### Editor and its sheets
| Element | Where | Verdict | New text or reason |
|---|---|---|---|
| "Synced" / "Saved" | V/add_edit_note_page.dart:1244-1245 | Shorten | Check icon only. Keep text for Offline, Conflict, Unsaved, Waiting to sync |
| "Default" workspace chip | V/add_edit_note_page.dart:1618 | Cut when Default | Put it in More. It is always shown on purpose to avoid a layout jump, so test that |
| Calendar icon and "Jan 2, 2027" | V/add_edit_note_page.dart:1671-1678 | Cut | More already has "Edit date" (:1439) |
| "49 words" | V/add_edit_note_page.dart:1702 | Keep? | User setting, on by default (models/settings_model.dart:11); consider off |
| "Live with Jordan & Priya" | V/add_edit_note_page.dart:1711 | Cut | Avatars in the app bar; clipped at 390px |
| "Jordan is here" | V/add_edit_note_page.dart:1906 | Shorten | Show only "is typing…" |
| Layers icon; "Read-only" pill | V/add_edit_note_page.dart:1538, 1567 | Cut | Status already says "Read-only" (:1232) |
| "View only. Edits are not saved. Ask the owner for edit access." | V/add_edit_note_page.dart:1493 | Shorten | "View only. Edits are not saved." |
| "Manage categories" list | V/add_edit_note_page.dart:2292-2317 | Cut | Lists every category twice; move actions to one "Edit" mode |
| "Invite people to this exact note. Edits sync in real time." | W/note_share_sheet.dart:116 | Cut | Access labels explain it |
| "Each person receives their own independent copy. Their edits won’t change yours." | W/note_share_sheet.dart:117 | Shorten | "They get their own copy. Their edits won’t change yours." |
| "Member links only work for people who already have access. Invite a connection to add someone new." | W/note_share_sheet.dart:250 | Shorten | "Only people with access can open this link." |
| "Access retained from an earlier connection" | W/note_share_sheet.dart:212 | Shorten | "Still has access" |
| 34px tinted sparkle tile | W/inline_ai_popup.dart:~260-268 | Cut | Title says Noted AI |
| "Based on your selection", "How should it sound?", "Choose an edit for your selection" | W/inline_ai_popup.dart:283-287 | Cut | Repeat the titles |
| Ten tone descriptions, e.g. "Warm and approachable" | utils/ai_prompts.dart:62-71 | Cut | Tone names are enough |
| Tone row chevron; arrow between Before and After | W/inline_ai_popup.dart:421, 488 | Cut | Tones run at once; labels give the order |

Keep: conflict review text (:3007), unsaved-changes dialogs, "Up to 5 minutes", image move banner.

### Noted AI
| Element | Where | Verdict | New text or reason |
|---|---|---|---|
| "What do you need from your notes?" | V/ai_page.dart:637 | Cut | Second title under "Noted AI" |
| "Answers use only the notes you choose and cite them. Nothing changes until you save it." | V/ai_page.dart:641 | Shorten | "Uses only the notes you choose. Nothing is saved until you save it." |
| Six action descriptions, e.g. "Key points, context and outcomes" | utils/ai_prompts.dart:10, 16, 22, 28, 34, 38 | Cut | Titles are clear; the list then fits one screen |
| Chevrons and dividers on actions | V/ai_page.dart:649-650 | Cut | They run, they do not navigate |
| Document icon in the scope button | V/ai_page.dart:530 | Cut | Label and dropdown arrow suffice |
| "AI can be wrong. Check the cited notes." | V/ai_page.dart:604 | Keep | Accuracy |
| "Draft answer · not saved" | V/ai_page.dart:673 | Shorten | "Not saved" (DESIGN.md:80 needs a label) |
| "Based on 1 note" | V/ai_page.dart:719 | Shorten | "Sources" |
| Chips "Extract action items", "Find related notes" after every answer | V/ai_page.dart:378-379 | Cut | Same two every time, even after action items |
| "Insert into note?" dialog | V/ai_page.dart:744-746 | Cut | Undo is offered (:750) |
| "Reading your notes and drafting an answer…" | V/ai_page.dart:362 | Shorten | "Reading your notes…" |
| "Noted AI only uses the notes you pick here." | V/ai_page.dart:842 | Cut | Title asks the same; keep the limit text (:841) |
| Icons on scope rows | V/ai_page.dart:871-894 | Cut | Decorative |
| "For this note" | V/ai_page.dart:630 | Cut | Field says "Ask about this note" |
| History icon per chat; "From the editor" | V/ai_page.dart:983, 986 | Cut | Same icon every row |

Keep: "Noted AI is off" consent text (:259), "Not saving" and its tooltip, "Some cited notes are no longer available."

### Teams and organizations
| Element | Where | Verdict | New text or reason |
|---|---|---|---|
| "2 connections · organizations first" | V/connections_page.dart:183 | Cut | Describes the layout |
| Heading "Organizations" over row "Organizations" | V/connections_page.dart:185 | Cut heading | Same word twice |
| "Team rooms, notes and tasks" | V/connections_page.dart:190; V/workspaces_page.dart:251 | Cut | Description |
| "New organization" / "Name it, then add a room" | V/connections_page.dart:198-200 | Cut row | Opens the same page as the row above; that page has + |
| Mail icons | V/connections_page.dart:226, 380, 467 | Cut | Decorative |
| "3 people · edited 12 min ago" | V/connections_page.dart:261 | Shorten | "12 min ago"; avatars show people |
| "Your connections" | V/connections_page.dart:333 | Cut | Put the list under "People" |
| "Better together" / "Invite someone by email to share ideas and write together." | V/connections_page.dart:338-340 | Shorten | "No connections yet" / "Invite someone by email." |
| "Sent requests" and "Sent invitations" | V/connections_page.dart:373, 460 | Shorten | One "Sent" section |
| "Activity" heading, row, "Requests, copies and team updates" | V/connections_page.dart:408-413 | Shorten | One "Activity" row, no heading or subtitle |
| App bar "Organizations" plus page heading | V/organization_workspaces_page.dart:425, 503 | Cut one | Identical title |
| "2 active organizations" | V/organization_workspaces_page.dart:506 | Cut | List is visible |
| "Paste the code or link you received" | V/organization_workspaces_page.dart:532 | Cut | Dialog explains it (:972) |
| "Your organizations" | V/organization_workspaces_page.dart:537 | Cut | Third "organizations" |
| "Archived" subtitle under an "Archived" heading | V/organization_workspaces_page.dart:571, 778; V/organization_hierarchy_page.dart:824; V/room_tasks_page.dart:502; V/room_notes_page.dart:672 | Cut | Heading or title says it |
| App bar "Organization", "Room", "Channel", "Task" | V/organization_workspaces_page.dart:425; V/organization_hierarchy_page.dart:503; V/organization_task_page.dart:286 | Cut | Put the real name in the app bar and drop the page heading |
| "Owner" pill | V/organization_workspaces_page.dart:601 | Cut | Members shows roles |
| "Owner · access inherited" pill | V/organization_hierarchy_page.dart:423-424, 683 | Cut | Permission jargon; show only for viewers |
| "Counts tasks in the 2 rooms you can access." | W/organization_progress.dart:315 | Cut | Explains a number nobody questioned |
| "1 of 4 active tasks completed" | W/organization_progress.dart:87 | Shorten | "1 of 4 done" |
| Five-number grid: Active, To Do, In Progress, Completed, Overdue | W/organization_progress.dart:104-109 | Cut | Three of the five repeat lines above it |
| "Updates across rooms, notes and tasks", "Group rooms and manage shared access", "Edit name and description" | V/organization_workspaces_page.dart:668, 698, 706 | Cut | Descriptions |
| "Pause member access without deleting content" | V/organization_workspaces_page.dart:716 | Keep | Access loss |
| "Permanently delete after removing all other members" | V/organization_workspaces_page.dart:726 | Keep | Permanent deletion |
| "Create a room for each team or project. It holds their notes and tasks." | V/organization_workspaces_page.dart:825 | Shorten | "A room holds a team’s notes and tasks." |
| Organization name in app bar and breadcrumb on Channels | V/organization_hierarchy_page.dart:500, 662 | Cut breadcrumb | Same name twice |
| "Channels group rooms, for example by department. People see channel names only when there are two or more." | V/organization_hierarchy_page.dart:666 | Shorten | "Channels group rooms. Names show once there are two." |
| "Available channels" | V/organization_hierarchy_page.dart:783 | Cut | Under "Channels"; move "New channel" to the app bar |
| "View-only access" beside the Viewer pill | V/organization_hierarchy_page.dart:686 | Shorten | One "View only" |
| "Channel managers, and organization owners or admins, can invite members…" / "Room managers can invite members and set room access." | V/organization_hierarchy_page.dart:697-698 | Cut | Tells people what they cannot do |
| "Active counts, overdue tasks and room filters" | V/organization_hierarchy_page.dart:767 | Cut | Description |
| Note icon on room rows | V/organization_hierarchy_page.dart:810, 822 | Cut | DESIGN.md:78 forbids it |
| Channel access helper | V/organization_hierarchy_page.dart:394 | Shorten | "Applies to every room in this channel." |
| Room access helpers (three variants) | V/organization_hierarchy_page.dart:396-399 | Shorten | "Some people also have access from outside this room." |
| "… · Direct channel grant", "… · Direct room grant" | V/organization_hierarchy_page.dart:439-440 | Shorten | Role only, e.g. "Member" |
| "No direct grant" | V/organization_hierarchy_page.dart:444-445 | Shorten | "No access". Unverified: confirm the backend gives no other access |
| "No scoped invitations yet." | V/organization_hierarchy_page.dart:848 | Shorten | "No invitations yet." |
| Checked-box icon on open tasks; note icon on notes | W/organization_room_overview.dart:136, 150 | Cut | Tick makes open tasks look done |
| "3 notes", "4 tasks" eyebrows | V/room_notes_page.dart:371; V/room_tasks_page.dart:279 | Cut | List is visible |
| "New room note" row, "Shared with everyone in this room" | V/room_notes_page.dart:386-388 | Cut | App bar already has + (:271) |
| "New task" row, "Create and assign a task in this room" | V/room_tasks_page.dart:294-298 | Shorten | Replace with an app bar + |
| "View-only access. You can read notes in this room." / "…You can review task status and checklists." | V/room_notes_page.dart:378; V/room_tasks_page.dart:286 | Shorten | "View only" |
| Chevron; "Linked note" on task cards | V/room_tasks_page.dart:378, 424 | Cut | Seen on opening |
| Icons and borders in status and due pills | W/organization_ui.dart:239-249, 334 | Cut | Plain text; red only for overdue |
| Status pill above the Status field | V/organization_task_page.dart:347 | Cut | Field (:405) or notice shows it |
| Due chip above the Due date row | V/organization_task_page.dart:349 | Cut | Same date; colour the row red if overdue |
| Checklist progress bar | V/organization_task_page.dart:466 | Cut | "1/2" is in the heading |
| "Break this task into steps for your team." card | V/organization_task_page.dart:475-480 | Cut | "Add item" is in the heading |
| "24/200", "68/10000" counters | V/organization_task_editor.dart:136, 149 | Cut | Show only near the limit |
| "4 members" | V/organization_members_page.dart:348 | Cut | List is visible |
| "As the owner, you can't leave this organization. Transfer ownership to another member below, or delete it…" | V/organization_members_page.dart:361 | Shorten | "Transfer ownership before you leave." |
| "Only owners and admins can invite members or change roles." | V/organization_members_page.dart:371 | Cut | Controls are absent |
| Role pills in rows | V/organization_members_page.dart:199, 498 | Shorten | Plain muted text |
| "Invite member" row, "Invite directly in Noted or by email" | V/organization_members_page.dart:412-418 | Cut | Same action in the heading (:406) |
| "Remove your own membership" | V/organization_members_page.dart:395 | Cut | Confirmation states the loss |
| "Verification required"; "Organization invitation" eyebrows | V/organization_invitation_page.dart:208, 373 | Cut | Use the second as the app bar title |
| "Organization details stay hidden until your verified account is signed in." | V/organization_invitation_page.dart:221 | Cut | Line above is enough |
| "Organization access"; three icons | V/organization_invitation_page.dart:360, 409, 422, 437 | Cut | Keep scope text for rooms and channels |
| "If … has a verified Noted account, the invitation is already in their Activity. You can also send this message." | W/organization_invite_dialog.dart:146 | Shorten | "It’s in their Activity if they use Noted. You can also send this." |

Keep: room breadcrumbs, role summary, expiry and "Signed in as" on invitations, all revoke, remove, leave, archive and transfer confirmations, "Noted won’t show this code again."

### Profile and Settings
| Element | Where | Verdict | New text or reason |
|---|---|---|---|
| "Profile" heading | V/profile_page.dart:70 | Cut | Tab label and name below |
| "Private folders for your own notes" | V/profile_page.dart:96 | Cut | Description |
| "Writing summary" / "3 notes this month · 82 words written this month" | V/profile_page.dart:102-104 | Cut | Vanity numbers |
| "What you write about" bars | V/profile_page.dart:106-147 | Cut? | No action; unaligned bars |
| "Writing with" / "… in live notes" | V/profile_page.dart:154-173 | Cut | Link to Teams |
| "Private to your account" / "Personal workspaces" | V/workspaces_page.dart:206-207 | Cut | App bar says "Workspaces" |
| "3 notes without another workspace" | V/workspaces_page.dart:214 | Shorten | "3 notes" |
| "1 notes" | V/workspaces_page.dart:223 | Shorten | "1 note" (plural bug) |
| Row icons | V/workspaces_page.dart:215, 224 | Cut | Repeated |
| "Shared spaces" section | V/workspaces_page.dart:245-251 | Cut | Organizations live in Teams |
| "Email" row | V/settings_page.dart:331-332 | Cut | Same address in the card above (:326) |
| Icon on every group heading | V/settings_page.dart:238 | Cut | 9 decorative icons |
| "How much preview each note card shows", "Minimize animations and transitions", "Activity markers in the week strip", "Show AI in the tab bar and editor", "List the notes each answer is based on", "For new collaborators", "A short Sunday summary" | V/settings_page.dart:490, 495, 555, 565, 586, 622, 655 | Cut | Restate the label |
| "Let others see when you’re in a live note" | V/settings_page.dart:627 | Keep | Privacy |
| "Assigned tasks and access changes" | V/settings_page.dart:642 | Keep | Says which emails |
| "Silence notifications 10 pm – 7 am" | V/settings_page.dart:660 | Shorten | "10 pm – 7 am" |
| "Require fingerprint or PIN to open" | V/settings_page.dart:667 | Cut | "App lock" is clear |
| "JSON data only; attachment files are excluded. No automatic restore." | V/settings_page.dart:678 | Shorten | "JSON, without attachments. Can’t be restored automatically." |
| "6 notes" on export | V/settings_page.dart:679 | Cut | Count repeated |
| "Restore or permanently delete notes" | V/settings_page.dart:690 | Cut | Label is clear |
| "Clear note copies, cached workspaces and room drafts from this device" | V/settings_page.dart:698 | Shorten | "Notes, workspaces and room drafts on this device" |
| "Settings apply instantly and sync across your devices." | V/settings_page.dart:802 | Cut | Expected behaviour |
| "Channel: beta"; "Published beta releases"; " · Beta" | V/updates_page.dart:65, 80; W/update_dialog.dart:13 | Cut | "Beta" three times |
| "The APK opens in your browser. After downloading, open it and finish installation in Android. Your notes stay in Noted." | W/update_dialog.dart:52 | Shorten | "Downloads in your browser. Open the file to install. Your notes stay." |
| Actor name line | W/activity_sheet.dart:379 | Shorten | Put it in the title |
| Chevron on activity rows | W/activity_sheet.dart:395 | Cut | Rows are clearly tappable |

Keep: "AI never changes a note without your approval." (:606), text-size sample, all log out, delete account and reset wording.

### Shared component
| Element | Where | Verdict | Reason |
|---|---|---|---|
| EmptyState: two tilted coloured cards, a border, a required message | W/empty_state.dart | Cut art and border, make the message optional | Uses note colours as decoration, against DESIGN.md:35. 30 call sites |

## 2. Patterns
1. **Static descriptions under labels: 46.** 16 navigation rows, 14 settings, 6 AI actions, 10 tones. Source: `subtitle:` and `desc` literals plus `ai_prompts.dart`, skipping values, "Archived" and the unused filter bar.
2. **Two titles on one page: 10 of 13 files.** Files that use `PageHeading` and also set an `AppBar` title.
3. **Eyebrow above the heading: 10.** Every `metadata:` call site. Home's date is an 11th, built by hand.
4. **Box around a single row: 12.** Panels with one fixed row: connections:409, org workspaces:510 and 527, hierarchy:762, members:386 and 412, room notes:383, room tasks:291, workspaces:246, profile:155, settings:318, task editor:206.
5. **Same fact or action twice in one view: 16.** Counted from the tables: progress totals (3), task status, task due date, settings email, viewer label, read-only label, live collaborators, invite member, new room note, "Archived" (5).
6. **Chevrons: 16 call sites.** Uses of the `'next'` icon, minus its definition and the calendar's month button. Keep them for settings and navigation rows only.

## 3. Ten biggest cuts, ranked
1. One title per page: real name in the app bar, no page heading (10 files).
2. Progress card: percent, "1 of 4 done", overdue and bar; remove the number grid (organization, room, channel progress).
3. Static row descriptions, all except access, deletion, privacy and export.
4. AI start screen: remove the second title, six descriptions, dividers and chevrons.
5. All eyebrows, including Home's date.
6. Teams: remove the eyebrow, doubled "Organizations", duplicate "New organization" row and boxed Activity section.
7. Editor top row: category, plus workspace only when set.
8. Notes header: remove the "Ask AI" row, idle count and red trash badge.
9. Profile: remove the three statistics and people sections.
10. Boxed "New…" and "Invite member" rows, replaced by app bar or heading actions.

## Before you edit
- **DESIGN.md needs updating** if you accept the workspace pill cut (line 74) or the new AI labels (line 80).
- **Existing DESIGN.md breaches:** the Notes sparkle (64), delete confirmations (76), icons on room rows (78).
- **Tests containing affected copy:** `test/organization_work_test.dart` ("active tasks completed", "Counts tasks in the", "New room note"), `test/organization_invitation_delivery_test.dart` ("access inherited", "No direct grant"), `test/room_draft_recovery_test.dart` ("New room note"). I searched 20 phrases only, so expect more.
- **Possible false statement:** an invitation with no expiry date shows a fixed "Expires in 7 days" (V/organization_invitation_page.dart:363). I did not check whether the backend can return none.
