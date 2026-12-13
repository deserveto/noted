import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:noted/models/settings_model.dart';
import 'package:noted/services/app_lock_gate.dart';
import 'package:noted/services/editor_session.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/viewmodels/settings_viewmodel.dart';

class LockAuth extends ChangeNotifier implements AuthViewModel {
  @override
  bool get isAuthenticated => true;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class LockSettings extends ChangeNotifier implements SettingsViewModel {
  @override
  bool get isLoading => false;
  @override
  SettingsModel get settings => const SettingsModel(appLock: true);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('lock covers pushed routes and preserves unsaved editor state',
      (tester) async {
    var authentication = Completer<bool>();
    final draft = TextEditingController();
    addTearDown(draft.dispose);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthViewModel>(create: (_) => LockAuth()),
          ChangeNotifierProvider<SettingsViewModel>(
              create: (_) => LockSettings())
        ],
        child: MaterialApp(
            navigatorKey: navigator,
            builder: (context, child) => AppLockGate(
                authenticate: () => authentication.future, child: child!),
            home: const Scaffold(body: Text('Home')))));
    await tester.pump();
    expect(find.text('Your notes are locked'), findsOneWidget);
    authentication.complete(true);
    await tester.pumpAndSettle();
    navigator.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => Scaffold(body: TextField(controller: draft))));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Unsaved private draft');
    authentication = Completer<bool>();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(find.text('Your notes are locked'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(TextField, skipOffstage: false), findsOneWidget);
    expect(draft.text, 'Unsaved private draft');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    authentication.complete(true);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(draft.text, 'Unsaved private draft');
  });

  testWidgets('a quick return from the gallery does not ask again',
      (tester) async {
    var calls = 0;
    var authentication = Completer<bool>();
    await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthViewModel>(create: (_) => LockAuth()),
          ChangeNotifierProvider<SettingsViewModel>(
              create: (_) => LockSettings())
        ],
        child: MaterialApp(
            builder: (context, child) => AppLockGate(
                authenticate: () {
                  calls++;
                  return authentication.future;
                },
                child: child!),
            home: const Scaffold(body: Text('Home')))));
    await tester.pump();
    authentication.complete(true);
    await tester.pumpAndSettle();
    expect(calls, 1);

    authentication = Completer<bool>();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Your notes are locked'), findsNothing);
    expect(calls, 1);
  });

  testWidgets('a locked screen asks again after a quick background return',
      (tester) async {
    var calls = 0;
    var authentication = Completer<bool>();
    await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthViewModel>(create: (_) => LockAuth()),
          ChangeNotifierProvider<SettingsViewModel>(
              create: (_) => LockSettings())
        ],
        child: MaterialApp(
            builder: (context, child) => AppLockGate(
                authenticate: () {
                  calls++;
                  return authentication.future;
                },
                child: child!),
            home: const Scaffold(body: Text('Home')))));
    await tester.pump();
    authentication.complete(false);
    await tester.pumpAndSettle();
    expect(find.text('Your notes are locked'), findsOneWidget);
    expect(calls, 1);

    authentication = Completer<bool>();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(calls, 2);
    expect(find.text('Home'), findsNothing);
  });

  testWidgets('locked sign-out waits for an open note to close',
      (tester) async {
    EditorSession.active = 1;
    addTearDown(() => EditorSession.active = 0);
    final authentication = Completer<bool>();
    await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthViewModel>(create: (_) => LockAuth()),
          ChangeNotifierProvider<SettingsViewModel>(
              create: (_) => LockSettings())
        ],
        child: MaterialApp(
            builder: (context, child) => AppLockGate(
                authenticate: () => authentication.future, child: child!),
            home: const Scaffold(body: Text('Home')))));
    await tester.pump();
    authentication.complete(false);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Sign out'));
    await tester.pump();

    expect(
        find.text('Unlock Noted and close the open note before signing out.'),
        findsOneWidget);
    expect(find.textContaining('Sign out?'), findsNothing);
    expect(find.text('Your notes are locked'), findsOneWidget);
  });
}
