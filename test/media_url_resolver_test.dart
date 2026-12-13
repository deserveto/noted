import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noted/models/user_model.dart';
import 'package:noted/repositories/auth_repository.dart';
import 'package:noted/services/attachment_service.dart';
import 'package:noted/services/media_url_resolver.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _ControlledSigner {
  final List<({String bucket, String path, Completer<String> completer})>
      requests = [];

  int get callCount => requests.length;

  Future<String> call(String bucket, String path) {
    final completer = Completer<String>();
    requests.add((bucket: bucket, path: path, completer: completer));
    return completer.future;
  }
}

class _FakeAuthRepo extends AuthRepository {
  final changes = StreamController<String?>.broadcast(sync: true);
  final profiles = <String, Completer<UserModel?>>{};
  Completer<void>? logout;
  String? active;

  void emit(String? uid) {
    active = uid;
    changes.add(uid);
  }

  @override
  String? get currentUserId => active;

  @override
  Stream<String?> authUidChanges() => changes.stream;

  @override
  Stream<bool> passwordRecoveryChanges() => const Stream.empty();

  @override
  Future<UserModel?> loadCurrentUser() => profiles[active]!.future;

  @override
  Future<void> signOut({bool removeDownloadedNotes = false}) async {
    if (logout != null) {
      await logout!.future;
    } else {
      emit(null);
    }
  }
}

UserModel _user(String uid) => UserModel(
      uid: uid,
      name: uid,
      email: '$uid@example.test',
      createdAt: DateTime.utc(2026),
    );

SupabaseClient _mockStorageClient({
  required String host,
  required Future<http.Response> Function(http.Request request) handler,
}) {
  return SupabaseClient(
    'https://$host',
    'anon-key',
    httpClient: MockClient(handler),
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );
}

Future<void> _setMediaSession(SupabaseClient client, String uid) {
  return client.auth.setInitialSession(jsonEncode({
    'access_token': 'session-$uid',
    'refresh_token': 'refresh-$uid',
    'token_type': 'bearer',
    'expires_in': 3600,
    'user': {
      'id': uid,
      'app_metadata': {},
      'user_metadata': {},
      'aud': 'authenticated',
      'created_at': '2026-01-01T00:00:00Z',
    },
  }));
}

