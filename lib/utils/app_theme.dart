import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../widgets/reference_icon.dart';
import 'app_colors.dart';
import 'app_tokens.dart';

class AppTheme {
  static ThemeData get light => _build(Brightness.light);
  static ThemeData get dark => _build(Brightness.dark);

  /// Transparent, edge-to-edge system bars whose icons contrast with the
  /// app background in each theme.
  static SystemUiOverlayStyle systemOverlayFor(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      statusBarBrightness: brightness,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness:
          dark ? Brightness.light : Brightness.dark,
      systemNavigationBarContrastEnforced: false,
    );
  }

  static ThemeData _build(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final bg = dark ? AppColors.darkBackground : AppColors.background;
    final surface = dark ? AppColors.darkCard : AppColors.card;
    final text = dark ? AppColors.darkText : AppColors.text;
    final muted = dark ? AppColors.darkMutedText : AppColors.mutedText;
    final border = dark ? AppColors.darkBorder : AppColors.border;
    final sage = dark ? AppColors.darkPrimary : AppColors.primaryDark;
    final soft = dark ? AppColors.darkSearchFill : AppColors.searchFill;
    final controlOutline =
        dark ? AppColors.darkControlOutline : AppColors.controlOutline;
    final fieldOutline =
        dark ? AppColors.darkFieldOutline : AppColors.fieldOutline;
    final scheme = ColorScheme.fromSeed(
        seedColor: sage,
        brightness: brightness,
        primary: sage,
        onPrimary: dark ? bg : Colors.white,
        secondary: AppColors.secondary,
        onSecondary: AppColors.text,
        error: dark ? AppColors.darkError : AppColors.error,
        onError: dark ? bg : Colors.white,
        surface: surface,
        onSurface: text,
        onSurfaceVariant: muted,
        outline: fieldOutline,
        outlineVariant: border,
        surfaceTint: Colors.transparent,
        surfaceContainerLowest: surface,
        surfaceContainerLow: surface,
        surfaceContainer: surface,
        surfaceContainerHigh: surface,
        surfaceContainerHighest: soft);
    final base = ThemeData(
        useMaterial3: true,
        brightness: brightness,
        colorScheme: scheme,
        fontFamily: 'DM Sans',
        hintColor: muted);

    // DESIGN.md type scale. DM Sans ships as one static file per weight
    // (see pubspec.yaml); `opsz` tracks the rendered size of each role.
    TextStyle role(double size, FontWeight weight,
            {double? height, double tracking = 0, Color? color}) =>
        TextStyle(
            fontFamily: 'DM Sans',
            fontSize: size,
            fontWeight: weight,
            height: height,
            letterSpacing: tracking,
            color: color ?? text,
            fontVariations: [
              FontVariation('opsz', size.clamp(9, 40).toDouble()),
            ]);
    final tt = TextTheme(
      displayLarge: role(40, FontWeight.w600, height: 1.05, tracking: -1.2),
      displayMedium: role(36, FontWeight.w600, height: 1.08, tracking: -1),
      displaySmall: role(34, FontWeight.w600, height: 1.08, tracking: -1),
      headlineLarge: role(34, FontWeight.w600, height: 1.08, tracking: -1),
      headlineMedium: role(32, FontWeight.w600, height: 1.1, tracking: -.8),
      headlineSmall: role(24, FontWeight.w600, height: 1.2, tracking: -.5),
      titleLarge: role(20, FontWeight.w600, height: 1.25, tracking: -.3),
      titleMedium: role(16, FontWeight.w600, height: 1.3),
      titleSmall: role(15, FontWeight.w600, height: 1.3, tracking: -.1),
      bodyLarge: role(15, FontWeight.w400, height: 1.55),
      bodyMedium: role(14, FontWeight.w400, height: 1.5),
      bodySmall: role(12, FontWeight.w400, height: 1.4, color: muted),
      labelLarge: role(15, FontWeight.w500, height: 1.2),
      labelMedium: role(12, FontWeight.w600, height: 1.3, tracking: .6),
      labelSmall: role(12, FontWeight.w500, height: 1.3, color: muted),
    );
    OutlineInputBorder ib(Color c, [double w = 1]) => OutlineInputBorder(
        borderRadius: AppRadii.controlAll,
        borderSide: BorderSide(color: c, width: w));
    final overlay = systemOverlayFor(brightness);
    final roundedSurface = RoundedRectangleBorder(
        borderRadius: AppRadii.surfaceAll, side: BorderSide(color: border));
    return base.copyWith(
        scaffoldBackgroundColor: bg,
        canvasColor: bg,
        dividerColor: border,
        textTheme: tt,
        primaryTextTheme: tt,
        actionIconTheme: ActionIconThemeData(
          backButtonIconBuilder: (_) => const ReferenceIcon('back', size: 22),
          closeButtonIconBuilder: (_) => const ReferenceIcon('x', size: 22),
        ),
        appBarTheme: AppBarTheme(
            backgroundColor: bg,
            foregroundColor: text,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            centerTitle: false,
            systemOverlayStyle: overlay,
            titleTextStyle: tt.titleMedium),
        filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
                backgroundColor: text,
                foregroundColor: bg,
                disabledBackgroundColor: soft,
                disabledForegroundColor: muted,
                minimumSize: const Size(48, 48),
                elevation: 0,
                shape: const RoundedRectangleBorder(
                    borderRadius: AppRadii.controlAll),
                textStyle: tt.labelLarge)),
        outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
                foregroundColor: text,
                side: BorderSide(color: fieldOutline),
                minimumSize: const Size(44, 44),
                shape: const RoundedRectangleBorder(
                    borderRadius: AppRadii.controlAll),
                textStyle: tt.labelLarge)),
        textButtonTheme: TextButtonThemeData(
            style: TextButton.styleFrom(
                foregroundColor: sage,
                minimumSize: const Size(44, 44),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadii.iconButton)),
                textStyle: tt.labelLarge?.copyWith(fontSize: 14))),
        iconButtonTheme: IconButtonThemeData(
            style: IconButton.styleFrom(
                minimumSize: const Size(44, 44),
                foregroundColor: text,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadii.iconButton)))),
        segmentedButtonTheme: SegmentedButtonThemeData(
            style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
          backgroundColor: WidgetStateProperty.resolveWith((s) =>
              s.contains(WidgetState.selected) ? surface : soft),
          foregroundColor: WidgetStateProperty.resolveWith((s) =>
              s.contains(WidgetState.disabled)
                  ? muted
                  : s.contains(WidgetState.selected)
                      ? text
                      : muted),
          iconColor: WidgetStateProperty.resolveWith((s) =>
              s.contains(WidgetState.selected) ? text : muted),
          side: WidgetStatePropertyAll(BorderSide(color: border)),
          textStyle: WidgetStatePropertyAll(
              tt.labelLarge?.copyWith(fontSize: 14)),
          shape: const WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: AppRadii.controlAll)),
        )),
        floatingActionButtonTheme: FloatingActionButtonThemeData(
            backgroundColor: sage,
            foregroundColor: dark ? bg : Colors.white,
            elevation: 3,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.surface))),
        inputDecorationTheme: InputDecorationTheme(
            filled: true,
            fillColor: surface,
            hintStyle: tt.bodyMedium?.copyWith(color: muted),
            labelStyle: tt.bodyMedium?.copyWith(color: muted),
            floatingLabelStyle: tt.bodySmall?.copyWith(color: sage),
            helperStyle: tt.bodySmall,
            errorStyle: tt.bodySmall?.copyWith(color: scheme.error),
            prefixIconColor: muted,
            suffixIconColor: muted,
            border: ib(fieldOutline),
            enabledBorder: ib(fieldOutline),
            disabledBorder: ib(border),
            focusedBorder: ib(sage, 1.5),
            errorBorder: ib(scheme.error),
            focusedErrorBorder: ib(scheme.error, 1.5),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 14)),
        chipTheme: ChipThemeData(
            backgroundColor: surface,
            selectedColor: text,
            checkmarkColor: bg,
            showCheckmark: false,
            side: BorderSide(color: border),
            shape: const StadiumBorder(),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            labelStyle: TextStyle(
                fontFamily: 'DM Sans',
                color: WidgetStateColor.resolveWith((states) =>
                    states.contains(WidgetState.selected) ? bg : text),
                fontSize: 13,
                fontWeight: FontWeight.w500),
            secondaryLabelStyle: TextStyle(
                fontFamily: 'DM Sans',
                color: bg,
                fontSize: 13,
                fontWeight: FontWeight.w600)),
        navigationBarTheme: NavigationBarThemeData(
            height: 72,
            backgroundColor: bg,
            elevation: 0,
            surfaceTintColor: Colors.transparent,
            indicatorColor: AppColors.noteColorFor(brightness, 2),
            labelTextStyle: WidgetStateProperty.resolveWith((s) => tt.labelSmall
                ?.copyWith(
                    fontWeight: s.contains(WidgetState.selected)
                        ? FontWeight.w600
                        : FontWeight.w500,
                    color: s.contains(WidgetState.selected) ? text : muted))),
        bottomSheetTheme: BottomSheetThemeData(
            backgroundColor: bg,
            surfaceTintColor: Colors.transparent,
            showDragHandle: true,
            dragHandleColor: controlOutline,
            shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(
                    top: Radius.circular(AppRadii.sheetTop)))),
        dialogTheme: DialogThemeData(
            backgroundColor: surface,
            surfaceTintColor: Colors.transparent,
            titleTextStyle: tt.titleLarge,
            contentTextStyle: tt.bodyMedium?.copyWith(color: muted),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.dialog))),
        cardTheme: CardThemeData(
            color: surface,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            margin: EdgeInsets.zero,
            shape: roundedSurface),
        popupMenuTheme: PopupMenuThemeData(
            color: surface,
            surfaceTintColor: Colors.transparent,
            elevation: 3,
            shadowColor: Colors.black.withValues(alpha: dark ? .5 : .12),
            textStyle: tt.bodyMedium,
            labelTextStyle: WidgetStatePropertyAll(tt.bodyMedium),
            shape: RoundedRectangleBorder(
                borderRadius: AppRadii.controlAll,
                side: BorderSide(color: border))),
        menuTheme: MenuThemeData(
            style: MenuStyle(
                backgroundColor: WidgetStatePropertyAll(surface),
                surfaceTintColor:
                    const WidgetStatePropertyAll(Colors.transparent),
                shape: WidgetStatePropertyAll(RoundedRectangleBorder(
                    borderRadius: AppRadii.controlAll,
                    side: BorderSide(color: border))))),
        listTileTheme: ListTileThemeData(
            iconColor: muted,
            textColor: text,
            titleTextStyle: tt.bodyLarge,
            subtitleTextStyle: tt.bodySmall?.copyWith(fontSize: 13),
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            minLeadingWidth: 24),
        tooltipTheme: TooltipThemeData(
            decoration: BoxDecoration(
                color: text, borderRadius: BorderRadius.circular(8)),
            textStyle: tt.bodySmall?.copyWith(color: bg),
            waitDuration: const Duration(milliseconds: 400)),
        datePickerTheme: DatePickerThemeData(
            backgroundColor: surface,
            surfaceTintColor: Colors.transparent,
            headerBackgroundColor: surface,
            headerForegroundColor: text,
            dividerColor: border,
            todayBorder: BorderSide(color: sage),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.dialog))),
        timePickerTheme: TimePickerThemeData(
            backgroundColor: surface,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.dialog))),
        dividerTheme: DividerThemeData(color: border, thickness: 1, space: 1),
        textSelectionTheme: TextSelectionThemeData(
            cursorColor: sage,
            selectionHandleColor: sage,
            selectionColor: sage.withValues(alpha: .25)),
        snackBarTheme: SnackBarThemeData(
            backgroundColor: text,
            behavior: SnackBarBehavior.floating,
            actionTextColor: dark ? AppColors.primary : AppColors.darkPrimary,
            contentTextStyle: tt.bodyMedium?.copyWith(color: bg),
            shape: const RoundedRectangleBorder(
                borderRadius: AppRadii.controlAll)),
        progressIndicatorTheme: ProgressIndicatorThemeData(color: sage),
        checkboxTheme: CheckboxThemeData(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          side: WidgetStateBorderSide.resolveWith((states) => states
                  .contains(WidgetState.selected)
              ? BorderSide.none
              : BorderSide(
                  color: states.contains(WidgetState.disabled)
                      ? border
                      : controlOutline,
                  width: 2)),
        ),
        radioTheme: RadioThemeData(
            fillColor: WidgetStateProperty.resolveWith((s) =>
                s.contains(WidgetState.selected) ? sage : controlOutline)),
        switchTheme: SwitchThemeData(
          thumbColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.disabled)
                  ? muted
                  : states.contains(WidgetState.selected)
                      ? scheme.onPrimary
                      : muted),
          trackColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.disabled)
                  ? soft
                  : states.contains(WidgetState.selected)
                      ? sage
                      : soft),
          trackOutlineColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.disabled)
                  ? border
                  : states.contains(WidgetState.selected)
                      ? Colors.transparent
                      : controlOutline),
        ));
  }
}
