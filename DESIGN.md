# Noted design system

The approved reference is `C:/dev/NotedUIRevised`, supplied on 2026-10-26. Its layout, typography and interaction direction replace the former Roboto/pin/circular-FAB design. The Noted name stays; the logo is described below.

Noted is a professional tool for individuals and teams at work: meetings, projects, decisions, tasks and shared knowledge. Copy, examples and AI actions speak to that use; education framing (lectures, study decks, flashcards, exams) is out of scope.

Dial: ENERGY 1 / RHYTHM 2 / MOTION 1. Calm and quiet, with one sage accent per screen.

## Logo

The logo is an "n" written in one line, chosen on 2027-01-02. Sources: `docs/assets/logo/noted-mark.svg` and `noted-icon.svg`.

- Inside the app, use `NotedMark`: the bare "n" in the theme's text colour, with no tile, border or wordmark beside it.
- The app icon is the same "n" in #F8F7F2 on a #2F2F2F tile. Android resources are `drawable-anydpi-v26/app_icon.xml` (adaptive and themed icons), `drawable/app_icon.xml` (Android 7) and `drawable/splash_icon.xml` (bare mark per theme).
- Do not add effects, outlines or a second colour, and do not redraw the stroke at another weight.

## First screens

Welcome is one screen, not a tour. Note cards fall into place, then one pen stroke writes the "n" and runs on through the cards. It plays once (2.4 s), both buttons work from the first frame, and Reduce motion shows the finished picture. The headline is "Write it down. Work on it together."

Sign in, sign up and email verification all use `AuthPage`: a sheet of note paper (`AppColors.paperTint`: blue, yellow, mint) with the form low on the page, the logo large behind the title, and a `PenLine` that fills as fields become valid. With the keyboard open, the main button stays visible and the large logo and the bottom link step aside. Ask for a password once; the eye button is how people check it. A complete 6-digit code submits by itself.

`PenLine` means progress towards done: a form, a code, a checklist, a room's tasks. Finishing something crosses it out with the same pen (`StruckText`). Use it for that only, never as decoration.

## Tokens

| Role | Light | Dark |
|---|---|---|
| Background | #F8F7F2 | #1B1E1C |
| Surface | #FFFFFF | #242926 |
| Text | #2F2F2F | #F1EEE4 |
| Muted | #666662 | #A3A89F |
| Border (decorative) | #E4E0D7 | #343A36 |
| Field outline | #8A867E | #767D76 |
| Control outline | #7A766E | #7E8680 |
| Sage | #497665 | #86B7A3 |
| Soft | #EFEDE5 | #2C322E |
| Yellow | #FFD66B | #FFD66B |
| Danger | #B83B3B | #E57373 |

Border is decorative (cards, dividers). Anything a person types into or toggles uses Field outline or Control outline, which keep 3:1 against background, surface and soft in both themes.

Color keys are `blue`, `pink`, `mint`, `yellow`, `peach`, `lav`. Light: #CFE6FF, #FFC5D7, #D6F8D4, #FFEDAD, #FFD5C8, #D9CCFF. Dark: #2F3C48, #47343B, #2F4232, #45402B, #48372F, #3A3549. Note colours identify notes only; they are not decoration for icons or buttons. Favorite stars use `AppColors.starFor` (#9A6200 light, #E8A93A dark). Current-user fallback avatar uses yellow; collaborators derive stable note colours from their UID through `NotedAvatar`, per theme. Real photos take precedence.

All colors live in `lib/utils/app_colors.dart`; both themes are composed in `app_theme.dart`. Use semantic ColorScheme roles in views; no hex literals in views. Persist a note's color; do not change it when sorting/filtering.

Theme defaults to System. The last applied theme is stored on the device (`ThemePreferenceStore`) and read before the first frame; account settings replace it only after they load, so a cold start never flashes the other theme. Android 12+ receives the choice so the system splash matches. System bars are transparent and edge-to-edge in both themes.

## Type and shape

DM Sans is the only typeface, shipped as static 400/500/600/700 files built from the bundled variable font by `tools/fonts/build_dm_sans_static.py`; each keeps the `opsz` axis, which tracks the rendered size. Do not request other weights. Headlines use one weight and one colour, with no serif or italic accent words. Font licenses are in `assets/fonts/`.

