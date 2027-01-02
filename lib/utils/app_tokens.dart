import 'package:flutter/widgets.dart';

/// Corner radii from DESIGN.md. Use these instead of literal values.
abstract final class AppRadii {
  static const double iconButton = 12;
  static const double control = 16;
  static const double note = 16;
  static const double surface = 18;
  static const double dialog = 20;
  static const double sheetTop = 28;

  /// Fully rounded ends for pills, badges and tracks of any height.
  static const double pill = 100;

  static const BorderRadius controlAll =
      BorderRadius.all(Radius.circular(control));
  static const BorderRadius noteAll = BorderRadius.all(Radius.circular(note));
  static const BorderRadius surfaceAll =
      BorderRadius.all(Radius.circular(surface));
}

/// Spacing scale from DESIGN.md: 24px page gutters, 20px sheet gutters.
abstract final class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
  static const double gutter = 24;
  static const double sheetGutter = 20;

  /// Maximum content width on tablets and landscape.
  static const double maxContentWidth = 700;

  /// Bottom padding that keeps the last item clear of the 58px shell FAB.
  static const double fabClearance = 58 + 16 + 16;

  static const EdgeInsets page = EdgeInsets.symmetric(horizontal: gutter);
  static const EdgeInsets sheet = EdgeInsets.symmetric(horizontal: sheetGutter);
}

/// Motion durations from DESIGN.md. Gate every animation on reduce motion.
abstract final class AppMotion {
  /// Starts at once and settles softly.
  static const Curve ease = Cubic(.2, .8, .2, 1);
  static const Duration quick = Duration(milliseconds: 200);
  static const Duration standard = Duration(milliseconds: 240);
  static const Duration skeleton = Duration(milliseconds: 1200);
}
