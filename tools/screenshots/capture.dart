// ignore_for_file: invalid_use_of_visible_for_testing_member, prefer_const_constructors
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:noted/models/app_release.dart';
import 'package:noted/models/organization_model.dart';
import 'package:noted/models/settings_model.dart';
import 'package:noted/models/user_model.dart';
import 'package:noted/repositories/auth_repository.dart';
import 'package:noted/repositories/connection_repository.dart';
import 'package:noted/repositories/note_repository.dart';
import 'package:noted/repositories/organization_repository.dart';
import 'package:noted/repositories/settings_repository.dart';
import 'package:noted/repositories/update_repository.dart';
import 'package:noted/services/app_lock_gate.dart';
import 'package:noted/services/attachment_service.dart';
import 'package:noted/services/recently_deleted_page.dart';
import 'package:noted/services/supabase_service.dart';
import 'package:noted/services/update_service.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/viewmodels/connection_viewmodel.dart';
import 'package:noted/viewmodels/note_viewmodel.dart';
import 'package:noted/viewmodels/settings_viewmodel.dart';
import 'package:noted/viewmodels/update_viewmodel.dart';
import 'package:noted/views/add_edit_note_page.dart';
import 'package:noted/views/main_shell.dart';
import 'package:noted/views/organization_channel_progress_page.dart';
import 'package:noted/views/organization_hierarchy_page.dart';
import 'package:noted/views/organization_invitation_page.dart';
import 'package:noted/views/organization_members_page.dart';
import 'package:noted/views/organization_task_page.dart';
import 'package:noted/views/organization_workspaces_page.dart';
import 'package:noted/views/room_notes_page.dart';
import 'package:noted/views/room_tasks_page.dart';
import 'package:noted/views/settings_page.dart';
import 'package:noted/views/shared_note_preview_page.dart';
import 'package:noted/views/sign_in_page.dart';
import 'package:noted/views/sign_up_page.dart';
import 'package:noted/views/updates_page.dart';
import 'package:noted/views/verify_email_page.dart';
import 'package:noted/views/welcome_page.dart';
import 'package:noted/views/workspaces_page.dart';
import 'package:noted/widgets/capsule_nav.dart';
import 'package:noted/widgets/note_attachments.dart';
import 'package:noted/widgets/note_share_sheet.dart';
import 'package:noted/widgets/note_photo.dart';
import 'package:noted/widgets/rich_note_embed.dart';
import 'package:noted/widgets/update_dialog.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'mock_backend.dart';

typedef Steps = Future<void> Function(WidgetTester tester);

class Shot {
  const Shot(this.name, this.page,
      {this.steps,
      this.signedIn = true,
      this.empty = false,
      this.lock = false,
      this.motion = false,
      this.settle = true});
  final String name;
  final Widget Function() page;
  final Steps? steps;
  final bool signedIn, empty, lock;

  /// False for a moment that keeps moving, such as an upload or a drag.
  final bool settle;

  /// Runs with animations on. AiPage scrolls with Duration.zero when motion is
  /// reduced, which fails a Flutter debug assertion.
  final bool motion;
}

class _FakeAuthRepo extends Fake implements AuthRepository {}

class _Auth extends AuthViewModel {
  _Auth(this.signedIn) : super(_FakeAuthRepo());
  final bool signedIn;
  @override
  bool get isInitializing => false;
  @override
  bool get isAuthenticated => signedIn;
  @override
  UserModel? get user => signedIn
      ? UserModel(
          uid: me,
          name: 'Maya Chen',
          email: 'maya@example.com',
          fieldOfStudy: 'Product lead',
          createdAt: DateTime(2026))
      : null;
}

class _Settings extends SettingsViewModel {
  _Settings(this.value) : super(SettingsRepository());
  final SettingsModel value;
  @override
  SettingsModel get settings => value;
}

class _Updates extends UpdateRepository {
  @override
  Future<AppRelease?> check(InstalledApp app) async => release;
  @override
  Future<List<AppRelease>> history(InstalledApp app,
          {bool installedOnly = false}) async =>
      [release];
}

class _UpdateService extends UpdateService {
  @override
  Future<InstalledApp> installed() async => const InstalledApp(
      version: '2.0.8', build: 11, sdk: 34, platform: 'android');
}