Use Theme text roles, not raw sizes:

| Role | Size / weight / tracking | Use |
|---|---|---|
| headlineLarge | 34 / 600 / -1 | Hero |
| headlineMedium | 32 / 600 / -0.8 | Page titles |
| headlineSmall | 24 / 600 / -0.5 | Intro lines, large sheets |
| titleLarge | 20 / 600 / -0.3 | Section and dialog titles |
| titleMedium / titleSmall | 16 / 600, 15 / 600 | Card titles, list headers |
| bodyLarge / bodyMedium | 15 / 400, 14 / 400 | Reading text |
| bodySmall | 12 / 400, muted | Metadata |
| labelLarge | 15 / 500 | Buttons |
| labelMedium | 12 / 600 / +0.6 | Short uppercase labels (category, settings groups) |
| labelSmall | 12 / 500 | Navigation and chip labels |

Functional text is never below 12px. Editor body uses the user's 14–20px preference with line height 1.7; H1 28, H2 23, H3 19, all 600; quotes keep 1.7.

Use `lib/utils/app_tokens.dart`: `AppSpacing` (gutter 24, sheet gutter 20, `fabClearance`, `maxContentWidth` 700), `AppRadii` (icon button 12, control and note 16, surface 18, dialog 20, sheet top 28), `AppMotion`. Pills are fully rounded. Targets are 44px minimum. The shell FAB is 56px with radius 18px, and scrolling content under it ends with `AppSpacing.fabClearance`.

Icons come from `widgets/reference_icon.dart`; Live always uses the broadcast path. `chevronDown` marks dropdowns; `up`/`down` are feedback thumbs only; direction uses `arrow-up`/`arrow-down`. The sparkle marks Noted AI entry points (tab, editor button) and nothing else; inside Noted AI, its companion takes over. The back button icon is set once in the theme.

## Navigation and components

Tabs: Home, Notes, AI, Teams, in a capsule that floats over the page (`CapsuleNav`). The open tab is a mint pill that unfolds to show its name; the others are icons with a tooltip and a spoken name. Pages run on behind it, so a page in the shell ends with `MediaQuery.paddingOf(context).bottom` as free space. The avatar on Home opens Settings, which starts with the person's profile and workspaces. AI can be disabled in Settings. Favorites live inside Notes' Filters. The FAB appears on Home/Notes. Main content is full width on phones, centered to 700px on larger displays, without a fake device bezel. Native shared-note links are `noted://app/notes/<id>` and remain member-only; auth recovery links use `noted://app/auth-callback`.

Where things live: editors and settings are routes; multi-field forms (task editor, note editor) are routes; everything else that asks for something is a sheet.

### The twelve parts

Screens are built from these. Extend a part before writing a variant, and never style one in place.

| Part | For |
| --- | --- |
| `NotedPage`, `NotedPage.tab` | A screen. Its title appears once, large, where the content starts (`NotedTitle`). The bar shows it after it scrolls away. |
| `NotedSection` | A titled group with at most one action. Rows lie open on the page with a hairline between them; `boxed` is for something to read or fill in, never for a list. |
| `NotedRow`, `NotedRow.toggle` | One line of a list, at least 54 high, with a short detail at its end. Titles start at 44 when the row has a picture, dot or check. A chevron means it opens a page; content and actions have none. `NotedRowAction` is the one thing to do about it, as a word: Accept, Review. |
| `NoteCard`, `NoteRow` | A note, as a card (`big` to continue on Home, `brief` for who is in it) or as a line with its colour. `NoteCards` lays a few out in two columns. |
| `NotedButton`, `NotedPill`, `NotedCheck` | `primary` once per screen or sheet, `secondary`, `quiet`, and `danger` for what cannot be undone. A pill is a small button beside something to read. The round check finishes a task; square boxes belong to text and choices. |
| `NotedField`, `NotedSearchField`, `NotedPickerField` | Input, with the label above it. |
| `NotedChip` | A filter, a choice or a badge. Selected is filled with the text colour. |
| `NotedStatus` | `loading`, `empty`, `error` and `notice`. |
| `showNotedSheet` | Every sheet: a title, a close button, scrolling, and room for the keyboard. |
| `showNotedOptions`, `NotedMenuButton` | A short list of actions or choices, as a sheet or next to its button. |
| `notedConfirm` | The question before something irreversible: a card near the thumb with full-width buttons. |
| `notedToast` | A short message, with Undo or one action. It is drawn above an open sheet. |

