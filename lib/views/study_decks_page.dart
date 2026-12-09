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
          _error =
              'Could not load decks. Check your connection and try again.';
        });
      }
    }
  }

  Future<void> _rename(StudyDeck deck) async {
    final title = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDeckDialog(initialTitle: deck.title),
    );
    if (title == null || title.isEmpty) return;
    final generation = _generation;
    try {
      final updated =
          await _repo.rename(deck.id, title, userId: _activeUserId);
      if (!mounted || generation != _generation) return;
      setState(() {
        final next = [
          for (final existing in _decks ?? const <StudyDeck>[])
            existing.id == updated.id ? updated : existing,
        ]..sort(StudyDeck.compareByRecency);
        _decks = next;
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        notedToast(context, 'Could not rename deck.');
      }
    }
  }

  Future<void> _delete(StudyDeck deck) async {
    final ok = await showDialog<bool>(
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
                ]));
    if (ok != true) return;
    final generation = _generation;
    try {
      await _repo.delete(deck.id, userId: _activeUserId);
      if (!mounted || generation != _generation) return;
      setState(() {
        _decks = [
          for (final existing in _decks ?? const <StudyDeck>[])
            if (existing.id != deck.id) existing,
        ];
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        notedToast(context, 'Could not delete deck.');
      }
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
                                    onTap: () => Navigator.push(
                                        context,
                                        MaterialPageRoute<void>(
                                            builder: (_) => Scaffold(
                                                appBar: AppBar(
                                                    title: Text(deck.title)),
                                                body: Padding(
                                                    padding:
                                                        const EdgeInsets.all(
                                                            24),
                                                    child: Flashcards(
                                                        cards:
                                                            deck.cardMaps))))),
                                    trailing: PopupMenuButton<String>(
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
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Rename deck'),
        content: TextField(
          decoration: const InputDecoration(labelText: 'Deck name'),
          controller: _controller,
          maxLength: StudyDeck.maxTitleLength,
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, _controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      );
}
