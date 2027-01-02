// ignore_for_file: invalid_use_of_visible_for_testing_member, depend_on_referenced_packages
//
// Problems that were found by using the whole app after the UI rebuild, each
// through the real app on a pretend backend. No network, no credentials.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' show QuillEditor;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:noted/app.dart';
import 'package:noted/models/user_model.dart';
import 'package:noted/repositories/auth_repository.dart';
import 'package:noted/repositories/connection_repository.dart';
import 'package:noted/repositories/note_repository.dart';
import 'package:noted/repositories/settings_repository.dart';
import 'package:noted/repositories/organization_repository.dart';
import 'package:noted/services/offline_note_store.dart';
import 'package:noted/services/supabase_service.dart';
import 'package:noted/utils/document_codec.dart';
import 'package:noted/utils/note_navigation.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/viewmodels/connection_viewmodel.dart';
import 'package:noted/viewmodels/note_viewmodel.dart';
import 'package:noted/viewmodels/settings_viewmodel.dart';
import 'package:noted/viewmodels/theme_viewmodel.dart';
import 'package:noted/views/add_edit_note_page.dart';
import 'package:noted/views/organization_hierarchy_page.dart';
import 'package:noted/views/room_notes_page.dart';
import 'package:noted/views/settings_page.dart';
import 'package:noted/views/sign_in_page.dart';
import 'package:noted/widgets/capsule_nav.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tools/screenshots/mock_backend.dart';
import 'support/fonts.dart';

typedef Call = ({String name, Map<String, dynamic> body, Map<String, String> query});

/// Keeps what is written, records every call, and can refuse or go offline.
class Backend extends MockBackend {
  Backend({super.empty});
  final calls = <Call>[];
  final tables = <String, List<Map<String, dynamic>>>{};
  final rpcs = <String, Object? Function(Map<String, dynamic>)>{};
  final refuse = <String, String>{};
  final gate = <String, Completer<void>>{};
  bool offline = false, failStorage = false;

  Iterable<Call> named(String name) => calls.where((c) => c.name == name);

  http.Response _json(http.BaseRequest r, Object? body, [int status = 200]) =>
      http.Response(jsonEncode(body), status, request: r, headers: {
        'content-type': 'application/json; charset=utf-8'
      });

  Future<List<Map<String, dynamic>>> table(String name) async {
    if (tables[name] == null) {
      final seeded = await super.handle(http.Request(
          'GET', Uri.parse('https://example.invalid/rest/v1/$name')));
      tables[name] = (jsonDecode(seeded.body) as List)
          .map((r) => Map<String, dynamic>.from(r as Map))
          .toList();
    }
    return tables[name]!;
  }

  bool _match(Map<String, dynamic> row, String key, String f) {
    if (!row.containsKey(key)) return true;
    final v = row[key];
    if (f.startsWith('eq.')) return '$v' == f.substring(3);
    if (f.startsWith('neq.')) return '$v' != f.substring(4);
    if (f == 'is.null') return v == null;
    if (f == 'not.is.null') return v != null;
    if (f.startsWith('cs.')) return v is List && v.any((x) => f.contains('$x'));
    return true;
  }

