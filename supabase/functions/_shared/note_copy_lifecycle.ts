import { AppError } from './cors.ts';
import {
  copyAttachmentsForNote,
  deleteStoragePrefixRecursively,
  isValidNoteAttachmentPath,
  NOTE_MEDIA_BUCKET,
  type StorageAdmin,
} from './media.ts';
import type { AttachmentMeta } from './policy.ts';

export const COPY_CLEANUP_GRACE_MS = 24 * 60 * 60 * 1000;
export const COPY_CLEANUP_BATCH_LIMIT = 200;
export const IMMEDIATE_CLAIM_SKEW_MS = 60 * 1000;

export interface CopyCleanupReservationRow {
  note_id: string;
  user_id: string;
}

export interface CopyCleanupClaimResult {
  claimed: boolean;
  committed?: boolean;
  userId: string | null;
}

export interface CopyLifecycleStore {
  reserveCopyCleanup(noteId: string, userId: string): Promise<void>;
  completeCopyCleanup(noteId: string): Promise<void>;
  claimCopyCleanup?(noteId: string, before: string): Promise<CopyCleanupClaimResult>;
  finishCopyCleanup?(noteId: string): Promise<void>;
  getNote?(noteId: string): Promise<{ note_id: string; user_id: string } | null>;
}

export interface ScheduledCopyRecoveryStore {
  listCopyCleanup(before: string, limit: number): Promise<CopyCleanupReservationRow[]>;
  claimCopyCleanup(noteId: string, before: string): Promise<CopyCleanupClaimResult>;
  finishCopyCleanup(noteId: string): Promise<void>;
  listCopySweeps(limit: number): Promise<CopyCleanupReservationRow[]>;
  recordCopySweep(noteId: string): Promise<void>;
}

export interface SupabaseCopyLifecycleStore
  extends Required<Pick<CopyLifecycleStore, 'reserveCopyCleanup' | 'completeCopyCleanup'>>,
    ScheduledCopyRecoveryStore {}

function isValidPathSegment(segment: string): boolean {
  return Boolean(segment) && !segment.includes('/') && segment !== '.' && segment !== '..';
}

export function noteCopyMediaPrefix(userId: string, noteId: string): string {
  if (!isValidPathSegment(userId) || !isValidPathSegment(noteId)) {
    throw new AppError('invalid-argument', 'Invalid note copy storage prefix.');
  }
  return `users/${userId}/notes/${noteId}`;
}

export function createSupabaseCopyLifecycleStore(admin: any): SupabaseCopyLifecycleStore {
  return {
    async reserveCopyCleanup(noteId, userId) {
      const { error } = await admin.rpc('audit_reserve_copy_cleanup', {
        p_note_id: noteId,
        p_user_id: userId,
      });
      if (error) throw new AppError('internal', error.message);
    },
    async completeCopyCleanup(noteId) {
      const { error } = await admin.rpc('audit_complete_copy_cleanup', {
        p_note_id: noteId,
      });
      if (error) throw new AppError('internal', error.message);
    },
    async listCopyCleanup(before, limit) {
      const { data, error } = await admin.rpc('audit_list_copy_cleanup', {
        p_older_than: before,
        p_limit: limit,
      });
      if (error || !data) {
        throw new AppError('internal', error?.message ?? 'Cleanup query failed.');
      }
      return data as CopyCleanupReservationRow[];
    },
    async claimCopyCleanup(noteId, before) {
      const { data, error } = await admin.rpc('audit_claim_copy_cleanup', {
        p_note_id: noteId,
        p_older_than: before,
      });
      if (error || !data) {
        throw new AppError('internal', error?.message ?? 'Cleanup claim failed.');
      }
      return data as CopyCleanupClaimResult;
    },
    async finishCopyCleanup(noteId) {
      const { error } = await admin.rpc('audit_finish_copy_cleanup', {
        p_note_id: noteId,
      });
      if (error) throw new AppError('internal', error.message);
    },
    async listCopySweeps(limit) {
      const { data, error } = await admin.rpc('audit_list_copy_sweeps', {
        p_limit: limit,
      });
      if (error || !data) {
        throw new AppError('internal', error?.message ?? 'Copy sweep query failed.');
      }
      return data as CopyCleanupReservationRow[];
    },
    async recordCopySweep(noteId) {
      const { error } = await admin.rpc('audit_record_copy_sweep', {
        p_note_id: noteId,
      });
      if (error) throw new AppError('internal', error.message);
    },
  };
}

