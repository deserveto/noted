# Organization collaboration architecture

Personal workspaces attach per-account metadata to existing notes. Extending those rows into organization tenants would couple tenant authorization to personal workspace assignment and cache behavior. A separate organization root exposes shared identity while keeping the existing workspace selection, library and backup contracts intact.

## Identity and account lifecycle

An organization has one required owner with a restrictive FK to the auth account. Other participants have one membership per organization. Ownership is implicit in the organization row and is inserted atomically. Restrict organization writes to RPCs. Use the existing account deletion advisory lock for owner creation and future transfers, and a trigger on the durable deletion barrier to reject deletion before cleanup begins. Ownership blocks account deletion even when an organization is archived. An archived empty organization can be explicitly deleted by its owner. Future content tables must restrict deletion while content exists. The owner can transfer ownership to an eligible member. Transfers take shared advisory locks for both accounts before locking the organization, then replace the owner and retain the old owner as an admin in one transaction.

## Hierarchy and content

Channels belong to organizations. Rooms belong to channels, with composite foreign keys to bind tenant and parent. Scoped grants require current organization membership. Task, note and activity destinations use parent-aware authorization. Parent archival suppresses operational access to descendants. Restore preserves the children's existing archival states.

The next phase must preserve the existing note contract. Existing notes have a mandatory user owner. The personal repository, sharing functions, AI retrieval, favorites, revision RPCs, account export, deletion jobs and note-media paths all depend on that contract. Room notes need room ownership and nullable contributor attribution. Reuse the document codec, Quill editing UI and revision utilities behind a room-specific persistence boundary. Extract persistence and media from AddEditNotePage so room notes can use the same document loading, save serialization and conflict UI. Use a room-owned bucket and note path convention, validate room activity and membership for signatures and writes, and use a shorter signing lifetime for organization media than the current personal media lifetime of 60 minutes. Audit account cleanup and Storage ownership before enabling room uploads. Ensure archive or revocation closes the room note route and drops in-memory data; keep room revisions and attachments outside personal exports, AI retrieval and offline replay. Keep room data online-only initially and revalidate access before loading or saving data and on foreground refresh.

## Delivery and verification

Use the existing notifications table, preferences, scheduled delivery and Resend provider. Record stable event identities and check current room access before rendering or dispatch. Keep migration tests in the existing PGlite harness. Use real PostgreSQL for overlapping transactions and a local or staging Supabase instance for Storage, Realtime, device and email checks.
