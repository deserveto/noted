import test from 'node:test';
import assert from 'node:assert/strict';

import { createSupabaseTestDb } from './pglite_supabase_harness.mjs';
import {
  createSupabaseNotedAiStore,
  handleNotedAiRequest,
} from '../functions/noted-ai/handler.ts';
import {
  extractPromptTerms,
  plainTextFromContent,
  rankNotesForPrompt,
  scopedNotes,
} from '../functions/_shared/policy.ts';

const ALICE = '11111111-1111-4111-8111-111111111111';
const BOB = '22222222-2222-4222-8222-222222222222';
const CHARLIE = '33333333-3333-4333-8333-333333333333';
const WS_ALPHA = 'aaaa1111-1111-4111-8111-111111111111';
const WS_BETA = 'bbbb2222-2222-4222-8222-222222222222';
const WS_BOB = 'cccc3333-3333-4333-8333-333333333333';

function postAi(payload) {
  return new Request('https://local/functions/v1/noted-ai', {
    method: 'POST',
    headers: {
      Authorization: 'Bearer token-alice',
      'Content-Type': 'application/json',
    },
    body: JSON.stringify(payload),
  });
}

function makeProviderResponse({ intent = 'answer', text = 'Generated answer', sources = [] }) {
  return new Response(
    JSON.stringify({
      choices: [
        {
          message: {
            content: JSON.stringify({
              intent,
              blocks: [{ t: 'p', x: text }],
              sources,
            }),
          },
        },
      ],
    }),
    { status: 200 },
  );
}

/**
 * Minimal PostgREST-compatible Supabase admin adapter backed by PGlite with query instrumentation.
 */
function createPgliteSupabaseAdmin(harness, { simulateMissingRetrievalRpcs = false } = {}) {
  const queries = [];

  function normalizeRow(row) {
    if (!row || typeof row !== 'object') return row;
    const out = {};
    for (const [k, v] of Object.entries(row)) {
      out[k] = v instanceof Date ? v.toISOString() : v;
    }
    return out;
  }

  function record(kind, target, data) {
    const bytes = Buffer.byteLength(JSON.stringify(data ?? null), 'utf8');
    const rows = Array.isArray(data) ? data.length : data ? 1 : 0;
    queries.push({ kind, target, rows, bytes });
  }

  function buildSelect(table, columns) {
    const state = {
      table,
      columns: columns || '*',
      filters: [],
      orders: [],
      rangeStart: null,
      rangeEnd: null,
      limitCount: null,
      maybeSingle: false,
    };

    const builder = {
      eq(col, val) {
        state.filters.push({ op: '=', col, val });
        return builder;
      },
      neq(col, val) {
        state.filters.push({ op: '<>', col, val });
        return builder;
      },
      is(col, val) {
        state.filters.push({ op: 'IS', col, val });
        return builder;
      },
      contains(col, val) {
        state.filters.push({ op: '@>', col, val });
        return builder;
      },
      in(col, vals) {
        state.filters.push({ op: 'IN', col, val: vals });
        return builder;
      },
      order(col, opts = {}) {
        state.orders.push({ col, ascending: opts.ascending !== false });
        return builder;
      },
      range(start, end) {
        state.rangeStart = start;
        state.rangeEnd = end;
        return builder;
      },
      limit(n) {
        state.limitCount = n;
        return builder;
      },
      maybeSingle() {
        state.maybeSingle = true;
        return builder;
      },
      async execute() {
        try {
          const params = [];
          const where = [];
          for (const f of state.filters) {
            if (f.op === 'IS') {
              if (f.val === null) where.push(`${f.col} IS NULL`);
              else if (f.val === true) where.push(`${f.col} IS TRUE`);
              else if (f.val === false) where.push(`${f.col} IS FALSE`);
            } else if (f.op === '@>') {
              params.push(f.val);
              where.push(`${f.col} @> $${params.length}::uuid[]`);
            } else if (f.op === 'IN') {
              if (!Array.isArray(f.val) || f.val.length === 0) {
                where.push('FALSE');
              } else {
                params.push(f.val);
                where.push(`${f.col} = ANY($${params.length})`);
              }
            } else {
              params.push(f.val);
              where.push(`${f.col} ${f.op} $${params.length}`);
            }
          }
          let sql = `SELECT ${state.columns} FROM public.${state.table}`;
          if (where.length) sql += ` WHERE ${where.join(' AND ')}`;
          if (state.orders.length) {
            sql += ` ORDER BY ${state.orders.map((o) => `${o.col} ${o.ascending ? 'ASC' : 'DESC'}`).join(', ')}`;
          }
          if (state.rangeStart !== null && state.rangeEnd !== null) {
            sql += ` LIMIT ${state.rangeEnd - state.rangeStart + 1} OFFSET ${state.rangeStart}`;
          } else if (state.limitCount !== null) {
            sql += ` LIMIT ${state.limitCount}`;
          }
          const res = await harness.asService((tx) => tx.query(sql, params));
          const rows = res.rows.map(normalizeRow);
          const data = state.maybeSingle ? (rows[0] ?? null) : rows;
          record('select', state.table, data);
          return { data, error: null };
        } catch (err) {
          return { data: null, error: { message: err.message, code: err.code } };
        }
      },
      then(resolve, reject) {
        return builder.execute().then(resolve, reject);
      },
    };
    return builder;
  }

  const admin = {
    from(table) {
      return {
        select(columns = '*') {
          return buildSelect(table, columns);
        },
        async upsert(row, opts = {}) {
          try {
            const cols = Object.keys(row);
            const vals = Object.values(row);
            const placeholders = cols.map((_, i) => `$${i + 1}`).join(', ');
            const conflictCols = opts.onConflict || '';
            let sql = `INSERT INTO public.${table} (${cols.join(', ')}) VALUES (${placeholders})`;
            if (conflictCols) {
              if (opts.ignoreDuplicates) {
                sql += ` ON CONFLICT (${conflictCols}) DO NOTHING`;
              } else {
                const keySet = new Set(conflictCols.split(',').map((s) => s.trim()));
                const updates = cols
                  .filter((c) => !keySet.has(c))
                  .map((c) => `${c} = EXCLUDED.${c}`)
                  .join(', ');
                sql += ` ON CONFLICT (${conflictCols}) DO UPDATE SET ${updates}`;
              }
            }
            await harness.asService((tx) => tx.query(sql, vals));
            return { data: null, error: null };
          } catch (err) {
            return { data: null, error: { message: err.message, code: err.code } };
          }
        },
      };
    },
    async rpc(fnName, args = {}) {
      if (
        simulateMissingRetrievalRpcs &&
        (fnName === 'audit_retrieve_ai_notes' || fnName === 'audit_filter_ai_scope_note_ids')
      ) {
        return {
          data: null,
          error: { code: 'PGRST202', message: `Could not find the function public.${fnName}` },
        };
      }
      try {
        const entries = Object.entries(args);
        const paramList = entries.map(([k], i) => `${k} => $${i + 1}`).join(', ');
        const values = entries.map(([, v]) => v);
        const meta = await harness.asService((tx) =>
          tx.query(
            `SELECT proretset FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
             WHERE n.nspname = 'public' AND p.proname = $1 LIMIT 1`,
            [fnName],
          ),
        );
        const returnsSet = Boolean(meta.rows[0]?.proretset);
        const sql = returnsSet
          ? `SELECT * FROM public.${fnName}(${paramList})`
          : `SELECT public.${fnName}(${paramList}) AS result`;
        const res = await harness.asService((tx) => tx.query(sql, values));
        const data = returnsSet ? res.rows.map(normalizeRow) : (res.rows[0]?.result ?? null);
        record('rpc', fnName, data);
        return { data, error: null };
      } catch (err) {
        return { data: null, error: { message: err.message, code: err.code } };
      }
    },
  };

  const retrievalMetrics = () => {
    const retrievalTables = new Set(['notes', 'user_favorites', 'personal_workspace_notes']);
    const retrievalRpcs = new Set(['audit_retrieve_ai_notes', 'audit_filter_ai_scope_note_ids']);
    const relevant = queries.filter(
      (q) =>
        (q.kind === 'select' && retrievalTables.has(q.target)) ||
        (q.kind === 'rpc' && retrievalRpcs.has(q.target)),
    );
    return {
      queryCount: relevant.length,
      rows: relevant.reduce((sum, q) => sum + q.rows, 0),
      bytes: relevant.reduce((sum, q) => sum + q.bytes, 0),
    };
  };

  return { admin, queries, retrievalMetrics };
}

