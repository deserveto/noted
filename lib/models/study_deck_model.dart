import 'package:flutter/foundation.dart';

class StudyFlashcard {
  const StudyFlashcard({
    required this.question,
    required this.answer,
  });

  final String question;
  final String answer;

  static StudyFlashcard? tryFromMap(Map<dynamic, dynamic> map) {
    final question = map['q']?.toString().trim() ?? '';
    final answer = map['a']?.toString().trim() ?? '';
    if (question.isEmpty || answer.isEmpty) return null;
    return StudyFlashcard(question: question, answer: answer);
  }

  Map<String, String> toMap() => {
        'q': question,
        'a': answer,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StudyFlashcard &&
          other.question == question &&
          other.answer == answer;

  @override
  int get hashCode => Object.hash(question, answer);
}

class StudyDeck {
  StudyDeck({
    required this.id,
    required this.userId,
    required String title,
    required List<StudyFlashcard> cards,
    this.sourceNoteId,
    this.createdAt,
    this.updatedAt,
  })  : title = normalizeTitle(title),
        cards = List<StudyFlashcard>.unmodifiable(cards);

  static const String defaultTitle = 'Flashcards';
  static const int maxTitleLength = 200;
  static const int maxCardCount = 480;

  final String id;
  final String userId;
  final String title;
  final List<StudyFlashcard> cards;
  final String? sourceNoteId;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  int get cardCount => cards.length;

  List<Map<String, dynamic>> get cardMaps => cards
      .map((card) => Map<String, dynamic>.from(card.toMap()))
      .toList(growable: false);

  static int titleLength(String title) => title.trim().runes.length;

  static String normalizeTitle(String? raw) {
    final trimmed = raw?.trim() ?? '';
    return trimmed.isEmpty ? defaultTitle : trimmed;
  }

  static List<StudyFlashcard> parseCards(dynamic rawCards) {
    if (rawCards is! List) return const [];
    return [
      for (final entry in rawCards.whereType<Map>())
        if (StudyFlashcard.tryFromMap(entry) case final card?) card,
    ];
  }

  static int compareByRecency(StudyDeck a, StudyDeck b) {
    final aTime = a.updatedAt?.toUtc();
    final bTime = b.updatedAt?.toUtc();
    if (aTime != null && bTime != null) {
      final byTime = bTime.compareTo(aTime);
      if (byTime != 0) return byTime;
    } else if (aTime != null || bTime != null) {
      return bTime != null ? 1 : -1;
    }
    return b.id.compareTo(a.id);
  }

  factory StudyDeck.fromMap(Map<String, dynamic> map) {
    final rawSource = map['source_note_id']?.toString().trim();
    return StudyDeck(
      id: map['id']?.toString() ?? '',
      userId: map['user_id']?.toString() ?? '',
      title: normalizeTitle(map['title']?.toString()),
      cards: parseCards(map['cards']),
      sourceNoteId: (rawSource == null || rawSource.isEmpty) ? null : rawSource,
      createdAt: _parseTimestamp(map['created_at']),
      updatedAt: _parseTimestamp(map['updated_at']),
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'user_id': userId,
        'title': title,
        'cards': cards.map((card) => card.toMap()).toList(growable: false),
        if (sourceNoteId != null) 'source_note_id': sourceNoteId,
        if (createdAt != null)
          'created_at': createdAt!.toUtc().toIso8601String(),
        if (updatedAt != null)
          'updated_at': updatedAt!.toUtc().toIso8601String(),
      };

  StudyDeck copyWith({
    String? title,
    List<StudyFlashcard>? cards,
    DateTime? updatedAt,
  }) =>
      StudyDeck(
        id: id,
        userId: userId,
        title: title ?? this.title,
        cards: cards ?? this.cards,
        sourceNoteId: sourceNoteId,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  static DateTime? _parseTimestamp(dynamic value) {
    if (value is DateTime) return value.toUtc();
    if (value is String && value.isNotEmpty) {
      return DateTime.tryParse(value)?.toUtc();
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StudyDeck &&
          other.id == id &&
          other.userId == userId &&
          other.title == title &&
          listEquals(other.cards, cards) &&
          other.sourceNoteId == sourceNoteId &&
          other.createdAt == createdAt &&
          other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hash(
        id,
        userId,
        title,
        Object.hashAll(cards),
        sourceNoteId,
        createdAt,
        updatedAt,
      );
}
