import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/note_model.dart';
import '../repositories/ai_repository.dart';

enum AiHistoryOpenResult { opened, ignored, failed }

class AiConversationViewModel extends ChangeNotifier {
  AiConversationViewModel(
    this._repository, {
    Map<String, dynamic>? initialScope,
    List<String>? initialNoteIds,
    String? selection,
    String? selectionNoteId,
  })  : _selection = selection,
        _selectionNoteId = selectionNoteId {
    _chatId = _repository.newId();
    _scope = _copyScope(
      initialScope ??
          (initialNoteIds == null
              ? const {'kind': 'all'}
              : {'kind': 'notes', 'ids': List<String>.from(initialNoteIds)}),
    );
  }

  final AiRepository _repository;
  final String? _selection;
  final String? _selectionNoteId;

  late String _chatId;
  late Map<String, dynamic> _scope;
  final List<Map<String, dynamic>> _messages = [];

  bool _busy = false;
  bool _historyEnabled = true;
  bool _lastInline = false;
  bool _hasBoundUser = false;
  bool _isDisposed = false;

  String? _boundUserId;
  String? _requestId;
  String? _error;
  String? _lastPrompt;

  int _requestGeneration = 0;
  int _accountGeneration = 0;
  int? _historyEpoch;

  String get chatId => _chatId;
  Map<String, dynamic> get scope => Map<String, dynamic>.unmodifiable(_scope);
  List<Map<String, dynamic>> get messages =>
      List<Map<String, dynamic>>.unmodifiable(_messages);
  bool get isBusy => _busy;
  bool get historyEnabled => _historyEnabled;
  bool get lastInline => _lastInline;
  String? get boundUserId => _boundUserId;
  String? get error => _error;
  String? get lastPrompt => _lastPrompt;
  bool get canRetry => !_busy && _lastPrompt != null;
  bool get hasAssistantAnswer =>
      _messages.any((m) => m['role'] == 'ai' && m['stopped'] != true);

  List<NoteModel> scopedNotes(List<NoteModel> notes) =>
      switch (_scope['kind']) {
        'fav' => notes.where((n) => n.isFavorite).toList(),
        'cat' => notes.where((n) => n.category == _scope['cat']).toList(),
        'notes' => notes
            .where((n) => (_scope['ids'] as List? ?? []).contains(n.noteId))
            .toList(),
        _ => notes,
      };

  String scopeLabel(List<NoteModel> notes, {bool compact = false}) {
    if (_scope['kind'] == 'workspace') {
      return _scope['id'] == 'default' ? 'Default workspace' : 'Workspace';
    }
    if (_scope['kind'] == 'fav') return 'Favorites';
    if (_scope['kind'] == 'cat') return '${_scope['cat']} notes';
    if (_scope['kind'] == 'notes') {
      final ids = _scope['ids'] as List? ?? [];
      if (ids.length == 1) {
        final matching = notes.where((n) => n.noteId == ids.first);
        return compact
            ? 'This note'
            : matching.isEmpty
                ? 'Selected note'
                : matching.first.title.isEmpty
                    ? 'Untitled'
                    : matching.first.title;
      }
      return '${ids.length} notes';
    }
    return 'All notes';
  }

  void bindUser(String? uid, {bool notify = true}) {
    if (_isDisposed) return;
    if (_hasBoundUser && uid == _boundUserId) return;

    final isInitialUnmodifiedBind = !_hasBoundUser &&
        !_busy &&
        _messages.isEmpty &&
        _error == null &&
        _requestGeneration == 0;

    _hasBoundUser = true;
    _boundUserId = uid;

    if (isInitialUnmodifiedBind) {
      return;
    }

    _cancelActiveRequestInBackground();
    _accountGeneration++;
    _requestGeneration++;
    _busy = false;
    _requestId = null;
    _error = null;
    _lastPrompt = null;
    _lastInline = false;
    _messages.clear();
    _chatId = _repository.newId();
    _scope = {'kind': 'all'};
    _historyEpoch = null;
    _notifyListenersIfActive(notify);
  }