final release = AppRelease.fromJson({
  'id': 'b5fd880d-047e-47ce-b3d0-370947ca9bd1',
  'platform': 'android',
  'channel': 'beta',
  'distribution': 'direct_apk',
  'version': '2.0.9',
  'build_number': 12,
  'state': 'published',
  'published_at': '2027-01-01T00:00:00Z',
  'changelog': [
    {'type': 'fixed', 'text': 'Example change shown for this screenshot.'}
  ],
  'object_path': 'android/beta/2.0.9/12/noted-2.0.9-build-12.apk',
  'size_bytes': 31759687,
  'sha256': 'a' * 64,
  'min_sdk': 24,
});

Steps tab(String label, [Steps? then]) => (tester) async {
      await tester.tap(find.descendant(
          of: find.byType(CapsuleNav), matching: find.byTooltip(label)));
      await tester.pumpAndSettle();
      await then?.call(tester);
    };
Steps tapTip(String tip) => (tester) async {
      await tester.tap(find.byTooltip(tip).first);
      await tester.pumpAndSettle();
    };
Steps tapText(String text) => (tester) async {
      await tester.ensureVisible(find.text(text).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(text).first);
      await tester.pumpAndSettle();
    };
Steps scroll(double by) => (tester) async {
      await tester.drag(find.byType(Scrollable).first, Offset(0, -by));
      await tester.pumpAndSettle();
    };
Steps both(Steps a, Steps b) => (tester) async {
      await a(tester);
      await b(tester);
    };
const _organization = Organization(
    id: org,
    ownerId: me,
    name: 'Northwind Studio',
    description: 'Product and brand work for the spring release.',
    archivedAt: null);

Widget _editor() => AddEditNotePage(note: notes.first);

final _photo = File('tools/screenshots/photo.jpg').readAsBytesSync();

/// Uploads the example photo, never finishes, or fails.
class _Uploads extends AttachmentService {
  _Uploads(this._result);
  final Future<Map<String, dynamic>> Function() _result;
  @override
  Future<Map<String, dynamic>> upload(
          {required String noteId,
          required Uint8List bytes,
          required String type,
          required String name,
          required String contentType,
          int? duration}) =>
      _result();
}

Widget _photoEditor(Future<Map<String, dynamic>> Function() result) =>
    AddEditNotePage(
        note: notes.first,
        attachmentService: _Uploads(result),
        pickImage: () async => XFile.fromData(_photo, name: 'photo.jpg'));

Widget _photoAdded() => _photoEditor(
    () async => {'type': 'image', 'path': 'users/$me/notes/n1/photo.jpg'});