  @override
  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    final last = path.split('/').last;
    Map<String, dynamic> body = const {};
    Object? raw;
    try {
      raw = request.body.isEmpty ? null : jsonDecode(request.body);
      if (raw is Map) body = Map<String, dynamic>.from(raw);
      if (raw is List && raw.isNotEmpty) body = Map.from(raw.first as Map);
    } catch (_) {}
    if (path.contains('/storage/')) {
      calls.add((name: 'storage ${request.method}', body: {'path': path}, query: const {}));
      if (offline) throw http.ClientException('Failed host lookup');
      if (failStorage) {
        return _json(request, {'statusCode': '500', 'error': 'x', 'message': 'refused'}, 500);
      }
      return _json(request, {'Key': path, 'Id': 'f1', 'signedURL': '/x', 'path': path});
    }
    final name = path.contains('/rpc/')
        ? 'rpc $last'
        : path.contains('/functions/')
            ? 'fn $last ${body['action'] ?? ''}'.trim()
            : path.contains('/auth/')
                ? 'auth $last'
                : '${request.method} $last';
    final q = request.url.queryParameters;
    calls.add((name: name, body: body, query: q));
    await gate[name]?.future;
    if (offline) throw http.ClientException('Failed host lookup');
    final code = refuse[name];
    if (code != null) {
      return _json(request, {'code': code, 'message': 'refused'}, 403);
    }
    if (rpcs[name] != null) return _json(request, rpcs[name]!(body));
    if (path.contains('/functions/')) return _json(request, <String, Object>{});
    if (path.contains('/auth/')) return super.handle(request);
    if (name == 'rpc commit_note_revision') {
      final rows = await table('notes');
      final row = rows.firstWhere((r) => r['note_id'] == body['p_note_id']);
      row
        ..['title'] = body['p_title']
        ..['content'] = body['p_content']
        ..['category'] = body['p_category']
        ..['color'] = body['p_color']
        ..['is_favorite'] = body['p_is_favorite']
        ..['attachments'] = body['p_attachments']
        ..['created_at'] = body['p_created_at']
        ..['updated_at'] = DateTime.now().toUtc().toIso8601String()
        ..['revision'] = (row['revision'] as int) + 1;
      return _json(request, {'committed': true, 'note': row});
    }
    if (path.contains('/rpc/')) return super.handle(request);
    final rows = await table(last);
    if (request.method == 'GET') {
      final found = (empty ? <Map<String, dynamic>>[] : rows)
          .where((r) => q.entries.every((e) => _match(r, e.key, e.value)))
          .skip(int.tryParse(q['offset'] ?? '') ?? 0)
          .toList();
      final single =
          (request.headers['accept'] ?? '').contains('vnd.pgrst.object');
      return _json(request, single ? found.firstOrNull : found);
    }
    if (request.method == 'POST') {
      final added = [
        for (final r in raw is List ? raw : [raw])
          <String, dynamic>{
            if (last == 'notes') ...{
              'user_id': me,
              'revision': 1,
              'deleted_at': null,
              'live_member_ids': <String>[],
              'pending_shared_with_user_ids': <String>[],
              'live_roles': <String, String>{},
              'is_favorite': false,
              'created_at': DateTime.now().toUtc().toIso8601String(),
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            },
            if (last == 'personal_workspaces') 'id': 'w${rows.length + 1}',
            ...Map<String, dynamic>.from(r as Map)
          }
      ];
      rows.addAll(added);
      final single =
          (request.headers['accept'] ?? '').contains('vnd.pgrst.object');
      return _json(request, single ? added.first : added, 201);
    }
    final hit = rows
        .where((r) => q.entries
            .where((e) => e.key != 'select')
            .every((e) => _match(r, e.key, e.value)))
        .toList();
    if (request.method == 'PATCH') {
      for (final r in hit) {
        r.addAll(body);
      }
    } else if (request.method == 'DELETE') {
      rows.removeWhere(hit.contains);
    }
    return _json(request, hit);
  }
}

class _NoAuth extends Fake implements AuthRepository {}

class FakeAuth extends AuthViewModel {
  FakeAuth(this._user) : super(_NoAuth());
  UserModel? _user;
  final log = <String>[];
  @override
  bool get isInitializing => false;
  @override
  bool get isAuthenticated => _user != null;
  @override
  UserModel? get user => _user;
  set user(UserModel? u) {
    _user = u;
    notifyListeners();
  }

  @override
  Future<void> signOut({bool removeDownloadedNotes = false}) async {
    log.add('signOut $removeDownloadedNotes');
    user = null;
  }

  @override
  Future<bool> deleteAccount(String password) async {
    log.add('delete $password');
    user = null;
    return true;
  }
}

UserModel person(String id, String name) => UserModel(
    uid: id,
    name: name,
    email: '${name.split(' ').first.toLowerCase()}@example.com',
    fieldOfStudy: '',
    createdAt: DateTime(2026));
final maya = person(me, 'Maya Chen');
final jordanUser = person(jordan, 'Jordan Lee');

