import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noted/models/note_model.dart';
import 'package:noted/repositories/note_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _uid = '11111111-1111-4111-8111-111111111111';

class _Channel extends RealtimeChannel {
  _Channel(super.topic, super.socket);
  bool closed = false;
  @override
  RealtimeChannel subscribe(
          [void Function(RealtimeSubscribeStatus, Object?)? callback,
          Duration? timeout]) =>
      this;
  @override
  Future<String> unsubscribe([Duration? timeout]) async {
    closed = true;
    return 'ok';
  }
}

class _Client extends SupabaseClient {
  _Client(http.Client transport)
      : super('https://example.invalid', 'fake',
            httpClient: transport,
            authOptions: const AuthClientOptions(autoRefreshToken: false));
  final channels = <_Channel>[];
  @override
  RealtimeChannel channel(String name,
      {RealtimeChannelConfig opts = const RealtimeChannelConfig()}) {
    final channel = _Channel(name, realtime);
    channels.add(channel);
    return channel;
  }

  @override
  Future<String> removeChannel(RealtimeChannel channel) =>
      channel.unsubscribe();
}

/// Answers like the server: only the columns and notes that were asked for.
class _Server {
  final rows = <String, Map<String, dynamic>>{};
  final presence = <Map<String, dynamic>>[];
  final textReads = <String>[];
  int reads = 0, presenceReads = 0;

  void put(String id, String content, int revision, {bool favorite = false}) =>
      rows[id] = {
        'note_id': id,
        'user_id': _uid,
        'owner_name': '',
        'owner_email': '',
        'title': 'Note $id',
        'content': content,
        'category': 'Work',
        'color': 'blue',
        'is_favorite': favorite,
        'live_member_ids': <String>[],
        'live_roles': <String, String>{},
        'shared_with_user_ids': <String>[],
        'pending_shared_with_user_ids': <String>[],
        'source_owner_id': null,
        'source_note_id': null,
        'attachments': <Object>[],
        'revision': revision,
        'deleted_at': null,
        'created_at': '2027-01-01T00:00:00Z',
        'updated_at':
            '2027-01-01T00:00:${revision.toString().padLeft(2, '0')}Z',
      };

  Future<http.Response> handle(http.Request request) async {
    final query = request.url.queryParameters;
    http.Response answer(Object body) => http.Response(jsonEncode(body), 200,
        request: request, headers: {'content-type': 'application/json'});
    if (request.url.path.endsWith('/note_presence')) {
      presenceReads++;
      return answer(presence);
    }
    if (!request.url.path.endsWith('/notes') ||
        query.containsKey('live_member_ids')) {
      return answer(const <Object>[]);
    }
    final only = query['note_id'];
    if (only == null) reads++;
    final select = (query['select'] ?? '*').split(',');
    final found = [
      for (final row in rows.values)
        if (only == null || only.contains('${row['note_id']}')) row
    ];
    if (select.contains('*') || select.contains('content')) {
      textReads.addAll(found.map((row) => '${row['note_id']}'));
      return answer(found);
    }
    return answer([
      for (final row in found)
        {
          for (final key in select) key: row[key],
        }
    ]);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Server server;
  late _Client client;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    server = _Server();
    client = _Client(MockClient(server.handle));
    await client.auth.setInitialSession(jsonEncode({
      'access_token': 'token',
      'refresh_token': 'refresh',
      'token_type': 'bearer',
      'expires_in': 3600,
      'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      'user': {
        'id': _uid,
        'aud': 'authenticated',
        'email': 'a@example.com',
        'created_at': '2027-01-01T00:00:00Z',
        'app_metadata': <String, Object>{},
        'user_metadata': <String, Object>{},
      },
    }));
  });

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 300 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue);
  }

  test('a reload fetches only the texts that changed, and misses nothing',
      () async {
    for (var i = 0; i < 20; i++) {
      server.put('n$i-', 'Text $i', 1);
    }
    var library = <String, NoteModel>{};
    final repository = NoteRepository(
        client: client, libraryPollInterval: const Duration(milliseconds: 40));
    final watching = repository.watchNotes(_uid).listen(
        (notes) => library = {for (final note in notes) note.noteId: note});
    await until(() => library.length == 20);
    expect(server.textReads, hasLength(20));
    server.textReads.clear();

    // Nothing changed: no text travels.
    final reads = server.reads;
    await until(() => server.reads > reads + 2);
    expect(server.textReads, isEmpty);
    expect(library['n3-']!.content, 'Text 3');

    // An edit, a favorite, a new note and a note that is gone.
    server
      ..put('n3-', 'Edited elsewhere', 2)
      ..put('new-', 'Fresh', 1)
      ..rows.remove('n5-');
    server.rows['n7-']!['is_favorite'] = true;
    await until(() =>
        library['n3-']?.content == 'Edited elsewhere' &&
        library.containsKey('new-') &&
        !library.containsKey('n5-') &&
        library['n7-']!.isFavorite);
    expect(library['new-']!.content, 'Fresh');
    expect(library['n7-']!.content, 'Text 7');
    expect(library['n8-']!.content, 'Text 8');
    expect(server.textReads.toSet(), {'n3-', 'new-'});
    await watching.cancel();
  });

  test('everyone who looks at a note shares one presence connection', () async {
    server.presence.add({
      'user_id': 'someone',
      'name': 'Ana',
      'typing': true,
      'expires_at': DateTime.now()
          .toUtc()
          .add(const Duration(minutes: 1))
          .toIso8601String(),
    });
    final seen = <String, List<Map<String, dynamic>>>{};
    final card = NoteRepository(client: client)
        .watchPresence('note')
        .listen((people) => seen['card'] = people);
    final editor = NoteRepository(client: client)
        .watchPresence('note')
        .listen((people) => seen['editor'] = people);
    await until(() => seen.length == 2);
    // Someone who looks later knows it at once.
    final later = NoteRepository(client: client)
        .watchPresence('note')
        .listen((people) => seen['later'] = people);
    await until(() => seen.length == 3);
    expect(seen['later']!.single['name'], 'Ana');
    expect(server.presenceReads, 1);
    expect(client.channels, hasLength(1));

    await card.cancel();
    await later.cancel();
    expect(client.channels.single.closed, isFalse);
    await editor.cancel();
    expect(client.channels.single.closed, isTrue);

    // And it opens again when needed.
    final again =
        NoteRepository(client: client).watchPresence('note').listen((_) {});
    await until(() => client.channels.length == 2);
    await again.cancel();
  });
}