test('noted_ai_search_text matches plainTextFromContent for prompt-term matching and enforces service-only RPC privileges', async () => {
  const harness = await createSupabaseTestDb();
  try {
    await harness.createAuthUser({ id: ALICE, email: 'alice@example.com', name: 'Alice' });

    const cases = [
      JSON.stringify({ notedDocument: 1, ops: [{ insert: 'Simple quarterly budget plan.\n' }] }),
      JSON.stringify({
        notedDocument: 1,
        ops: [
          { insert: 'Split ' },
          { insert: 'road' },
          { insert: 'map', attributes: { bold: true } },
          { insert: { notedImage: 'noted-media://note-media/u/n/img.png' } },
          { insert: ' tail_token\n' },
        ],
      }),
      JSON.stringify({ notedDocument: 1, ops: [] }),
      '   {"notedDocument":1,"ops":[{"insert":"Leading spaces JSON"}]}',
      '\uFEFF\u00A0\u2028\u000B{"notedDocument":1,"ops":[{"insert":"road"},{"insert":"map"}]}',
      'v{"notedDocument":1,"ops":[{"insert":"road"},{"insert":"map"}]}',
      '{malformed json with **bold** and <p>html_tag</p> #roadmap',
      '<div class="ignored">Alpha</div> **beta** _gamma_ `delta` ~eps~ >quote #hash a-b',
      'Plain text with\tmultiple\n\nnewlines and spaces',
      '',
    ];

    const probeTerms = [
      'quarterly',
      'roadmap',
      'insert',
      'noteddocument',
      'bold',
      'tail_token',
      'html_tag',
      'ignored',
      'alpha',
      'beta',
      'gamma',
      'delta',
      'hash',
      'leading',
    ];

    for (const raw of cases) {
      const sqlText = (
        await harness.asService((tx) =>
          tx.query('SELECT public.noted_ai_search_text($1) AS txt', [raw]),
        )
      ).rows[0].txt;
      const jsText = plainTextFromContent(raw);
      for (const term of probeTerms) {
        assert.equal(
          sqlText.toLowerCase().includes(term),
          jsText.toLowerCase().includes(term),
          `Mismatch for term "${term}" on input ${JSON.stringify(raw)}`,
        );
      }
    }

    // Authenticated and anon callers must be denied on all retrieval functions.
    await assert.rejects(() =>
      harness.asUser(ALICE, (tx) =>
        tx.query('SELECT * FROM public.audit_retrieve_ai_notes($1)', [ALICE]),
      ),
    );
    await assert.rejects(() =>
      harness.asUser(ALICE, (tx) =>
        tx.query('SELECT * FROM public.audit_filter_ai_scope_note_ids($1)', [ALICE]),
      ),
    );
    await assert.rejects(() =>
      harness.asAnon((tx) => tx.query("SELECT public.noted_ai_search_text('hello')")),
    );
  } finally {
    await harness.db.close();
  }
});

