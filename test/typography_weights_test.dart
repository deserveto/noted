import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noted/utils/app_theme.dart';

import 'support/fonts.dart';

double _width(String text, TextStyle style) {
  final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr)
    ..layout();
  return painter.width;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadNotedFonts);

  test('each FontWeight renders its own DM Sans master, not synthetic bold',
      () {
    const sample = 'Quarterly planning review';
    final widths = {
      for (final weight in [
        FontWeight.w400,
        FontWeight.w500,
        FontWeight.w600,
        FontWeight.w700
      ])
        weight: _width(sample,
            TextStyle(fontFamily: 'DM Sans', fontSize: 32, fontWeight: weight))
    };
    // Real DM Sans masters widen with weight; synthetic emboldening keeps the
    // regular advance widths, so equal widths would mean the wrong file.
    expect(widths[FontWeight.w500]!, greaterThan(widths[FontWeight.w400]!));
    expect(widths[FontWeight.w600]!, greaterThan(widths[FontWeight.w500]!));
    expect(widths[FontWeight.w700]!, greaterThan(widths[FontWeight.w600]!));
  });

  test('every text role is defined, uses DM Sans and stays at 12px or larger',
      () {
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      final t = theme.textTheme;
      final roles = {
        'displayLarge': t.displayLarge,
        'displayMedium': t.displayMedium,
        'displaySmall': t.displaySmall,
        'headlineLarge': t.headlineLarge,
        'headlineMedium': t.headlineMedium,
        'headlineSmall': t.headlineSmall,
        'titleLarge': t.titleLarge,
        'titleMedium': t.titleMedium,
        'titleSmall': t.titleSmall,
        'bodyLarge': t.bodyLarge,
        'bodyMedium': t.bodyMedium,
        'bodySmall': t.bodySmall,
        'labelLarge': t.labelLarge,
        'labelMedium': t.labelMedium,
        'labelSmall': t.labelSmall,
      };
      for (final MapEntry(:key, :value) in roles.entries) {
        expect(value, isNotNull, reason: key);
        expect(value!.fontFamily, 'DM Sans', reason: key);
        expect(value.fontSize, greaterThanOrEqualTo(12), reason: key);
        expect(value.fontWeight, isNotNull, reason: key);
      }
      expect(t.headlineMedium!.fontSize, 32);
      expect(t.headlineMedium!.letterSpacing, -.8);
      expect(t.headlineLarge!.fontSize, 34);
      expect(t.bodyLarge!.fontSize, 15);
    }
  });
}