/**
 * Deletes private media strictly under a single note-copy destination prefix
 * `users/<userId>/notes/<noteId>`. Fails closed on Storage errors so callers
 * retain durable recovery state until cleanup completes cleanly.
 */
export async function purgeNoteCopyMedia(params: {
  storage: StorageAdmin;
  userId: string;
  noteId: string;
  knownPaths?: Iterable<string>;
  blobsAttempted?: boolean;
}): Promise<{ deleted: number; prefixVerifiedEmpty: boolean }> {
  const prefix = noteCopyMediaPrefix(params.userId, params.noteId);
  const pathSet = new Set<string>();
  for (const raw of params.knownPaths ?? []) {
    const clean = String(raw ?? '').replace(/^\/+/, '');
    if (
      clean &&
      clean.startsWith(`${prefix}/`) &&
      isValidNoteAttachmentPath(clean, params.noteId)
    ) {
      pathSet.add(clean);
    }
  }

  const bucket = params.storage.from(NOTE_MEDIA_BUCKET);
  let deleted = 0;
  const scopedPaths = [...pathSet];
  if (scopedPaths.length > 0) {
    const { error } = await bucket.remove(scopedPaths);
    if (error) {
      throw new AppError('internal', `Storage deletion failed: ${error.message}`);
    }
    deleted += scopedPaths.length;
  }

  if (bucket.list) {
    deleted += await deleteStoragePrefixRecursively(
      params.storage,
      NOTE_MEDIA_BUCKET,
      prefix,
    );
    return { deleted, prefixVerifiedEmpty: true };
  }

  return {
    deleted,
    prefixVerifiedEmpty: !params.blobsAttempted && scopedPaths.length === 0,
  };
}

/**
 * Shared recovery rule for both request-time failures and scheduled retries:
 * claim cleanup under SQL locks first so committed notes are never stripped of
 * media, purge only the target copy prefix, and finish the reservation only
 * after prefix cleanup is verified.
 */
export async function recoverAbandonedCopy(params: {
  store: Pick<ScheduledCopyRecoveryStore, 'claimCopyCleanup' | 'finishCopyCleanup'>;
  storage: StorageAdmin;
  noteId: string;
  claimBefore: string;
  knownPaths?: Iterable<string>;
  blobsAttempted?: boolean;
}): Promise<
  | { outcome: 'committed'; userId: string; deleted: 0 }
  | { outcome: 'cleaned' | 'skipped' | 'retry'; deleted: number }
> {
  const claim = await params.store.claimCopyCleanup(params.noteId, params.claimBefore);
  if (!claim.claimed || !claim.userId) {
    if (claim.committed === true && claim.userId) {
      return { outcome: 'committed', userId: claim.userId, deleted: 0 };
    }
    return { outcome: 'skipped', deleted: 0 };
  }

  const purge = await purgeNoteCopyMedia({
    storage: params.storage,
    userId: claim.userId,
    noteId: params.noteId,
    knownPaths: params.knownPaths,
    blobsAttempted: params.blobsAttempted,
  });

  if (!purge.prefixVerifiedEmpty) {
    return { outcome: 'retry', deleted: purge.deleted };
  }

  await params.store.finishCopyCleanup(params.noteId);
  return { outcome: 'cleaned', deleted: purge.deleted };
}

/**
 * Coordinates the full lifecycle of an independent note copy:
 * reserve -> copy private blobs -> build commit payload -> revision-checked
 * commit -> complete reservation, routing any failure through the shared
 * recovery rules.
 */
