import test from 'node:test';
import assert from 'node:assert/strict';
import { createSupabaseTestDb } from './pglite_supabase_harness.mjs';
import {
  createSupabaseNoteSharingStore,
  handleNoteSharingRequest,
} from '../functions/note-sharing/handler.ts';
import {
  createSupabaseScheduledMaintenanceStore,
  handleScheduledMaintenanceRequest,
} from '../functions/scheduled-maintenance/handler.ts';
import {
  createSupabaseAccountStore,
  handleAccountRequest,
} from '../functions/account/handler.ts';

const ALICE = {
  uid: '11111111-1111-4111-8111-111111111111',
  email: 'alice@example.com',
  name: 'Alice',
};
const BOB = {
  uid: '22222222-2222-4222-8222-222222222222',
  email: 'bob@example.com',
  name: 'Bob',
};
const CRON_SECRET = 'cron-test-secret';

function verifyTokenFor(users) {
  return async (token) => {
    const found = users[token];
    if (!found) throw new Error('Unauthorized');
    return { uid: found.uid, email: found.email };
  };
}

function authedPost(payload, token) {
  return new Request('https://local.test', {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${token}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify(payload),
  });
}

function cronPost(payload) {
  return new Request('https://local.test', {
    method: 'POST',
    headers: {
      'x-cron-secret': CRON_SECRET,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify(payload),
  });
}

/**
 * Controlled in-memory Storage fixture supporting prefix listing, failure
 * injection (including ambiguous write-then-error), and root-scan assertions.
 */
function createControlledStorage(initial = {}) {
  const buckets = new Map();
  for (const [bucket, paths] of Object.entries(initial)) {
    buckets.set(bucket, new Set(paths));
  }
  const ensureBucket = (name) => {
    if (!buckets.has(name)) buckets.set(name, new Set());
    return buckets.get(name);
  };

  const state = {
    buckets,
    events: [],
    listPrefixes: [],
    copyHook: null,
    removeHook: null,
    listHook: null,
    has(bucket, path) {
      return ensureBucket(bucket).has(path);
    },
    add(bucket, path) {
      ensureBucket(bucket).add(path);
    },
    all(bucket) {
      return [...ensureBucket(bucket)].sort();
    },
  };

  const storage = {
    from(bucketName) {
      const files = ensureBucket(bucketName);
      return {
        async copy(fromPath, toPath) {
          state.events.push({ op: 'copy', bucket: bucketName, fromPath, toPath });
          if (state.copyHook) {
            const hookResult = await state.copyHook({ bucketName, fromPath, toPath, files });
            if (hookResult) return hookResult;
          }
          if (!files.has(fromPath)) {
            return { error: { message: 'source object missing' } };
          }
          files.add(toPath);
          return { error: null };
        },
        async remove(paths) {
          state.events.push({ op: 'remove', bucket: bucketName, paths: [...paths] });
          if (state.removeHook) {
            const hookResult = await state.removeHook({ bucketName, paths, files });
            if (hookResult) return hookResult;
          }
          for (const path of paths) files.delete(path);
          return { error: null };
        },
        async list(prefix = '', options = {}) {
          const clean = String(prefix ?? '').replace(/^\/+|\/+$/g, '');
          state.listPrefixes.push({ bucket: bucketName, prefix: clean });
          if (state.listHook) {
            const hookResult = await state.listHook({ bucketName, prefix: clean, options, files });
            if (hookResult) return hookResult;
          }
          const entries = new Map();
          for (const file of files) {
            if (clean && !file.startsWith(`${clean}/`)) continue;
            const rest = clean ? file.slice(clean.length + 1) : file;
            if (!rest) continue;
            const slash = rest.indexOf('/');
            const name = slash < 0 ? rest : rest.slice(0, slash);
            if (!entries.has(name)) {
              entries.set(
                name,
                slash < 0 ? { name, id: file, metadata: { size: 1 } } : { name, id: null, metadata: null },
              );
            }
          }
          const sorted = [...entries.values()].sort((a, b) => a.name.localeCompare(b.name));
          const offset = options.offset ?? 0;
          const limit = options.limit ?? 100;
          return { data: sorted.slice(offset, offset + limit), error: null };
        },
      };
    },
  };

  return { storage, state };
}

/**
 * Minimal Supabase-admin adapter backed directly by PGlite so production
 * `createSupabase*Store` adapters execute real SQL migrations, locks, and RPCs.
 */
function createPGliteAdmin(ctx, hooks = {}) {
  const rpcMap = {
    check_rate_limit: {
      sql: 'SELECT public.check_rate_limit($1, $2, $3, $4) AS v',
      params: (a) => [a.p_user_id, a.p_operation, a.p_limit, a.p_window_seconds],
    },
    audit_queue_note_copy: {
      sql: 'SELECT public.audit_queue_note_copy($1, $2, $3) AS v',
      params: (a) => [a.p_note_id, a.p_actor_id, a.p_target_id],
    },
    audit_accept_note_copy: {
      sql: 'SELECT public.audit_accept_note_copy($1, $2, $3, $4::jsonb) AS v',
      params: (a) => [a.p_note_id, a.p_actor_id, a.p_expected_revision, JSON.stringify(a.p_copy)],
    },
    audit_duplicate_note: {
      sql: 'SELECT public.audit_duplicate_note($1, $2, $3, $4::jsonb) AS v',
      params: (a) => [a.p_note_id, a.p_actor_id, a.p_expected_revision, JSON.stringify(a.p_copy)],
    },
    audit_reserve_copy_cleanup: {
      sql: 'SELECT public.audit_reserve_copy_cleanup($1, $2) AS v',
      params: (a) => [a.p_note_id, a.p_user_id],
    },
    audit_complete_copy_cleanup: {
      sql: 'SELECT public.audit_complete_copy_cleanup($1) AS v',
      params: (a) => [a.p_note_id],
    },
    audit_list_copy_cleanup: {
      sql: 'SELECT note_id, user_id FROM public.audit_list_copy_cleanup($1::timestamptz, $2)',
      params: (a) => [a.p_older_than, a.p_limit],
      multiRow: true,
    },
    audit_claim_copy_cleanup: {
      sql: 'SELECT public.audit_claim_copy_cleanup($1, $2::timestamptz) AS v',
      params: (a) => [a.p_note_id, a.p_older_than],
    },
    audit_finish_copy_cleanup: {
      sql: 'SELECT public.audit_finish_copy_cleanup($1) AS v',
      params: (a) => [a.p_note_id],
    },
    audit_list_copy_sweeps: {
      sql: 'SELECT note_id, user_id FROM public.audit_list_copy_sweeps($1)',
      params: (a) => [a.p_limit],
      multiRow: true,
    },
    audit_record_copy_sweep: {
      sql: 'SELECT public.audit_record_copy_sweep($1) AS v',
      params: (a) => [a.p_note_id],
    },
    audit_begin_account_deletion: {
      sql: 'SELECT public.audit_begin_account_deletion($1) AS v',
      params: (a) => [a.p_user_id],
    },
    audit_remove_user_memberships: {
      sql: 'SELECT public.audit_remove_user_memberships($1) AS v',
      params: (a) => [a.p_user_id],
    },
    audit_take_email_batch: {
      sql: 'SELECT id, user_id, type, title, body, note_id FROM public.audit_take_email_batch($1)',
      params: (a) => [a.p_limit],
      multiRow: true,
    },
    list_organization_room_media_cleanup: {
      sql: 'SELECT path FROM public.list_organization_room_media_cleanup($1)',
      params: (a) => [a.p_limit],
      multiRow: true,
    },
    cleanup_ephemeral_rows: {
      sql: 'SELECT public.cleanup_ephemeral_rows() AS v',
      params: () => [],
    },
  };

  function buildTableQuery(table) {
    let op = 'select';
    let selectCols = '*';
    let insertRow = null;
    const filters = [];
    let orderCol = null;
    let rangeBounds = null;
    let limitCount = null;
    let singleMode = null;

    const run = async () => {
      try {
        if (op === 'insert') {
          const cols = Object.keys(insertRow);
          const vals = cols.map((k) => {
            const v = insertRow[k];
            return v !== null && typeof v === 'object' && !Array.isArray(v)
              ? JSON.stringify(v)
              : v;
          });
          const placeholders = cols.map((_, i) => `$${i + 1}`).join(', ');
          await ctx.asService((tx) =>
            tx.query(`INSERT INTO public.${table} (${cols.join(', ')}) VALUES (${placeholders})`, vals),
          );
          return { data: null, error: null };
        }

        const whereParts = [];
        const params = [];
        for (const f of filters) {
          if (f.kind === 'eq') {
            params.push(f.value);
            whereParts.push(`${f.col} = $${params.length}`);
          } else if (f.kind === 'contains') {
            params.push(JSON.stringify(f.value));
            whereParts.push(`${f.col} @> $${params.length}::jsonb`);
          } else if (f.kind === 'or_user_conn') {
            params.push(f.uid);
            whereParts.push(`(from_user_id = $${params.length} OR to_user_id = $${params.length})`);
          }
        }
        const whereSql = whereParts.length ? `WHERE ${whereParts.join(' AND ')}` : '';

        if (op === 'delete') {
          await ctx.asService((tx) =>
            tx.query(`DELETE FROM public.${table} ${whereSql}`, params),
          );
          return { data: null, error: null };
        }

        const orderSql = orderCol ? `ORDER BY ${orderCol} ASC` : '';
        let limitSql = '';
        if (rangeBounds) {
          const [from, to] = rangeBounds;
          limitSql = `LIMIT ${to - from + 1} OFFSET ${from}`;
        } else if (limitCount != null) {
          limitSql = `LIMIT ${limitCount}`;
        }
        const res = await ctx.asService((tx) =>
          tx.query(`SELECT ${selectCols} FROM public.${table} ${whereSql} ${orderSql} ${limitSql}`, params),
        );
        if (singleMode === 'maybeSingle') {
          return { data: res.rows[0] ?? null, error: null };
        }
        return { data: res.rows, error: null };
      } catch (err) {
        return { data: null, error: { message: err.message } };
      }
    };

    const builder = {
      select(cols = '*') { op = 'select'; selectCols = cols; return builder; },
      insert(row) { op = 'insert'; insertRow = row; return run(); },
      delete() { op = 'delete'; return builder; },
      eq(col, value) { filters.push({ kind: 'eq', col, value }); return builder; },
      contains(col, value) { filters.push({ kind: 'contains', col, value }); return builder; },
      or(expr) {
        const match = /from_user_id\.eq\.([0-9a-f-]+)/i.exec(expr);
        if (match) filters.push({ kind: 'or_user_conn', uid: match[1] });
        return builder;
      },
      order(col) { orderCol = col; return builder; },
      range(from, to) { rangeBounds = [from, to]; return run(); },
      limit(n) { limitCount = n; return run(); },
      maybeSingle() { singleMode = 'maybeSingle'; return run(); },
      then(resolve, reject) { return run().then(resolve, reject); },
    };
    return builder;
  }

  return {
    async rpc(name, args = {}) {
      if (hooks.onRpc) hooks.onRpc(name, args);
      if (hooks.interceptRpc) {
        const intercepted = await hooks.interceptRpc(name, args, () => executeRpc(name, args));
        if (intercepted !== undefined) return intercepted;
      }
      return await executeRpc(name, args);
    },
    from(table) {
      return buildTableQuery(table);
    },
    auth: {
      admin: {
        async deleteUser(uid) {
          try {
            await ctx.db.query('DELETE FROM auth.users WHERE id = $1', [uid]);
            return { error: null };
          } catch (err) {
            return { error: { message: err.message } };
          }
        },
      },
    },
  };

  async function executeRpc(name, args) {
    const def = rpcMap[name];
    if (!def) return { data: null, error: { message: `Unknown RPC: ${name}` } };
    try {
      const res = await ctx.asService((tx) => tx.query(def.sql, def.params(args)));
      return {
        data: def.multiRow ? res.rows : (res.rows[0]?.v ?? null),
        error: null,
      };
    } catch (err) {
      return { data: null, error: { message: err.message } };
    }
  }
}

async function seedSharedSourceNote(ctx, { noteId = 'n_src', pendingBob = true, liveBob = true } = {}) {
  await ctx.createAuthUser({ id: ALICE.uid, email: ALICE.email, name: ALICE.name });
  await ctx.createAuthUser({ id: BOB.uid, email: BOB.email, name: BOB.name });

  const attPath = `users/${ALICE.uid}/notes/${noteId}/1_chart.png`;
  const inlinePath = `users/${ALICE.uid}/notes/${noteId}/2_inline.png`;
  const content = JSON.stringify({
    notedDocument: 1,
    ops: [
      { insert: { notedImage: `noted-media://note-media/${attPath}` } },
      { insert: '\nMiddle\n' },
      { insert: { notedImage: `noted-media://note-media/${inlinePath}` } },
      { insert: '\n' },
    ],
  });
  const attachments = [
    {
      type: 'image',
      name: 'chart.png',
      path: attPath,
      url: `noted-media://note-media/${attPath}`,
    },
  ];

  await ctx.asService((tx) =>
    tx.query(
      `INSERT INTO public.notes(
        note_id, user_id, owner_name, owner_email, title, content, category, color,
        live_member_ids, live_roles, shared_with_user_ids, pending_shared_with_user_ids, attachments
      ) VALUES ($1, $2, $3, $4, $5, $6, 'Work', 'blue', $7::uuid[], $8::jsonb, $9::uuid[], $10::uuid[], $11::jsonb)`,
      [
        noteId,
        ALICE.uid,
        ALICE.name,
        ALICE.email,
        'Quarterly Plan',
        content,
        liveBob ? [BOB.uid] : [],
        JSON.stringify(liveBob ? { [BOB.uid]: 'edit' } : {}),
        pendingBob ? [BOB.uid] : [],
        pendingBob ? [BOB.uid] : [],
        JSON.stringify(attachments),
      ],
    ),
  );

  return { attPath, inlinePath };
}

test('partial copy reserves before blob writes, cleans ambiguous k-th blob without scanning all users, and retries via maintenance on Storage outage', async () => {
  const ctx = await createSupabaseTestDb();
  try {
    const { attPath, inlinePath } = await seedSharedSourceNote(ctx);
    const { storage, state } = createControlledStorage({
      'note-media': [attPath, inlinePath],
    });

    const timeline = [];
    const admin = createPGliteAdmin(ctx, {
      onRpc(name) {
        timeline.push(`rpc:${name}`);
      },
    });
    const sharingStore = createSupabaseNoteSharingStore(admin);
    const maintStore = createSupabaseScheduledMaintenanceStore(admin);
    const verifyToken = verifyTokenFor({ alice: ALICE, bob: BOB });

    // Subcase 1: Second blob writes to Storage ambiguously, then returns an error.
    let copyIndex = 0;
    state.copyHook = async ({ toPath, files }) => {
      copyIndex++;
      timeline.push(`storage:copy:${copyIndex}`);
      if (copyIndex === 2) {
        files.add(toPath);
        return { error: { message: 'gateway timeout after write' } };
      }
      return null;
    };

    const failRes = await handleNoteSharingRequest(
      authedPost({ action: 'acceptNoteCopy', noteId: 'n_src' }, 'bob'),
      { verifyToken, store: sharingStore, storage, env: {} },
    );
    assert.equal(failRes.status, 412);

    // Reservation committed strictly before the first blob write.
    const reserveIdx = timeline.indexOf('rpc:audit_reserve_copy_cleanup');
    const firstCopyIdx = timeline.indexOf('storage:copy:1');
    assert.ok(reserveIdx >= 0 && firstCopyIdx > reserveIdx);

    // Both blob 1 and the ambiguously written blob 2 were purged; source blobs intact.
    assert.deepEqual(state.all('note-media'), [attPath, inlinePath].sort());
    // Copy rollback never scanned the bucket-wide `users` directory.
    assert.ok(!state.listPrefixes.some((entry) => entry.prefix === 'users'));

    // Reservation finished immediately (no 24h account-deletion blocker), while tombstone + sweep remain.
    const counts1 = await ctx.db.query(`
      SELECT
        (SELECT count(*)::int FROM public.audit_copy_cleanup_reservations) AS reservations,
        (SELECT count(*)::int FROM public.note_deletion_tombstones) AS tombstones,
        (SELECT count(*)::int FROM public.audit_copy_sweeps) AS sweeps
    `);
    assert.deepEqual(counts1.rows[0], { reservations: 0, tombstones: 1, sweeps: 1 });

    // Source pending copy remains intact so Bob can retry.
    const pendingAfterFail = await ctx.asService((tx) =>
      tx.query("SELECT pending_shared_with_user_ids FROM public.notes WHERE note_id = 'n_src'"),
    );
    assert.deepEqual(pendingAfterFail.rows[0].pending_shared_with_user_ids, [BOB.uid]);

    // Subcase 2: Partial copy where Storage cleanup ALSO fails -> retains `cleaning` reservation
    // and scheduled maintenance retries it 1 hour later without waiting 24 hours.
    copyIndex = 0;
    let storageOutage = true;
    state.copyHook = async () => {
      copyIndex++;
      if (copyIndex === 2) return { error: { message: 'storage down' } };
      return null;
    };
    state.removeHook = async () => (storageOutage ? { error: { message: 'storage unavailable' } } : null);
    state.listHook = async () => (storageOutage ? { data: null, error: { message: 'storage unavailable' } } : null);

    const outageRes = await handleNoteSharingRequest(
      authedPost({ action: 'acceptNoteCopy', noteId: 'n_src' }, 'bob'),
      { verifyToken, store: sharingStore, storage, env: {} },
    );
    assert.equal(outageRes.status, 412);

    // Blob 1 is still present in Storage and reservation remains in `cleaning` status.
    const orphanBlobs = state.all('note-media').filter((p) => p.startsWith(`users/${BOB.uid}/notes/`));
    assert.equal(orphanBlobs.length, 1);
    const stuckRes = await ctx.db.query(
      'SELECT note_id, status FROM public.audit_copy_cleanup_reservations',
    );
    assert.equal(stuckRes.rows.length, 1);
    assert.equal(stuckRes.rows[0].status, 'cleaning');
    const stuckNoteId = stuckRes.rows[0].note_id;

    // 1 hour later (well before 24h active grace cutoff), Storage recovers and hourly maintenance runs.
    storageOutage = false;
    state.copyHook = null;
    state.removeHook = null;
    state.listHook = null;
    const oneHourLater = new Date(Date.now() + 60 * 60 * 1000);
    const maintRes = await handleScheduledMaintenanceRequest(
      cronPost({ job: 'hourly' }),
      { cronSecret: CRON_SECRET, store: maintStore, storage, env: {}, now: () => oneHourLater },
    );
    assert.equal(maintRes.status, 200);

    assert.deepEqual(state.all('note-media'), [attPath, inlinePath].sort());
    const remainingRes = await ctx.db.query(
      'SELECT count(*)::int AS n FROM public.audit_copy_cleanup_reservations',
    );
    assert.equal(remainingRes.rows[0].n, 0);

    // A late-arriving blob written to the abandoned destination is caught on the next sweep.
    const latePath = `users/${BOB.uid}/notes/${stuckNoteId}/late_arrival.png`;
    state.add('note-media', latePath);
    const sweepRes = await handleScheduledMaintenanceRequest(
      cronPost({ job: 'hourly' }),
      { cronSecret: CRON_SECRET, store: maintStore, storage, env: {}, now: () => new Date(oneHourLater.getTime() + 3600000) },
    );
    assert.equal(sweepRes.status, 200);
    assert.equal(state.has('note-media', latePath), false);
  } finally {
    await ctx.db.close();
  }
});

test('commit failures recover inline-only & attachment blobs, protect committed notes on ambiguous timeout, and recover getProfile failures', async () => {
  const ctx = await createSupabaseTestDb();
  try {
    const { attPath, inlinePath } = await seedSharedSourceNote(ctx);
    const { storage, state } = createControlledStorage({
      'note-media': [attPath, inlinePath],
    });

    let mutateRevisionBeforeCommit = false;
    let droppedCommitRpc = null;
    const admin = createPGliteAdmin(ctx, {
      async interceptRpc(name, args, runReal) {
        if (name === 'audit_duplicate_note' && mutateRevisionBeforeCommit) {
          await ctx.asService((tx) =>
            tx.query("UPDATE public.notes SET revision = revision + 1 WHERE note_id = 'n_src'"),
          );
          return await runReal();
        }
        if (name === droppedCommitRpc) {
          const real = await runReal();
          assert.equal(real.error, null);
          return { data: null, error: { message: 'connection reset after commit' } };
        }
        return undefined;
      },
    });
    const sharingStore = createSupabaseNoteSharingStore(admin);
    const verifyToken = verifyTokenFor({ alice: ALICE, bob: BOB });

    // 1. Revision mismatch during duplicateNote cleans both attachment and inline-only copied blobs.
    mutateRevisionBeforeCommit = true;
    const staleRes = await handleNoteSharingRequest(
      authedPost({ action: 'duplicateNote', noteId: 'n_src' }, 'bob'),
      { verifyToken, store: sharingStore, storage, env: {} },
    );
    assert.equal(staleRes.status, 412);
    assert.deepEqual(state.all('note-media'), [attPath, inlinePath].sort());
    assert.equal(
      (await ctx.db.query('SELECT count(*)::int AS n FROM public.audit_copy_cleanup_reservations')).rows[0].n,
      0,
    );
    mutateRevisionBeforeCommit = false;

    // 2. Profile lookup failure after media copy still routes through unified recovery.
    const brokenProfileStore = {
      ...sharingStore,
      async getProfile() {
        throw new Error('profile service timeout');
      },
    };
    const profileFailRes = await handleNoteSharingRequest(
      authedPost({ action: 'duplicateNote', noteId: 'n_src' }, 'bob'),
      { verifyToken, store: brokenProfileStore, storage, env: {} },
    );
    assert.equal(profileFailRes.status, 500);
    assert.deepEqual(state.all('note-media'), [attPath, inlinePath].sort());
    assert.equal(
      (await ctx.db.query('SELECT count(*)::int AS n FROM public.audit_copy_cleanup_reservations')).rows[0].n,
      0,
    );

    droppedCommitRpc = 'audit_accept_note_copy';
    const ambiguousRes = await handleNoteSharingRequest(
      authedPost({ action: 'acceptNoteCopy', noteId: 'n_src' }, 'bob'),
      { verifyToken, store: sharingStore, storage, env: {} },
    );
    assert.equal(ambiguousRes.status, 200);

    const bobNotes = await ctx.asService((tx) =>
      tx.query('SELECT note_id, content, attachments FROM public.notes WHERE user_id = $1', [BOB.uid]),
    );
    assert.equal(bobNotes.rows.length, 1);
    const committedId = bobNotes.rows[0].note_id;
    assert.deepEqual(await ambiguousRes.json(), { ok: true, noteId: committedId });
    const bobBlobs = state.all('note-media').filter((p) => p.startsWith(`users/${BOB.uid}/notes/${committedId}/`));
    assert.equal(bobBlobs.length, 2);
    assert.ok(bobNotes.rows[0].content.includes(`users/${BOB.uid}/notes/${committedId}/`));
    assert.ok(!bobNotes.rows[0].content.includes('notes/n_src/'));

    // Reservation was cleared without creating a tombstone for the committed note.
    const tombstoneForCommitted = await ctx.db.query(
      'SELECT count(*)::int AS n FROM public.note_deletion_tombstones WHERE note_id = $1',
      [committedId],
    );
    assert.equal(tombstoneForCommitted.rows[0].n, 0);
    assert.equal(
      (await ctx.db.query('SELECT count(*)::int AS n FROM public.audit_copy_cleanup_reservations')).rows[0].n,
      0,
    );

    droppedCommitRpc = 'audit_duplicate_note';
    const duplicateRes = await handleNoteSharingRequest(
      authedPost({ action: 'duplicateNote', noteId: 'n_src' }, 'bob'),
      { verifyToken, store: sharingStore, storage, env: {} },
    );
    assert.equal(duplicateRes.status, 200);
    const duplicateId = (await duplicateRes.json()).noteId;
    assert.notEqual(duplicateId, committedId);
    const duplicates = await ctx.asService((tx) =>
      tx.query('SELECT note_id FROM public.notes WHERE note_id = $1 AND user_id = $2', [duplicateId, BOB.uid]),
    );
    assert.equal(duplicates.rows.length, 1);
    assert.equal(state.all('note-media').filter((p) => p.startsWith(`users/${BOB.uid}/notes/${duplicateId}/`)).length, 2);
  } finally {
    await ctx.db.close();
  }
});

test('retry succeeds with independent private media after prior failure, and cleanup batches rotate fairly', async () => {
  const ctx = await createSupabaseTestDb();
  try {
    const { attPath, inlinePath } = await seedSharedSourceNote(ctx);
    const { storage, state } = createControlledStorage({
      'note-media': [attPath, inlinePath],
    });

    const admin = createPGliteAdmin(ctx);
    const sharingStore = createSupabaseNoteSharingStore(admin);
    const verifyToken = verifyTokenFor({ alice: ALICE, bob: BOB });

    // First attempt fails mid-copy; retry succeeds cleanly.
    let shouldFail = true;
    state.copyHook = async () => (shouldFail ? { error: { message: 'transient' } } : null);

    const first = await handleNoteSharingRequest(
      authedPost({ action: 'acceptNoteCopy', noteId: 'n_src' }, 'bob'),
      { verifyToken, store: sharingStore, storage, env: {} },
    );
    assert.equal(first.status, 412);

    shouldFail = false;
    state.copyHook = null;
    const retry = await handleNoteSharingRequest(
      authedPost({ action: 'acceptNoteCopy', noteId: 'n_src' }, 'bob'),
      { verifyToken, store: sharingStore, storage, env: {} },
    );
    assert.equal(retry.status, 200);
    const { noteId: copiedId } = await retry.json();

    // Independent private media exists for Bob even if Alice deletes her source blobs.
    state.buckets.get('note-media').delete(attPath);
    state.buckets.get('note-media').delete(inlinePath);
    const bobBlobs = state.all('note-media').filter((p) => p.startsWith(`users/${BOB.uid}/notes/${copiedId}/`));
    assert.equal(bobBlobs.length, 2);

    // Second accept attempt is rejected because pending copy was atomically claimed once.
    const doubleAccept = await handleNoteSharingRequest(
      authedPost({ action: 'acceptNoteCopy', noteId: 'n_src' }, 'bob'),
      { verifyToken, store: sharingStore, storage, env: {} },
    );
    assert.equal(doubleAccept.status, 403);

    // Fair batch rotation in audit_list_copy_cleanup prevents head-of-line starvation.
    await ctx.asService((tx) => tx.query("SELECT public.audit_reserve_copy_cleanup('c1', $1)", [BOB.uid]));
    await ctx.asService((tx) => tx.query("SELECT public.audit_reserve_copy_cleanup('c2', $1)", [BOB.uid]));
    await ctx.asService((tx) => tx.query("SELECT public.audit_claim_copy_cleanup('c1', now() + interval '1 minute')"));
    await ctx.asService((tx) => tx.query("SELECT public.audit_claim_copy_cleanup('c2', now() + interval '1 minute')"));

    const batch1 = await ctx.asService((tx) =>
      tx.query("SELECT note_id FROM public.audit_list_copy_cleanup(now() - interval '24 hours', 1)"),
    );
    assert.equal(batch1.rows[0].note_id, 'c1');

    // Re-attempting c1 (e.g., Storage failed again) updates last_attempted_at so c2 is next.
    await ctx.asService((tx) => tx.query("SELECT public.audit_claim_copy_cleanup('c1', now() - interval '24 hours')"));
    const batch2 = await ctx.asService((tx) =>
      tx.query("SELECT note_id FROM public.audit_list_copy_cleanup(now() - interval '24 hours', 1)"),
    );
    assert.equal(batch2.rows[0].note_id, 'c2');
  } finally {
    await ctx.db.close();
  }
});

test('concurrent recipient account deletion waits during in-flight copy, unblocks after unified recovery, and prunes committed reservations', async () => {
  const ctx = await createSupabaseTestDb();
  try {
    const { attPath, inlinePath } = await seedSharedSourceNote(ctx);
    const { storage, state } = createControlledStorage({
      'note-media': [attPath, inlinePath],
    });

    const verifyToken = verifyTokenFor({ alice: ALICE, bob: BOB });
    let deleteDuringCopyStatus = null;
    let triggerRecipientDeleteBeforeCommit = false;
    let storageOutageOnRecovery = false;

    const admin = createPGliteAdmin(ctx, {
      async interceptRpc(name, _args, runReal) {
        if (name === 'audit_duplicate_note' && triggerRecipientDeleteBeforeCommit) {
          triggerRecipientDeleteBeforeCommit = false;
          const delRes = await handleAccountRequest(
            authedPost({ action: 'deleteAccount', currentPassword: 'secret' }, 'bob'),
            {
              verifyToken,
              verifyPassword: async () => true,
              store: accountStore,
              storage,
            },
          );
          deleteDuringCopyStatus = delRes.status;
          if (storageOutageOnRecovery) {
            state.removeHook = async () => ({ error: { message: 'storage down' } });
            state.listHook = async () => ({ data: null, error: { message: 'storage down' } });
          }
        }
        return await runReal();
      },
    });

    const sharingStore = createSupabaseNoteSharingStore(admin);
    const maintStore = createSupabaseScheduledMaintenanceStore(admin);
    const accountStore = createSupabaseAccountStore(admin);

    // 1. Committed copy whose completeCopyCleanup failed does NOT falsely block deleteAccount.
    const commitRes = await handleNoteSharingRequest(
      authedPost({ action: 'duplicateNote', noteId: 'n_src' }, 'bob'),
      {
        verifyToken,
        store: {
          ...sharingStore,
          async completeCopyCleanup() {
            throw new Error('transient complete failure');
          },
        },
        storage,
        env: {},
      },
    );
    assert.equal(commitRes.status, 200);
    assert.equal(
      (await ctx.db.query(
        'SELECT count(*)::int AS n FROM public.audit_copy_cleanup_reservations WHERE user_id = $1',
        [BOB.uid],
      )).rows[0].n,
      1,
    );

    // 2. Now Bob starts a second copy; concurrently, Bob requests deleteAccount while Storage fails recovery.
    triggerRecipientDeleteBeforeCommit = true;
    storageOutageOnRecovery = true;
    const dupRes = await handleNoteSharingRequest(
      authedPost({ action: 'duplicateNote', noteId: 'n_src' }, 'bob'),
      { verifyToken, store: sharingStore, storage, env: {} },
    );

    // deleteAccount saw pendingCopies > 0 (from the active in-flight copy; the committed one was pruned) -> 503.
    assert.equal(deleteDuringCopyStatus, 503);
    // In-flight copy failed commit because Bob entered deleting_accounts.
    assert.equal(dupRes.status, 412);

    // Because Storage was down during recovery, the failed copy stays in `cleaning` and still blocks deleteAccount.
    const blockedRetry = await handleAccountRequest(
      authedPost({ action: 'deleteAccount', currentPassword: 'secret' }, 'bob'),
      { verifyToken, verifyPassword: async () => true, store: accountStore, storage },
    );
    assert.equal(blockedRetry.status, 503);

    // Storage recovers; scheduled maintenance immediately cleans the `cleaning` reservation (no 24h wait).
    state.removeHook = null;
    state.listHook = null;
    const maintRes = await handleScheduledMaintenanceRequest(
      cronPost({ job: 'hourly' }),
      {
        cronSecret: CRON_SECRET,
        store: maintStore,
        storage,
        env: {},
        now: () => new Date(Date.now() + 60 * 60 * 1000),
      },
    );
    assert.equal(maintRes.status, 200);

    // Bob's deleteAccount retry now succeeds immediately and deletes Bob's committed copy + auth user.
    const finalDel = await handleAccountRequest(
      authedPost({ action: 'deleteAccount', currentPassword: 'secret' }, 'bob'),
      { verifyToken, verifyPassword: async () => true, store: accountStore, storage },
    );
    assert.equal(finalDel.status, 200);

    // Alice's source blobs remain intact; all of Bob's media and auth rows are gone.
    assert.deepEqual(state.all('note-media'), [attPath, inlinePath].sort());
    assert.equal(
      (await ctx.db.query('SELECT count(*)::int AS n FROM auth.users WHERE id = $1', [BOB.uid])).rows[0].n,
      0,
    );
  } finally {
    await ctx.db.close();
  }
});

test('concurrent recipient account deletion unblocks immediately when in-flight copy recovers with Storage online', async () => {
  const ctx = await createSupabaseTestDb();
  try {
    const { attPath, inlinePath } = await seedSharedSourceNote(ctx);
    const { storage, state } = createControlledStorage({
      'note-media': [attPath, inlinePath],
    });
    const verifyToken = verifyTokenFor({ alice: ALICE, bob: BOB });

    let deleteDuringCopyStatus = null;
    let triggerDelete = true;
    const admin = createPGliteAdmin(ctx, {
      async interceptRpc(name, _args, runReal) {
        if (name === 'audit_accept_note_copy' && triggerDelete) {
          triggerDelete = false;
          const delRes = await handleAccountRequest(
            authedPost({ action: 'deleteAccount', currentPassword: 'secret' }, 'bob'),
            { verifyToken, verifyPassword: async () => true, store: accountStore, storage },
          );
          deleteDuringCopyStatus = delRes.status;
        }
        return await runReal();
      },
    });
    const sharingStore = createSupabaseNoteSharingStore(admin);
    const accountStore = createSupabaseAccountStore(admin);

    const copyRes = await handleNoteSharingRequest(
      authedPost({ action: 'acceptNoteCopy', noteId: 'n_src' }, 'bob'),
      { verifyToken, store: sharingStore, storage, env: {} },
    );
    assert.equal(deleteDuringCopyStatus, 503);
    assert.equal(copyRes.status, 412);

    // Unified request-time recovery cleaned Bob's copied media and finished the reservation immediately.
    assert.deepEqual(state.all('note-media'), [attPath, inlinePath].sort());
    assert.equal(
      (await ctx.db.query(
        'SELECT count(*)::int AS n FROM public.audit_copy_cleanup_reservations WHERE user_id = $1',
        [BOB.uid],
      )).rows[0].n,
      0,
    );

    // Bob's immediate retry of deleteAccount succeeds without waiting for scheduled maintenance.
    const retryDel = await handleAccountRequest(
      authedPost({ action: 'deleteAccount', currentPassword: 'secret' }, 'bob'),
      { verifyToken, verifyPassword: async () => true, store: accountStore, storage },
    );
    assert.equal(retryDel.status, 200);
    assert.equal(
      (await ctx.db.query('SELECT count(*)::int AS n FROM auth.users WHERE id = $1', [BOB.uid])).rows[0].n,
      0,
    );
  } finally {
    await ctx.db.close();
  }
});

test('concurrent sender account deletion rejects in-flight accept and duplicate commits and cleans recipient media', async () => {
  const ctx = await createSupabaseTestDb();
  try {
    const { attPath, inlinePath } = await seedSharedSourceNote(ctx);
    const { storage, state } = createControlledStorage({
      'note-media': [attPath, inlinePath],
    });

    const verifyToken = verifyTokenFor({ alice: ALICE, bob: BOB });
    let startSenderDeletionBeforeCommit = true;

    const admin = createPGliteAdmin(ctx, {
      async interceptRpc(name, _args, runReal) {
        if (
          (name === 'audit_accept_note_copy' || name === 'audit_duplicate_note') &&
          startSenderDeletionBeforeCommit
        ) {
          startSenderDeletionBeforeCommit = false;
          await ctx.asService((tx) =>
            tx.query('SELECT public.audit_begin_account_deletion($1)', [ALICE.uid]),
          );
        }
        return await runReal();
      },
    });
    const sharingStore = createSupabaseNoteSharingStore(admin);

    // 1. Sender begins deleting account while Bob's acceptNoteCopy is in flight.
    const acceptRes = await handleNoteSharingRequest(
      authedPost({ action: 'acceptNoteCopy', noteId: 'n_src' }, 'bob'),
      { verifyToken, store: sharingStore, storage, env: {} },
    );
    assert.equal(acceptRes.status, 412);
    assert.deepEqual(state.all('note-media'), [attPath, inlinePath].sort());
    assert.equal(
      (await ctx.db.query(
        'SELECT count(*)::int AS n FROM public.audit_copy_cleanup_reservations WHERE user_id = $1',
        [BOB.uid],
      )).rows[0].n,
      0,
    );

    // 2. Bob's duplicateNote against Alice's deleting account is also rejected and recovered cleanly.
    const dupRes = await handleNoteSharingRequest(
      authedPost({ action: 'duplicateNote', noteId: 'n_src' }, 'bob'),
      { verifyToken, store: sharingStore, storage, env: {} },
    );
    assert.equal(dupRes.status, 412);
    assert.deepEqual(state.all('note-media'), [attPath, inlinePath].sort());
    assert.equal(
      (await ctx.asService((tx) => tx.query('SELECT count(*)::int AS n FROM public.notes WHERE user_id = $1', [BOB.uid]))).rows[0].n,
      0,
    );
    assert.equal(
      (await ctx.db.query(
        'SELECT count(*)::int AS n FROM public.audit_copy_cleanup_reservations WHERE user_id = $1',
        [BOB.uid],
      )).rows[0].n,
      0,
    );
  } finally {
    await ctx.db.close();
  }
});
