import { AppError } from '../_shared/cors.ts';
import { fetchAllPages } from '../_shared/pagination.ts';
import {
  extractPromptTerms,
  isValidUuid,
  plainTextFromContent,
  rankNotesForPrompt,
  scopedNotes,
  type ScopedNoteRecord,
} from '../_shared/policy.ts';

export type NormalizedAiScope =
  | { kind: 'all' }
  | { kind: 'fav' }
  | { kind: 'cat'; cat: string | null }
  | { kind: 'workspace'; id: string }
  | { kind: 'notes'; ids: string[] };

export interface AiChatMessageRecord {
  role: string;
  text?: string;
  blocks?: unknown[];
  sources?: string[];
  context_dependencies?: string[] | null;
}

export interface AiRetrievalAdapter {
  retrieveScopedNotes(params: {
    uid: string;
    scope: NormalizedAiScope;
    terms: string[];
    limit: number;
  }): Promise<ScopedNoteRecord[]>;
  getAccessibleNoteById(uid: string, noteId: string): Promise<ScopedNoteRecord | null>;
  filterAccessibleNoteIds(uid: string, noteIds: string[]): Promise<Set<string>>;
  filterScopedAccessibleNoteIds(params: {
    uid: string;
    scope: NormalizedAiScope;
    noteIds: string[];
  }): Promise<Set<string>>;
}

export interface AiContextStore extends Partial<AiRetrievalAdapter> {
  getAiRequest(uid: string, requestId: string): Promise<{ cancelled: boolean; status: string } | null>;
  listAccessibleNotes?(uid: string): Promise<ScopedNoteRecord[]>;
  listRecentChatMessages(
    uid: string,
    chatId: string,
    limit: number,
  ): Promise<AiChatMessageRecord[]>;
}

export interface AuthorizedAiContext {
  scope: Record<string, unknown>;
  ranked: ScopedNoteRecord[];
  noteContext: Array<{ id: string; title: string; category: string; text: string }>;
  history: Array<{ role: string; content: string }>;
  contextIds: Set<string>;
}

const AI_NOTE_COLUMNS =
  'note_id, user_id, live_member_ids, title, content, category, updated_at';
const AI_ACCESS_COLUMNS = 'note_id, user_id, live_member_ids';
const ID_CHUNK_SIZE = 100;

export function normalizeAiScope(rawScope: unknown): NormalizedAiScope {
  const scope =
    rawScope && typeof rawScope === 'object' && !Array.isArray(rawScope)
      ? (rawScope as Record<string, unknown>)
      : {};
  const kind = scope.kind ?? 'all';
  if (kind === 'fav') return { kind: 'fav' };
  if (kind === 'cat') {
    return { kind: 'cat', cat: typeof scope.cat === 'string' ? scope.cat : null };
  }
  if (kind === 'workspace') {
    return { kind: 'workspace', id: typeof scope.id === 'string' ? scope.id : '' };
  }
  if (kind === 'notes') {
    const rawIds = Array.isArray(scope.ids) ? scope.ids : [];
    const ids = [...new Set(rawIds.slice(0, 100).map(String).filter(Boolean))];
    return { kind: 'notes', ids };
  }
  return { kind: 'all' };
}

function isAccessibleNoteRow(row: any, uid: string): boolean {
  if (!row) return false;
  if (String(row.user_id) === uid) return true;
  return Array.isArray(row.live_member_ids) &&
    row.live_member_ids.map(String).includes(uid);
}

function mapNoteRow(row: any, extra: Partial<ScopedNoteRecord> = {}): ScopedNoteRecord {
  return {
    id: String(row.note_id),
    title: row.title ?? '',
    content: row.content ?? '',
    category: row.category ?? 'Personal',
    updatedAt: row.updated_at,
    ...extra,
  };
}

function isMissingRpcError(error: any): boolean {
  if (!error) return false;
  const code = String(error.code ?? '');
  if (code === 'PGRST202' || code === '42883') return true;
  const message = String(error.message ?? '');
  return /Could not find the function|function .* does not exist/i.test(message);
}

