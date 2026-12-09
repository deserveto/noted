import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/study_deck_model.dart';
import '../repositories/study_deck_repository.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../widgets/ai_blocks.dart';
import '../widgets/noted_ui.dart';

class StudyDecksPage extends StatefulWidget {
  const StudyDecksPage({super.key, this.repository});

  final StudyDeckRepository? repository;

  @override
  State<StudyDecksPage> createState() => _StudyDecksPageState();
}

class _StudyDecksPageState extends State<StudyDecksPage> {
  late final StudyDeckRepository _repo;
  StreamSubscription<String?>? _accountSub;
  final _pendingDeckChanges = <(String, String)>{};
  Route<dynamic>? _deckRoute;
  List<StudyDeck>? _decks;
  String? _error;
  String? _activeUserId;
  bool _initialized = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _repo = widget.repository ?? StudyDeckRepository();
    _accountSub = _repo.onAccountChanged.listen(_handleAccountChange);
  }

  AuthViewModel? _maybeAuth(BuildContext context) {
    try {
      return Provider.of<AuthViewModel>(context);
    } on ProviderNotFoundException {
      return null;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = _maybeAuth(context);
    final nextUserId = auth != null ? auth.user?.uid : _repo.currentUserId;
    if (!_initialized) {
      _initialized = true;
      _activeUserId = nextUserId;
      _load(expectedUserId: nextUserId);
    } else if (auth != null && nextUserId != _activeUserId) {
      _handleAccountChange(nextUserId);
    }
  }

  @override
  void dispose() {
    _accountSub?.cancel();
    super.dispose();
  }

  void _handleAccountChange(String? nextUserId) {
    if (!mounted || nextUserId == _activeUserId) return;
    _generation++;
    final route = _deckRoute;
    _deckRoute = null;
    if (route != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
    }
    setState(() {
      _activeUserId = nextUserId;
      _decks = null;
      _error = null;
    });
    _load(expectedUserId: nextUserId);
  }

  Future<void> _load({String? expectedUserId}) async {
    final generation = ++_generation;
    final targetUserId = expectedUserId ?? _activeUserId;
    if (mounted && _error != null) {
      setState(() {
        _error = null;
        _decks = null;
      });
    }
    try {
      final decks = await _repo.list(userId: targetUserId);
      if (mounted && generation == _generation) {
        setState(() {
          _decks = decks;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() {
          _decks = null;
          _error = 'Could not load decks. Check your connection and try again.';
        });
      }
    }
  }

  Future<T?> _pushDeckRoute<T>(Route<T> route) async {
    _deckRoute = route;
    try {
      return await Navigator.of(context).push(route);
    } finally {
      if (identical(_deckRoute, route)) _deckRoute = null;
    }
  }

  bool _canDisplayDeck(BuildContext context, String userId, int generation) {
    final auth = _maybeAuth(context);
    return mounted &&
        generation == _generation &&
        _activeUserId == userId &&
        _repo.currentUserId == userId &&
        (auth == null || auth.user?.uid == userId);
  }

  Future<void> _openDeck(StudyDeck deck) async {
    final userId = _activeUserId;
    if (userId == null) return;
    final generation = _generation;
    await _pushDeckRoute(MaterialPageRoute<void>(builder: (context) {
      if (!_canDisplayDeck(context, userId, generation)) {
        return const SizedBox.shrink();
      }
      return Scaffold(
        appBar: AppBar(title: Text(deck.title)),
        body: Padding(
          padding: const EdgeInsets.all(24),
          child: Flashcards(cards: deck.cardMaps),
        ),
      );
    }));
  }

  Future<void> _rename(StudyDeck deck) async {
    final userId = _activeUserId;
    if (userId == null) return;
    final generation = _generation;
    final title = await _pushDeckRoute(DialogRoute<String>(
      context: context,
      builder: (context) => _canDisplayDeck(context, userId, generation)
          ? _RenameDeckDialog(initialTitle: deck.title)
          : const SizedBox.shrink(),
    ));
    if (title == null || !mounted || generation != _generation) return;
    await _updateDeck(
      deck,
      userId,
      () => _repo.rename(deck.id, title, userId: userId),
      failure: 'Could not rename deck.',
    );
  }

  Future<void> _delete(StudyDeck deck) async {
    final userId = _activeUserId;
    if (userId == null) return;
    final generation = _generation;
    final ok = await _pushDeckRoute(DialogRoute<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: const Text('Delete deck?'),
                content: const Text('This permanently deletes the deck.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Delete'))
                ])));
    if (ok != true || !mounted || generation != _generation) return;
    await _updateDeck(
      deck,
      userId,
      () async {
        await _repo.delete(deck.id, userId: userId);
        return null;
      },
      failure: 'Could not delete deck.',
    );
  }

  Future<void> _updateDeck(
    StudyDeck deck,
    String userId,
    Future<StudyDeck?> Function() change, {
    required String failure,
  }) async {
    final key = (userId, deck.id);
    if (_repo.currentUserId != userId || !_pendingDeckChanges.add(key)) return;
    final generation = _generation;
    setState(() {});
    try {
      final updated = await change();
      if (!mounted || generation != _generation) return;
      setState(() {
        _decks = [
          for (final existing in _decks ?? const <StudyDeck>[])
            if (existing.id != deck.id)
              existing
            else if (updated != null)
              updated,
        ]..sort(StudyDeck.compareByRecency);
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        notedToast(context, failure);
      }
    } finally {
      _pendingDeckChanges.remove(key);
      if (mounted && _activeUserId == userId) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Saved decks')),
      body: Center(
          child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 700),
              child: _error != null
                  ? Padding(
                      padding: const EdgeInsets.all(20),
                      child: InlineError(_error!, onRetry: _load))
                  : _decks == null
                      ? const Center(
                          child: CircularProgressIndicator(
                              semanticsLabel: 'Loading saved decks'))
                      : _decks!.isEmpty
                          ? const Center(
                              child: Text('Saved flashcards will appear here.'))
                          : ListView(children: [
                              for (final deck in _decks!)
                                ListTile(
                                    title: Text(deck.title),
                                    subtitle: Text('${deck.cardCount} cards'),
                                    onTap: () => _openDeck(deck),
                                    trailing: PopupMenuButton<String>(
                                        enabled: !_pendingDeckChanges
                                            .contains((_activeUserId, deck.id)),
                                        onSelected: (action) =>
                                            action == 'rename'
                                                ? _rename(deck)
                                                : _delete(deck),
                                        itemBuilder: (_) => const [
                                              PopupMenuItem(
                                                  value: 'rename',
                                                  child: Text('Rename')),
                                              PopupMenuItem(
                                                  value: 'delete',
                                                  child: Text('Delete'))
                                            ]))
                            ]))));
}

class _RenameDeckDialog extends StatefulWidget {
  const _RenameDeckDialog({required this.initialTitle});

  final String initialTitle;

  @override
  State<_RenameDeckDialog> createState() => _RenameDeckDialogState();
}

class _RenameDeckDialogState extends State<_RenameDeckDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialTitle);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: _controller,
        builder: (context, value, _) {
          const limit = StudyDeck.maxTitleLength;
          final length = StudyDeck.titleLength(value.text);
          final valid = length > 0 && length <= limit;
          return AlertDialog(
            title: const Text('Rename deck'),
            content: TextField(
              decoration: InputDecoration(
                labelText: 'Deck name',
                counterText: '$length/$limit',
                semanticCounterText: '$length of $limit characters',
                errorText:
                    length > limit ? 'Use up to $limit characters.' : null,
              ),
              controller: _controller,
              autofocus: true,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: valid
                    ? () => Navigator.pop(context, value.text.trim())
                    : null,
                child: const Text('Save'),
              ),
            ],
          );
        },
      );
}