  void syncPreferences({
    required bool aiHistory,
    required int aiHistoryEpoch,
    bool notify = true,
  }) {
    if (_isDisposed) return;
    final cleared = _historyEpoch != null && _historyEpoch != aiHistoryEpoch;
    final historyChanged = _historyEnabled != aiHistory;
    _historyEpoch = aiHistoryEpoch;
    _historyEnabled = aiHistory;

    // Turning history off stops new saves. Existing chats stay until the
    // person uses the separate Clear AI chat history action.
    if (cleared) {
      _cancelActiveRequestInBackground();
      _requestGeneration++;
      _busy = false;
      _requestId = null;
      _error = null;
      _lastPrompt = null;
      _lastInline = false;
      _messages.clear();
      _chatId = _repository.newId();
      _notifyListenersIfActive(notify);
    } else if (historyChanged) {
      _notifyListenersIfActive(notify);
    }
  }

  void setScope(Map<String, dynamic> nextScope) {
    if (_isDisposed || _busy) return;
    _scope = _copyScope(nextScope);
    _notifyListenersIfActive();
  }

  Future<void> send(
    String raw, {
    bool retry = false,
    bool inline = false,
  }) async {
    final prompt = raw.trim();
    if (_isDisposed || prompt.isEmpty || _busy) return;

    final generation = ++_requestGeneration;
    final accountGeneration = _accountGeneration;
    final request = _repository.newId();
    final currentChatId = _chatId;
    final currentScope = _copyScope(_scope);

    _busy = true;
    _requestId = request;
    _error = null;
    _lastPrompt = prompt;
    _lastInline = inline;
    if (!retry) {
      _messages.add({'role': 'user', 'text': prompt});
    }
    _notifyListenersIfActive();
    if (!_isCurrent(generation, accountGeneration)) return;

    try {
      final answer = await _repository.ask(
        prompt: prompt,
        scope: currentScope,
        chatId: currentChatId,
        requestId: request,
        selection: _selection,
        selectionNoteId: _selectionNoteId,
      );
      if (!_isCurrent(generation, accountGeneration)) return;
      _messages.add({
        ...answer,
        'role': 'ai',
        'id': answer['messageId'],
        'prompt': prompt,
        'inline': inline,
      });
      _busy = false;
      _requestId = null;
      _notifyListenersIfActive();
    } on AiServiceException catch (error) {
      if (!_isCurrent(generation, accountGeneration)) return;
      _busy = false;
      _requestId = null;
      _error = error.message.isNotEmpty
          ? error.message
          : 'Couldn’t reach Noted AI. Please retry.';
      _notifyListenersIfActive();
    } catch (_) {
      if (!_isCurrent(generation, accountGeneration)) return;
      _busy = false;
      _requestId = null;
      _error = 'Couldn’t reach Noted AI. Please retry.';
      _notifyListenersIfActive();
    }
  }

  Future<void> retryLast() async {
    final prompt = _lastPrompt;
    if (_busy || prompt == null) return;
    await send(prompt, retry: true, inline: _lastInline);
  }

  Future<void> stop() async {
    final request = _requestId;
    if (_isDisposed || request == null) return;
    final generation = ++_requestGeneration;
    final accountGeneration = _accountGeneration;

    _busy = false;
    _requestId = null;
    _messages.add({'role': 'ai', 'stopped': true});
    _notifyListenersIfActive();

    try {
      await _repository.stop(request);
    } catch (_) {
      if (_isCurrent(generation, accountGeneration)) {
        _error = 'Couldn’t stop the request. Please retry.';
        _notifyListenersIfActive();
      }
    }
  }

  void newChat() {
    if (_isDisposed || _busy) return;
    _requestGeneration++;
    _chatId = _repository.newId();
    _messages.clear();
    _error = null;
    _lastPrompt = null;
    _lastInline = false;
    _notifyListenersIfActive();
  }

  Stream<List<Map<String, dynamic>>> watchHistory() {
    final uid = _boundUserId;
    if (_isDisposed || uid == null || !_historyEnabled) {
      return Stream<List<Map<String, dynamic>>>.value(const []);
    }
    return _repository.history(uid);
  }

