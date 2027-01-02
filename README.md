<p align="center">
  <img src="docs/assets/logo/noted-icon.svg" alt="Noted logo: the letter n written in one line" width="88" height="88" />
</p>

<h1 align="center">Noted</h1>

<p align="center">
  Notes, tasks and decisions for you and your team, on Android.
</p>

<p align="center">
  <a href="#get-the-app">Get the app</a> &nbsp;·&nbsp;
  <a href="CHANGELOG.md">What's new</a> &nbsp;·&nbsp;
  <a href="#run-it-locally">Run it locally</a> &nbsp;·&nbsp;
  <a href="docs/README.md">Documentation</a> &nbsp;·&nbsp;
  <a href="https://github.com/deserveto/noted/issues/new/choose">Report an issue</a>
</p>

<p align="center">
  <img src="docs/assets/noted-hero.png" alt="Loose pages and an open sage notebook joined by one fine line" width="1280" />
</p>

Noted keeps meeting notes, sketches and voice memos in one place, online or offline. Write with someone in the same note, give a team its own rooms with shared notes and tasks, and ask Noted AI about the notes you choose.

It is a Flutter app backed by Supabase, currently in open beta on Android.

## A look inside

<table>
  <tr>
    <th width="33%">Home</th>
    <th width="33%">Notes</th>
    <th width="33%">Editor</th>
  </tr>
  <tr>
    <td align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/screens/home-dark.webp" /><img src="docs/assets/screens/home-light.webp" alt="Home with this week's calendar, a note to continue and open tasks" width="250" /></picture></td>
    <td align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/screens/notes-dark.webp" /><img src="docs/assets/screens/notes-light.webp" alt="Notes with search, filters, a note shared by someone else and colored cards" width="250" /></picture></td>
    <td align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/screens/editor-dark.webp" /><img src="docs/assets/screens/editor-light.webp" alt="A launch plan in the editor with a checklist and two collaborators" width="250" /></picture></td>
  </tr>
  <tr>
    <th>Organization</th>
    <th>Room tasks</th>
    <th>Noted AI</th>
  </tr>
  <tr>
    <td align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/screens/organization-dark.webp" /><img src="docs/assets/screens/organization-light.webp" alt="An organization showing task progress and its rooms" width="250" /></picture></td>
    <td align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/screens/room-tasks-dark.webp" /><img src="docs/assets/screens/room-tasks-light.webp" alt="Room tasks with status, due date and assignee" width="250" /></picture></td>
    <td align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/screens/ai-dark.webp" /><img src="docs/assets/screens/ai-light.webp" alt="A Noted AI answer listing open action items and the note it used" width="250" /></picture></td>
  </tr>
</table>

The app renders these screens from its own code with example data. They follow your GitHub light or dark theme.

## What you can do

| | |
|---|---|
| **Write** | Rich text with headings, lists, checklists and quotes. Add photos and drag them where you want, draw, or record voice memos. |
| **Find** | Search titles and text, filter by category, favorites or workspace, and browse by date. Deleted notes stay in Recently deleted for 30 days. |
| **Work offline** | Keep writing without a connection. The app shows what is waiting to sync and lets you resolve conflicts side by side. |
| **Share** | Edit a note together with edit or view access, or send someone their own copy. |
| **Run a team** | Organizations hold rooms with shared notes, tasks, checklists and progress. Roles decide who can see and change what. Group rooms into channels if you need to. |
| **Ask Noted AI** | Get a summary, action items, decisions, risks or a status update from the notes you choose. Answers name the notes they used and change nothing until you save them. |
| **Stay in control** | App lock, light and dark themes, quiet hours, JSON export and account deletion. Analytics is off unless you turn it on. |

A JSON export does not include attachment files, and the app cannot restore notes from it automatically.

## Get the app

The latest beta is **2.1.0 (build 15)**, for Android 7 or later.

