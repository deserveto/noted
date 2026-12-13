import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/viewmodels/auth_viewmodel.dart';
import 'package:noted/views/note_link_page.dart';
import 'package:provider/provider.dart';

class _SignedOutAuth extends ChangeNotifier implements AuthViewModel {
  @override
  bool get isInitializing => false;
  @override
  bool get isAuthenticated => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('signed-out note link explains the share and offers sign in',
      (tester) async {
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthViewModel>(create: (_) => _SignedOutAuth())
      ],
      child: MaterialApp(
          theme: AppTheme.light,
          home: const NoteLinkPage(noteId: 'note-1')),
    ));

    expect(find.text('A note was shared with you'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Sign in'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Create account'), findsOneWidget);
    expect(find.textContaining('Use the account that was invited'),
        findsOneWidget);
  });
}