Outside the parts: `NotedAvatar`, `LiveAvatarStack`, `ReferenceIcon`, `NotedMark`, `TaskRow` (a `NotedRow` for tasks) and the themed `SegmentedButton`.

Settings is an overview of ten groups with their current value; each opens on its own page (`SettingsPage(group:)`), and a search looks through all of them.

Days: the letter stands free above, only the number of the chosen day sits in a black circle, and the dots for notes stay below it. Home and the calendar look the same.

Black is the main action, including the round + button. Green means done, on or live, and marks text links. Red is for errors, overdue and irreversible actions.

### Words

Say a thing once. No second title, no line above a title, and no count of a list that is on screen. Add a line under a row only when it says something the title cannot: what is lost, who can see it, or the current value. An empty state says what is missing, and how to fix it when that is not obvious. Decorative icons are left out; an icon stands where it replaces a word or tells rows apart.

Never open a sheet from a sheet. A sheet that holds unsaved work uses `guarded`, and asks through a `PopScope`.

A card lies on the note's own colour and shows what is in the note: its first photo, then its title, then up to three checklist items (open ones first), a voice memo's wave, or the first words. Below are the category and a short time, or the time and the people in it. Only favorites carry a star; hold a card for its actions. An open note keeps the colour, softened (`AppColors.paperTint`), with the title first and one quiet line below it. On coloured paper text is the text colour or a lighter shade of it, never grey. Avatars are real collaborators. Presence dots reflect expiring server records. Do not add hardcoded users, note content, notifications or AI answers to production. The welcome screen shows example note cards as decoration: they name no real people or companies, make no claims, and screen readers skip them.

Destructive actions: anything reversible (delete your own note, archive a task, remove attachment or checklist item, apply an AI edit) completes immediately and offers Undo through `notedToast`; anything irreversible or affecting other people (permanent delete, delete a shared note, stop live sharing, revoke access, transfer ownership, delete organization, leave organization) asks first through `notedConfirm(destructive: true)` naming the consequence. Error text comes from `friendlyError`; raw exception text never reaches the UI.

Organizations: the feature is "Organizations". They are listed on Teams with a pen line for their tasks. Add creates one or opens "Enter invitation code"; invitation emails name that path (Teams > Organizations > Enter invitation code), so keep it. Requests to connect come first under People on Teams. On Home, "Waiting for you" holds tasks, shared notes and requests together. Rooms sit directly in the organization and hold Notes and Tasks. Channels are optional groups: name them only when the person can see two or more, as headings above their rooms and in paths. With one channel, leave it out of the screen, path and copy; it stays reachable under Administration. A room shows its pen line, tasks and notes right away. The organization page opens on task progress and rooms, since those are what people come for; Activity, Members and Administration follow. Room rows carry no icon, so they are not mistaken for notes. Personal "Workspaces" are a separate feature; never call organizations workspaces. People are Connections (personal) or Members (organization).

Noted AI: always named "Noted AI". The screen starts from the bottom, near the thumb: the companion, "Ask your notes", one line on what it reads, and six first steps as `NotedTile`s (summary, action items, decisions, risks and open questions, status update, related notes). History is always there; the title and new chat appear with the first question. An answer is plain text on the page, read from its question on; only the question has a (quiet) bubble. Below it is one line: the button for what the answer is for (`aiNextStep`), copy, a "…" menu with Save as note, Try again and feedback, and the source at the end. Open items become tasks in a room, a status update is shared, an answer about one note is added to that note, anything else worth keeping is saved, and a plain answer has no button. These are `NotedPill`s: small and soft, so the answer stays the main thing. Add nothing to that line. The question field is one line too: plus chooses notes (`showAiScope`, one sheet with a search, groups and single notes), the arrow sends. Its hint says that it reads all notes; chosen notes or groups show as chips above the text, each with a cross. Below the newest answer, "Next" offers two questions that follow from it. Answers cite their source notes and change nothing until the person adds, saves, inserts or replaces.

