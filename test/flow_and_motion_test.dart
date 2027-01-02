import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noted/widgets/noted_ui.dart';
import 'package:noted/models/organization_scope.dart';
import 'package:noted/models/organization_task.dart';
import 'package:noted/repositories/organization_task_repository.dart';
import 'package:noted/repositories/room_note_repository.dart';
import 'package:noted/services/supabase_service.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/views/organizations_section.dart';
import 'package:noted/widgets/card_page_route.dart';
import 'package:noted/widgets/finishable_row.dart';
import 'package:noted/widgets/my_tasks_section.dart';
import 'package:noted/widgets/organization_room_overview.dart';
import 'package:noted/widgets/organization_ui.dart';
import 'package:noted/widgets/pen_line.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:yet_another_json_isolate/yet_another_json_isolate.dart';

const _me = '11111111-1111-4111-8111-111111111111';
const _other = '22222222-2222-4222-8222-222222222222';
const _org = '33333333-3333-4333-8333-333333333333';
const _room = '44444444-4444-4444-8444-444444444444';

class _InlineJson extends YAJsonIsolate {
  @override
  Future<dynamic> decode(String json) async => jsonDecode(json);
  @override
  Future<String> encode(Object? value) async => jsonEncode(value);
}

typedef _Routes = Map<String, Object? Function(Map<String, dynamic> body)>;

/// A backend that answers by the last part of the path.
Future<List<(String, Map<String, dynamic>)>> _backend(_Routes routes,
    {String user = _me}) async {
  final calls = <(String, Map<String, dynamic>)>[];
  final client = SupabaseClient('https://example.invalid', 'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      isolate: _InlineJson(), httpClient: MockClient((request) async {
    final name = request.url.pathSegments.last;
    final body = request.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(request.body) as Map<String, dynamic>? ?? {};
    calls.add((name, body));
    final route = routes[name];
    if (route == null) return http.Response('{}', 404, request: request);
    try {
      return http.Response(jsonEncode(route(body)), 200,
          request: request, headers: {'content-type': 'application/json'});
    } on _Refused {
      return http.Response(
          jsonEncode({'code': '42501', 'message': 'Not allowed'}), 403,
          request: request);
    }
  }));
  await client.auth.setInitialSession(jsonEncode({
    'access_token': 'test-token',
    'refresh_token': 'test-refresh',
    'token_type': 'bearer',
    'expires_in': 3600,
    'user': {
      'id': user,
      'aud': 'authenticated',
      'app_metadata': {},
      'user_metadata': {},
      'created_at': '2026-01-01T00:00:00Z',
    },
  }));
  SupabaseService.setTestClient(client);
  addTearDown(() {
    SupabaseService.setTestClient(null);
    unawaited(client.dispose());
  });
  return calls;
}

class _Refused implements Exception {}

Map<String, dynamic> _task(String id, String title,
        {String assignee = _me, String status = 'todo'}) =>
    {
      'id': id,
      'room_id': _room,
      'room_name': 'Support',
      'channel_id': _room,
      'channel_name': 'General',
      'organization_id': _org,
      'organization_name': 'Studio',
      'title': title,
      'description': '',
      'status': status,
      'due_on': null,
      'created_by': _me,
      'assignee_id': assignee,
      'note_id': null,
      'archived_at': null,
      'revision': 1,
    };

Future<void> _show(WidgetTester tester, Widget child, {bool still = false}) =>
    tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        builder: (context, app) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: still),
            child: app!),
        home: Scaffold(body: ListView(children: [child]))));

/// Lets a few requests answer without moving the clock.
Future<void> _answered(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump();
  }
}

/// A toast and the delayed reload both run on timers.
Future<void> _settle(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 6));
}

