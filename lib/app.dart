import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'services/analytics_service.dart';
import 'services/editor_session.dart';
import 'services/update_coordinator.dart';
import 'viewmodels/update_viewmodel.dart';
import 'repositories/note_repository.dart';
import 'repositories/workspace_repository.dart';
import 'utils/app_routes.dart';
import 'utils/app_theme.dart';
import 'viewmodels/auth_viewmodel.dart';
import 'viewmodels/settings_viewmodel.dart';
import 'viewmodels/theme_viewmodel.dart';
import 'views/main_shell.dart';
import 'views/note_link_page.dart';
import 'views/organization_invitation_page.dart';
import 'utils/note_links.dart';
import 'utils/organization_links.dart';
import 'views/settings_page.dart';
import 'views/sign_in_page.dart';
import 'views/sign_up_page.dart';
import 'views/welcome_page.dart';
import 'widgets/organization_ui.dart' show OrgRouteTracker;

class NotedApp extends StatefulWidget {
  const NotedApp({super.key});
  @override
  State<NotedApp> createState() => _NotedAppState();
}

/// A link opened from a signed-out page marks its sign-in route so backing out
/// can discard the pending link instead of replaying it on a later sign-in.
class _PendingLinkObserver extends NavigatorObserver {
  bool signedIn = false;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final fromLink = route.settings.arguments == 'pendingLink';
    final name = route.settings.name;
    if (!signedIn &&
        fromLink &&
        (name == AppRoutes.signIn || name == AppRoutes.signUp)) {
      _NotedAppState.clearPendingLinks();
    }
  }
}

class _NotedAppState extends State<NotedApp> with WidgetsBindingObserver {
  static void clearPendingLinks() {
    OrganizationInvitationPage.pendingToken = null;
    NoteLinkPage.pendingNoteId = null;
  }

  final _pendingLinkObserver = _PendingLinkObserver();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      NoteRepository().refresh();
      WorkspaceRepository().refresh();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool? _analytics;
  String? _authUid;
  bool _recoveryOpen = false;
  final _navigator = GlobalKey<NavigatorState>();
  final _updateNavigation = UpdateNavigationObserver();
  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthViewModel>();
    final uid = auth.user?.uid;
    _pendingLinkObserver.signedIn = uid != null;
    final signedOut = uid == null && _authUid != null;
    final signedIn = uid != null && _authUid != uid;
    if (signedOut || signedIn) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        void finish() {
          if (!mounted) return;
          final navigator = _navigator.currentState;
          navigator?.popUntil((route) => route.isFirst);
          if (signedOut) clearPendingLinks();
          if (navigator == null || !signedIn) return;
          final inviteToken = OrganizationInvitationPage.pendingToken;
          if (inviteToken != null) {
            clearPendingLinks();
            navigator.push(MaterialPageRoute<void>(
                settings:
                    const RouteSettings(name: organizationInviteRouteName),
                builder: (_) =>
                    OrganizationInvitationPage(token: inviteToken)));
            return;
          }
          final noteId = NoteLinkPage.pendingNoteId;
          if (noteId != null) {
            clearPendingLinks();
            navigator.push(MaterialPageRoute<void>(
                builder: (_) => NoteLinkPage(noteId: noteId)));
          }
        }

        // An open editor can hold an unsaved conflict draft that the outbox
        // cannot recover. Wait for it to close, then finish the navigation.
        if (EditorSession.active > 0) {
          EditorSession.onIdle = finish;
          return;
        }
        finish();
      });
    }
    _authUid = uid;
    if (auth.isPasswordRecovery && !_recoveryOpen) {
      _recoveryOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final navContext = _navigator.currentContext;
        if (mounted && navContext != null) {
          await showPasswordRecoverySheet(navContext);
          if (mounted) auth.dismissPasswordRecovery();
        }
        _recoveryOpen = false;
      });
    }
    final theme = context.watch<ThemeViewModel>(),
        settings = context.watch<SettingsViewModel>().settings;
    if (_analytics != settings.analytics) {
      _analytics = settings.analytics;
      AnalyticsService.instance
          .setCollectionEnabled(settings.analytics)
          .catchError((Object _) {});
    }
    return MaterialApp(
      title: 'Noted',
      navigatorKey: _navigator,
      navigatorObservers: [
        _updateNavigation,
        OrgRouteTracker.instance,
        _pendingLinkObserver
      ],
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: theme.themeMode,
      themeAnimationDuration: settings.reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 200),
      localizationsDelegates: const [
        ...GlobalMaterialLocalizations.delegates,
        FlutterQuillLocalizations.delegate
      ],
      supportedLocales: FlutterQuillLocalizations.supportedLocales,
      builder: (context, child) {
        final media = MediaQuery.of(context);
        return AnnotatedRegion<SystemUiOverlayStyle>(
            value: AppTheme.systemOverlayFor(Theme.of(context).brightness),
            child: MediaQuery(
            data: media.copyWith(
                disableAnimations:
                    media.disableAnimations || settings.reduceMotion),
            child: ScrollConfiguration(
                behavior:
                    const MaterialScrollBehavior().copyWith(scrollbars: false),
                child: UpdateCoordinator(
                    vm: context.watch<UpdateViewModel?>(),
                    uid: uid,
                    recovering: auth.isPasswordRecovery || _recoveryOpen,
                    navigation: _updateNavigation,
                    navigatorKey: _navigator,
                    child: child!))));
      },
      onGenerateRoute: (settings) {
        final rawRoute = settings.name ?? '';
        final inviteToken = organizationInviteTokenFromLink(rawRoute);
        if (inviteToken != null) {
          return MaterialPageRoute<void>(
            settings: const RouteSettings(name: organizationInviteRouteName),
            builder: (_) => OrganizationInvitationPage(token: inviteToken),
          );
        }
        final id = noteIdFromLink(rawRoute);
        if (id == null) return null;
        return MaterialPageRoute<void>(
            settings: settings, builder: (_) => NoteLinkPage(noteId: id));
      },
      routes: {
        AppRoutes.welcome: (_) => const AuthGate(),
        AppRoutes.signIn: (_) => const SignInPage(),
        AppRoutes.signUp: (_) => const SignUpPage(),
        AppRoutes.main: (_) => const AuthGate(),
        AppRoutes.authCallback: (_) => const AuthGate(),
        '/settings': (_) => const SettingsPage()
      },
    );
  }
}

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});
  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthViewModel>();
    if (auth.isInitializing) {
      return const Scaffold(
          body: Center(
              child:
                  CircularProgressIndicator(semanticsLabel: 'Opening Noted')));
    }
    if (auth.isAuthenticated) return const MainShell();
    return const WelcomePage();
  }
}