1. Download the APK from the [2.1.0 beta release](https://github.com/deserveto/noted/releases/tag/v2.1.0-beta.15) and install it.
2. Create an account or sign in.

Already have a beta? Tap your picture on Home, open **Support & about** and choose **Check for updates**. On 2.0.11 and older, it is in **Settings**.

New betas always arrive inside the app, for signed-in accounts. Not every beta is also on GitHub. Android asks you to confirm each installation. Install updates over the current app; uninstalling first deletes notes that have not synced.

## Run it locally

You need Flutter 3.41.6 (Dart 3.11.4), an Android SDK and Java 17. Backend tests need Node.js 22 or later. Commands are for PowerShell.

```powershell
git clone https://github.com/deserveto/noted.git
Set-Location noted
flutter pub get
```

**Connect a backend.** Follow the [Supabase setup guide](docs/SUPABASE_SETUP_AND_CUTOVER.md) to create the database, storage and Edge Functions. Then copy the client configuration and fill in your project's URL and publishable key:

```powershell
Copy-Item .env.supabase.example.json .env.supabase.json
```

Git ignores this file. Only public client values belong in it. Keep service-role keys, database passwords, and AI or email keys out of the app and out of Git.

**Start the app** on an emulator or a connected device:

```powershell
flutter run --dart-define-from-file=.env.supabase.json
```

## Check your changes

```powershell
npm ci --prefix tools/migration
npm test --prefix tools/migration
flutter analyze
flutter test
```

The first two commands test the database rules and Edge Functions. None of these need a live backend. [CI](https://github.com/deserveto/noted/actions/workflows/ci.yml) runs the same checks and type-checks the Edge Functions.

To see every screen in light and dark, run `flutter test --no-pub -j 4 tools/screenshots/` and open `build/screenshots/`.

Release builds need a signing key. The [beta release runbook](docs/beta-releases.md) covers signing and publishing.

## How it fits together

Views show state, view models manage it, and repositories handle all backend access. Row Level Security protects every table, and Edge Functions check access again before doing privileged work.

```mermaid
flowchart LR
    UI["Screens and widgets"] --> VM["View models (Provider)"] --> REPO["Repositories"]
    REPO <--> LOCAL["On-device cache and outbox"]
    REPO <--> SB["Supabase: Auth, Postgres, Realtime, Storage"]
    REPO --> EDGE["Edge Functions"]
    EDGE --> SB
    EDGE --> EXT["AI and email providers"]
```

| Folder | Contents |
|---|---|
| `lib/` | The Flutter app: models, repositories, view models, views, widgets, services |
| `supabase/` | Migrations, Edge Functions and their tests |
| `test/` | Unit, widget and golden tests |
| `tools/` | Backend test runner, release publisher, screenshots and fonts |
| `docs/` | Guides, decisions and history |
| `functions/` | The retired Firebase backend, kept for reference |

## Documentation

| To | Read |
|---|---|
| Set up or deploy the backend | [Supabase setup](docs/SUPABASE_SETUP_AND_CUTOVER.md) and [backend overview](supabase/README.md) |
| Change how the app looks | [Design system](DESIGN.md) |
| Understand teams and roles | [Organization architecture](docs/organization-architecture.md) and [permissions](docs/organization-permissions.md) |
| Publish a beta | [Beta release runbook](docs/beta-releases.md) |
| Work here with a coding agent | [AGENTS.md](AGENTS.md) and the [agent workflow](docs/agent-workflow.md) |
| Find anything else | [Documentation index](docs/README.md) |

## Contributing

Check [open issues](https://github.com/deserveto/noted/issues) first, then [report a bug or suggest a feature](https://github.com/deserveto/noted/issues/new/choose). Include the app version, your device and the steps to reproduce. Remove email addresses and private note content from screenshots and logs.

For code, branch from the latest `main`, keep the change focused and include your test results in the pull request.

This repository has no software license yet. DM Sans is included under [its own license](assets/fonts/DMSans-LICENSE.txt).