test('narrowed AI retrieval preserves ranking, personal workspaces, favorites, history scope, and PostgREST fallback parity', async () => {
  const harness = await createSupabaseTestDb();
  try {
    await harness.createAuthUser({ id: ALICE, email: 'alice@example.com', name: 'Alice' });
    await harness.createAuthUser({ id: BOB, email: 'bob@example.com', name: 'Bob' });
    await harness.createAuthUser({ id: CHARLIE, email: 'charlie@example.com', name: 'Charlie' });

    await harness.asService(async (tx) => {
      await tx.query(
        `INSERT INTO public.personal_workspaces (id, user_id, name)
         VALUES ($1, $2, 'Alpha'), ($3, $2, 'Beta'), ($4, $5, 'Bob Personal')`,
        [WS_ALPHA, ALICE, WS_BETA, WS_BOB, BOB],
      );

      const base = Date.parse('2026-10-01T00:00:00Z');
      // 80 owned notes for Alice
      for (let i = 0; i < 80; i++) {
        const id = `own_${String(i).padStart(2, '0')}`;
        const cat = i % 2 === 0 ? 'Work' : 'Personal';
        const isFav = i < 6;
        // Include split-word Quill ops on own_12 to prove exact Quill plain-text matching
        const content =
          i === 12
            ? '\uFEFF' + JSON.stringify({
                notedDocument: 1,
                ops: [{ insert: 'Launch road' }, { insert: 'map', attributes: { bold: true } }, { insert: ' budget budget\n' }],
              })
            : JSON.stringify({
                notedDocument: 1,
                ops: [
                  {
                    insert:
                      `Owned note ${i} ` +
                      (i % 10 === 0 ? 'roadmap budget quarterly ' : '') +
                      (i === 3 ? 'exact selected snippet here ' : '') +
                      'filler '.repeat(120),
                  },
                ],
              });
        // Give own_20 and own_21 identical timestamps to verify deterministic tie-break
        const ts =
          i === 20 || i === 21
            ? new Date(base + 5000000).toISOString()
            : new Date(base + i * 60000).toISOString();
        await tx.query(
          `INSERT INTO public.notes (note_id, user_id, title, content, category, is_favorite, attachments, created_at, updated_at)
           VALUES ($1, $2, $3, $4, $5, $6, $7::jsonb, $8, $8)`,
          [
            id,
            ALICE,
            `Owned ${i}`,
            content,
            cat,
            isFav,
            JSON.stringify([{ type: 'image', name: 'pic.png', path: `users/${ALICE}/notes/${id}/pic.png`, url: 'noted-media://x' }]),
            ts,
          ],
        );
        if (i < 10) {
          await tx.query(
            'INSERT INTO public.personal_workspace_notes (user_id, note_id, workspace_id) VALUES ($1, $2, $3)',
            [ALICE, id, WS_ALPHA],
          );
        } else if (i < 20) {
          await tx.query(
            'INSERT INTO public.personal_workspace_notes (user_id, note_id, workspace_id) VALUES ($1, $2, $3)',
            [ALICE, id, WS_BETA],
          );
        }
        // Stray user_favorites row on owned non-favorite note own_07 (must NOT appear in fav scope!)
        if (i === 7) {
          await tx.query('INSERT INTO public.user_favorites (user_id, note_id) VALUES ($1, $2)', [
            ALICE,
            id,
          ]);
        }
      }

      // 20 live collaborator notes owned by Bob, shared live with Alice
      for (let i = 0; i < 20; i++) {
        const id = `live_${String(i).padStart(2, '0')}`;
        const ts = new Date(base + (80 + i) * 60000).toISOString();
        await tx.query(
          `INSERT INTO public.notes (note_id, user_id, title, content, category, is_favorite, live_member_ids, live_roles, created_at, updated_at)
           VALUES ($1, $2, $3, $4, 'Work', $5, ARRAY[$6]::uuid[], jsonb_build_object($6::text, 'view'), $7, $7)`,
          [
            id,
            BOB,
            `Live ${i}`,
            JSON.stringify({
              notedDocument: 1,
              ops: [{ insert: `Shared live ${i} ${i % 5 === 0 ? 'roadmap quarterly ' : ''}` + 'body '.repeat(100) }],
            }),
            i % 2 === 0, // Bob's favorite flag must NOT count for Alice
            ALICE,
            ts,
          ],
        );
        // Bob assigns live_05 to Bob's personal workspace -> still in Alice's 'default' workspace!
        if (i === 5) {
          await tx.query(
            'INSERT INTO public.personal_workspace_notes (user_id, note_id, workspace_id) VALUES ($1, $2, $3)',
            [BOB, id, WS_BOB],
          );
        }
        // Alice assigns live_00..01 to WS_ALPHA and favorites live_00..02
        if (i < 2) {
          await tx.query(
            'INSERT INTO public.personal_workspace_notes (user_id, note_id, workspace_id) VALUES ($1, $2, $3)',
            [ALICE, id, WS_ALPHA],
          );
        }
        if (i < 3) {
          await tx.query('INSERT INTO public.user_favorites (user_id, note_id) VALUES ($1, $2)', [
            ALICE,
            id,
          ]);
        }
      }

      // Unauthorized / trashed / pending-copy notes with stale workspace & favorite rows
      await tx.query(
        `INSERT INTO public.notes (note_id, user_id, title, content, category, deleted_at)
         VALUES ('trashed_1', $1, 'Trashed roadmap budget', 'roadmap budget', 'Work', now())`,
        [ALICE],
      );
      await tx.query(
        `INSERT INTO public.notes (note_id, user_id, title, content, category, pending_shared_with_user_ids)
         VALUES ('pending_1', $1, 'Pending roadmap budget', 'roadmap budget', 'Work', ARRAY[$2]::uuid[])`,
        [BOB, ALICE],
      );
      await tx.query(
        `INSERT INTO public.notes (note_id, user_id, title, content, category)
         VALUES ('revoked_1', $1, 'Revoked roadmap budget', 'roadmap budget', 'Work')`,
        [BOB],
      );
      for (const staleId of ['trashed_1', 'revoked_1']) {
        await tx.query(
          'INSERT INTO public.personal_workspace_notes (user_id, note_id, workspace_id) VALUES ($1, $2, $3)',
          [ALICE, staleId, WS_ALPHA],
        );
        await tx.query('INSERT INTO public.user_favorites (user_id, note_id) VALUES ($1, $2)', [
          ALICE,
          staleId,
        ]);
      }

      await tx.query(
        `INSERT INTO public.notes (note_id, user_id, title, content, category, live_member_ids, live_roles, updated_at)
         VALUES
           ('deleting_owner_1', $1, 'Deleting roadmap budget', 'roadmap budget', 'Work', ARRAY[$2]::uuid[], jsonb_build_object($2::text, 'view'), '2099-01-01'),
           ('deleting_owner_default', $1, 'Private default note', 'roadmap budget', 'Work', ARRAY[$2]::uuid[], jsonb_build_object($2::text, 'view'), '2099-01-01')`,
        [CHARLIE, ALICE],
      );
      await tx.query(
        "INSERT INTO public.personal_workspace_notes (user_id, note_id, workspace_id) VALUES ($1, 'deleting_owner_1', $2)",
        [ALICE, WS_ALPHA],
      );
      await tx.query(
        "INSERT INTO public.user_favorites (user_id, note_id) VALUES ($1, 'deleting_owner_1')",
        [ALICE],
      );
      await tx.query(
        `INSERT INTO public.notes (note_id, user_id, live_member_ids, live_roles, updated_at)
         VALUES
           ('tie_b', $1, ARRAY[$2]::uuid[], jsonb_build_object($2::text, 'view'), '2098-01-01'),
           ('tie_a', $1, ARRAY[$2]::uuid[], jsonb_build_object($2::text, 'view'), '2098-01-01')`,
        [BOB, ALICE],
      );
      await tx.query('SELECT public.audit_begin_account_deletion($1)', [CHARLIE]);
    });

    const baseline = await harness.asService(async (tx) => {
        const owned = (
          await tx.query(
            `SELECT * FROM public.notes WHERE user_id = $1 AND deleted_at IS NULL AND deletion_started_at IS NULL ORDER BY note_id ASC`,
            [ALICE],
          )
        ).rows;
        const live = (
          await tx.query(
            `SELECT * FROM public.notes WHERE live_member_ids @> ARRAY[$1]::uuid[] AND user_id <> $1 AND deleted_at IS NULL AND deletion_started_at IS NULL AND user_id <> $2 ORDER BY note_id ASC`,
            [ALICE, CHARLIE],
          )
        ).rows;
        const favs = new Set(
          (await tx.query('SELECT note_id FROM public.user_favorites WHERE user_id = $1', [ALICE]))
            .rows.map((r) => r.note_id),
        );
        const wsMap = new Map(
          (
            await tx.query(
              'SELECT note_id, workspace_id FROM public.personal_workspace_notes WHERE user_id = $1',
              [ALICE],
            )
          ).rows.map((r) => [r.note_id, String(r.workspace_id)]),
        );
        return [...owned, ...live].map((row) => ({
          id: row.note_id,
          workspaceId: wsMap.get(row.note_id),
          title: row.title ?? '',
          content: row.content ?? '',
          category: row.category ?? 'Personal',
          isFavorite: row.user_id === ALICE ? Boolean(row.is_favorite) : favs.has(row.note_id),
          updatedAt: row.updated_at instanceof Date ? row.updated_at.toISOString() : row.updated_at,
        }));
      });

    const scopeMatrix = [
      [{ kind: 'all' }, 'Summarize roadmap budget budget quarterly'],
      [{ kind: 'all' }, 'hi'],
      [{ kind: 'workspace', id: WS_ALPHA }, 'Summarize roadmap budget'],
      [{ kind: 'workspace', id: 'default' }, 'Summarize roadmap budget'],
      [{ kind: 'workspace', id: 'not-a-uuid' }, 'Summarize roadmap'],
      [{ kind: 'fav' }, 'Summarize roadmap'],
      [{ kind: 'cat', cat: 'Work' }, 'Summarize roadmap'],
      [{ kind: 'cat', cat: 123 }, 'Summarize roadmap'],
      [{ kind: 'notes', ids: ['own_00', 'live_00', 'revoked_1', 'trashed_1', 'pending_1', 'deleting_owner_1', 'deleting_owner_default'] }, 'roadmap'],
      [{ kind: 'notes', ids: [] }, 'roadmap'],
    ];

    for (const simulateMissingRetrievalRpcs of [false, true]) {
      const { admin } = createPgliteSupabaseAdmin(harness, { simulateMissingRetrievalRpcs });
      const store = createSupabaseNotedAiStore(admin);

      for (const [scope, prompt] of scopeMatrix) {
        const expected = rankNotesForPrompt(scopedNotes(baseline, scope), prompt, 8).map(
          (n) => n.id,
        );
        const normalized =
          scope.kind === 'cat'
            ? { kind: 'cat', cat: typeof scope.cat === 'string' ? scope.cat : null }
            : scope;
        const actual = (
          await store.retrieveScopedNotes({
            uid: ALICE,
            scope: normalized,
            terms: extractPromptTerms(prompt),
            limit: 8,
          })
        ).map((n) => n.id);
        assert.deepEqual(
          actual,
          expected,
          `Parity mismatch (fallback=${simulateMissingRetrievalRpcs}) for scope=${JSON.stringify(scope)} prompt=${JSON.stringify(prompt)}`,
        );
      }

      const latest = await store.retrieveScopedNotes({
        uid: ALICE, scope: { kind: 'all' }, terms: [], limit: 1,
      });
      assert.deepEqual(latest.map((note) => note.id), ['tie_a']);
      const splitWord = await store.retrieveScopedNotes({
        uid: ALICE,
        scope: { kind: 'notes', ids: ['own_12', 'own_13'] },
        terms: ['roadmap'],
        limit: 1,
      });
      assert.deepEqual(splitWord.map((note) => note.id), ['own_12']);
      assert.deepEqual(
        [...await store.filterAccessibleNoteIds(ALICE, ['live_05', 'deleting_owner_1'])],
        ['live_05'],
      );

      // Verify Bob's personal workspace assignment on live_05 keeps live_05 in Alice's 'default' workspace
      const defaultVerified = await store.filterScopedAccessibleNoteIds({
        uid: ALICE,
        scope: { kind: 'workspace', id: 'default' },
        noteIds: ['live_05', 'own_00', 'revoked_1', 'trashed_1', 'deleting_owner_default'],
      });
      assert.deepEqual([...defaultVerified].sort(), ['live_05']);

      // Verify favorites asymmetry in filterScopedAccessibleNoteIds
      const favVerified = await store.filterScopedAccessibleNoteIds({
        uid: ALICE,
        scope: { kind: 'fav' },
        noteIds: ['own_00', 'own_07', 'live_00', 'live_04', 'revoked_1', 'trashed_1', 'deleting_owner_1'],
      });
      assert.deepEqual([...favVerified].sort(), ['live_00', 'own_00']);
    }

    // End-to-end handler checks: selection-only query volume, 9th-note scoped history retention, and source stripping
    const { admin, queries, retrievalMetrics } = createPgliteSupabaseAdmin(harness);
    const store = createSupabaseNotedAiStore(admin);
    const verifyToken = async () => ({ uid: ALICE, email: 'alice@example.com' });

    // Seed history in WS_ALPHA referencing own_01 (9th/outside top 8 in WS_ALPHA) and own_15 (WS_BETA, outside scope)
    await harness.asService(async (tx) => {
      await tx.query(
        `INSERT INTO public.ai_chats (user_id, chat_id, title, scope) VALUES ($1, 'chat_ws', 'Alpha chat', $2::jsonb)`,
        [ALICE, JSON.stringify({ kind: 'workspace', id: WS_ALPHA })],
      );
      await tx.query(
        `INSERT INTO public.ai_messages (id, user_id, chat_id, role, text, blocks, context_dependencies, created_at)
         VALUES
          ('h_in', $1, 'chat_ws', 'ai', '', '[{"t":"p","x":"In-scope 9th note fact"}]'::jsonb, '["own_01"]'::jsonb, now() - interval '5 minutes'),
          ('h_out', $1, 'chat_ws', 'ai', '', '[{"t":"p","x":"Out-of-scope Beta secret"}]'::jsonb, '["own_15"]'::jsonb, now() - interval '4 minutes'),
          ('h_rev', $1, 'chat_ws', 'ai', '', '[{"t":"p","x":"Revoked secret"}]'::jsonb, '["revoked_1"]'::jsonb, now() - interval '3 minutes'),
          ('h_leg', $1, 'chat_ws', 'ai', '', '[{"t":"p","x":"Legacy unmarked secret"}]'::jsonb, NULL, now() - interval '2 minutes')`,
        [ALICE],
      );
    });

    // 1. Selection-only reads ONLY 1 note row pre-provider + 1 ID-only row post-provider
    queries.length = 0;
    const selRes = await handleNotedAiRequest(
      postAi({
        prompt: 'Rewrite formally',
        scope: { kind: 'all' },
        selection: 'exact selected snippet here',
        selectionNoteId: 'own_03',
        selectionOnly: true,
        chatId: 'chat_ws',
        requestId: 'req_sel_only',
      }),
      {
        verifyToken,
        store,
        env: { aiApiKey: 'test-key' },
        fetchImpl: async (_url, init) => {
          const body = JSON.parse(String(init.body));
          assert.equal(body.messages.length, 2);
          const user = JSON.parse(body.messages[1].content);
          assert.deepEqual(user.notes, []);
          assert.equal(user.selectedText, 'exact selected snippet here');
          return makeProviderResponse({
            intent: 'rewrite',
            text: 'Refined wording',
            sources: ['own_03', 'own_00', 'revoked_1'],
          });
        },
      },
    );
    assert.equal(selRes.status, 200);
    const selJson = await selRes.json();
    assert.deepEqual(selJson.sources, ['own_03']); // Only supplied selectionNoteId is citable
    assert.equal(retrievalMetrics().rows, 2); // 1 note fetch + 1 ID recheck
    assert.equal(retrievalMetrics().queryCount, 2);

    // 2. Workspace scope retains 9th in-scope history note, excludes out-of-scope/revoked/legacy history, and tracks all deps
    queries.length = 0;
    let capturedMessages;
    const wsRes = await handleNotedAiRequest(
      postAi({
        prompt: 'Summarize alpha roadmap',
        scope: { kind: 'workspace', id: WS_ALPHA },
        chatId: 'chat_ws',
        requestId: 'req_ws_alpha',
      }),
      {
        verifyToken,
        store,
        env: { aiApiKey: 'test-key' },
        fetchImpl: async (_url, init) => {
          capturedMessages = JSON.parse(String(init.body)).messages;
          return makeProviderResponse({
            intent: 'summary',
            text: 'Alpha summary',
            sources: ['own_00', 'own_01', 'own_15', 'revoked_1'],
          });
        },
      },
    );
    assert.equal(wsRes.status, 200);
    const wsJson = await wsRes.json();
    const historyStr = JSON.stringify(capturedMessages);
    assert.match(historyStr, /In-scope 9th note fact/);
    assert.doesNotMatch(historyStr, /Out-of-scope Beta secret/);
    assert.doesNotMatch(historyStr, /Revoked secret/);
    assert.doesNotMatch(historyStr, /Legacy unmarked secret/);
    // own_01 came from retained history deps (outside top 8) and is therefore valid to cite; own_15 & revoked_1 are stripped
    assert.deepEqual(wsJson.sources, ['own_00', 'own_01']);
    assert.ok(retrievalMetrics().rows <= 25, `Expected narrowed workspace reads, got ${retrievalMetrics().rows}`);

    // Verify persisted context_dependencies includes own_01 from history + all 8 ranked WS_ALPHA notes
    const persistedDeps = (
      await harness.asService((tx) =>
        tx.query(
          `SELECT context_dependencies FROM public.ai_messages WHERE id = $1`,
          [wsJson.messageId],
        ),
      )
    ).rows[0].context_dependencies;
    assert.ok(persistedDeps.includes('own_01'));
    assert.ok(persistedDeps.includes('own_00'));
    assert.ok(!persistedDeps.includes('own_15'));

    // 3. Selection verification rejects invented text, unauthorized/trashed/pending notes before calling provider
    let providerCalls = 0;
    for (const badPayload of [
      { prompt: 'edit', selection: '   ', selectionNoteId: 'own_03', selectionOnly: true },
      { prompt: 'edit', selection: 'invented phrase', selectionNoteId: 'own_03', selectionOnly: true },
      { prompt: 'edit', selection: 'roadmap', selectionNoteId: 'revoked_1', selectionOnly: true },
      { prompt: 'edit', selection: 'roadmap', selectionNoteId: 'trashed_1', selectionOnly: true },
      { prompt: 'edit', selection: 'roadmap', selectionNoteId: 'pending_1', selectionOnly: true },
      { prompt: 'edit', selection: 'roadmap', selectionNoteId: 'deleting_owner_1', selectionOnly: true },
      { prompt: 'edit', selection: 'roadmap', selectionNoteId: 'deleting_owner_1', scope: { kind: 'notes', ids: ['own_00'] } },
    ]) {
      const res = await handleNotedAiRequest(postAi(badPayload), {
        verifyToken,
        store,
        env: { aiApiKey: 'test-key' },
        fetchImpl: async () => {
          providerCalls++;
          return makeProviderResponse({ text: 'should not run' });
        },
      });
      assert.ok(res.status === 400 || res.status === 403, `Expected 400/403, got ${res.status}`);
    }
    assert.equal(providerCalls, 0);
  } finally {
    await harness.db.close();
  }
});