void main() {
  const noteRef = 'noted-media://note-media/users/u1/notes/n1/photo.jpg';
  const otherRef = 'noted-media://note-media/users/u1/notes/n1/second.jpg';
  const legacyPath = 'users/u1/notes/n1/photo.jpg';
  const avatarRef = 'noted-media://avatars/users/u1/avatar.jpg';

  setUp(() {
    MediaUrlResolver.setSignerForTesting(null);
    MediaUrlResolver.setClockForTesting(null);
    MediaUrlResolver.clearCache();
  });

  tearDown(() {
    MediaUrlResolver.setSignerForTesting(null);
    MediaUrlResolver.setClockForTesting(null);
    MediaUrlResolver.clearCache();
  });

  group('MediaUrlResolver concurrent signing & session invalidation', () {
    test('shares pending signing work across concurrent cold requests',
        () async {
      final signer = _ControlledSigner();
      MediaUrlResolver.setSignerForTesting(signer.call);

      final first = MediaUrlResolver.resolve(noteRef);
      final second = MediaUrlResolver.resolve(noteRef);
      // Equivalent legacy reference targeting the same private object.
      final third = MediaUrlResolver.resolve(
        'https://legacy.example/ignored.jpg',
        fallbackPath: legacyPath,
      );
      // Distinct object still starts its own signing request.
      final fourth = MediaUrlResolver.resolve(otherRef);

      expect(signer.callCount, 2);
      expect(signer.requests[0].bucket, MediaUrlResolver.noteMediaBucket);
      expect(signer.requests[0].path, legacyPath);
      expect(signer.requests[1].path, 'users/u1/notes/n1/second.jpg');

      signer.requests[0].completer
          .complete('https://signed.example/photo?token=t1');
      signer.requests[1].completer
          .complete('https://signed.example/second?token=t2');

      final sameResults = await Future.wait([first, second, third]);
      expect(
          sameResults, everyElement('https://signed.example/photo?token=t1'));
      expect(await fourth, 'https://signed.example/second?token=t2');
      expect(signer.callCount, 2);
      expect(
        MediaUrlResolver.peekResolved(noteRef),
        'https://signed.example/photo?token=t1',
      );
    });

    test('late completion after clearCache does not warm the new session',
        () async {
      final signer = _ControlledSigner();
      MediaUrlResolver.setSignerForTesting(signer.call);

      final staleRequest = MediaUrlResolver.resolve(noteRef);
      expect(signer.callCount, 1);

      // Session invalidated while signing is still in flight.
      MediaUrlResolver.clearCache();

      // New session requests the same object before the old signer finishes.
      final freshRequest = MediaUrlResolver.resolve(noteRef);
      expect(signer.callCount, 2);

      // Stale signer completes first.
      signer.requests[0].completer
          .complete('https://signed.example/photo?token=stale');
      expect(await staleRequest, isNull);
      expect(MediaUrlResolver.peekResolved(noteRef), isNull);

      // Fresh signer completes second and warms the active session cache.
      signer.requests[1].completer
          .complete('https://signed.example/photo?token=fresh');
      expect(
        await freshRequest,
        'https://signed.example/photo?token=fresh',
      );
      expect(
        MediaUrlResolver.peekResolved(noteRef),
        'https://signed.example/photo?token=fresh',
      );
    });

    test('failure clears pending state so a subsequent retry can succeed',
        () async {
      final signer = _ControlledSigner();
      MediaUrlResolver.setSignerForTesting(signer.call);

      final first = MediaUrlResolver.resolve(noteRef);
      final second = MediaUrlResolver.resolve(noteRef);
      expect(signer.callCount, 1);

      signer.requests[0].completer.completeError(StateError('network down'));
      expect(await Future.wait([first, second]), [null, null]);
      expect(MediaUrlResolver.peekResolved(noteRef), isNull);

      // Subsequent retry starts a new signing call and succeeds.
      final retry = MediaUrlResolver.resolve(noteRef);
      expect(signer.callCount, 2);
      signer.requests[1].completer
          .complete('https://signed.example/photo?token=recovered');
      expect(
        await retry,
        'https://signed.example/photo?token=recovered',
      );
      expect(
        MediaUrlResolver.peekResolved(noteRef),
        'https://signed.example/photo?token=recovered',
      );
    });

    test('synchronous signer error cleans up pending state for retry',
        () async {
      var calls = 0;
      MediaUrlResolver.setSignerForTesting((bucket, path) {
        calls++;
        if (calls == 1) {
          throw StateError('sync failure');
        }
        return Future.value('https://signed.example/photo?token=ok');
      });

      expect(await MediaUrlResolver.resolve(noteRef), isNull);
      expect(calls, 1);
      expect(
        await MediaUrlResolver.resolve(noteRef),
        'https://signed.example/photo?token=ok',
      );
      expect(calls, 2);
    });

    test('account replacement invalidates cached and in-flight signing work',
        () async {
      final signer = _ControlledSigner();
      MediaUrlResolver.setSignerForTesting(signer.call);

      final repo = _FakeAuthRepo();
      final aliceProfile = repo.profiles['alice'] = Completer<UserModel?>();
      final bobProfile = repo.profiles['bob'] = Completer<UserModel?>();
      final vm = AuthViewModel(repo);
      addTearDown(() async {
        vm.dispose();
        await repo.changes.close();
      });

      await vm.initialize();
      repo.emit('alice');
      // Even before alice's profile finishes loading, media signing may start.
      final alicePending = MediaUrlResolver.resolve(avatarRef);
      expect(signer.callCount, 1);

      // Replace session with bob before alice's profile or signer finishes.
      repo.emit('bob');
      bobProfile.complete(_user('bob'));
      await Future<void>.delayed(Duration.zero);
      expect(vm.user?.uid, 'bob');

      // Alice's late signer completion must not warm bob's session.
      signer.requests[0].completer
          .complete('https://signed.example/avatar?token=alice');
      expect(await alicePending, isNull);
      expect(MediaUrlResolver.peekResolved(avatarRef), isNull);

      // Bob resolves freshly.
      final bobRequest = MediaUrlResolver.resolve(avatarRef);
      expect(signer.callCount, 2);
      signer.requests[1].completer
          .complete('https://signed.example/avatar?token=bob');
      expect(await bobRequest, 'https://signed.example/avatar?token=bob');
      expect(
        MediaUrlResolver.peekResolved(avatarRef),
        'https://signed.example/avatar?token=bob',
      );

      // Complete alice's old profile late; bob's session and cache stay intact.
      aliceProfile.complete(_user('alice'));
      await Future<void>.delayed(Duration.zero);
      expect(vm.user?.uid, 'bob');
      expect(
        MediaUrlResolver.peekResolved(avatarRef),
        'https://signed.example/avatar?token=bob',
      );
    });

    test('late sign-out from previous account does not clear new account cache',
        () async {
      final signer = _ControlledSigner();
      MediaUrlResolver.setSignerForTesting(signer.call);

      final repo = _FakeAuthRepo();
      repo.profiles['alice'] = Completer<UserModel?>()
        ..complete(_user('alice'));
      repo.profiles['bob'] = Completer<UserModel?>()..complete(_user('bob'));
      final pendingLogout = repo.logout = Completer<void>();
      final vm = AuthViewModel(repo);
      addTearDown(() async {
        vm.dispose();
        await repo.changes.close();
      });

      await vm.initialize();
      repo.emit('alice');
      await Future<void>.delayed(Duration.zero);

      final signOutFuture = vm.signOut();
      repo.emit('bob');
      await Future<void>.delayed(Duration.zero);

      final bobSign = MediaUrlResolver.resolve(avatarRef);
      expect(signer.callCount, 1);
      signer.requests.single.completer
          .complete('https://signed.example/avatar?token=bob');
      expect(await bobSign, 'https://signed.example/avatar?token=bob');

      pendingLogout.complete();
      await signOutFuture;
      expect(
        MediaUrlResolver.peekResolved(avatarRef),
        'https://signed.example/avatar?token=bob',
      );
    });

    test('different SupabaseClient overrides do not share pending signing work',
        () async {
      final clientACompleter = Completer<http.Response>();
      final clientBCompleter = Completer<http.Response>();
      var callsA = 0;
      var callsB = 0;

      final clientA = _mockStorageClient(
        host: 'a.supabase.test',
        handler: (request) {
          callsA++;
          return clientACompleter.future;
        },
      );
      final clientB = _mockStorageClient(
        host: 'b.supabase.test',
        handler: (request) {
          callsB++;
          return clientBCompleter.future;
        },
      );
      addTearDown(() async {
        await clientA.dispose();
        await clientB.dispose();
      });

      await _setMediaSession(clientA, 'alice');
      await _setMediaSession(clientB, 'bob');

      final a1 = MediaUrlResolver.resolve(noteRef, clientOverride: clientA);
      final a2 = MediaUrlResolver.resolve(noteRef, clientOverride: clientA);
      final b1 = MediaUrlResolver.resolve(noteRef, clientOverride: clientB);

      // Allow Supabase Storage client to dispatch HTTP requests.
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // Same client coalesces; distinct client starts its own request.
      expect(callsA, 1);
      expect(callsB, 1);

      clientACompleter.complete(
        http.Response(
          jsonEncode(
              {'signedURL': '/object/sign/note-media/$legacyPath?token=a'}),
          200,
          headers: {'content-type': 'application/json'},
        ),
      );
      clientBCompleter.complete(
        http.Response(
          jsonEncode(
              {'signedURL': '/object/sign/note-media/$legacyPath?token=b'}),
          200,
          headers: {'content-type': 'application/json'},
        ),
      );

      final resA1 = await a1;
      final resA2 = await a2;
      final resB1 = await b1;

      expect(resA1, contains('a.supabase.test'));
      expect(resA2, resA1);
      expect(resB1, contains('b.supabase.test'));
    });

    test('warm URLs stay with their client and current account', () async {
      var requests = 0;
      final aliceClient = _mockStorageClient(
        host: 'shared.supabase.test',
        handler: (_) async {
          requests++;
          return http.Response(
            jsonEncode({
              'signedURL': '/object/sign/note-media/$legacyPath?token=alice'
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        },
      );
      final bobClient = _mockStorageClient(
        host: 'shared.supabase.test',
        handler: (_) async {
          requests++;
          return http.Response('{"message":"not authorized"}', 403,
              headers: {'content-type': 'application/json'});
        },
      );
      addTearDown(aliceClient.dispose);
      addTearDown(bobClient.dispose);
      await _setMediaSession(aliceClient, 'alice');
      await _setMediaSession(bobClient, 'bob');

      final url =
          await MediaUrlResolver.resolve(noteRef, clientOverride: aliceClient);
      expect(url, isNotNull);
      expect(
          MediaUrlResolver.peekResolved(noteRef, clientOverride: aliceClient),
          url);
      expect(MediaUrlResolver.peekResolved(noteRef, clientOverride: bobClient),
          isNull);
      expect(await MediaUrlResolver.resolve(noteRef, clientOverride: bobClient),
          isNull);
      expect(requests, 2);

      await _setMediaSession(aliceClient, 'carol');
      expect(
          MediaUrlResolver.peekResolved(noteRef, clientOverride: aliceClient),
          isNull);
      await MediaUrlResolver.resolve(noteRef, clientOverride: aliceClient);
      expect(requests, 3);
    });

    test(
        'preserves URL expiration, legacy references, and malformed URI checks',
        () async {
      var now = DateTime.utc(2026, 12, 9, 10, 0);
      MediaUrlResolver.setClockForTesting(() => now);
      final signer = _ControlledSigner();
      MediaUrlResolver.setSignerForTesting(signer.call);

      final first = MediaUrlResolver.resolve(legacyPath);
      expect(signer.callCount, 1);
      signer.requests[0].completer
          .complete('https://signed.example/photo?token=t1');
      expect(await first, 'https://signed.example/photo?token=t1');

      // Still fresh after 49 minutes.
      now = now.add(const Duration(minutes: 49));
      expect(
        MediaUrlResolver.peekResolved(noteRef),
        'https://signed.example/photo?token=t1',
      );
      expect(await MediaUrlResolver.resolve(noteRef),
          'https://signed.example/photo?token=t1');
      expect(signer.callCount, 1);

      // Expired at 50 minutes: re-signs lazily.
      now = now.add(const Duration(minutes: 1));
      expect(MediaUrlResolver.peekResolved(noteRef), isNull);
      final refreshed = MediaUrlResolver.resolve(noteRef);
      expect(signer.callCount, 2);
      signer.requests[1].completer
          .complete('https://signed.example/photo?token=t2');
      expect(await refreshed, 'https://signed.example/photo?token=t2');

      // Legacy fallbackPath with avatars default bucket.
      expect(
        MediaUrlResolver.parsePrivateRef(
          'https://legacy.example/old.jpg',
          fallbackPath: 'users/u1/avatar.jpg',
          defaultBucket: MediaUrlResolver.avatarsBucket,
        ),
        (bucket: MediaUrlResolver.avatarsBucket, path: 'users/u1/avatar.jpg'),
      );

      // Malformed noted-media:// URI does not leak as a raw external URL.
      expect(
          MediaUrlResolver.peekResolved('noted-media://note-media/'), isNull);
      expect(
          await MediaUrlResolver.resolve('noted-media://note-media/'), isNull);
    });

    test('preserves upload cache warming via AttachmentService', () async {
      final signer = _ControlledSigner();
      MediaUrlResolver.setSignerForTesting(signer.call);

      final client = _mockStorageClient(
        host: 'upload.supabase.test',
        handler: (request) async {
          return http.Response(
            jsonEncode({'Key': 'note-media/uploaded.png'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        },
      );
      // Set an authenticated user on the mock client for AttachmentService.
      await client.auth.recoverSession(
        jsonEncode({
          'access_token': 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.'
              'eyJzdWIiOiJ1c2VyLTEiLCJleHAiOjE5OTk5OTk5OTl9.sig',
          'token_type': 'bearer',
          'expires_in': 3600,
          'refresh_token': 'refresh-1',
          'user': {
            'id': 'user-1',
            'aud': 'authenticated',
            'role': 'authenticated',
            'email': 'u1@example.test',
            'app_metadata': <String, dynamic>{},
            'user_metadata': <String, dynamic>{},
            'created_at': '2026-01-01T00:00:00Z',
          },
        }),
      );
      addTearDown(() async => client.dispose());

      final service = AttachmentService(client: client);
      final uploadFuture = service.upload(
        noteId: 'note-1',
        bytes: Uint8List.fromList([1, 2, 3, 4]),
        type: 'image',
        name: 'sketch.png',
        contentType: 'image/png',
      );

      // Wait until AttachmentService reaches MediaUrlResolver.resolve to warm cache.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(signer.callCount, 1);
      expect(signer.requests.single.bucket, MediaUrlResolver.noteMediaBucket);
      signer.requests.single.completer
          .complete('https://signed.example/uploaded?token=warm');

      final metadata = await uploadFuture;
      final canonicalUri = metadata['url'] as String;
      expect(canonicalUri,
          startsWith('noted-media://note-media/users/user-1/notes/note-1/'));
      expect(
        MediaUrlResolver.peekResolved(canonicalUri),
        'https://signed.example/uploaded?token=warm',
      );
      // Subsequent resolve hits the warmed cache with no extra signer call.
      expect(
        await MediaUrlResolver.resolve(canonicalUri),
        'https://signed.example/uploaded?token=warm',
      );
      expect(signer.callCount, 1);
    });
  });
}
