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
import 'widgets/noted_ui.dart';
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

  // Runs before MaterialApp turns the link into a route.
  @override
  Future<bool> didPushRouteInformation(
      RouteInformation routeInformation) async {
    final link = routeInformation.uri.toString();
    if (AppRoutes.isAuthCallback(link)) return true;
    if (!context.read<AuthViewModel>().isPasswordRecovery) return false;
    final inviteToken = organizationInviteTokenFromLink(link);
    final noteId = noteIdFromLink(link);
    if (inviteToken == null && noteId == null) return false;
    // Opens once the password prompt closes, so it cannot cover the prompt.
    OrganizationInvitationPage.pendingToken = inviteToken;
    NoteLinkPage.pendingNoteId = noteId;
    return true;
  }

  void _openPendingLink() {
    final navigator = _navigator.currentState;
    if (navigator == null) return;
    final inviteToken = OrganizationInvitationPage.pendingToken;
    final noteId = NoteLinkPage.pendingNoteId;
    clearPendingLinks();
    if (inviteToken != null) {
      navigator.push(MaterialPageRoute<void>(
          settings: const RouteSettings(name: organizationInviteRouteName),
          builder: (_) => OrganizationInvitationPage(token: inviteToken)));
    } else if (noteId != null) {
      navigator.push(MaterialPageRoute<void>(
          builder: (_) => NoteLinkPage(noteId: noteId)));
    }
  }

  /// Asks for a new password, or explains a link that failed, once the
  /// navigation that follows a sign-in has finished.
  Future<void> _showAuthPrompt() async {
    final navigator = _navigator.currentState;
    if (!mounted || navigator == null || _navigationPending || _recoveryOpen) {
      return;
    }
    final auth = context.read<AuthViewModel>();
    final failure = auth.linkFailure;
    if (auth.canPromptPasswordRecovery) {
      if (_linkFailureOpen) {
        // A newer link worked, so the message about the old one is outdated.
        String? current;
        navigator.popUntil((route) {
          current = route.settings.name;
          return true;
        });
        if (current == linkFailureRouteName) navigator.pop();
      }
      _recoveryOpen = true;
      await showPasswordRecoverySheet(navigator.context);
      _recoveryOpen = false;
      if (!mounted) return;
      if (!auth.isPasswordRecovery && !_navigationPending) _openPendingLink();
    } else if (failure != null &&
        !_linkFailureOpen &&
        !auth.isPasswordRecovery &&
        !auth.isInitializing) {
      _linkFailureOpen = true;
      await showPasswordResetSheet(navigator.context,
          initialEmail: auth.user?.email ?? '', failure: failure);
      _linkFailureOpen = false;
      if (!mounted) return;
      auth.clearLinkFailure();
    } else {
      return;
    }
    // An account change can close the sheet before recovery has ended.
    await _showAuthPrompt();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool? _analytics;
  String? _authUid;
  bool _recoveryOpen = false;
  bool _linkFailureOpen = false;
  bool _navigationPending = false;
  bool _sessionResolved = false;
  final _navigator = GlobalKey<NavigatorState>();
  final _updateNavigation = UpdateNavigationObserver();
  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthViewModel>();
    final uid = auth.user?.uid;
    _pendingLinkObserver.signedIn = uid != null;
    final signedOut = uid == null && _authUid != null;
    final signedIn = uid != null && _authUid != uid;
    // A link that launched the app is already open when its session is restored.
    final restored = signedIn && !_sessionResolved;
    if (!auth.isInitializing) _sessionResolved = true;
    if (signedOut || signedIn) {
      _navigationPending = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        void finish() {
          if (!mounted) return;
          _navigationPending = false;
          if (!restored) {
            _navigator.currentState?.popUntil((route) => route.isFirst);
          }
          if (signedOut) clearPendingLinks();
          if (signedIn && !auth.isPasswordRecovery) _openPendingLink();
          _showAuthPrompt();
        }

        // An open editor can hold an unsaved conflict draft that the outbox
        // cannot recover. Wait for it to close, then finish the navigation.
        if (EditorSession.active > 0) {
          // The editor reports this while it is being disposed, when routes
          // cannot be pushed yet.
          EditorSession.onIdle = () {
            WidgetsBinding.instance.addPostFrameCallback((_) => finish());
            WidgetsBinding.instance.ensureVisualUpdate();
          };
          return;
        }
        finish();
      });
    }
    _authUid = uid;
    if (auth.canPromptPasswordRecovery || auth.linkFailure != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _showAuthPrompt());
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
                    behavior: const MaterialScrollBehavior()
                        .copyWith(scrollbars: false),
                    child: UpdateCoordinator(
                        vm: context.watch<UpdateViewModel?>(),
                        uid: uid,
                        recovering: auth.isPasswordRecovery ||
                            _recoveryOpen ||
                            _linkFailureOpen,
                        navigation: _updateNavigation,
                        navigatorKey: _navigator,
                        child: child!))));
      },
      onGenerateInitialRoutes: (name) => Navigator.defaultGenerateInitialRoutes(
          _navigator.currentState!,
          AppRoutes.isAuthCallback(name) ? AppRoutes.welcome : name),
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
      return const Scaffold(body: NotedStatus.loading('Opening Noted'));
    }
    if (auth.isAuthenticated) {
      // A new person starts with empty screens, also right after another one.
      return MainShell(key: ValueKey(auth.user?.uid));
    }
    return const WelcomePage();
  }
}