test('access loss during generation fails closed across selection-only, uncited workspace context, history deps, and atomic commit', async () => {
  const harness = await createSupabaseTestDb();
  try {
    await harness.createAuthUser({ id: ALICE, email: 'alice@example.com', name: 'Alice' });
    await harness.createAuthUser({ id: BOB, email: 'bob@example.com', name: 'Bob' });

    await harness.asService(async (tx) => {
      await tx.query(
        `INSERT INTO public.personal_workspaces (id, user_id, name) VALUES ($1, $2, 'Team Alpha')`,
        [WS_ALPHA, ALICE],
      );
      await tx.query(
        `INSERT INTO public.notes (note_id, user_id, title, content, category, live_member_ids, live_roles, updated_at)
         VALUES
          ('sel_live', $2, 'Shared Draft', '{"notedDocument":1,"ops":[{"insert":"Sensitive shared clause\\n"}]}', 'Work', ARRAY[$1]::uuid[], jsonb_build_object($1::text, 'edit'), now()),
          ('sel_own', $1, 'Owned Draft', '{"notedDocument":1,"ops":[{"insert":"Owner draft paragraph\\n"}]}', 'Work', '{}', '{}', now()),
          ('ws_keep', $1, 'Alpha Keep', '{"notedDocument":1,"ops":[{"insert":"alpha keep roadmap\\n"}]}', 'Work', '{}', '{}', now()),
          ('ws_uncited', $2, 'Alpha Secret', '{"notedDocument":1,"ops":[{"insert":"alpha secret roadmap\\n"}]}', 'Work', ARRAY[$1]::uuid[], jsonb_build_object($1::text, 'view'), now()),
          ('hist_dep', $2, 'Old Shared Context', '{"notedDocument":1,"ops":[{"insert":"historical background\\n"}]}', 'Personal', ARRAY[$1]::uuid[], jsonb_build_object($1::text, 'view'), now() - interval '10 days'),
          ('race_note', $2, 'Race Shared', '{"notedDocument":1,"ops":[{"insert":"race content\\n"}]}', 'Work', ARRAY[$1]::uuid[], jsonb_build_object($1::text, 'view'), now())`,
        [ALICE, BOB],
      );
      for (const id of ['ws_keep', 'ws_uncited']) {
        await tx.query(
          'INSERT INTO public.personal_workspace_notes (user_id, note_id, workspace_id) VALUES ($1, $2, $3)',
          [ALICE, id, WS_ALPHA],
        );
      }
      // Create 8 newer owned notes so hist_dep is outside top-8 ranked notes in broad scope
      for (let i = 0; i < 8; i++) {
        await tx.query(
          `INSERT INTO public.notes (note_id, user_id, title, content, category, updated_at)
           VALUES ($1, $2, $3, '{"notedDocument":1,"ops":[{"insert":"recent broad topic\\n"}]}', 'Work', now() + ($4 || ' seconds')::interval)`,
          [`recent_${i}`, ALICE, `Recent ${i}`, String(i + 1)],
        );
      }
      await tx.query(
        `INSERT INTO public.ai_chats (user_id, chat_id, title, scope) VALUES ($1, 'chat_hist_loss', 'History Loss', '{"kind":"all"}'::jsonb)`,
        [ALICE],
      );
      await tx.query(
        `INSERT INTO public.ai_messages (id, user_id, chat_id, role, text, blocks, context_dependencies, created_at)
         VALUES ('m_hist_dep', $1, 'chat_hist_loss', 'ai', '', '[{"t":"p","x":"Prior turn from hist_dep"}]'::jsonb, '["hist_dep"]'::jsonb, now() - interval '1 minute')`,
        [ALICE],
      );
    });

    const { admin } = createPgliteSupabaseAdmin(harness);
    const store = createSupabaseNotedAiStore(admin);
    const verifyToken = async () => ({ uid: ALICE, email: 'alice@example.com' });

    const countMessages = async () =>
      (await harness.asService((tx) => tx.query('SELECT count(*)::int AS n FROM public.ai_messages')))
        .rows[0].n;
    const initialMsgCount = await countMessages();

    // 1. Selection-only: live collaborator access revoked during provider generation
    const res1 = await handleNotedAiRequest(
      postAi({
        prompt: 'Rewrite concisely',
        selection: 'Sensitive shared clause',
        selectionNoteId: 'sel_live',
        selectionOnly: true,
        requestId: 'loss_sel_revoke',
      }),
      {
        verifyToken,
        store,
        env: { aiApiKey: 'test-key' },
        fetchImpl: async () => {
          await harness.asService((tx) =>
            tx.query(
              `UPDATE public.notes SET live_member_ids = '{}', live_roles = '{}' WHERE note_id = 'sel_live'`,
            ),
          );
          return makeProviderResponse({ text: 'LEAKED_REVOKED_SELECTION', sources: ['sel_live'] });
        },
      },
    );
    assert.equal(res1.status, 403);
    assert.doesNotMatch(await res1.text(), /LEAKED_REVOKED_SELECTION/);
    assert.equal(await countMessages(), initialMsgCount);

    // 2. Selection-only: note soft-deleted during provider generation
    const res2 = await handleNotedAiRequest(
      postAi({
        prompt: 'Rewrite concisely',
        selection: 'Owner draft paragraph',
        selectionNoteId: 'sel_own',
        selectionOnly: true,
        requestId: 'loss_sel_trash',
      }),
      {
        verifyToken,
        store,
        env: { aiApiKey: 'test-key' },
        fetchImpl: async () => {
          await harness.asService((tx) =>
            tx.query(`UPDATE public.notes SET deleted_at = now() WHERE note_id = 'sel_own'`),
          );
          return makeProviderResponse({ text: 'LEAKED_TRASHED_SELECTION', sources: ['sel_own'] });
        },
      },
    );
    assert.equal(res2.status, 403);
    assert.doesNotMatch(await res2.text(), /LEAKED_TRASHED_SELECTION/);
    assert.equal(await countMessages(), initialMsgCount);

    // 3. Workspace scope: uncited supplied note revoked during generation
    const res3 = await handleNotedAiRequest(
      postAi({
        prompt: 'Summarize alpha roadmap',
        scope: { kind: 'workspace', id: WS_ALPHA },
        requestId: 'loss_ws_uncited',
      }),
      {
        verifyToken,
        store,
        env: { aiApiKey: 'test-key' },
        fetchImpl: async () => {
          await harness.asService((tx) =>
            tx.query(
              `UPDATE public.notes SET live_member_ids = '{}', live_roles = '{}' WHERE note_id = 'ws_uncited'`,
            ),
          );
          // Model only cites ws_keep, NOT ws_uncited
          return makeProviderResponse({ text: 'LEAKED_UNCITED_WS', sources: ['ws_keep'] });
        },
      },
    );
    assert.equal(res3.status, 403);
    assert.doesNotMatch(await res3.text(), /LEAKED_UNCITED_WS/);
    assert.equal(await countMessages(), initialMsgCount);

    // 4. Broad scope with history: uncited note referenced ONLY via prior history revoked during generation
    const res4 = await handleNotedAiRequest(
      postAi({
        prompt: 'Summarize recent broad topic',
        scope: { kind: 'all' },
        chatId: 'chat_hist_loss',
        requestId: 'loss_hist_dep',
      }),
      {
        verifyToken,
        store,
        env: { aiApiKey: 'test-key' },
        fetchImpl: async (_url, init) => {
          const body = JSON.parse(String(init.body));
          const user = JSON.parse(body.messages.at(-1).content);
          assert.ok(!user.notes.some((n) => n.id === 'hist_dep'), 'hist_dep should be outside top 8');
          assert.match(JSON.stringify(body.messages), /Prior turn from hist_dep/);
          await harness.asService((tx) =>
            tx.query(
              `UPDATE public.notes SET live_member_ids = '{}', live_roles = '{}' WHERE note_id = 'hist_dep'`,
            ),
          );
          return makeProviderResponse({ text: 'LEAKED_HIST_DEP', sources: ['recent_0'] });
        },
      },
    );
    assert.equal(res4.status, 403);
    assert.doesNotMatch(await res4.text(), /LEAKED_HIST_DEP/);
    assert.equal(await countMessages(), initialMsgCount);

    // 5. Atomic commit race: revocation happens AFTER pre-commit check, caught inside audit_commit_ai_exchange
    // Test both persist=true (aiHistory: true) and persist=false (aiHistory: false)
    for (const aiHistory of [true, false]) {
      await harness.asService((tx) =>
        tx.query(
          `UPDATE public.notes SET live_member_ids = ARRAY[$1]::uuid[], live_roles = jsonb_build_object($1::text, 'view') WHERE note_id = 'race_note'`,
          [ALICE],
        ),
      );
      const raceStore = {
        ...store,
        async getSettings() {
          return { aiEnabled: true, aiHistory };
        },
        async filterAccessibleNoteIds(uid, ids) {
          const allowed = await store.filterAccessibleNoteIds(uid, ids);
          // Revoke right after pre-commit check passes, right before audit_commit_ai_exchange runs
          await harness.asService((tx) =>
            tx.query(
              `UPDATE public.notes SET live_member_ids = '{}', live_roles = '{}' WHERE note_id = 'race_note'`,
            ),
          );
          return allowed;
        },
      };
      const res5 = await handleNotedAiRequest(
        postAi({
          prompt: 'Summarize race content',
          scope: { kind: 'notes', ids: ['race_note'] },
          requestId: `loss_atomic_race_${aiHistory}`,
        }),
        {
          verifyToken,
          store: raceStore,
          env: { aiApiKey: 'test-key' },
          fetchImpl: async () =>
            makeProviderResponse({ text: 'LEAKED_ATOMIC_RACE', sources: ['race_note'] }),
        },
      );
      assert.equal(res5.status, 403);
      assert.doesNotMatch(await res5.text(), /LEAKED_ATOMIC_RACE/);
      assert.equal(await countMessages(), initialMsgCount);
    }

    // 6. An owner deletion barrier installed mid-generation is caught before commit.
    await harness.asService((tx) =>
      tx.query(
        `UPDATE public.notes SET live_member_ids = ARRAY[$1]::uuid[], live_roles = jsonb_build_object($1::text, 'view') WHERE note_id = 'race_note'`,
        [ALICE],
      ),
    );
    const res6 = await handleNotedAiRequest(
      postAi({
        prompt: 'Summarize race content',
        scope: { kind: 'notes', ids: ['race_note'] },
        requestId: 'loss_owner_deleting',
      }),
      {
        verifyToken,
        store: {
          ...store,
          async commitAiExchange() { assert.fail('Deleting owner reached AI commit'); },
        },
        env: { aiApiKey: 'test-key' },
        fetchImpl: async () => {
          await harness.asService((tx) =>
            tx.query('SELECT public.audit_begin_account_deletion($1)', [BOB]),
          );
          return makeProviderResponse({ text: 'LEAKED_DELETING_OWNER', sources: ['race_note'] });
        },
      },
    );
    assert.equal(res6.status, 403);
    assert.doesNotMatch(await res6.text(), /LEAKED_DELETING_OWNER/);
    assert.equal(await countMessages(), initialMsgCount);
  } finally {
    await harness.db.close();
  }
});