function chunkIds(ids: string[], size = ID_CHUNK_SIZE): string[][] {
  const chunks: string[][] = [];
  for (let i = 0; i < ids.length; i += size) {
    chunks.push(ids.slice(i, i + size));
  }
  return chunks;
}

function createActiveOwnerFilter(admin: any): (rows: any[]) => Promise<any[]> {
  const activeOwners = new Map<string, Promise<boolean>>();
  const accountIsActive = async (ownerId: string): Promise<boolean> => {
    const { data, error } = await admin.rpc('audit_account_active', {
      p_user_id: ownerId,
    });
    if (error || typeof data !== 'boolean') {
      throw new AppError('internal', 'Could not verify note owner for AI.');
    }
    return data;
  };

  return async (rows) => {
    const ownerIds = [...new Set<string>(rows.map((row) => String(row.user_id)))];
    const allowed = new Set<string>();
    for (const owners of chunkIds(ownerIds)) {
      await Promise.all(owners.map(async (ownerId) => {
        if (!activeOwners.has(ownerId)) {
          activeOwners.set(ownerId, accountIsActive(ownerId));
        }
        if (await activeOwners.get(ownerId)) allowed.add(ownerId);
      }));
    }
    return rows.filter((row) => allowed.has(String(row.user_id)));
  };
}

async function fetchAccessibleNotesByIds(
  admin: any,
  uid: string,
  ids: string[],
  columns: string,
): Promise<any[]> {
  const uniqueIds = [...new Set(ids.filter(Boolean))];
  if (uniqueIds.length === 0) return [];
  const results: any[] = [];
  for (const chunk of chunkIds(uniqueIds)) {
    const { data, error } = await admin
      .from('notes')
      .select(columns)
      .in('note_id', chunk)
      .is('deleted_at', null)
      .is('deletion_started_at', null);
    if (error) throw new AppError('internal', 'Could not read notes for AI.');
    for (const row of data ?? []) {
      if (isAccessibleNoteRow(row, uid)) results.push(row);
    }
  }
  return createActiveOwnerFilter(admin)(results);
}