class App {
  App(this.tester, this.backend, this.client, this.auth, this.notesVm,
      this.settings);
  final WidgetTester tester;
  final Backend backend;
  final MockClientSupabase client;
  final FakeAuth auth;
  final NoteViewModel notesVm;
  final SettingsViewModel settings;

  NavigatorState get nav =>
      tester.state<NavigatorState>(find.byType(Navigator).first);

  Future<void> settle([int ms = 1500]) async {
    for (var i = 0; i < ms ~/ 50; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> tab(String label) async {
    await tester.tap(find.descendant(
        of: find.byType(CapsuleNav), matching: find.byTooltip(label)));
    await settle();
  }

  /// Scrolls the front page until [f] is built.
  Future<void> reveal(Finder f) async {
    if (f.evaluate().isNotEmpty) return;
    final lists = find
        .byWidgetPredicate((w) => w is Scrollable && w.axis == Axis.vertical)
        .hitTestable();
    for (final e in lists.evaluate().toList().reversed) {
      final pos = ((e as StatefulElement).state as ScrollableState).position;
      for (var at = 0.0; f.evaluate().isEmpty; at += 150) {
        pos.jumpTo(at.clamp(0, pos.maxScrollExtent));
        await tester.pump(const Duration(milliseconds: 50));
        if (at > pos.maxScrollExtent) break;
      }
      if (f.evaluate().isNotEmpty) return;
    }
  }

  Future<void> tap(Finder f) async {
    await reveal(f);
    await tester.ensureVisible(f.first);
    await settle(300);
    await tester.tap(f.first);
    await settle();
  }

  Future<void> tapText(String t) => tap(find.text(t));
  Future<void> tapTip(String t) => tap(find.byTooltip(t));

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    notesVm.dispose();
    settings.dispose();
    await tester.pump(const Duration(seconds: 1));
    SupabaseService.setTestClient(null);
    await tester.runAsync(client.dispose);
    await tester.pump(const Duration(minutes: 2));
  }

  Future<void> switchTo(UserModel user) async {
    await client.auth.setInitialSession(jsonEncode({
      'access_token': 'test-token',
      'refresh_token': 'test-refresh',
      'token_type': 'bearer',
      'expires_in': 3600,
      'user': {
        'id': user.uid,
        'email': user.email,
        'aud': 'authenticated',
        'app_metadata': <String, Object>{},
        'user_metadata': <String, Object>{},
        'created_at': '2026-01-01T00:00:00Z',
      },
    }));
    auth.user = user;
    notesVm.bindUser(user.uid);
    settings.bindUser(user.uid);
    await settle();
  }
}

Future<App> open(WidgetTester tester,
    {Backend? backend,
    Size size = const Size(390, 844),
    double text = 1,
    bool dark = false,
    bool signedIn = true,
    Map<String, Object?> settings = const {},
    String? route}) async {
  SharedPreferences.setMockInitialValues({});
  OfflineNoteStore.pendingWrites.value = {};
  OfflineNoteStore.rejectedWrites.value = {};
  OfflineNoteStore.pendingNotes.value = {};
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size
    ..padding = const FakeViewPadding(top: 28, bottom: 16);
  tester.platformDispatcher.textScaleFactorTestValue = text;
  tester.platformDispatcher.platformBrightnessTestValue =
      dark ? Brightness.dark : Brightness.light;
  if (route != null) {
    tester.platformDispatcher.defaultRouteNameTestValue = route;
  }
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  for (final channel in const [
    'com.llfbandit.record/messages',
    'plugins.flutter.io/path_provider',
    'xyz.luan/audioplayers',
    'xyz.luan/audioplayers.global'
  ]) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(channel),
        (call) async => call.method == 'hasPermission' ? true : null);
  }
  final b = backend ?? Backend();
  b.tables['user_settings'] = [
    {
      'user_id': me,
      'settings': {'reduceMotion': true, ...settings},
      'preferences': {'reduceMotion': true, ...settings},
    }
  ];
  final client = MockClientSupabase(b);
  await client.signIn();
  SupabaseService.setTestClient(client);
  final auth = FakeAuth(signedIn ? maya : null);
  final notesVm = NoteViewModel(NoteRepository());
  final connections = ConnectionViewModel(ConnectionRepository());
  final set = SettingsViewModel(SettingsRepository());
  if (signedIn) {
    notesVm.bindUser(me);
    set.bindUser(me);
  }
  await tester.pumpWidget(MultiProvider(providers: [
    ChangeNotifierProvider<AuthViewModel>.value(value: auth),
    ChangeNotifierProvider<NoteViewModel>.value(value: notesVm),
    ChangeNotifierProxyProvider<AuthViewModel, ConnectionViewModel>(
        create: (_) => connections,
        update: (_, a, c) => c!..bindUser(a.user, notifyOnBind: false)),
    ChangeNotifierProvider<SettingsViewModel>.value(value: set),
    ChangeNotifierProxyProvider<SettingsViewModel, ThemeViewModel>(
        create: (_) => ThemeViewModel(),
        update: (_, s, t) => t!..bindSettings(s)),
  ], child: const NotedApp()));
  final app = App(tester, b, client, auth, notesVm, set);
  await app.settle();
  return app;
}


