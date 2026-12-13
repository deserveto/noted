import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noted/models/note_model.dart';
import 'package:noted/repositories/ai_repository.dart';
import 'package:noted/viewmodels/ai_conversation_viewmodel.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _QueuedAsk {
  _QueuedAsk({
    required this.prompt,
    required this.scope,
    required this.chatId,
    required this.requestId,
    required this.selection,
    required this.selectionNoteId,
  });

  final String prompt;
  final Map<String, dynamic> scope;
  final String chatId;
  final String requestId;
  final String? selection;
  final String? selectionNoteId;
  final Completer<Map<String, dynamic>> completer =
      Completer<Map<String, dynamic>>();
}

class _ControllableAiRepository extends Fake implements AiRepository {
  int _nextId = 0;
  final List<_QueuedAsk> asks = [];
  final List<String> stoppedRequestIds = [];
  final Map<String, Completer<void>> stopCompleters = {};
  final Map<String, Completer<List<Map<String, dynamic>>>> messageLoads = {};
  final List<({String uid, String chatId, String messageId, String? value})>
      feedbackCalls = [];
  Completer<void>? nextFeedbackCompleter;
  bool autoCompleteStops = true;

  @override
  String newId() => 'id-${_nextId++}';

  @override
  Future<Map<String, dynamic>> ask({
    required String prompt,
    required Map<String, dynamic> scope,
    required String chatId,
    required String requestId,
    String? selection,
    String? selectionNoteId,
    bool selectionOnly = false,
  }) {
    final call = _QueuedAsk(
      prompt: prompt,
      scope: Map<String, dynamic>.from(scope),
      chatId: chatId,
      requestId: requestId,
      selection: selection,
      selectionNoteId: selectionNoteId,
    );
    asks.add(call);
    return call.completer.future;
  }

  @override
  Future<void> stop(String requestId) {
    stoppedRequestIds.add(requestId);
    if (autoCompleteStops) {
      return Future<void>.value();
    }
    final completer = Completer<void>();
    stopCompleters[requestId] = completer;
    return completer.future;
  }

  @override
  Stream<List<Map<String, dynamic>>> history(String uid) =>
      Stream<List<Map<String, dynamic>>>.value([
        {
          'id': 'chat-$uid',
          'title': 'Saved chat for $uid',
          'scope': const {'kind': 'all'},
        },
      ]);

  @override
  Future<List<Map<String, dynamic>>> messages(String uid, String chatId) {
    final completer = Completer<List<Map<String, dynamic>>>();
    messageLoads['$uid:$chatId'] = completer;
    return completer.future;
  }

  @override
  Future<void> feedback(
    String uid,
    String chatId,
    String messageId,
    String? value,
  ) {
    feedbackCalls.add((
      uid: uid,
      chatId: chatId,
      messageId: messageId,
      value: value,
    ));
    final completer = nextFeedbackCompleter;
    if (completer != null) {
      nextFeedbackCompleter = null;
      return completer.future;
    }
    return Future<void>.value();
  }
}