async function retrieveScopedNotesViaPostgrest(params: {
  admin: any;
  uid: string;
  scope: NormalizedAiScope;
  terms: string[];
  limit: number;
}): Promise<ScopedNoteRecord[]> {
  const { admin, uid, scope, terms, limit } = params;
  if (limit <= 0) return [];
  const filterActiveOwners = createActiveOwnerFilter(admin);

  if (scope.kind === 'notes') {
    const rows = await fetchAccessibleNotesByIds(admin, uid, scope.ids, AI_NOTE_COLUMNS);
    const notes = rows
      .sort((a, b) => {
        const ownerDiff = Number(String(a.user_id) !== uid) - Number(String(b.user_id) !== uid);
        return ownerDiff !== 0 ? ownerDiff : String(a.note_id).localeCompare(String(b.note_id));
      })
      .map((row) => mapNoteRow(row));
    return rankNotesForPrompt(notes, terms.join(' '), limit);
  }

  if (scope.kind === 'workspace') {
    if (scope.id === 'default') {
      const [owned, live, assignments] = await Promise.all([
        fetchAllPages(
          () => admin.from('notes').select(AI_NOTE_COLUMNS).eq('user_id', uid).is('deleted_at', null).is('deletion_started_at', null),
          'note_id',
        ),
        fetchAllPages(
          () => admin.from('notes').select(AI_NOTE_COLUMNS).contains('live_member_ids', [uid]).neq('user_id', uid).is('deleted_at', null).is('deletion_started_at', null),
          'note_id',
        ),
        fetchAllPages(
          () => admin.from('personal_workspace_notes').select('note_id').eq('user_id', uid),
          'note_id',
        ),
      ]);
      const assigned = new Set((assignments ?? []).map((a: any) => String(a.note_id)));
      const unassigned = [...owned, ...live].filter(
        (row) => !assigned.has(String(row.note_id)),
      );
      const notes = (await filterActiveOwners(unassigned)).map((row) => mapNoteRow(row));
      return rankNotesForPrompt(notes, terms.join(' '), limit);
    }

    if (!isValidUuid(scope.id)) return [];
    const assignments = await fetchAllPages(
      () => admin
        .from('personal_workspace_notes')
        .select('note_id')
        .eq('user_id', uid)
        .eq('workspace_id', scope.id),
      'note_id',
    );
    const assignedIds = (assignments ?? []).map((a: any) => String(a.note_id));
    if (assignedIds.length === 0) return [];
    const rows = await fetchAccessibleNotesByIds(admin, uid, assignedIds, AI_NOTE_COLUMNS);
    const notes = rows
      .sort((a, b) => {
        const ownerDiff = Number(String(a.user_id) !== uid) - Number(String(b.user_id) !== uid);
        return ownerDiff !== 0 ? ownerDiff : String(a.note_id).localeCompare(String(b.note_id));
      })
      .map((row) => mapNoteRow(row, { workspaceId: scope.id }));
    return rankNotesForPrompt(notes, terms.join(' '), limit);
  }

  if (scope.kind === 'fav') {
    const [ownedFavs, favRefs] = await Promise.all([
      fetchAllPages(
        () => admin
          .from('notes')
          .select(AI_NOTE_COLUMNS)
          .eq('user_id', uid)
          .eq('is_favorite', true)
          .is('deleted_at', null)
          .is('deletion_started_at', null),
        'note_id',
      ),
      fetchAllPages(
        () => admin.from('user_favorites').select('note_id').eq('user_id', uid),
        'note_id',
      ),
    ]);
    const liveFavIds = (favRefs ?? []).map((f: any) => String(f.note_id));
    const liveFavRows = (
      await fetchAccessibleNotesByIds(admin, uid, liveFavIds, AI_NOTE_COLUMNS)
    )
      .filter((row) => String(row.user_id) !== uid)
      .sort((a, b) => String(a.note_id).localeCompare(String(b.note_id)));
    const activeOwnedFavs = await filterActiveOwners(ownedFavs);
    const notes = [...activeOwnedFavs, ...liveFavRows].map((row) =>
      mapNoteRow(row, { isFavorite: true }),
    );
    return rankNotesForPrompt(notes, terms.join(' '), limit);
  }

  if (scope.kind === 'cat') {
    if (scope.cat === null) return [];
    const [owned, live] = await Promise.all([
      fetchAllPages(
        () => admin
          .from('notes')
          .select(AI_NOTE_COLUMNS)
          .eq('user_id', uid)
          .eq('category', scope.cat)
          .is('deleted_at', null)
          .is('deletion_started_at', null),
        'note_id',
      ),
      fetchAllPages(
        () => admin
          .from('notes')
          .select(AI_NOTE_COLUMNS)
          .contains('live_member_ids', [uid])
          .neq('user_id', uid)
          .eq('category', scope.cat)
          .is('deleted_at', null)
          .is('deletion_started_at', null),
        'note_id',
      ),
    ]);
    const notes = (await filterActiveOwners([...owned, ...live])).map((row) => mapNoteRow(row));
    return rankNotesForPrompt(notes, terms.join(' '), limit);
  }

  // Broad ('all') fallback: top-N directly when prompt has no search terms.
  if (terms.length === 0) {
    const readRecent = async (owned: boolean): Promise<any[]> => {
      const rows: any[] = [];
      for (let offset = 0; rows.length < limit; offset += limit) {
        const query = admin.from('notes').select(AI_NOTE_COLUMNS)
          .is('deleted_at', null)
          .is('deletion_started_at', null);
        const { data, error } = await (owned
          ? query.eq('user_id', uid)
          : query.contains('live_member_ids', [uid]).neq('user_id', uid))
          .order('updated_at', { ascending: false })
          .order('note_id', { ascending: true })
          .range(offset, offset + limit - 1);
        if (error || !data) throw new AppError('internal', 'Could not read notes for AI.');
        const activeRows = await filterActiveOwners(data);
        rows.push(...activeRows);
        if (data.length < limit || (owned && activeRows.length === 0)) break;
      }
      return rows;
    };
    const [owned, live] = await Promise.all([readRecent(true), readRecent(false)]);
    const notes = [...owned, ...live].map((row) => mapNoteRow(row));
    return rankNotesForPrompt(notes, '', limit);
  }

  const [owned, live] = await Promise.all([
    fetchAllPages(
      () => admin
        .from('notes')
        .select(AI_NOTE_COLUMNS)
        .eq('user_id', uid)
        .is('deleted_at', null)
        .is('deletion_started_at', null),
      'note_id',
    ),
    fetchAllPages(
      () => admin
        .from('notes')
        .select(AI_NOTE_COLUMNS)
        .contains('live_member_ids', [uid])
        .neq('user_id', uid)
        .is('deleted_at', null)
        .is('deletion_started_at', null),
      'note_id',
    ),
  ]);
  const notes = (await filterActiveOwners([...owned, ...live])).map((row) => mapNoteRow(row));
  return rankNotesForPrompt(notes, terms.join(' '), limit);
}

