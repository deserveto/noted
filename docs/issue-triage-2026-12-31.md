# Open issue triage, 31 December 2026

Checked against `main` at `eac35f4` (beta 2.0.9 build 12). This replaces the 11 December triage of #85–#91, which was written before PR #92 delivered them.

## Result

| Issue | Request or problem | On 2.0.9 | Priority | Now |
| --- | --- | --- | --- | --- |
| #85 | Organization workspace | Done in PR #92 | – | Close |
| #86 | Channels and rooms | Done in PR #92 | – | Close; #100 continues the structure question |
| #87 | Invitations and roles | Done in PR #92 | – | Close; email button tracked in #103 |
| #88 | Room notes | Done, search missed note text | P2 | Fixed, close |
| #89 | Tasks and checklists | Done, small defects | P3 | Fixed, close |
| #90 | Channel progress | Done, percentage wrong under a status filter | P2 | Fixed, close |
| #91 | Organization activity | Done, frozen note titles and shared email switch | P2 | Fixed, close |
| #99 | Password reset signs in without asking for a password | Confirmed, introduced by PR #97 | P1 | Fixed |
| #100 | Organization > Rooms without channels | Not done | P2 | Progress added; structure needs an owner decision |
| #101 | No Undo for inline images | Confirmed | P2 | Fixed |
| #102 | Offline edits duplicate text | Confirmed, and text could be lost | P0 | Fixed |
| #103 | Invitation options and dead email button | Confirmed | P1 | Fixed except the website itself |

## Causes

- **#102**: a queued save kept its first starting point while new typing was folded into it. If the upload was running, or its answer was lost, the next sync inserted the same text again. It affected personal notes as well as shared ones. Queued writes are now frozen once sent, and each carries an operation ID the server applies once.
- **#99**: the new-password sheet opened while the profile was loading. When the profile arrived, the sign-in step closed every open route, including the sheet.
- **#103**: `NOTED_APP_URL` points to a parked domain. Clearing it would break connection invitations, so web links now need `NOTED_WEB_LINKS_ENABLED=true`.

## Defects found that had no issue

- Renaming a category was dropped for notes that had changed elsewhere.
- Discard in Pending changes kept showing the discarded text.
- A recovered room draft could overwrite other people's edits, and opening a new room note erased the draft it should have offered.
- One note the server kept failing on could hold back other queued notes, and an edit could be queued under another account after a quick account switch.
- Replacing an image left the attachment buttons disabled, and a failed replacement could redirect the next added image.
- Transferring ownership unassigned the new owner's tasks and revoked their invitations.
- One person could not be invited to two rooms at once.
- Links that opened the app from a closed state were dismissed when the session was restored.
- Expired and reused reset links failed without a message.
- Organization paths stacked over several lines, and live avatars were cut off.

## Owner decisions

1. **#100**: keep channels as optional department groups, so a small organization sees only rooms, or remove them. Removing them converts every Channel Manager to a room manager, rewrites the access rules and breaks installed versions. Recommended: optional groups.
2. **#103**: host a page at the invitation domain that opens `noted://app/org-invite/<code>`, then set `NOTED_WEB_LINKS_ENABLED=true`.
3. **#102**: body text is merged automatically and both versions are kept. Reviewing overlapping body edits side by side would be a new feature.

## Release order

1. Migrations `20261231000001`, `20261231000010`–`14`, `20261231000020`–`23`.
2. Edge Functions `organization-invitations`, `connections`, `scheduled-maintenance`.
3. The app. It also works against the current backend, without the new server features. Until the first migration is applied, a save whose answer is lost can still repeat.

Version 2.0.9 keeps working after the migrations.
