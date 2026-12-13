# Screenshot index

Folder: `C:\Users\sangh\.local\share\opencode\worktree\9a0bb2\fix\flow-reconstruction\qa-reports\2026-12-13-flow-fixes\screens`
Device: Pixel 6 AVD, Android 13 (API 33), 1080 x 2400 at 420 dpi (411 x 914 dp) unless a row says 360 dp. Captured with `adb shell screencap` from the release APK built from this branch.
Account: the signed-in account already present on the AVD. Its display name, avatar initial and email are redacted in `01-home-*` and `13-home-360-dark.png`; no other screenshot shows account details. A dedicated test account could not be created because the linked project requires email confirmation (`email_not_confirmed`).

| File | Screen | Theme | Width | What it shows |
|---|---|---|---|---|
| `01-home-light.png` | Home | Light | 411 dp | One Continue writing card, one Recent list, calendar strip, fixed nav, FAB. Greeting name and avatar redacted. |
| `01-home-dark.png` | Home | Dark | 411 dp | Same layout in dark. Greeting name and avatar redacted. |
| `02-notes-light.png` | Notes at rest | Light | 411 dp | Final build: “Your notes”, one `3 notes` result count, Ask AI above search, Filters, sort/view, trash count, three cards. |
| `02-notes-dark.png` | Notes at rest | Dark | 411 dp | Final build, same layout in dark. |
| `02b-notes-filter-light.png` | Notes with Favorites filter | Light | 411 dp | `Filters · 1`, removable Favorites chip, `0 notes match`, “No favorites yet”. |
| `03-editor-light.png` | Editor at rest | Light | 411 dp | One-line metadata, persistent attach/format/checklist/AI bar, favorite/share in More, Saved state. |
| `04-offline-dark.png` | Editor offline | Dark | 411 dp | `Waiting to sync` in the app bar with the Pending changes sheet: Retry, Save as copy, Discard. |
| `04b-pending-dark.png` | Pending changes sheet | Dark | 411 dp | The same sheet captured on its own (full-screen duplicate of `04-offline-dark`). |
| `05-teams-light.png` | Teams | Light | 411 dp | Organizations first with New organization, People, Your connections, Activity. |
| `05-teams-dark.png` | Teams | Dark | 411 dp | Same ordering in dark. |
| `06-share-dark.png` | Share sheet | Dark | 411 dp | External path “Invite a connection”, copy-as-secondary (“Copy member link”), member-only helper, “Go to Teams”, Choose people disabled with no connections. The sheet predates the final route fix; the pushed Teams page is not pictured. |
| `07-settings-light.png` | Settings, Privacy & Data | Light | 411 dp | App lock, Export all notes, Recently deleted, Remove downloaded data, Reset settings, Version 2.0.8 (11). No account header in frame. |
| `07-settings-dark.png` | Settings, Privacy & Data | Dark | 411 dp | Same section in dark. |
| `09-ai-light.png` | Noted AI | Light | 411 dp | Prompt catalog, scope chip “All notes · 3”, composer, cited-notes disclaimer. |
| `09-ai-dark.png` | Noted AI | Dark | 411 dp | Same surface in dark. |
| `10-filters-light.png` | Filters sheet | Light | 411 dp | Favorites selected, Categories, Workspaces (Default, Apala), Manage workspaces, `Clear filters`, Done. |
| `12-calendar-dark.png` | Calendar sheet | Dark | 411 dp | Created/Edited toggle, five week rows, day counts, “2 notes created”. |
| `13-home-360-dark.png` | Home | Dark | 360 dp | Home at 360 x 800 dp; no horizontal overflow. Greeting name and avatar redacted. |
| `14-editor-360-dark.png` | Editor | Dark | 360 dp | Editor at 360 x 800 dp with full `0 words` metadata, Saved state and the insert bar (mic, image, attach, checklist, `Aa`, AI). The expanded formatting toolbar is not pictured. |

## Capture notes

- Widths are density-correct. The standard captures are 1080 x 2400 at 420 dpi = 411 dp. The 360 dp pair was taken at 1080 x 2400 with `wm density 480`, which is 360 x 800 dp, and the override was removed afterwards.
- `01-home-*`, `03-editor-light`, `04-*`, `05-*`, `07-*`, `09-*`, `12-*` were captured before the last working-tree edits (sign-out guard, Show new note lookup, Notes empty state, share route). Their screens are unaffected by those edits; the changed screens were recaptured after the final build (`02-*`, `02b-notes-filter-light`, `10-filters-light`).
- `02b-notes-filter-light` is the filtered empty state. The recovery action `Clear filters` is visible in `10-filters-light`; each active chip also has its own X. With a search active, the empty state switches to `Clear search`; that exact state is covered by the widget tests rather than a separate emulator shot.
- `01-home-*` and `13-home-360-dark` contain redaction blocks over the account display name and avatar initial. No email or token is visible.
- The 360 screenshots use the 360 x 800 dp test size; the one-line editor metadata row scrolls horizontally if the word count is clipped on smaller heights.
- Seed data is 3 notes, 2 categories (Personal, Default workspace) and no favorite. Live notes, organization rooms and three tasks could not be seeded; see below.

## Required screenshots that could not be captured

- **Update center (required 8):** this local build has no beta update channel configured (`NOTED_UPDATE_CHANNEL` is empty), so the update coordinator does not run and Settings correctly hides Check for updates and Release history. The widget goldens `test/goldens/update_390_light.png` and `update_390_dark.png` show the page and were updated and inspected.
- **My tasks and Activity on Home/Teams:** migrations `20261213000002`–`20261213000005` are applied to the linked project and `my_organization_tasks()` exists (an anon call returns `42501`, the expected authenticated-only denial). My tasks is hidden because this account has no organization tasks; the Activity header remains with no rows. A real seeded row needs a second confirmed account and an organization role grant.
- **Live note, organization room note, three seeded tasks:** the RPCs are deployed, but seeded content still requires a second confirmed account and an organization role grant. The linked project blocks new sign-ins with `email_not_confirmed`, so the existing signed-in account was used and its identity is redacted.
- **Settings with six subpages (required 7):** the subpage split (fix 22) is deferred; `07-*` shows the Privacy & Data section of the current Settings page, not six pages.
- **AI streamed answer (required 9):** `09-*` shows the prompt catalog and scope chip with no conversation in progress. A live answer needs a configured AI provider and a streamed request; the existing AI widget tests cover the stream state.
- **Light share sheet and light 360 pair:** the share sheet labels are visible in the dark sheet, but the pushed Teams route is not pictured; the route is covered by code review, not by this screenshot. The light variants and the 360 light pair were not re-captured. This is a documentation gap, not a behavior difference.