test('mixed-mode selection outside scope is verified and revalidated, and narrowed stores never invoke full-library listing', async () => {
  const harness = await createSupabaseTestDb();
  try {
    await harness.createAuthUser({ id: ALICE, email: 'alice@example.com', name: 'Alice' });
    await harness.createAuthUser({ id: BOB, email: 'bob@example.com', name: 'Bob' });

    await harness.asService(async (tx) => {
      await tx.query(
        `INSERT INTO public.personal_workspaces (id, user_id, name) VALUES ($1, $2, 'Alpha')`,
        [WS_ALPHA, ALICE],
      );
      await tx.query(
        `INSERT INTO public.notes (note_id, user_id, title, content, category, live_member_ids, live_roles)
         VALUES
          ('ws_note', $1, 'Alpha Note', '{"notedDocument":1,"ops":[{"insert":"workspace roadmap\\n"}]}', 'Work', '{}', '{}'),
          ('outside_sel', $2, 'Outside Shared', '{"notedDocument":1,"ops":[{"insert":"cross scope quoted sentence\\n"}]}', 'Personal', ARRAY[$1]::uuid[], jsonb_build_object($1::text, 'view'))`,
        [ALICE, BOB],
      );
      await tx.query(
        'INSERT INTO public.personal_workspace_notes (user_id, note_id, workspace_id) VALUES ($1, $2, $3)',
        [ALICE, 'ws_note', WS_ALPHA],
      );
    });

    const { admin } = createPgliteSupabaseAdmin(harness);
    let legacyListCalls = 0;
    const store = {
      ...createSupabaseNotedAiStore(admin),
      async listAccessibleNotes() {
        legacyListCalls++;
        throw new Error('listAccessibleNotes must not be called when narrowed retrieval is available');
      },
    };
    const verifyToken = async () => ({ uid: ALICE, email: 'alice@example.com' });

    // Succeeds when outside_sel remains accessible and records both ws_note and outside_sel in context_dependencies
    const okRes = await handleNotedAiRequest(
      postAi({
        prompt: 'Compare with selected sentence',
        scope: { kind: 'workspace', id: WS_ALPHA },
        selection: 'cross scope quoted sentence',
        selectionNoteId: 'outside_sel',
        selectionOnly: false,
        requestId: 'mixed_ok',
      }),
      {
        verifyToken,
        store,
        env: { aiApiKey: 'test-key' },
        fetchImpl: async () =>
          makeProviderResponse({ text: 'Comparison complete', sources: ['ws_note', 'outside_sel'] }),
      },
    );
    assert.equal(okRes.status, 200);
    const okJson = await okRes.json();
    assert.deepEqual(okJson.sources, ['ws_note', 'outside_sel']);
    assert.equal(legacyListCalls, 0);

    // Fails closed if outside_sel is revoked during generation even when uncited
    const failRes = await handleNotedAiRequest(
      postAi({
        prompt: 'Compare with selected sentence',
        scope: { kind: 'workspace', id: WS_ALPHA },
        selection: 'cross scope quoted sentence',
        selectionNoteId: 'outside_sel',
        selectionOnly: false,
        requestId: 'mixed_revoke',
      }),
      {
        verifyToken,
        store,
        env: { aiApiKey: 'test-key' },
        fetchImpl: async () => {
          await harness.asService((tx) =>
            tx.query(
              `UPDATE public.notes SET live_member_ids = '{}', live_roles = '{}' WHERE note_id = 'outside_sel'`,
            ),
          );
          return makeProviderResponse({ text: 'LEAKED_MIXED', sources: ['ws_note'] });
        },
      },
    );
    assert.equal(failRes.status, 403);
    assert.doesNotMatch(await failRes.text(), /LEAKED_MIXED/);
    assert.equal(legacyListCalls, 0);
  } finally {
    await harness.db.close();
  }
});