export async function executeIndependentNoteCopy<TCommitPayload>(params: {
  store: CopyLifecycleStore;
  storage: StorageAdmin;
  sourceNoteId: string;
  targetUserId: string;
  content: string;
  attachments: AttachmentMeta[];
  buildCommitPayload: (args: {
    newNoteId: string;
    copiedContent: string;
    copiedAttachments: AttachmentMeta[];
  }) => Promise<TCommitPayload> | TCommitPayload;
  commitCopy: (newNoteId: string, payload: TCommitPayload) => Promise<void>;
  generateNoteId?: () => string;
  now?: () => Date;
}): Promise<{
  noteId: string;
  copied: { content: string; attachments: AttachmentMeta[]; copiedPaths: string[] };
  commitPayload: TCommitPayload;
}> {
  const newNoteId =
    params.generateNoteId?.() ?? crypto.randomUUID().replace(/-/g, '');
  const now = params.now ?? (() => new Date());

  await params.store.reserveCopyCleanup(newNoteId, params.targetUserId);

  const attemptedPaths: string[] = [];
  let blobsAttempted = false;
  let attemptedCommit: {
    copied: Awaited<ReturnType<typeof copyAttachmentsForNote>>;
    commitPayload: TCommitPayload;
  } | undefined;

  try {
    const copied = await copyAttachmentsForNote({
      storage: params.storage,
      sourceNoteId: params.sourceNoteId,
      targetUserId: params.targetUserId,
      targetNoteId: newNoteId,
      content: params.content,
      attachments: params.attachments,
      rollbackOnError: false,
      onAttemptedTargetPath(path) {
        blobsAttempted = true;
        attemptedPaths.push(path);
      },
    });

    const commitPayload = await params.buildCommitPayload({
      newNoteId,
      copiedContent: copied.content,
      copiedAttachments: copied.attachments,
    });

    attemptedCommit = { copied, commitPayload };
    await params.commitCopy(newNoteId, commitPayload);

    await params.store.completeCopyCleanup(newNoteId).catch(() => undefined);
    return { noteId: newNoteId, copied, commitPayload };
  } catch (err) {
    if (params.store.claimCopyCleanup && params.store.finishCopyCleanup) {
      const claimBefore = new Date(
        now().getTime() + IMMEDIATE_CLAIM_SKEW_MS,
      ).toISOString();
      const recovery = await recoverAbandonedCopy({
        store: {
          claimCopyCleanup: params.store.claimCopyCleanup,
          finishCopyCleanup: params.store.finishCopyCleanup,
        },
        storage: params.storage,
        noteId: newNoteId,
        claimBefore,
        knownPaths: attemptedPaths,
        blobsAttempted,
      }).catch(() => undefined);
      if (
        attemptedCommit && recovery?.outcome === 'committed' &&
        recovery.userId === params.targetUserId
      ) {
        return { noteId: newNoteId, ...attemptedCommit };
      }
      if (recovery && recovery.outcome !== 'skipped') throw err;
    } else {
      if (!attemptedCommit && blobsAttempted) {
        await purgeNoteCopyMedia({
          storage: params.storage,
          userId: params.targetUserId,
          noteId: newNoteId,
          knownPaths: attemptedPaths,
          blobsAttempted,
        }).catch(() => undefined);
      }
    }
    if (attemptedCommit && params.store.getNote) {
      const note = await params.store.getNote(newNoteId).catch(() => null);
      if (note?.note_id === newNoteId && note.user_id === params.targetUserId) {
        await params.store.completeCopyCleanup(newNoteId).catch(() => undefined);
        return { noteId: newNoteId, ...attemptedCommit };
      }
    }
    throw err;
  }
}

export async function runScheduledCopyRecovery(params: {
  store: ScheduledCopyRecoveryStore;
  storage: StorageAdmin;
  now: Date;
  gracePeriodMs?: number;
  batchLimit?: number;
}): Promise<{
  cleanedReservations: number;
  retriedReservations: number;
  sweptTombstones: number;
}> {
  const gracePeriodMs = params.gracePeriodMs ?? COPY_CLEANUP_GRACE_MS;
  const batchLimit = params.batchLimit ?? COPY_CLEANUP_BATCH_LIMIT;
  const staleBefore = new Date(params.now.getTime() - gracePeriodMs).toISOString();

  let cleanedReservations = 0;
  let retriedReservations = 0;

  for (const reservation of await params.store.listCopyCleanup(staleBefore, batchLimit)) {
    try {
      const result = await recoverAbandonedCopy({
        store: params.store,
        storage: params.storage,
        noteId: reservation.note_id,
        claimBefore: staleBefore,
        blobsAttempted: true,
      });
      if (result.outcome === 'cleaned') cleanedReservations++;
      else if (result.outcome === 'retry') retriedReservations++;
    } catch {
      retriedReservations++;
      // Keep the claimed reservation for the next scheduled retry.
    }
  }

  let sweptTombstones = 0;
  for (const tombstone of await params.store.listCopySweeps(batchLimit)) {
    try {
      await purgeNoteCopyMedia({
        storage: params.storage,
        userId: tombstone.user_id,
        noteId: tombstone.note_id,
        blobsAttempted: true,
      });
      sweptTombstones++;
    } catch {
      // Leave the tombstone in place for a later pass.
    } finally {
      await params.store.recordCopySweep(tombstone.note_id);
    }
  }

  return { cleanedReservations, retriedReservations, sweptTombstones };
}