Map<String, Object?> _answer() => {
      'messageId': 'm9',
      'blocks': [
        {'t': 'p', 'x': 'Pricing is still open.'}
      ],
      'sources': ['n1'],
      'intent': 'summary',
    };

Widget _room() => OrganizationHierarchyPage(
    repository: OrganizationRepository(),
    organizationId: org,
    channelId: channelA,
    roomId: roomA);

QuillEditor _editor(WidgetTester t) => t
    .widget<QuillEditor>(find.byType(QuillEditor, skipOffstage: false).last);

Rect _caret(WidgetTester t) {
  final editor = _editor(t);
  final render = editor.config.editorKey!.currentState!.renderEditor;
  final local =
      render.getLocalRectForCaret(editor.controller.selection.extent);
  return render.localToGlobal(local.topLeft) & local.size;
}

void _write(WidgetTester t, String text) {
  final c = _editor(t).controller;
  final at = c.document.length - 1;
  c.replaceText(
      at, 0, text, TextSelection.collapsed(offset: at + text.length));
}

extension on App {
  Future<void> push(Widget page) async {
    nav.push(MaterialPageRoute<void>(builder: (_) => page));
    await settle();
  }

  /// Two quick taps, as a shaky or impatient finger makes them.
  Future<void> twice(Finder f, {String? while_}) async {
    await reveal(f);
    await tester.ensureVisible(f.first);
    await settle(300);
    final held = while_ == null ? null : backend.gate[while_] = Completer();
    // The same place twice: the button may already say something else.
    final place = tester.getCenter(f.first);
    await tester.tapAt(place);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.tapAt(place);
    await tester.pump(const Duration(milliseconds: 150));
    backend.gate.remove(while_);
    held?.complete();
    await settle();
  }
}

/// Ends the test cleanly also when an expectation fails.
void check(String name, Future<void> Function(WidgetTester t, List<App> apps) body) =>
    testWidgets(name, (t) async {
      final apps = <App>[];
      Object? failure;
      StackTrace? stack;
      try {
        await body(t, apps);
      } catch (error, trace) {
        failure = error;
        stack = trace;
      }
      final thrown = t.takeException();
      t.view.viewInsets = FakeViewPadding.zero;
      for (final app in apps) {
        await app.close();
      }
      t.takeException();
      if (failure != null) Error.throwWithStackTrace(failure, stack!);
      // The recorder has no event channel in a test.
      if (thrown != null && !'$thrown'.contains('MissingPluginException')) {
        fail('Flutter reported: $thrown');
      }
    });

