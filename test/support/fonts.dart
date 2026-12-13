import 'package:flutter/services.dart';

/// The static DM Sans weights declared in pubspec.yaml.
const notedFontFiles = {
  400: 'assets/fonts/DMSans-Regular.ttf',
  500: 'assets/fonts/DMSans-Medium.ttf',
  600: 'assets/fonts/DMSans-SemiBold.ttf',
  700: 'assets/fonts/DMSans-Bold.ttf',
};

/// Loads every bundled DM Sans weight so goldens and layout tests measure
/// the same glyphs the app ships.
Future<void> loadNotedFonts() async {
  final loader = FontLoader('DM Sans');
  for (final path in notedFontFiles.values) {
    loader.addFont(rootBundle.load(path));
  }
  await loader.load();
}
