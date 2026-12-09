import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/study_deck_model.dart';
import '../services/supabase_service.dart';
import 'ai_repository.dart';
import 'paginated_query.dart';

class StudyDeckRepository {
  StudyDeckRepository({
    SupabaseClient? client,
    DateTime Function()? now,
  })  : _clientOverride = client,
        _now = now ?? (() => DateTime.now().toUtc());

  static const String _table = 'ai_flashcard_decks';

  final SupabaseClient? _clientOverride;
  final DateTime Function() _now;

  SupabaseClient? get _maybeClient =>
      _clientOverride ?? SupabaseService.maybeClient;

  String? get currentUserId => _maybeClient?.auth.currentUser?.id;

  Stream<String?> get onAccountChanged {
    final client = _maybeClient;
    if (client == null) return const Stream<String?>.empty();
    return client.auth.onAuthStateChange.map((state) => state.session?.user.id);
  }

  (SupabaseClient, String) _requireSession({String? expectedUserId}) {
    final client = _maybeClient;
    if (client == null) {
      throw StateError('Sign in required');
    }
    final uid = client.auth.currentUser?.id;
    if (uid == null || uid.isEmpty) {
      throw StateError('Sign in required');
    }
    if (expectedUserId != null && expectedUserId != uid) {
      throw StateError('Study decks belong to another account.');
    }
    return (client, uid);
  }

  void _ensureStillActive(SupabaseClient client, String uid) {
    if (client.auth.currentUser?.id != uid) {
      throw StateError('The active account changed.');
    }
  }

  Future<List<StudyDeck>> list({String? userId}) async {
    final (client, uid) = _requireSession(expectedUserId: userId);
    final rows = await fetchAllPages<Map<String, dynamic>>(
      (start, end) => client
          .from(_table)
          .select()
          .eq('user_id', uid)
          .order('updated_at', ascending: false)
          .order('id', ascending: false)
          .range(start, end),
    );
    _ensureStillActive(client, uid);
    return rows
        .map(StudyDeck.fromMap)
        .where((deck) =>
            deck.id.isNotEmpty && (deck.userId.isEmpty || deck.userId == uid))
        .toList(growable: false);
  }

  Future<StudyDeck> saveFromBlocks({
    required List<dynamic> blocks,
    Set<String> sourceNoteIds = const {},
    String title = StudyDeck.defaultTitle,
    String? userId,
  }) {
    final cards = extractFlashcards(blocks)
        .map(StudyFlashcard.tryFromMap)
        .whereType<StudyFlashcard>()
        .toList(growable: false);
    final sourceNoteId =
        sourceNoteIds.length == 1 ? sourceNoteIds.first.trim() : null;
    return saveDeck(
      cards: cards,
      title: title,
      sourceNoteId:
          (sourceNoteId == null || sourceNoteId.isEmpty) ? null : sourceNoteId,
      userId: userId,
    );
  }

  Future<StudyDeck> saveDeck({
    required List<StudyFlashcard> cards,
    String title = StudyDeck.defaultTitle,
    String? sourceNoteId,
    String? userId,
  }) async {
    if (cards.isEmpty || cards.length > StudyDeck.maxCardCount) {
      throw ArgumentError.value(
        cards.length,
        'cards',
        'A study deck must contain between 1 and ${StudyDeck.maxCardCount} cards.',
      );
    }
    final normalizedTitle = StudyDeck.normalizeTitle(title);
    if (StudyDeck.titleLength(normalizedTitle) > StudyDeck.maxTitleLength) {
      throw ArgumentError.value(
        title,
        'title',
        'Deck title must be at most ${StudyDeck.maxTitleLength} characters.',
      );
    }
    final normalizedSource = sourceNoteId?.trim();
    final (client, uid) = _requireSession(expectedUserId: userId);
    final payload = <String, dynamic>{
      'user_id': uid,
      'title': normalizedTitle,
      'cards': cards.map((card) => card.toMap()).toList(growable: false),
      if (normalizedSource != null && normalizedSource.isNotEmpty)
        'source_note_id': normalizedSource,
    };
    final row = await client.from(_table).insert(payload).select().single();
    _ensureStillActive(client, uid);
    return StudyDeck.fromMap(Map<String, dynamic>.from(row));
  }

  Future<StudyDeck> rename(
    String deckId,
    String title, {
    String? userId,
  }) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty ||
        StudyDeck.titleLength(trimmed) > StudyDeck.maxTitleLength) {
      throw ArgumentError.value(
        title,
        'title',
        'Deck title must be between 1 and ${StudyDeck.maxTitleLength} characters.',
      );
    }
    final (client, uid) = _requireSession(expectedUserId: userId);
    final row = await client
        .from(_table)
        .update({
          'title': trimmed,
          'updated_at': _now().toUtc().toIso8601String(),
        })
        .eq('user_id', uid)
        .eq('id', deckId)
        .select()
        .maybeSingle();
    _ensureStillActive(client, uid);
    if (row == null) {
      throw StateError('This deck no longer exists.');
    }
    return StudyDeck.fromMap(Map<String, dynamic>.from(row));
  }

  Future<void> delete(
    String deckId, {
    String? userId,
  }) async {
    final (client, uid) = _requireSession(expectedUserId: userId);
    final rows = await client
        .from(_table)
        .delete()
        .eq('user_id', uid)
        .eq('id', deckId)
        .select('id');
    _ensureStillActive(client, uid);
    if (rows.isEmpty) {
      throw StateError('This deck no longer exists.');
    }
  }
}