void main() {
  setUpAll(loadNotedFonts);

  check('01 the line you type stays above the keyboard', (t, apps) async {
    final app = await open(t);
    apps.add(app);
    await app.tapTip('New note');
    t.view.viewInsets = const FakeViewPadding(bottom: 300);
    await app.settle(600);
    await t.tap(find.byType(QuillEditor));
    await app.settle(400);
    var body = '';
    for (var i = 1; i <= 14; i++) {
      body += 'Line $i\n';
      t.testTextInput.updateEditingValue(TextEditingValue(
          text: '$body\n',
          selection: TextSelection.collapsed(offset: body.length)));
      await app.settle(200);
    }
    expect(_caret(t).bottom,
        lessThan(t.getRect(find.byTooltip('Formatting')).top));
  });

  check('02 a refused delete does not say "Moved to trash"', (t, apps) async {
    final b = Backend();
    // Someone else's note, shared live with this person.
    (await b.table('notes')).firstWhere((n) => n['note_id'] == 'n2')
      ..['user_id'] = jordan
      ..['live_member_ids'] = [me]
      ..['live_roles'] = {me: 'view'};
    final app = await open(t, backend: b);
    apps.add(app);
    await app.tab('Notes');
    await t.longPress(find.text('Design review, Tuesday').last);
    await app.settle();
    if (find.text('Move to trash').evaluate().isEmpty) return; // Not offered.
    await app.tapText('Move to trash');
    await t.tap(find.text('Delete'));
    await app.settle(600);
    final row =
        (await b.table('notes')).firstWhere((n) => n['note_id'] == 'n2');
    expect(row['deleted_at'], isNull, reason: 'only the owner may delete');
    expect(find.text('Moved to trash'), findsNothing);
  });

  for (final typing in [true, false]) {
    check(
        typing
            ? '03a a failed voice memo can still be retried after typing'
            : '03b leaving with a failed voice memo asks first',
        (t, apps) async {
      final app = await open(t);
      apps.add(app);
      final file = File('${Directory.systemTemp.path}/noted_probe.m4a')
        ..writeAsBytesSync([1, 2, 3]);
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
          const MethodChannel('com.llfbandit.record/messages'),
          (c) async => switch (c.method) {
                'hasPermission' => true,
                'stop' => file.path,
                _ => null
              });
      messenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (c) async => Directory.systemTemp.path);
      openNote(app.nav.context, notes[3]);
      await app.settle();
      await app.tapTip('Record audio');
      t.takeException(); // The recorder's event channel has no plugin here.
      app.backend.failStorage = true;
      await t.runAsync(() async {
        await t.tap(find.text('Stop & add'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await app.settle();
      expect(find.text('Retry'), findsOneWidget);
      if (typing) {
        _write(t, ' and more');
        await app.settle(1500);
        expect(find.text('Retry'), findsOneWidget);
      } else {
        await app.tapTip('Back');
        expect(find.byType(AddEditNotePage), findsOneWidget);
      }
    });
  }

  check('04 two quick taps insert an AI answer once', (t, apps) async {
    final b = Backend()..rpcs['fn noted-ai ask'] = (_) => _answer();
    final app = await open(t, backend: b);
    apps.add(app);
    openNote(app.nav.context, notes[3]);
    await app.settle();
    await app.tapTip('Ask Noted AI');
    await app.tapText('Summarize this note');
    await app.twice(find.text('Insert into note'));
    final text = _editor(t).controller.document.toPlainText();
    expect('Pricing is still open.'.allMatches(text).length, 1);
  });

  check('05 two quick taps save an AI answer once', (t, apps) async {
    final b = Backend()..rpcs['fn noted-ai ask'] = (_) => _answer();
    final app = await open(t, backend: b);
    apps.add(app);
    await app.tab('AI');
    await app.tapText('Summarize');
    // Saving is in the menu, which closes with the first tap.
    await app.tapTip('More about this answer');
    await app.twice(find.text('Save as note'), while_: 'POST notes');
    expect(b.named('POST notes').length, 1);
  });

  check('06a two quick taps on New task open one form', (t, apps) async {
    final app = await open(t);
    apps.add(app);
    await app.push(_room());
    await app.twice(find.text('New task'),
        while_: 'GET organization_room_notes');
    expect(find.text('Create task', skipOffstage: false), findsOneWidget);
  });

  check('06b two quick taps on New note open one editor', (t, apps) async {
    final app = await open(t);
    apps.add(app);
    await app.push(_room());
    await app.twice(find.text('New note'),
        while_: 'rpc organization_room_content_role');
    expect(find.byType(AddEditNotePage, skipOffstage: false), findsOneWidget);
  });

  check('07 a task that could not be saved keeps its text', (t, apps) async {
    final b = Backend()..refuse['rpc save_organization_task'] = '57014';
    final app = await open(t, backend: b);
    apps.add(app);
    await app.push(_room());
    await app.tapText('New task');
    await t.enterText(find.byType(TextField).at(0), 'Write the announcement');
    await t.enterText(find.byType(TextField).at(1), 'Five minutes of detail');
    await app.settle(200);
    await app.tapText('Create task');
    expect(find.text('Five minutes of detail', skipOffstage: false),
        findsOneWidget);
  });

  check('08 creating a task in a room shows that it worked', (t, apps) async {
    final b = Backend();
    final tasks = await b.table('organization_tasks');
    b.rpcs['rpc save_organization_task'] = (p) {
      tasks.add({
        ...tasks.first,
        'id': 'new1',
        'title': (p['p_fields'] as Map)['title'],
        'due_on': null,
      });
      return 'new1';
    };
    final app = await open(t, backend: b);
    apps.add(app);
    // Like the server: dated tasks first, and only three.
    await app.push(_room());
    await app.tapText('New task');
    await t.enterText(find.byType(TextField).at(0), 'Write the announcement');
    await app.settle(200);
    await app.tapText('Create task');
    expect(b.named('rpc save_organization_task').length, 1);
    expect(find.byType(SnackBar), findsOneWidget,
        reason: 'the room lists only its next three tasks, so a task without '
            'a date is nowhere to be seen');
  });

  check('09 another account does not see what the last one typed',
      (t, apps) async {
    final app = await open(t);
    apps.add(app);
    await app.tab('AI');
    await t.enterText(
        find.byType(TextField).hitTestable().last, 'Maya asks about layoffs');
    await app.tab('Teams');
    await app.settle(300);
    await app.switchTo(jordanUser);
    final typed = [
      for (final e
          in find.byType(EditableText, skipOffstage: false).evaluate())
        (e.widget as EditableText).controller.text
    ].where((text) => text.isNotEmpty);
    expect(typed, isEmpty);
  });

  check('10 Retry after "Could not duplicate." tries again', (t, apps) async {
    final b = Backend()..refuse['fn note-sharing duplicateNote'] = 'internal';
    final app = await open(t, backend: b);
    apps.add(app);
    openNote(app.nav.context, notes[3]);
    await app.settle();
    await app.tapTip('More actions');
    await app.tapText('Duplicate');
    expect(find.text('Could not duplicate.'), findsOneWidget);
    b.refuse.clear();
    if (find.text('Retry').evaluate().isEmpty) return;
    await app.tapText('Retry');
    expect(b.named('fn note-sharing duplicateNote').length, 2);
  });

  test('11 an exported note keeps its links', () {
    final html = DocumentCodec.toHtml('{"notedDocument":1,"ops":['
        '{"insert":"the contract","attributes":{"link":"https://example.com/c"}},'
        '{"insert":"\\n"}]}');
    expect(html, contains('https://example.com/c'));
  });

  check('12 a restored room note is back in the list', (t, apps) async {
    final b = Backend();
    final rows = await b.table('organization_room_notes');
    final archived = [rows.removeAt(1)];
    b.rpcs['rpc list_archived_organization_room_notes'] = (_) => archived;
    b.rpcs['rpc set_organization_room_note_archived'] = (_) {
      rows.addAll(archived);
      archived.clear();
      return null;
    };
    final app = await open(t, backend: b);
    apps.add(app);
    await app.push(const RoomNotesPage(
        roomId: roomA, organizationId: org, roomName: 'Release checklist'));
    await app.tapText('Archived notes');
    await app.tapText('Restore');
    await app.tapTip('Back');
    await app.settle(3000);
    expect(find.text('Design review, Tuesday'), findsOneWidget);
  });

  check('13 the editor tools fit a 320px phone', (t, apps) async {
    final app = await open(t, size: const Size(320, 568));
    apps.add(app);
    openNote(app.nav.context, notes[3]);
    await app.settle();
    expect(t.takeException(), isNull);
  });

  check('14 "Password" stays a word at 320px and 200% text', (t, apps) async {
    final app = await open(t,
        size: const Size(320, 568), text: 2, signedIn: false);
    apps.add(app);
    await app.push(const SignInPage());
    expect(t.getSize(find.text('Password')).height, lessThan(80));
  });

  check('15 the AI tab fits 320px and 200% text with the sync banner',
      (t, apps) async {
    final b = Backend();
    final app = await open(t,
        backend: b, size: const Size(320, 568), text: 2);
    apps.add(app);
    b.offline = true;
    await const OfflineNoteStore().enqueue(
        me,
        PendingNoteOperation(
            opId: 'x',
            kind: PendingNoteOpKind.saveCollaborative,
            noteId: 'n2',
            queuedAt: DateTime.now(),
            local: notes[1],
            base: notes[1]));
    await app.settle(300);
    await app.tab('AI');
    expect(t.takeException(), isNull);
  });

  check('16 Edit profile fits 320px and 200% text', (t, apps) async {
    final app = await open(t, size: const Size(320, 568), text: 2);
    apps.add(app);
    await app.push(const SettingsPage());
    await app.tapText('Maya Chen');
    expect(find.text('Change photo'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  check('17 a saved answer says so', (t, apps) async {
    final b = Backend()..rpcs['fn noted-ai ask'] = (_) => _answer();
    final app = await open(t, backend: b);
    apps.add(app);
    await app.tab('AI');
    await app.tapText('Summarize');
    await app.tapTip('More about this answer');
    await app.tapText('Save as note');
    expect(b.named('POST notes').length, 1);
    await app.tapTip('More about this answer');
    expect(find.text('Saved as a note'), findsOneWidget);
  });

  check('18 a drawing can be added in landscape', (t, apps) async {
    final app = await open(t, size: const Size(740, 360));
    apps.add(app);
    openNote(app.nav.context, notes[3]);
    await app.settle();
    await app.tapTip('Doodle');
    expect(t.takeException(), isNull);
  });

  check('19 action items become tasks in a room, once confirmed',
      (t, apps) async {
    final b = Backend()
      ..rpcs['fn noted-ai ask'] = ((_) => {
            'intent': 'actions',
            'blocks': [
              {
                't': 'todo',
                'items': [
                  {'x': 'Review the pricing copy', 'done': false},
                  {'x': 'Book the meeting', 'done': false},
                  {'x': 'Already done', 'done': true},
                ]
              }
            ],
            'sources': ['n1'],
          })
      ..rpcs['rpc save_organization_task'] = (_) => 'new-task';
    final app = await open(t, backend: b);
    apps.add(app);
    await app.tab('AI');
    await app.tapText('Action items');
    await app.tapText('Add 2 tasks');
    // Nothing happens before the person has chosen and confirmed.
    expect(b.named('rpc save_organization_task'), isEmpty);
    await app.tap(find.widgetWithText(CheckboxListTile, 'Book the meeting'));
    await app.tapText('Create 1 task');
    final saved = b.named('rpc save_organization_task').toList();
    expect(saved, hasLength(1));
    expect('${saved.single.body}', contains('Review the pricing copy'));
    expect(find.textContaining('1 task in '), findsOneWidget);
    expect(find.text('Added to tasks'), findsOneWidget);
  });

  check('20 tasks that fail say so and are not created twice',
      (t, apps) async {
    var tries = 0;
    final b = Backend()
      ..rpcs['fn noted-ai ask'] = (_) => {
            'intent': 'actions',
            'blocks': [
              {
                't': 'todo',
                'items': ['First', 'Second']
              }
            ],
            'sources': ['n1'],
          };
    b.rpcs['rpc save_organization_task'] = (_) {
      if (++tries == 2) throw StateError('offline');
      return 'task-$tries';
    };
    final app = await open(t, backend: b);
    apps.add(app);
    await app.tab('AI');
    await app.tapText('Action items');
    await app.tapText('Add 2 tasks');
    await app.tapText('Create 2 tasks');
    expect(find.textContaining('1 task created.'), findsOneWidget);
    await app.tapText('Create 1 task');
    final titles = [
      for (final call in b.named('rpc save_organization_task')) '${call.body}'
    ];
    expect(titles.where((body) => body.contains('First')), hasLength(1));
    expect(find.textContaining('2 tasks in '), findsOneWidget);
  });
}
