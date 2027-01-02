import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noted/utils/app_theme.dart';
import 'package:noted/widgets/noted_ui.dart';

void main() {
  for (final dark in [false, true]) {
    testWidgets('logo follows the ${dark ? 'dark' : 'light'} theme text colour',
        (tester) async {
      final theme = dark ? AppTheme.dark : AppTheme.light;
      await tester.pumpWidget(MaterialApp(
          theme: theme,
          home: const Scaffold(body: Center(child: NotedMark(height: 44)))));
      await tester.pumpAndSettle();

      final picture = tester.widget<SvgPicture>(find.byType(SvgPicture));
      expect(picture.colorFilter,
          ColorFilter.mode(theme.colorScheme.onSurface, BlendMode.srcIn));
      expect(find.bySemanticsLabel('Noted'), findsOneWidget);
      expect(tester.getSize(find.byType(NotedMark)).height, 44);
    });
  }
}