  Future<AiHistoryOpenResult> openChat({
    required String chatId,
    Map<String, dynamic>? scope,
    bool Function()? isSelectionActive,
  }) async {
    final uid = _boundUserId;
    if (_isDisposed || uid == null || _busy || chatId.isEmpty) {
      return AiHistoryOpenResult.ignored;
    }

    final generation = ++_requestGeneration;
    final accountGeneration = _accountGeneration;

    bool canOpen() =>
        _isCurrent(generation, accountGeneration) &&
        _historyEnabled &&
        (isSelectionActive?.call() ?? true);

    try {
      final loaded = await _repository.messages(uid, chatId);
      if (!canOpen()) {
        return AiHistoryOpenResult.ignored;
      }
      _chatId = chatId;
      _messages
        ..clear()
        ..addAll(loaded.map((m) => Map<String, dynamic>.from(m)));
      _scope = _copyScope(scope ?? const {'kind': 'all'});
      _error = null;
      _lastPrompt = _lastUserPrompt(loaded);
      _lastInline = false;
      _notifyListenersIfActive();
      return AiHistoryOpenResult.opened;
    } catch (_) {
      if (!canOpen()) {
        return AiHistoryOpenResult.ignored;
      }
      return AiHistoryOpenResult.failed;
    }
  }

  Future<bool> renameChat(String chatId, String title) async {
    final uid = _boundUserId;
    final trimmed = title.trim();
    if (_isDisposed || uid == null || chatId.isEmpty || trimmed.isEmpty) {
      return true;
    }
    final accountGeneration = _accountGeneration;
    try {
      await _repository.rename(uid, chatId, trimmed);
      return true;
    } catch (_) {
      return _isDisposed || accountGeneration != _accountGeneration;
    }
  }

  Future<bool> deleteChat(String chatId) async {
    final uid = _boundUserId;
    if (_isDisposed || uid == null || chatId.isEmpty) return true;
    final accountGeneration = _accountGeneration;
    try {
      await _repository.deleteChat(uid, chatId);
      if (_isDisposed || accountGeneration != _accountGeneration) return true;
      if (chatId == _chatId) newChat();
      return true;
    } catch (_) {
      return _isDisposed || accountGeneration != _accountGeneration;
    }
  }

  Future<bool> submitFeedback(
    Map<String, dynamic> message,
    String value,
  ) async {
    final uid = _boundUserId;
    if (_isDisposed || uid == null) return true;
    final index = _findMessageIndex(message);
    if (index < 0) return true;

    final current = _messages[index];
    final selected = current['fb'] == value ? null : value;
    final accountGeneration = _accountGeneration;
    final chatId = _chatId;
    final messageId = current['id'] as String?;

    try {
      if (_historyEnabled && messageId != null) {
        await _repository.feedback(uid, chatId, messageId, selected);
      }
      if (_isDisposed ||
          accountGeneration != _accountGeneration ||
          chatId != _chatId) {
        return true;
      }
      final updatedIndex = _findMessageIndex(current);
      if (updatedIndex >= 0) {
        _messages[updatedIndex] = {
          ..._messages[updatedIndex],
          'fb': selected,
        };
        _notifyListenersIfActive();
      }
      return true;
    } catch (_) {
      if (_isDisposed ||
          accountGeneration != _accountGeneration ||
          chatId != _chatId) {
        return true;
      }
      return false;
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _cancelActiveRequestInBackground();
    _requestGeneration++;
    _accountGeneration++;
    super.dispose();
  }

  bool _isCurrent(int generation, int accountGeneration) =>
      !_isDisposed &&
      generation == _requestGeneration &&
      accountGeneration == _accountGeneration;

  void _cancelActiveRequestInBackground() {
    final request = _requestId;
    if (request != null) {
      _requestId = null;
      unawaited(_repository.stop(request).catchError((Object _) {}));
    }
  }

  void _notifyListenersIfActive([bool shouldNotify = true]) {
    if (!_isDisposed && shouldNotify) {
      notifyListeners();
    }
  }

  int _findMessageIndex(Map<String, dynamic> target) {
    for (var i = 0; i < _messages.length; i++) {
      if (identical(_messages[i], target)) return i;
    }
    final targetId = target['id'];
    if (targetId != null) {
      for (var i = 0; i < _messages.length; i++) {
        if (_messages[i]['id'] == targetId) return i;
      }
    }
    return -1;
  }

  static String? _lastUserPrompt(List<Map<String, dynamic>> messages) {
    for (var i = messages.length - 1; i >= 0; i--) {
      if (messages[i]['role'] == 'user') {
        final text = (messages[i]['text'] as String? ?? '').trim();
        if (text.isNotEmpty) return text;
      }
    }
    return null;
  }

  static Map<String, dynamic> _copyScope(Map<String, dynamic> scope) {
    final copy = Map<String, dynamic>.from(scope);
    if (copy['ids'] is List) {
      copy['ids'] = List<String>.from(
        (copy['ids'] as List).whereType<String>(),
      );
    }
    return copy;
  }
}