/// Adds the photo under "Before launch".
Future<void> _addPhoto(WidgetTester t) async {
  final editor = t.widget<QuillEditor>(find.byType(QuillEditor));
  final text = editor.controller.document.toPlainText();
  editor.controller.updateSelection(
      TextSelection.collapsed(offset: text.indexOf('Before launch')),
      ChangeSource.local);
  await t.tap(find.byTooltip('Add image'));
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

final shots = <Shot>[
  Shot('01-welcome', () => const WelcomePage(), signedIn: false),
  Shot('04-sign-up', () => const SignUpPage(), signedIn: false),
  Shot('04b-sign-up-filled', () => const SignUpPage(), signedIn: false,
      steps: (t) async {
    final fields = find.byType(TextFormField);
    await t.enterText(fields.at(0), 'Maya Chen');
    await t.enterText(fields.at(1), 'maya@example.com');
    await t.pumpAndSettle();
  }),
  Shot('04c-sign-up-errors', () => const SignUpPage(),
      signedIn: false, steps: tapText('Create account')),
  Shot('05-sign-in', () => const SignInPage(), signedIn: false),
  Shot('05b-sign-in-keyboard', () => const SignInPage(), signedIn: false,
      steps: (t) async {
    await t.enterText(find.byType(TextFormField).first, 'maya@example.com');
    t.view.viewInsets = const FakeViewPadding(bottom: 620);
    await t.pumpAndSettle();
  }),
  Shot('05c-sign-up-keyboard', () => const SignUpPage(), signedIn: false,
      steps: (t) async {
    await t.enterText(find.byType(TextFormField).first, 'Maya Chen');
    t.view.viewInsets = const FakeViewPadding(bottom: 620);
    await t.pumpAndSettle();
  }),
  Shot('06-reset-password', () => const SignInPage(),
      signedIn: false, steps: tapText('Forgot password?')),
  Shot(
      '07-verify-email', () => const VerifyEmailPage(email: 'maya@example.com'),
      signedIn: false),
  Shot('07b-verify-typing',
      () => const VerifyEmailPage(email: 'maya@example.com'), signedIn: false,
      steps: (t) async {
    await t.enterText(
        find.byKey(const ValueKey('verify_email_otp_input')), '482');
    await t.pumpAndSettle();
  }),
  Shot(
      '08-app-lock',
      () =>
          AppLockGate(authenticate: () async => false, child: const SizedBox()),
      lock: true),
  Shot('10-home', () => const MainShell()),
  Shot('11-home-scrolled', () => const MainShell(), steps: scroll(600)),
  Shot('12-home-empty', () => const MainShell(), empty: true),
  Shot('13-notes', () => const MainShell(), steps: tab('Notes')),
  Shot('13b-notes-sort', () => const MainShell(),
      steps: tab('Notes', (t) async {
        await t.tap(find.byTooltip('View options'));
        await t.pumpAndSettle();
      })),
  Shot('13c-notes-filters', () => const MainShell(),
      steps: tab('Notes', (t) async {
        await t.tap(find.byTooltip('Filters'));
        await t.pumpAndSettle();
      })),
  Shot('14-notes-empty', () => const MainShell(),
      empty: true, steps: tab('Notes')),
  Shot('15-teams', () => const MainShell(), steps: tab('Teams')),
  Shot('17-ai', () => const MainShell(), steps: tab('AI')),
  Shot('17b-ai-keyboard', () => const MainShell(),
      motion: true,
      steps: tab('AI', (t) async {
        await t.enterText(find.byType(TextField).last, 'What is still open?');
        t.view.viewInsets = const FakeViewPadding(bottom: 620);
        await t.pumpAndSettle();
      })),
  Shot('17c-ai-choose-notes', () => const MainShell(),
      steps: tab('AI', (t) async {
    await t.tap(find.byTooltip('Choose notes. Now: All notes'));
    await t.pumpAndSettle();
    await t.tap(find.text('Design review, Tuesday').last);
    await t.pumpAndSettle();
  })),
  Shot('17d-ai-chosen', () => const MainShell(),
      steps: tab('AI', (t) async {
    await t.tap(find.byTooltip('Choose notes. Now: All notes'));
    await t.pumpAndSettle();
    for (final title in ['Design review, Tuesday', 'Hiring loop']) {
      await t.tap(find.text(title).last);
      await t.pumpAndSettle();
    }
    await t.tap(find.text('Use 2 notes'));
    await t.pumpAndSettle();
  })),
  Shot('18-ai-history', () => const MainShell(),
      steps: tab('AI', tapTip('Chat history'))),
  Shot('19-ai-answer', () => const MainShell(),
      motion: true,
      steps: tab(
          'AI',
          both(tapTip('Chat history'),
              tapText('Action items from the launch plan')))),
  Shot('19b-ai-tasks', () => const MainShell(),
      steps: tab(
          'AI',
          both(
              both(tapTip('Chat history'),
                  tapText('Action items from the launch plan')),
              tapText('Add 2 tasks')))),
  Shot('20-editor', _editor),
  Shot('20b-photo-uploading',
      () => _photoEditor(() => Completer<Map<String, dynamic>>().future),
      steps: _addPhoto, settle: false),
  Shot('20c-photo-failed',
      () => _photoEditor(() async => throw StateError('offline')),
      steps: _addPhoto),
  Shot('20d-photo', _photoAdded, steps: _addPhoto),
  Shot('20e-photo-menu', _photoAdded, steps: (t) async {
    await _addPhoto(t);
    await t.tap(find.byType(NoteImageEmbed));
    await t.pumpAndSettle();
  }),
  Shot('20f-photo-drag', _photoAdded, steps: (t) async {
    await _addPhoto(t);
    final hold = await t.startGesture(t.getCenter(find.byType(PhotoFrame)));
    await t.pump(const Duration(milliseconds: 400));
    await hold.moveBy(const Offset(20, 10));
    await hold.moveTo(t
        .getTopLeft(find.byWidgetPredicate(
            (w) => w is RichText && w.text.toPlainText().contains('Review')))
        .translate(150, 2));
    await t.pump();
    addTearDown(hold.cancel);
  }, settle: false),
  Shot('20g-photo-view', _photoAdded, steps: (t) async {
    await _addPhoto(t);
    await t.tap(find.byType(NoteImageEmbed));
    await t.pumpAndSettle();
    await t.tap(find.text('View image'));
    await t.pumpAndSettle();
  }),
  Shot('21-editor-new', () => const AddEditNotePage()),
  Shot('22-editor-more', _editor, steps: tapTip('More actions')),
  Shot('23-share', _editor, steps: (t) async {
    showNoteShare(t.element(find.byType(AddEditNotePage)), notes.first);
    await t.pumpAndSettle();
  }),
  Shot('23b-category', _editor, steps: tapText('Projects')),
  Shot('24-doodle', _editor, steps: (t) async {
    showDoodle(t.element(find.byType(AddEditNotePage)));
    await t.pumpAndSettle();
  }),
  Shot('25-record', _editor, steps: (t) async {
    showAudioRecorder(t.element(find.byType(AddEditNotePage)));
    await t.pumpAndSettle();
  }),
  Shot('26-shared-preview', () => const SharedNotePreviewPage(noteId: 'p1')),
  Shot('27-recently-deleted', () => const RecentlyDeletedPage()),
  Shot('28-workspaces', () => const WorkspacesPage()),
  Shot('29-activity', () => const MainShell(), steps: (t) async {
    await t.tap(find.byTooltip('Activity, something new').first);
    await t.pumpAndSettle();
  }),
  Shot('30-calendar', () => const MainShell(), steps: (t) async {
    await t.tap(find.text('2').first);
    await t.pumpAndSettle();
  }),
  Shot('31-settings', () => const SettingsPage()),
  Shot('32-settings-writing', () => const SettingsPage(group: 'Writing')),
  Shot('33-settings-ai', () => const SettingsPage(group: 'Noted AI')),
  Shot('33b-settings-search', () => const SettingsPage(), steps: (t) async {
    await t.enterText(find.byType(TextField).first, 'sort');
    await t.pumpAndSettle();
  }),
  Shot('34-edit-profile', () => const SettingsPage(), steps: (t) async {
    showEditProfile(t.element(find.byType(ListView).first));
    await t.pumpAndSettle();
  }),
  Shot(
      '35-updates',
      () => UpdatesPage(
          vm: UpdateViewModel(_Updates(), _UpdateService(), channel: 'beta')
            ..bindUser(me),
          history: true)),
  Shot('36-update-dialog', () => const SettingsPage(), steps: (t) async {
    final vm = UpdateViewModel(_Updates(), _UpdateService(), channel: 'beta');
    showUpdateDialog(t.element(find.byType(ListView).first), vm, release);
    await t.pumpAndSettle();
  }),
  Shot('41-organization',
      () => const OrganizationWorkspacesPage(organizationId: org)),
  Shot(
      '42-members',
      () => OrganizationMembersPage(
          organization: _organization, repository: OrganizationRepository())),
  Shot(
      '43-channel',
      () => OrganizationHierarchyPage(
          repository: OrganizationRepository(),
          organizationId: org,
          organizationName: 'Northwind Studio',
          channelId: channelA,
          channelName: 'Launch')),
  Shot(
      '44-channel-progress',
      () => const OrganizationChannelProgressPage(
          organizationId: org,
          channelId: channelA,
          channelName: 'Launch',
          organizationName: 'Northwind Studio')),
  Shot(
      '45-room',
      () => OrganizationHierarchyPage(
          repository: OrganizationRepository(),
          organizationId: org,
          organizationName: 'Northwind Studio',
          channelId: channelA,
          channelName: 'Launch',
          roomId: roomA)),
  Shot(
      '46-room-notes',
      () => const RoomNotesPage(
          roomId: roomA, organizationId: org, roomName: 'Release checklist')),
  Shot(
      '47-room-tasks',
      () => const RoomTasksPage(
          roomId: roomA, organizationId: org, roomName: 'Release checklist')),
  Shot(
      '48-task',
      () => const OrganizationTaskPage(
          taskId: taskA, roomId: roomA, organizationId: org)),
  Shot(
      '49-task-editor',
      () => const OrganizationTaskPage(
          taskId: taskA, roomId: roomA, organizationId: org),
      steps: both(tapTip('Manage task'), tapText('Edit task'))),
  Shot('50-invitation',
      () => const OrganizationInvitationPage(token: inviteToken)),
];

Future<void> _loadFonts() async {
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final family in manifest.cast<Map<String, dynamic>>()) {
    final loader = FontLoader(family['family'] as String);
    for (final font in (family['fonts'] as List).cast<Map>()) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
}

void captureAll({required bool dark, required int shard}) {
  final mode = dark ? 'dark' : 'light';
  final out = Directory('build/screenshots/$mode')..createSync(recursive: true);
  final log = File('build/screenshots/$mode-$shard.log')..writeAsStringSync('');
  setUpAll(() async {
    await _loadFonts();
    PackageInfo.setMockInitialValues(
        appName: 'Noted',
        packageName: 'com.noted.app',
        version: '2.0.8',
        buildNumber: '11',
        buildSignature: '');
  });
  for (final (i, shot) in shots.indexed) {
    if (i % 2 != shard) continue;
    testWidgets('${shot.name} $mode', (tester) async {
      SharedPreferences.setMockInitialValues({});
      debugDisableShadows = false;
      tester.view
        ..physicalSize = const Size(780, 1688)
        ..devicePixelRatio = 2
        ..padding = const FakeViewPadding(top: 56, bottom: 32);
      addTearDown(tester.view.reset);
      // No microphone in tests: grant permission and accept every call.
      for (final channel in const [
        'com.llfbandit.record/messages',
        'plugins.flutter.io/path_provider'
      ]) {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            MethodChannel(channel),
            (call) async => switch (call.method) {
                  'hasPermission' => true,
                  'getTemporaryDirectory' => Directory.systemTemp.path,
                  _ => null,
                });
      }
      final client = MockClientSupabase(MockBackend(empty: shot.empty));
      await client.signIn();
      SupabaseService.setTestClient(client);
      final auth = _Auth(shot.signedIn);
      final noteVm = NoteViewModel(NoteRepository());
      final connectionVm = ConnectionViewModel(ConnectionRepository());
      if (shot.signedIn) {
        noteVm.bindUser(me);
        connectionVm.bindUser(auth.user);
      }
      final key = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(
          key: key,
          child: MultiProvider(
              providers: [
                ChangeNotifierProvider<AuthViewModel>.value(value: auth),
                ChangeNotifierProvider<NoteViewModel>.value(value: noteVm),
                ChangeNotifierProvider<ConnectionViewModel>.value(
                    value: connectionVm),
                ChangeNotifierProvider<SettingsViewModel>(
                    create: (_) => _Settings(SettingsModel(
                        theme: mode,
                        reduceMotion: !shot.motion,
                        appLock: shot.lock))),
              ],
              child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: dark ? AppTheme.dark : AppTheme.light,
                  localizationsDelegates: const [
                    ...GlobalMaterialLocalizations.delegates,
                    FlutterQuillLocalizations.delegate
                  ],
                  builder: (context, child) => MediaQuery(
                      data: MediaQuery.of(context)
                          .copyWith(disableAnimations: !shot.motion),
                      child: child!),
                  onGenerateRoute: (_) => null,
                  // Pages open on top of a root route so Back appears as it does in the app.
                  onGenerateInitialRoutes: (_) => [
                        if (shot.name.compareTo('20') >= 0)
                          MaterialPageRoute<void>(
                              builder: (_) => const Scaffold()),
                        MaterialPageRoute<void>(builder: (_) => shot.page()),
                      ]))));
      void note(Object? problem) {
        if (problem != null) {
          log.writeAsStringSync(
              '${shot.name}: ${'$problem'.split('\n').take(3).join(' | ')}\n',
              mode: FileMode.append);
        }
      }

      try {
        await tester.pumpAndSettle();
        await shot.steps?.call(tester);
      } catch (error) {
        note(error);
      }
      await tester.runAsync(() async {
        for (final image in find.byType(Image).evaluate()) {
          await precacheImage((image.widget as Image).image, image);
        }
      });
      shot.settle ? await tester.pumpAndSettle() : await tester.pump();
      note(tester.takeException());
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        File('${out.path}/${shot.name}.png')
            .writeAsBytesSync(data!.buffer.asUint8List());
      });
      debugDisableShadows = true;
      await tester.pumpWidget(const SizedBox());
      noteVm.dispose();
      connectionVm.dispose();
      SupabaseService.setTestClient(null);
      await tester.runAsync(client.dispose);
      await tester.pumpAndSettle();
      note(tester.takeException());
    });
  }
}