async function filterScopedAccessibleNoteIdsViaPostgrest(params: {
  admin: any;
  uid: string;
  scope: NormalizedAiScope;
  noteIds: string[];
}): Promise<Set<string>> {
  const { admin, uid, scope, noteIds } = params;
  const uniqueIds = [...new Set(noteIds.filter(Boolean))];
  if (uniqueIds.length === 0) return new Set();

  if (scope.kind === 'notes') {
    const allowedScope = new Set(scope.ids);
    const targetIds = uniqueIds.filter((id) => allowedScope.has(id));
    const rows = await fetchAccessibleNotesByIds(admin, uid, targetIds, AI_ACCESS_COLUMNS);
    return new Set(rows.map((row) => String(row.note_id)));
  }

  if (scope.kind === 'cat') {
    if (scope.cat === null) return new Set();
    const rows = await fetchAccessibleNotesByIds(
      admin,
      uid,
      uniqueIds,
      `${AI_ACCESS_COLUMNS}, category`,
    );
    return new Set(
      rows
        .filter((row) => (row.category ?? 'Personal') === scope.cat)
        .map((row) => String(row.note_id)),
    );
  }

  if (scope.kind === 'fav') {
    const rows = await fetchAccessibleNotesByIds(
      admin,
      uid,
      uniqueIds,
      `${AI_ACCESS_COLUMNS}, is_favorite`,
    );
    const result = new Set<string>();
    const liveCandidateIds: string[] = [];
    for (const row of rows) {
      const id = String(row.note_id);
      if (String(row.user_id) === uid) {
        if (Boolean(row.is_favorite)) result.add(id);
      } else {
        liveCandidateIds.push(id);
      }
    }
    if (liveCandidateIds.length > 0) {
      for (const chunk of chunkIds(liveCandidateIds)) {
        const { data, error } = await admin
          .from('user_favorites')
          .select('note_id')
          .eq('user_id', uid)
          .in('note_id', chunk);
        if (error) throw new AppError('internal', 'Could not verify favorites scope.');
        for (const fav of data ?? []) result.add(String(fav.note_id));
      }
    }
    return result;
  }

  if (scope.kind === 'workspace') {
    if (scope.id !== 'default' && !isValidUuid(scope.id)) return new Set();
    const rows = await fetchAccessibleNotesByIds(admin, uid, uniqueIds, AI_ACCESS_COLUMNS);
    const accessibleIds = rows.map((row) => String(row.note_id));
    if (accessibleIds.length === 0) return new Set();

    const assignedMap = new Map<string, string>();
    for (const chunk of chunkIds(accessibleIds)) {
      const { data, error } = await admin
        .from('personal_workspace_notes')
        .select('note_id, workspace_id')
        .eq('user_id', uid)
        .in('note_id', chunk);
      if (error) throw new AppError('internal', 'Could not verify workspace scope.');
      for (const a of data ?? []) {
        assignedMap.set(String(a.note_id), String(a.workspace_id));
      }
    }

    if (scope.id === 'default') {
      return new Set(accessibleIds.filter((id) => !assignedMap.has(id)));
    }
    return new Set(accessibleIds.filter((id) => assignedMap.get(id) === scope.id));
  }

  // Broad ('all').
  const rows = await fetchAccessibleNotesByIds(admin, uid, uniqueIds, AI_ACCESS_COLUMNS);
  return new Set(rows.map((row) => String(row.note_id)));
}

