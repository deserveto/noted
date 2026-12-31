import 'package:flutter_test/flutter_test.dart';

/// Draws the frames of a closing dialog, which `pumpAndSettle` runs through too
/// coarsely to catch a text controller that was disposed early.
Future<void> pumpWhileClosing(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.takeException(), isNull);
  }
  await tester.pumpAndSettle();
}