void main() {
  group('finishing a task in place', () {
    Widget row(SetDone? setDone, {bool leaves = true}) => FinishableRow(
        title: 'Send the offer',
        subtitle: 'Support',
        completed: false,
        leaves: leaves,
        onTap: () {},
        setDone: setDone);
    bool struck(WidgetTester tester) => tester
        .widget<StruckText>(find.byType(StruckText, skipOffstage: false))
        .struck;
    double height(WidgetTester tester) => tester
        // A folded row has no height, which a finder takes for off screen.
        .getSize(find.byType(FinishableRow, skipOffstage: false))
        .height;

    for (final still in [false, true]) {
      testWidgets(
          'one tap crosses it out, folds it away, and Undo returns it${still ? ' with reduced motion' : ''}',
          (tester) async {
        final saved = <(bool, bool)>[];
        await _show(tester,
            row((done, {required leaving}) async => saved.add((done, leaving))),
            still: still);
        final full = height(tester);
        await tester.tap(find.byType(NotedCheck));
        await tester.pump();
        expect(struck(tester), isTrue);
        expect(saved, [(true, true)]);
        // It stays long enough to see the stroke.
        await tester.pump(const Duration(milliseconds: 500));
        expect(height(tester), full);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 300));
        expect(height(tester), 0);

        await tester.tap(find.text('Undo'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(saved.last, (false, false));
        expect(height(tester), full);
        expect(struck(tester), isFalse);
        await _settle(tester);
      });
    }

    testWidgets('a refused change comes back and says why', (tester) async {
      await _show(tester,
          row((_, {required leaving}) async => throw StateError('offline')));
      await tester.tap(find.byType(NotedCheck));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(struck(tester), isFalse);
      expect(height(tester), greaterThan(0));
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text('Task finished'), findsNothing);
      await _settle(tester);
    });

    testWidgets('two quick taps are one change', (tester) async {
      var saves = 0;
      final wait = Completer<void>();
      await _show(tester, row((_, {required leaving}) {
        saves++;
        return wait.future;
      }));
      await tester.tap(find.byType(NotedCheck));
      await tester.pump();
      await tester.tap(find.byType(NotedCheck));
      await tester.pump();
      expect(saves, 1);
      expect(struck(tester), isTrue);
      wait.complete();
      await tester.pump();
      await _settle(tester);
    });

    testWidgets('leaving the page while it saves is safe', (tester) async {
      final wait = Completer<void>();
      await _show(tester, row((_, {required leaving}) => wait.future));
      await tester.tap(find.byType(NotedCheck));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      wait.complete();
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('someone who may not finish it gets no check', (tester) async {
      await _show(tester, row(null));
      expect(find.byType(NotedCheck), findsNothing);
      expect(find.text('Send the offer'), findsOneWidget);
    });

    testWidgets('the check says which task it finishes', (tester) async {
      final handle = tester.ensureSemantics();
      await _show(tester, row((_, {required leaving}) async {}));
      expect(find.bySemanticsLabel('Finish Send the offer'), findsOneWidget);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      handle.dispose();
    });

    test('only a manager or the assignee may finish, as on the server', () {
      final mine = OrganizationTask.fromMap(_task('t', 'Mine'));
      final theirs =
          OrganizationTask.fromMap(_task('t', 'Theirs', assignee: _other));
      for (final (role, own, others) in [
        (ScopeRole.manager, true, true),
        (ScopeRole.member, true, false),
        (ScopeRole.viewer, false, false),
        (null, false, false),
      ]) {
        expect(mine.mayFinish(role, _me), own);
        expect(theirs.mayFinish(role, _me), others);
      }
    });

    test('Undo returns a task to the status it had', () async {
      final calls =
          await _backend({'set_organization_task_status': (_) => null});
      final repository = OrganizationTaskRepository();
      for (final (before, after) in [
        (OrganizationTaskStatus.inProgress, 'in_progress'),
        (OrganizationTaskStatus.todo, 'todo'),
        (OrganizationTaskStatus.completed, 'todo'),
      ]) {
        await repository.setDone('t', false, before: before, leaving: false);
        expect(calls.last.$2['p_status'], after);
      }
    });
  });

  group('my tasks', () {
    testWidgets('only my own can be finished here, and every list follows',
        (tester) async {
      var tasks = [
        _task('a', 'Mine'),
        _task('b', 'Given to Jordan', assignee: _other),
      ];
      final calls = await _backend({
        'my_organization_tasks': (_) => tasks,
        'set_organization_task_status': (_) {
          tasks = tasks.sublist(1);
          return null;
        },
      });
      await _show(
          tester, const Column(children: [MyTasksSection(), MyTasksSection()]));
      await _answered(tester);
      expect(find.text('Given to Jordan'), findsNWidgets(2));
      expect(find.byType(NotedCheck), findsNWidgets(2));
      await tester.tap(find.byType(NotedCheck).first);
      await tester.pump();
      expect(calls.last.$2, {'p_task_id': 'a', 'p_status': 'completed'});
      // The stroke plays out before the list is replaced.
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Mine'), findsNWidgets(2));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.text('Mine'), findsNothing);
      expect(find.text('Given to Jordan'), findsNWidgets(2));
      await _settle(tester);
    });

    testWidgets('a failed refresh can be retried', (tester) async {
      var fail = true;
      await _backend({
        'my_organization_tasks': (_) =>
            fail ? throw _Refused() : [_task('a', 'Mine')],
      });
      await _show(tester, const MyTasksSection());
      await _answered(tester);
      fail = false;
      await tester.tap(find.text('Retry'));
      await _answered(tester);
      expect(find.text('Mine'), findsOneWidget);
      await _settle(tester);
    });
  });

  group('adding from a room', () {
    for (final (role, allowed) in [
      ('manager', true),
      ('member', true),
      ('viewer', false),
    ]) {
      testWidgets('a $role ${allowed ? 'can' : 'cannot'} add tasks and notes',
          (tester) async {
        await _backend({
          'organization_room_content_role': (_) => role,
          'organization_tasks': (_) => [_task('a', 'Mine')],
          'organization_room_notes': (_) => [],
        });
        ScopeRole? asked;
        var notes = 0;
        await _show(
            tester,
            OrgRoomOverview(
                organizationId: 'org',
                roomId: _room,
                tasks: OrganizationTaskRepository(),
                notes: RoomNoteRepository(_room),
                onOpenTask: (_) {},
                onOpenNote: (_) {},
                onAllTasks: () {},
                onAllNotes: () {},
                onNewTask: (role) => asked = role,
                onNewNote: () => notes++));
        expect(find.text('New task'), findsNothing);
        await _answered(tester);
        expect(find.text('New task'), allowed ? findsOneWidget : findsNothing);
        expect(find.byType(NotedCheck), allowed ? findsOneWidget : findsNothing);
        if (allowed) {
          await tester.tap(find.text('New task'));
          await tester.tap(find.text('New note'));
          expect(asked?.name, role);
          expect(notes, 1);
        }
        await _settle(tester);
      });
    }
  });

  group('organizations on Teams', () {
    Map<String, dynamic> org(String id, String name, {String? archived}) => {
          'id': id,
          'owner_id': _me,
          'name': name,
          'description': '',
          'archived_at': archived,
        };

    setUp(() => OrgRecentContext.clearUser(_me));

    testWidgets('lists them, keeps archived ones away, and survives a failure',
        (tester) async {
      var fail = false;
      await _backend({
        'organizations': (_) => fail
            ? throw _Refused()
            : [
                org(_org, 'Studio'),
                org(_other, 'Old club', archived: '2026-01-01T00:00:00Z'),
              ],
      });
      Widget section(bool active) => OrganizationsSection(active: active);
      await _show(tester, section(true));
      await _answered(tester);
      expect(find.text('Studio'), findsOneWidget);
      expect(find.text('Old club'), findsNothing);
      await tester.tap(find.text('Show archived'));
      await tester.pump();
      expect(find.text('Old club'), findsOneWidget);

      // Coming back to the tab reloads. A failure keeps what was there.
      fail = true;
      await _show(tester, section(false));
      await _show(tester, section(true));
      await _answered(tester);
      expect(find.text('Couldn’t load your organizations.'), findsOneWidget);
      expect(find.text('Studio'), findsOneWidget);
      await _settle(tester);
    });

    testWidgets('New asks for a name right away', (tester) async {
      final calls = await _backend({
        'organizations': (_) => [],
        'create_organization': (_) => throw _Refused(),
      });
      await _show(tester, const OrganizationsSection());
      await _answered(tester);
      expect(find.textContaining('Create one for your team'), findsOneWidget);
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create an organization'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Studio');
      await tester.pump();
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect(calls.map((call) => call.$1), contains('create_organization'));
      // Refused: it says so and stays.
      expect(find.text('Organizations'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _settle(tester);
    });

    testWidgets('the path in invitation emails still exists', (tester) async {
      await _backend({'organizations': (_) => []});
      await _show(tester, const OrganizationsSection());
      await _answered(tester);
      expect(find.text('Organizations'), findsOneWidget);
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enter invitation code'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'nonsense');
      await tester.tap(find.text('Review invitation'));
      await tester.pump();
      expect(find.textContaining('Paste the full invitation'), findsOneWidget);
      await _settle(tester);
    });

    testWidgets('another account sees nothing of the one before',
        (tester) async {
      var mine = [org(_org, 'Studio')];
      await _backend({
        'organizations': (_) => mine,
        'my_organization_tasks': (_) =>
            mine.isEmpty ? [] : [_task('a', 'Secret task')],
      });
      await _show(tester,
          const Column(children: [OrganizationsSection(), MyTasksSection()]));
      await _answered(tester);
      expect(find.text('Studio'), findsOneWidget);
      expect(find.text('Secret task'), findsOneWidget);
      mine = [];
      await SupabaseService.client.auth.setInitialSession(jsonEncode({
        'access_token': 'other-token',
        'refresh_token': 'other-refresh',
        'token_type': 'bearer',
        'expires_in': 3600,
        'user': {
          'id': _other,
          'aud': 'authenticated',
          'app_metadata': {},
          'user_metadata': {},
          'created_at': '2026-01-01T00:00:00Z',
        },
      }));
      await _answered(tester);
      expect(find.text('Studio'), findsNothing);
      expect(find.text('Secret task'), findsNothing);
      await _settle(tester);
    });
  });

  group('a card that opens into its page', () {
    Future<GlobalKey<NavigatorState>> pump(WidgetTester tester,
        {bool still = false, ValueNotifier<bool>? deleted}) async {
      tester.view
        ..physicalSize = const Size(400, 800)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(
          navigatorKey: navigator,
          theme: AppTheme.light,
          builder: (context, app) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: still),
              child: app!),
          home: Scaffold(
              body: ValueListenableBuilder(
                  valueListenable: deleted ?? ValueNotifier(false),
                  builder: (_, gone, __) => gone
                      ? const Text('Nothing left')
                      : Align(
                          alignment: const Alignment(.8, .5),
                          child: Builder(
                              builder: (card) => GestureDetector(
                                  onTap: () => Navigator.push(
                                      card,
                                      CardPageRoute<void>(
                                          card: card,
                                          paper: Colors.amber,
                                          picture: const Text('Picture'),
                                          builder: (_) => const _Page())),
                                  child: const SizedBox(
                                      width: 150,
                                      height: 120,
                                      child: ColoredBox(
                                          color: Colors.amber,
                                          child: Text('Card'))))))))));
      return navigator;
    }

    Rect surface(WidgetTester tester) => tester.getRect(find
        .ancestor(of: find.byType(_Page), matching: find.byType(ClipRRect))
        .first);

    testWidgets('grows from the card, and returns to it', (tester) async {
      await pump(tester);
      final card = tester.getRect(find.byType(ColoredBox).last);
      await tester.tap(find.text('Card'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      // It starts quickly, but from the card.
      expect(surface(tester).center.dx, closeTo(card.center.dx, 30));
      expect(surface(tester).width, lessThan(card.width + 70));
      var last = surface(tester).width;
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 40));
        expect(surface(tester).width, greaterThanOrEqualTo(last));
        last = surface(tester).width;
      }
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(_Page)),
          const Rect.fromLTWH(0, 0, 400, 800));
      await tester.enterText(find.byType(TextField), 'kept');

      // Typed text survives the way back, so the page was never rebuilt.
      Navigator.pop(tester.element(find.byType(_Page)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.text('kept'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 190));
      expect(surface(tester).center.dx, closeTo(card.center.dx, 12));
      expect(surface(tester).center.dy, closeTo(card.center.dy, 12));
      await tester.pumpAndSettle();
      expect(find.byType(_Page), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('fades out when its card is gone', (tester) async {
      final deleted = ValueNotifier(false);
      addTearDown(deleted.dispose);
      await pump(tester, deleted: deleted);
      await tester.tap(find.text('Card'));
      await tester.pumpAndSettle();
      deleted.value = true;
      await tester.pump();
      Navigator.pop(tester.element(find.byType(_Page)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 130));
      expect(surface(tester).size, const Size(400, 800));
      await tester.pumpAndSettle();
      expect(find.text('Nothing left'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('with reduced motion nothing grows', (tester) async {
      await pump(tester, still: true);
      await tester.tap(find.text('Card'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getSize(find.byType(_Page)), const Size(400, 800));
      expect(find.text('Picture'), findsNothing);
      await tester.pumpAndSettle();
    });

    testWidgets('another page can open and close on top of it', (tester) async {
      final navigator = await pump(tester);
      await tester.tap(find.text('Card'));
      await tester.pumpAndSettle();
      navigator.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('On top'))));
      await tester.pumpAndSettle();
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(_Page)),
          const Rect.fromLTWH(0, 0, 400, 800));
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.text('Card'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('a title over two lines is crossed out on both', (tester) async {
    tester.view
      ..physicalSize = const Size(200, 400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Widget text(bool struck) => MaterialApp(
        home: Scaffold(
            body: StruckText('Book the go or no-go meeting with everyone',
                struck: struck, style: const TextStyle(fontSize: 20))));
    await tester.pumpWidget(text(false));
    await tester.pumpWidget(text(true));
    await tester.pump(const Duration(milliseconds: 120));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    final box = find.descendant(
        of: find.byType(StruckText), matching: find.byType(CustomPaint));
    expect(tester.getSize(box).height, greaterThan(40));
    expect(tester.renderObject(box), paints..path());
  });
}

class _Page extends StatefulWidget {
  const _Page();
  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  final _text = TextEditingController();
  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Scaffold(body: TextField(controller: _text));
}