void main() {
  test('account replacement cancels the original authenticated AI request',
      () async {
    const host = 'https://example.invalid';
    final started = Completer<void>();
    final finish = Completer<void>();
    final cancelled = <String>{};
    final persisted = <String>[];
    final calls = <(String, String?)>[];
    final endpoint = Uri.parse('$host/functions/v1/noted-ai');
    final client = SupabaseClient(
      host,
      'fake',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        expect(request.url, endpoint);
        final data = jsonDecode(request.body) as Map<String, dynamic>;
        final action = data['action'] as String;
        final authorization = request.headers['authorization'];
        final requestKey = '$authorization:${data['requestId']}';
        calls.add((action, authorization));
        http.Response jsonResponse(Map<String, dynamic> body, int status) =>
            http.Response(jsonEncode(body), status,
                request: request,
                headers: {'content-type': 'application/json'});

        if (action == 'cancel') {
          cancelled.add(requestKey);
          finish.complete();
          return jsonResponse({'ok': true}, 200);
        }
        started.complete();
        await finish.future;
        if (cancelled.contains(requestKey)) {
          return jsonResponse({'code': 'cancelled'}, 499);
        }
        persisted.add(requestKey);
        return jsonResponse({'messageId': 'saved'}, 200);
      }),
    );
    addTearDown(client.dispose);
    Future<void> signIn(String id) => client.auth.setInitialSession(jsonEncode({
          'access_token': 'test-token-$id',
          'refresh_token': 'test-refresh-$id',
          'token_type': 'bearer',
          'expires_in': 3600,
          'user': {
            'id': id,
            'app_metadata': {},
            'user_metadata': {},
            'aud': 'authenticated',
            'created_at': '2026-01-01T00:00:00Z',
          },
        }));

    await signIn('alice');
    final vm = AiConversationViewModel(AiRepository(client: client))
      ..bindUser('alice');
    addTearDown(vm.dispose);
    final send = vm.send('Private prompt');
    await started.future;
    await signIn('bob');
    vm.bindUser('bob');
    await send;

    expect(calls, [
      ('ask', 'Bearer test-token-alice'),
      ('cancel', 'Bearer test-token-alice'),
    ]);
    expect(persisted, isEmpty);
    expect(vm.messages, isEmpty);
    expect(client.auth.currentUser?.id, 'bob');
  });

  group('AiConversationViewModel cancellation and late completion', () {
    test('stop aborts active request and discards late success', () async {
      final repo = _ControllableAiRepository();
      final vm = AiConversationViewModel(repo)..bindUser('user-a');

      final sendFuture = vm.send('Summarize my notes');
      expect(vm.isBusy, isTrue);
      expect(vm.messages, [
        {'role': 'user', 'text': 'Summarize my notes'},
      ]);

      await vm.stop();
      expect(vm.isBusy, isFalse);
      expect(repo.stoppedRequestIds, [repo.asks.single.requestId]);
      expect(vm.messages.last, {'role': 'ai', 'stopped': true});

      repo.asks.single.completer.complete({
        'messageId': 'msg-1',
        'blocks': [
          {'t': 'p', 'x': 'Late answer'},
        ],
        'sources': <String>[],
      });
      await sendFuture;

      expect(vm.messages.length, 2);
      expect(vm.messages.last['stopped'], isTrue);
      expect(vm.error, isNull);
    });

    test('stop discards late error from cancelled request', () async {
      final repo = _ControllableAiRepository();
      final vm = AiConversationViewModel(repo)..bindUser('user-a');

      final sendFuture = vm.send('Summarize my notes');
      await vm.stop();

      repo.asks.single.completer
          .completeError(const AiServiceException('Timeout'));
      await sendFuture;

      expect(vm.isBusy, isFalse);
      expect(vm.error, isNull);
      expect(vm.messages.last['stopped'], isTrue);
    });

    test('late stop failure surfaces error only if no newer request started',
        () async {
      final repo = _ControllableAiRepository()..autoCompleteStops = false;
      final vm = AiConversationViewModel(repo)..bindUser('user-a');

      final firstSend = vm.send('First prompt');
      final firstRequestId = repo.asks.first.requestId;
      final stopFuture = vm.stop();

      final secondSend = vm.send('Second prompt');
      repo.stopCompleters[firstRequestId]!.completeError(Exception('offline'));
      await stopFuture;

      expect(vm.isBusy, isTrue);
      expect(vm.error, isNull);

      repo.asks[1].completer.complete({
        'messageId': 'msg-2',
        'blocks': [
          {'t': 'p', 'x': 'Second answer'},
        ],
        'sources': <String>[],
      });
      await secondSend;

      repo.asks[0].completer.complete({
        'messageId': 'msg-1',
        'blocks': [
          {'t': 'p', 'x': 'Stale first answer'},
        ],
        'sources': <String>[],
      });
      await firstSend;

      expect(vm.error, isNull);
      expect(vm.messages.last['id'], 'msg-2');
      expect(
        vm.messages.where((m) => m['id'] == 'msg-1'),
        isEmpty,
      );
    });
  });

  group('AiConversationViewModel retry', () {
    test('retryLast re-sends failed prompt without duplicating user message',
        () async {
      final repo = _ControllableAiRepository();
      final vm = AiConversationViewModel(
        repo,
        selection: 'Draft paragraph',
        selectionNoteId: 'note-1',
      )..bindUser('user-a');

      final failedSend = vm.send('Clarify the selected text', inline: true);
      repo.asks.first.completer
          .completeError(const AiServiceException('Provider unavailable'));
      await failedSend;

      expect(vm.isBusy, isFalse);
      expect(vm.error, 'Provider unavailable');
      expect(vm.canRetry, isTrue);
      expect(vm.messages.length, 1);

      final retryFuture = vm.retryLast();
      expect(vm.isBusy, isTrue);
      expect(vm.error, isNull);
      expect(vm.messages.length, 1);
      expect(repo.asks.length, 2);
      expect(repo.asks[1].prompt, 'Clarify the selected text');
      expect(repo.asks[1].selection, 'Draft paragraph');
      expect(repo.asks[1].selectionNoteId, 'note-1');

      repo.asks[1].completer.complete({
        'messageId': 'msg-retry',
        'blocks': [
          {'t': 'p', 'x': 'Clarified text'},
        ],
        'sources': <String>[],
      });
      await retryFuture;

      expect(vm.isBusy, isFalse);
      expect(vm.error, isNull);
      expect(vm.messages.length, 2);
      expect(vm.messages.last['id'], 'msg-retry');
      expect(vm.messages.last['inline'], isTrue);
      expect(vm.messages.last['prompt'], 'Clarify the selected text');
    });
  });

  group('AiConversationViewModel history races', () {
    test('earlier slow openChat does not overwrite a newer openChat', () async {
      final repo = _ControllableAiRepository();
      final vm = AiConversationViewModel(repo)..bindUser('user-a');

      final openA = vm.openChat(
        chatId: 'chat-a',
        scope: const {'kind': 'fav'},
      );
      final openB = vm.openChat(
        chatId: 'chat-b',
        scope: const {'kind': 'cat', 'cat': 'Work'},
      );

      repo.messageLoads['user-a:chat-b']!.complete([
        {'role': 'user', 'text': 'Question B'},
        {'role': 'ai', 'id': 'ai-b', 'prompt': 'Question B'},
      ]);
      expect(await openB, AiHistoryOpenResult.opened);
      expect(vm.chatId, 'chat-b');
      expect(vm.scope, {'kind': 'cat', 'cat': 'Work'});
      expect(vm.lastPrompt, 'Question B');

      repo.messageLoads['user-a:chat-a']!.complete([
        {'role': 'user', 'text': 'Question A'},
      ]);
      expect(await openA, AiHistoryOpenResult.ignored);
      expect(vm.chatId, 'chat-b');
      expect(vm.messages.length, 2);
      expect(vm.messages.first['text'], 'Question B');
    });

    test('openChat is ignored if history is cleared before messages resolve',
        () async {
      final repo = _ControllableAiRepository();
      final vm = AiConversationViewModel(repo)
        ..bindUser('user-a')
        ..syncPreferences(aiHistory: true, aiHistoryEpoch: 1);

      final openFuture = vm.openChat(
        chatId: 'chat-a',
        scope: const {'kind': 'fav'},
      );

      vm.syncPreferences(aiHistory: true, aiHistoryEpoch: 2);
      repo.messageLoads['user-a:chat-a']!.complete([
        {'role': 'user', 'text': 'Stale history'},
      ]);

      expect(await openFuture, AiHistoryOpenResult.ignored);
      expect(vm.messages, isEmpty);
      expect(vm.chatId, isNot('chat-a'));
    });

    test('openChat returns failed on error only when still current', () async {
      final repo = _ControllableAiRepository();
      final vm = AiConversationViewModel(repo)..bindUser('user-a');

      final currentOpen = vm.openChat(chatId: 'chat-err');
      repo.messageLoads['user-a:chat-err']!.completeError(Exception('boom'));
      expect(await currentOpen, AiHistoryOpenResult.failed);

      final staleOpen = vm.openChat(chatId: 'chat-stale');
      vm.newChat();
      repo.messageLoads['user-a:chat-stale']!.completeError(Exception('boom'));
      expect(await staleOpen, AiHistoryOpenResult.ignored);
    });
  });

  group('AiConversationViewModel preference changes', () {
    test('disabling aiHistory cancels active request and clears conversation',
        () async {
      final repo = _ControllableAiRepository();
      final vm = AiConversationViewModel(repo)
        ..bindUser('user-a')
        ..syncPreferences(aiHistory: true, aiHistoryEpoch: 0);

      final originalChatId = vm.chatId;
      final sendFuture = vm.send('Find action items');
      final requestId = repo.asks.single.requestId;

      vm.syncPreferences(aiHistory: false, aiHistoryEpoch: 0);

      expect(vm.historyEnabled, isFalse);
      expect(vm.isBusy, isFalse);
      expect(vm.messages, isEmpty);
      expect(vm.chatId, isNot(originalChatId));
      expect(repo.stoppedRequestIds, [requestId]);
      expect(await vm.watchHistory().first, isEmpty);

      repo.asks.single.completer.complete({
        'messageId': 'late-msg',
        'blocks': [
          {'t': 'p', 'x': 'Should be ignored'},
        ],
        'sources': <String>[],
      });
      await sendFuture;
      expect(vm.messages, isEmpty);
    });

    test('incrementing aiHistoryEpoch cancels active request and clears state',
        () async {
      final repo = _ControllableAiRepository();
      final vm = AiConversationViewModel(repo)
        ..bindUser('user-a')
        ..syncPreferences(aiHistory: true, aiHistoryEpoch: 1);

      final sendFuture = vm.send('Draft a status update');
      final requestId = repo.asks.single.requestId;

      vm.syncPreferences(aiHistory: true, aiHistoryEpoch: 2);
      expect(vm.isBusy, isFalse);
      expect(vm.messages, isEmpty);
      expect(repo.stoppedRequestIds, [requestId]);

      repo.asks.single.completer.complete({
        'messageId': 'late-msg',
        'blocks': [
          {'t': 'p', 'x': 'Should be ignored'},
        ],
        'sources': <String>[],
      });
      await sendFuture;
      expect(vm.messages, isEmpty);
    });

    test('re-enabling aiHistory preserves current conversation', () async {
      final repo = _ControllableAiRepository();
      final vm = AiConversationViewModel(repo)
        ..bindUser('user-a')
        ..syncPreferences(aiHistory: false, aiHistoryEpoch: 0);

      final sendFuture = vm.send('Quick summary');
      repo.asks.single.completer.complete({
        'messageId': 'msg-1',
        'blocks': [
          {'t': 'p', 'x': 'Summary'},
        ],
        'sources': <String>[],
      });
      await sendFuture;

      vm.syncPreferences(aiHistory: true, aiHistoryEpoch: 0);
      expect(vm.historyEnabled, isTrue);
      expect(vm.messages.length, 2);
    });
  });

  group('AiConversationViewModel account replacement', () {
    test('initial bind preserves initialScope while account switch resets it',
        () async {
      final repo = _ControllableAiRepository();
      final vm = AiConversationViewModel(
        repo,
        initialNoteIds: const ['note-a'],
      );

      vm.bindUser('user-a');
      expect(vm.scope, {
        'kind': 'notes',
        'ids': ['note-a'],
      });

      final originalChatId = vm.chatId;
      final sendFuture = vm.send('Summarize note A');
      final requestId = repo.asks.single.requestId;

      vm.bindUser('user-b');
      expect(vm.boundUserId, 'user-b');
      expect(vm.isBusy, isFalse);
      expect(vm.messages, isEmpty);
      expect(vm.scope, {'kind': 'all'});
      expect(vm.chatId, isNot(originalChatId));
      expect(repo.stoppedRequestIds, [requestId]);

      repo.asks.single.completer.complete({
        'messageId': 'user-a-msg',
        'blocks': [
          {'t': 'p', 'x': 'Leaked answer from user A'},
        ],
        'sources': <String>[],
      });
      await sendFuture;

      expect(vm.messages, isEmpty);
      expect(vm.error, isNull);
    });

    test('sign-out during active request cancels it and discards late response',
        () async {
      final repo = _ControllableAiRepository();
      final vm = AiConversationViewModel(repo)..bindUser('user-a');

      final sendFuture = vm.send('Private question');
      final requestId = repo.asks.single.requestId;

      vm.bindUser(null);
      expect(vm.boundUserId, isNull);
      expect(vm.isBusy, isFalse);
      expect(vm.messages, isEmpty);
      expect(repo.stoppedRequestIds, [requestId]);

      repo.asks.single.completer
          .completeError(const AiServiceException('Unauthorized'));
      await sendFuture;
      expect(vm.error, isNull);
      expect(vm.messages, isEmpty);
    });

    test('late feedback completion after account replacement is ignored',
        () async {
      final repo = _ControllableAiRepository();
      final vm = AiConversationViewModel(repo)..bindUser('user-a');

      final sendFuture = vm.send('Question');
      repo.asks.single.completer.complete({
        'messageId': 'msg-1',
        'blocks': [
          {'t': 'p', 'x': 'Answer'},
        ],
        'sources': <String>[],
      });
      await sendFuture;

      final feedbackCompleter = Completer<void>();
      repo.nextFeedbackCompleter = feedbackCompleter;
      final answerMessage = vm.messages.last;
      final feedbackFuture = vm.submitFeedback(answerMessage, 'up');

      vm.bindUser('user-b');
      feedbackCompleter.completeError(Exception('stale'));

      expect(await feedbackFuture, isTrue);
      expect(vm.messages, isEmpty);
    });

    test('dispose cancels in-flight request', () {
      final repo = _ControllableAiRepository();
      final vm = AiConversationViewModel(repo)..bindUser('user-a');

      vm.send('Pending question');
      final requestId = repo.asks.single.requestId;

      vm.dispose();
      expect(repo.stoppedRequestIds, [requestId]);
    });
  });

  group('AiConversationViewModel scope helpers', () {
    test('scopedNotes and scopeLabel reflect active scope', () {
      final repo = _ControllableAiRepository();
      final notes = [
        NoteModel.empty('u').copyWith(
          noteId: 'n1',
          title: 'Design doc',
          category: 'Work',
          isFavorite: true,
        ),
        NoteModel.empty('u').copyWith(
          noteId: 'n2',
          title: 'Groceries',
          category: 'Personal',
        ),
      ];
      final vm = AiConversationViewModel(repo, initialNoteIds: const ['n1']);

      expect(vm.scopedNotes(notes).map((n) => n.noteId), ['n1']);
      expect(vm.scopeLabel(notes), 'Design doc');
      expect(vm.scopeLabel(notes, compact: true), 'This note');

      vm.setScope({'kind': 'fav'});
      expect(vm.scopedNotes(notes).map((n) => n.noteId), ['n1']);
      expect(vm.scopeLabel(notes), 'Favorites');

      vm.setScope({'kind': 'cat', 'cat': 'Personal'});
      expect(vm.scopedNotes(notes).map((n) => n.noteId), ['n2']);
      expect(vm.scopeLabel(notes), 'Personal notes');
    });
  });
}
