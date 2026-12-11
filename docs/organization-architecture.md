# Organization collaboration architecture

Personal workspaces attach per-account metadata to existing notes. Extending those rows into organization tenants would couple tenant authorization to personal workspace assignment and cache behavior. A separate organization root exposes shared identity while keeping the existing workspace selection, library and backup contracts intact.

## Identity and account lifecycle

An organization has one required owner with a restrictive FK to the auth account. Other participants have one membership per organization. Ownership is implicit in the organization row and is inserted atomically. Restrict organization writes to RPCs. Use the existing account deletion advisory lock for owner creation and future transfers, and a trigger on the durable deletion barrier to reject deletion before cleanup begins. Ownership blocks account deletion even when an organization is archived. An archived empty organization can be explicitly deleted by its owner. Future content tables must restrict deletion while content exists. The owner can transfer ownership to an eligible member. Transfers take shared advisory locks for both accounts before locking the organization, then replace the owner and retain the old owner as an admin in one transaction.

## Hierarchy and content

Channels belong to organizations. Rooms belong to channels, with composite foreign keys to bind tenant and parent. Scoped grants require current organization membership. Task, note and activity destinations use parent-aware authorization. Parent archival suppresses operational access to descendants. Restore preserves the children's existing archival states.

Personal notes retain their existing mandatory user owner. The personal repository, sharing functions, AI retrieval, favorites, revision RPCs, account export, deletion jobs and note-media paths all depend on that contract. Room notes belong to a room and retain nullable contributor attribution. AddEditNotePage uses the same document loading, save serialization and conflict handling with a room persistence store. Room notes stay outside personal exports, offline replay, AI retrieval, and note sharing. The room-media bucket uses insertion-only client access. A server signer checks that a currently accessible note still references the asset and issues a five-minute link. Scheduled maintenance leases detached or abandoned uploads after a 24-hour grace period and removes them through the Storage API. Storage records have no account owner so account deletion can remove attribution while preserving the shared file. Previously issued signatures remain valid until they expire.

## Delivery and verification

Organization activity uses the existing notifications table, preferences, scheduled delivery and Resend provider. Event writes distinguish first publication and effective assignment or status changes. Each stored event has a stable identifier and a destination checked against current access when read, delivered or opened. Scheduled delivery reads the current verified Auth email. Keep migration tests in the existing PGlite harness. Use real PostgreSQL for overlapping transactions and a local or staging Supabase instance for Storage, Realtime, device and email checks.