Sheets rely on Flutter modal focus, dismissal and back behavior. All icon controls have tooltips. The editor shows a check while everything is saved, and words only when something needs attention. Counts, save status, errors and streamed AI answers use live semantics. Respect MediaQuery.disableAnimations and the user's Reduce motion setting. Prefer quiet 200–240ms motion; skeleton pulses use 1200ms. The calendar supports tab traversal and arrow keys. Library results use a two-column masonry layout or a list.

The companion (`Companion`) is the logo's one-line "n" with two eyes, in the text colour. It belongs to Noted AI only. It draws itself once, blinks now and then, reads along while an answer is written, is pleased when it arrives and sorry when it fails. It never speaks, never carries information that the text beside it lacks, and never replaces the logo. On the start screen it may point out one thing in a speech bubble: a late task, a note with open items, or a busy week (`aiSuggestion`). That is worked out on the device and only ever suggests; nothing is sent, created or changed before the person taps and, for tasks, confirms. Show one large companion per screen, or one small one beside the newest answer.

## Motion

Motion explains where something came from or went. It is never decoration, it never delays a tap, and with Reduce motion the result simply appears.

- A note card opens into its page and shrinks back into its place (`openNote(context, note, card: card)`, `CardPageRoute`, 300 ms in, 260 ms out). If the card is gone by then, the page fades. Everything else uses the platform's page transition.
- A task is finished where it stands (`FinishableRow`): the check answers at once, the pen crosses the title out, and in a list of open tasks the row folds away after 0.7 s. A refused change comes back. Undo returns the task to the status it had. Show a check only to people who may finish the task (`OrganizationTask.mayFinish`).
- A tab appears with a short step up (200 ms, `AppMotion.ease`). A card gives a little when pressed.
- The open tab unfolds its name in 240 ms while the last one folds. The companion is still between blinks, so a resting screen costs nothing.
- `OrganizationTaskRepository.changes` tells every list on screen that a task changed, so nothing stays stale.

## Photos in notes

A photo takes a full line in the text (`PhotoFrame`, at most 280px tall, radius 16) and nothing is drawn on top of it except upload state. Its width and height are stored as attributes on the image, so the space is right before the file loads; unknown sizes start at 4:3.

A picked photo appears at once through `PhotoUpload`, as an embed that `DocumentCodec.encode` always leaves out. It is never saved, synced or part of Undo. Deleting it cancels the upload, and a failed one stays with Retry.

Tap opens the actions, hold drags. Every drag has a button equivalent (Move up, Move down). Moves go through `NoteImageDocument.moveToLine`: one undoable change that gives the photo its own line and leaves the text, lists and headings around it as they were.

## Rich documents and persistence

The editor is WYSIWYG using Quill, with a compact insert/formatting toolbar above the keyboard whose every tool stays reachable at 360px, including undo and redo. Never show Markdown syntax as the writing UI. Existing Markdown remains readable and imports without a destructive bulk migration; actual edits save a versioned Delta envelope through DocumentCodec. Use codec methods for previews, search, word counts and HTML exports. Attachments upload to private Supabase Storage (`note-media` and `avatars` buckets) and resolve via short-lived signed URLs. Autosave serializes writes, queues offline edits per account, and preserves later typing; live edits use Delta operational transformation with atomic revision-checked RPCs (`commit_note_revision`). Competing metadata changes preserve both versions for review. View-only collaborators see a "View only" status.

Theme, density, week start, calendar dots, editor text size and related preferences come from SettingsViewModel. Notes and connections remain in their existing repositories/viewmodels. AI and email credentials belong only to Supabase Edge Functions. App lock wraps the Navigator and preserves all routes/drafts while obscured.

## Verification

Check light/dark at 360, 390 and 430px. Golden fixtures belong only to tests and load fonts through `test/support/fonts.dart`. Golden images are local Flutter render references, not proof of pixel equality against the React prototype. Inspect screenshots when updating them. Run pub get, analyze, tests, APK build and Supabase SQL/Edge Function/migration tests before reporting completion. Device-only audio, gallery, biometrics, external deep links and multi-device sync require device/staging acceptance checks.
