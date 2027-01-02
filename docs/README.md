# Noted documentation

Start with the [project overview](../README.md) for screenshots, features, and local setup. This index separates current operational guidance from the planning and audit record.

## Use today

| Guide | What you will find |
|---|---|
| [Coding-agent workflow](agent-workflow.md) | Shared Codex/OpenCode/Antigravity issue work, release intent, and the portable beta-release skill |
| [Beta releases](beta-releases.md) | Signing, verified APK publication, authenticated updates, withdrawal and device acceptance |
| [Supabase setup & cutover](SUPABASE_SETUP_AND_CUTOVER.md) | Client/server configuration, Auth and activity email, migrations/functions, schedules, signing, and release checks |
| [Backend overview](../supabase/README.md) | Services, functions, authorization boundaries, and verification |
| [Design system](../DESIGN.md) | Color/type tokens, shared components, navigation, accessibility, and document behavior |
| [Organization architecture](organization-architecture.md) | Organizations, optional channels, rooms, invitations and activity |
| [Organization permissions](organization-permissions.md) | What each role can see and do |
| [Migration tools](../tools/migration/README.md) | Optional legacy export/import, account state preservation, parity checks, and guarded database-only rollback |

## Review and history

These documents capture decisions and findings at their original milestones. Their historical status statements do not supersede the setup guide or prove the current live environment.

| Record | Context |
|---|---|
| [Issue triage, 31 December 2026](issue-triage-2026-12-31.md) | Open issues checked against 2.0.9 |
| [Flow reconstruction](noted-flow-reconstruction.html) · [its prompt](flow-fixes-prompt.md) | The 24 flow fixes shipped in 2.0.9 |
| [Organization progress](organization-implementation-progress.md) · [plan](organization-implementation-plan.md) | How organizations were built, phase by phase |
| [Beta updater verification](beta-update-verification.md) · [2.0.1 release record](releases/2026-11-05-beta-2.0.1-build-4.md) | First updater release |
| [Combined change review](FULL_CHANGE_REVIEW.md) | UI, backend and tooling review for PR #50 |
| [Migration plan](SUPABASE_MIGRATION_PLAN.md) | Original Firebase-to-Supabase scope and implementation approach |
| [Migration audit](SUPABASE_MIGRATION_AUDIT.md) | Findings and evidence from the migration audit |
| [Remediation report](SUPABASE_REMEDIATION_REPORT.md) | Earlier fixes, deployment checks, and signing work |
| [UI rebuild plan](UI_REBUILD_PLAN.md) | Interface rebuild scope and reference direction |
| [UI rebuild report](UI_REBUILD_REPORT.md) | UI implementation milestone and verification |
| [Audit remediation plan](superpowers/plans/2026-10-27-migration-audit-remediation.md) | Sequencing of the audit follow-up work |
| [Merged PR #50](https://github.com/deserveto/noted/pull/50) | Combined UI/backend source change and review discussion |

## Visual assets

The logo sources are [`noted-mark.svg`](assets/logo/noted-mark.svg) (used inside the app) and [`noted-icon.svg`](assets/logo/noted-icon.svg) (the app icon); [`Logo.png`](Logo.png) is a PNG render of the icon. The README's app screens are in [`assets/screens/`](assets/screens/). They come from `tools/screenshots/`, which renders the real pages with example data in light and dark.

When the interface changes, run `flutter test --no-pub -j 4 tools/screenshots/`, review the PNGs in `build/screenshots/`, and replace the matching files in `assets/screens/`. The [DM Sans license](../assets/fonts/DMSans-LICENSE.txt) includes the font attribution.
