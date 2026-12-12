# Organization collaboration implementation plan

Start each phase with an authorization or workflow test using the existing harness. Apply all migrations to an isolated database, run the focused tests, and review the Flutter entry points before advancing.

| Phase | Issue | Implementation and verification |
| --- | --- | --- |
| Design | — | Review issue bodies, comments and dependencies, map existing data flows, and record the schema and policy boundaries. |
| Workspace | [#85](https://github.com/deserveto/noted/issues/85) | Add organization identity, owner FK, member-based reads, atomic workspace RPCs, the deletion barrier, and the Flutter workspace route. Test independent tenants and account deletion. |
| Membership | [#87](https://github.com/deserveto/noted/issues/87) | Add verified-email invitation lifecycle, membership role and revocation RPCs, and ownership transfer. Test email binding, expiry, replay, and concurrent transfers in PostgreSQL. |
| Hierarchy | [#86](https://github.com/deserveto/noted/issues/86), [#87](https://github.com/deserveto/noted/issues/87) | Add channels, rooms and scoped grants. Finish scoped invites and test inherited access, forged parents, and archival. |
| Room notes | [#88](https://github.com/deserveto/noted/issues/88) | Extract editor persistence boundaries, implement room note revisions and media access, and verify separation from all personal note consumers. |
| Tasks | [#89](https://github.com/deserveto/noted/issues/89) | Add room-owned tasks, checklists and authorized assignment. Verify status, assignment and progress updates under concurrent membership changes. |
| Progress | [#90](https://github.com/deserveto/noted/issues/90) | Add RLS-filtered aggregation and a live-refreshing task list and detail route. Test zero totals, filters and revocation. |
| Activity | [#91](https://github.com/deserveto/noted/issues/91) | Extend activity delivery, preferences and Resend using deduplicated events with authorization checks at read, delivery and navigation. |

Use forward migrations and deploy backend changes before the corresponding Flutter build. Use a staging Supabase project for device acceptance. Record results and remaining coverage in the progress log.