export function createSupabaseAiRetrieval(admin: any): AiRetrievalAdapter {
  return {
    async retrieveScopedNotes({ uid, scope, terms, limit }) {
      const { data, error } = await admin.rpc('audit_retrieve_ai_notes', {
        p_user_id: uid,
        p_scope: scope,
        p_terms: terms,
        p_limit: limit,
      });
      if (!error) {
        return ((data ?? []) as any[]).map((row) => mapNoteRow(row));
      }
      if (isMissingRpcError(error)) {
        return retrieveScopedNotesViaPostgrest({ admin, uid, scope, terms, limit });
      }
      throw new AppError('internal', 'Could not retrieve notes for AI.');
    },
    async getAccessibleNoteById(uid, noteId) {
      if (!noteId) return null;
      const { data, error } = await admin
        .from('notes')
        .select(AI_NOTE_COLUMNS)
        .eq('note_id', noteId)
        .is('deleted_at', null)
        .is('deletion_started_at', null)
        .maybeSingle();
      if (error) throw new AppError('internal', 'Could not read selected note.');
      if (!isAccessibleNoteRow(data, uid)) return null;
      const [note] = await createActiveOwnerFilter(admin)([data]);
      return note ? mapNoteRow(note) : null;
    },
    async filterAccessibleNoteIds(uid, noteIds) {
      const rows = await fetchAccessibleNotesByIds(admin, uid, noteIds, AI_ACCESS_COLUMNS);
      return new Set(rows.map((row) => String(row.note_id)));
    },
    async filterScopedAccessibleNoteIds({ uid, scope, noteIds }) {
      const uniqueIds = [...new Set(noteIds.filter(Boolean))];
      if (uniqueIds.length === 0) return new Set();
      const { data, error } = await admin.rpc('audit_filter_ai_scope_note_ids', {
        p_user_id: uid,
        p_scope: scope,
        p_note_ids: uniqueIds,
      });
      if (!error) {
        return new Set(((data ?? []) as any[]).map((row) => String(row.note_id)));
      }
      if (isMissingRpcError(error)) {
        return filterScopedAccessibleNoteIdsViaPostgrest({
          admin,
          uid,
          scope,
          noteIds: uniqueIds,
        });
      }
      throw new AppError('internal', 'Could not verify note scope.');
    },
  };
}

function formatHistoryMessageText(message: AiChatMessageRecord): string {
  if (message.role === 'user') return String(message.text ?? '');
  if (!Array.isArray(message.blocks)) return '';
  return message.blocks
    .map((b: any) => {
      if (typeof b?.x === 'string') return b.x;
      if (!Array.isArray(b?.items)) return '';
      return b.items
        .map((item: unknown) => {
          if (typeof item === 'string') return item;
          if (!item || typeof item !== 'object') return '';
          const value = item as Record<string, unknown>;
          if (b.t === 'cards') {
            return `${String(value.q ?? '')}\n${String(value.a ?? '')}`;
          }
          return String(value.x ?? '');
        })
        .filter(Boolean)
        .join('\n');
    })
    .join('\n');
}

function assertSelectionMatchesNote(
  selectedId: string,
  selectedText: string,
  selectedNote: ScopedNoteRecord | null | undefined,
): void {
  const sourceText = selectedNote ? plainTextFromContent(selectedNote.content) : '';
  if (!selectedId || !selectedNote || !selectedText || !sourceText.includes(selectedText)) {
    throw new AppError(
      'permission-denied',
      'Selected text must belong to an accessible saved note.',
    );
  }
}

function hasNarrowedRetrieval(store: AiContextStore): store is AiContextStore & AiRetrievalAdapter {
  return (
    typeof store.retrieveScopedNotes === 'function' &&
    typeof store.getAccessibleNoteById === 'function' &&
    typeof store.filterScopedAccessibleNoteIds === 'function'
  );
}

export async function retrieveAuthorizedAiContext(params: {
  uid: string;
  prompt: string;
  rawScope: unknown;
  selection: string;
  selectionNoteId: unknown;
  selectionOnly: boolean;
  chatId?: string;
  includeHistory: boolean;
  store: AiContextStore;
  limit?: number;
}): Promise<AuthorizedAiContext> {
  const {
    uid,
    prompt,
    rawScope,
    selection,
    selectionNoteId,
    selectionOnly,
    chatId,
    includeHistory,
    store,
    limit = 8,
  } = params;

  const scope =
    rawScope && typeof rawScope === 'object' && !Array.isArray(rawScope)
      ? (rawScope as Record<string, unknown>)
      : { kind: 'all' };
  const normalizedScope = normalizeAiScope(scope);

  if (selectionOnly && !selection.trim()) {
    throw new AppError(
      'invalid-argument',
      'Selected text is required for an inline edit.',
    );
  }

  const selectedId = String(selectionNoteId ?? '').trim();
  const selectedText = selection.replace(/\s+/g, ' ').trim();

  if (hasNarrowedRetrieval(store)) {
    if (selectionOnly) {
      if (!selectedId || !selectedText) {
        throw new AppError(
          'permission-denied',
          'Selected text must belong to an accessible saved note.',
        );
      }
      const selectedNote = await store.getAccessibleNoteById(uid, selectedId);
      assertSelectionMatchesNote(selectedId, selectedText, selectedNote);
      return {
        scope,
        ranked: [],
        noteContext: [],
        history: [],
        contextIds: new Set([selectedId]),
      };
    }

    const terms = extractPromptTerms(prompt);
    const ranked = await store.retrieveScopedNotes({
      uid,
      scope: normalizedScope,
      terms,
      limit,
    });
    const contextIds = new Set(ranked.map((note) => String(note.id)));

    if (selection) {
      if (!selectedId || !selectedText) {
        throw new AppError(
          'permission-denied',
          'Selected text must belong to an accessible saved note.',
        );
      }
      const selectedNote =
        ranked.find((note) => String(note.id) === selectedId) ??
        (await store.getAccessibleNoteById(uid, selectedId));
      assertSelectionMatchesNote(selectedId, selectedText, selectedNote);
      contextIds.add(selectedId);
    }

    const history: Array<{ role: string; content: string }> = [];
    if (includeHistory && chatId) {
      const prior = await store.listRecentChatMessages(uid, chatId, 8);
      const knownInScopeIds = new Set(ranked.map((note) => String(note.id)));
      const allDepIds = new Set<string>();
      for (const m of prior) {
        if (!Array.isArray(m.context_dependencies)) continue;
        for (const id of m.context_dependencies) allDepIds.add(String(id));
      }
      const uncheckedIds = [...allDepIds].filter((id) => !knownInScopeIds.has(id));
      const verifiedExtra =
        uncheckedIds.length > 0
          ? await store.filterScopedAccessibleNoteIds({
              uid,
              scope: normalizedScope,
              noteIds: uncheckedIds,
            })
          : new Set<string>();
      const validScopeDepIds = new Set([...knownInScopeIds, ...verifiedExtra]);

      for (const m of prior) {
        if (
          !Array.isArray(m.context_dependencies) ||
          m.context_dependencies.some((id) => !validScopeDepIds.has(String(id)))
        ) {
          continue;
        }
        const text = formatHistoryMessageText(m);
        if (text) {
          for (const id of m.context_dependencies) contextIds.add(String(id));
          history.push({
            role: m.role === 'user' ? 'user' : 'assistant',
            content: text.slice(0, 3000),
          });
        }
      }
    }

    const noteContext = ranked.map((n) => ({
      id: n.id,
      title: n.title || 'Untitled',
      category: n.category || 'Personal',
      text: plainTextFromContent(n.content).slice(0, 16000),
    }));

    return { scope, ranked, noteContext, history, contextIds };
  }

  // Legacy store fallback (used by unit tests providing only listAccessibleNotes).
  if (typeof store.listAccessibleNotes !== 'function') {
    throw new AppError('internal', 'AI retrieval store is misconfigured.');
  }
  const all = await store.listAccessibleNotes(uid);
  const allowedIds = new Set(all.map((n) => String(n.id)));
  const candidates = scopedNotes(all, scope);
  const ranked = selectionOnly ? [] : rankNotesForPrompt(candidates, prompt, limit);
  const scopeIds = new Set(candidates.map((note) => String(note.id)));
  const contextIds = new Set(selectionOnly ? [] : ranked.map((n) => String(n.id)));

  if (selection) {
    const selectedNote = all.find((note) => String(note.id) === selectedId);
    assertSelectionMatchesNote(selectedId, selectedText, selectedNote);
    contextIds.add(selectedId);
  }

  const history: Array<{ role: string; content: string }> = [];
  if (!selectionOnly && includeHistory && chatId) {
    const prior = await store.listRecentChatMessages(uid, chatId, 8);
    for (const m of prior) {
      if (
        !Array.isArray(m.context_dependencies) ||
        m.context_dependencies.some(
          (id) => !allowedIds.has(String(id)) || !scopeIds.has(String(id)),
        )
      ) {
        continue;
      }
      const text = formatHistoryMessageText(m);
      if (text) {
        for (const id of m.context_dependencies) contextIds.add(String(id));
        history.push({
          role: m.role === 'user' ? 'user' : 'assistant',
          content: text.slice(0, 3000),
        });
      }
    }
  }

  const noteContext = (selectionOnly ? [] : ranked).map((n) => ({
    id: n.id,
    title: n.title || 'Untitled',
    category: n.category || 'Personal',
    text: plainTextFromContent(n.content).slice(0, 16000),
  }));

  return { scope, ranked, noteContext, history, contextIds };
}

export async function revalidateAuthorizedContext(params: {
  uid: string;
  requestId: string;
  contextIds: Set<string>;
  store: AiContextStore;
}): Promise<void> {
  const { uid, requestId, contextIds, store } = params;
  const dependencyIds = [...contextIds];

  const checkAccess = async (): Promise<Set<string>> => {
    if (dependencyIds.length === 0) return new Set();
    if (typeof store.filterAccessibleNoteIds === 'function') {
      return store.filterAccessibleNoteIds(uid, dependencyIds);
    }
    if (typeof store.listAccessibleNotes === 'function') {
      const currentNotes = await store.listAccessibleNotes(uid);
      return new Set(currentNotes.map((n) => String(n.id)));
    }
    throw new AppError('internal', 'AI retrieval store is misconfigured.');
  };

  const [latestReq, stillAllowed] = await Promise.all([
    store.getAiRequest(uid, requestId),
    checkAccess(),
  ]);

  if (latestReq?.cancelled) {
    throw new AppError('cancelled', 'AI request was stopped.');
  }

  if (dependencyIds.some((id) => !stillAllowed.has(id))) {
    throw new AppError(
      'permission-denied',
      'Access to a supplied note changed while generating the answer.',
    );
  }
}
