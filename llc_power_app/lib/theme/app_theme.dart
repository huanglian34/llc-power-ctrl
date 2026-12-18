import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import '../models/power_models.dart';

class SeedOption {
  final SeedTheme seed;
  final Color color;
  final String title;

  const SeedOption(this.seed, this.color, this.title);
}

const List<SeedOption> kSeedOptions = [
  SeedOption(SeedTheme.shadcn, Color(0xFF18181B), '极简工程'),
  SeedOption(SeedTheme.cyber, Color(0xFFD4FF3E), '机能黑'),
  SeedOption(SeedTheme.blue, Color(0xFF1A73E8), '科技蓝'),
  SeedOption(SeedTheme.teal, Color(0xFF006C51), '仪器绿'),
  SeedOption(SeedTheme.amber, Color(0xFFB55400), '暖陶橙'),
  SeedOption(SeedTheme.violet, Color(0xFF6750A4), '紫罗兰'),
];

Color seedToColor(SeedTheme seed) {
  return kSeedOptions
      .firstWhere((e) => e.seed == seed, orElse: () => kSeedOptions.first)
      .color;
}

const List<String> _kFontFallback = [
  'SmileySans',
  'Microsoft YaHei UI',
  'Microsoft YaHei',
  'PingFang SC',
  'Noto Sans CJK SC',
  'Segoe UI',
];

ThemeData _buildCyberDarkTheme() {
  const bg = Color(0xFF0B0D0C);
  const surface = Color(0xFF121513);
  const surfaceHigh = Color(0xFF1A1F1B);
  const lime = Color(0xFFD4FF3E);
  const limeDim = Color(0xFF232B14);
  const outline = Color(0xFF2D362B);
  const textMain = Color(0xFFF1F5EE);
  const textMuted = Color(0xFF8B9789);

  final scheme = const ColorScheme.dark(
    primary: lime,
    onPrimary: bg,
    primaryContainer: limeDim,
    onPrimaryContainer: lime,
    secondary: Color(0xFF9FB83A),
    onSecondary: bg,
    secondaryContainer: Color(0xFF1D2419),
    onSecondaryContainer: lime,
    tertiary: Color(0xFF4ADE80),
    onTertiary: bg,
    surface: surface,
    onSurface: textMain,
    onSurfaceVariant: textMuted,
    surfaceContainerHighest: surfaceHigh,
    outline: Color(0xFF3E4A3B),
    outlineVariant: outline,
    error: Color(0xFFFF4D6D),
    onError: Colors.white,
  );

  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: 'SmileySans',
    fontFamilyFallback: _kFontFallback,
  );

  final sharpShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(4),
  );

  return base.copyWith(
    scaffoldBackgroundColor: bg,
    cardTheme: CardThemeData(
      elevation: 0,
      color: surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(4),
        side: const BorderSide(color: outline, width: 1),
      ),
      margin: EdgeInsets.zero,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: sharpShape),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: sharpShape,
        side: const BorderSide(color: outline),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(sharpShape),
        side: const WidgetStatePropertyAll(BorderSide(color: outline)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: surfaceHigh,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(4),
        borderSide: const BorderSide(color: outline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(4),
        borderSide: const BorderSide(color: outline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(4),
        borderSide: const BorderSide(color: lime, width: 1.5),
      ),
    ),
    sliderTheme: const SliderThemeData(
      trackHeight: 4,
      activeTrackColor: lime,
      thumbColor: lime,
      inactiveTrackColor: Color(0xFF262E25),
    ),
    dividerTheme: const DividerThemeData(color: outline, thickness: 1),
    navigationBarTheme: NavigationBarThemeData(
      height: 62,
      backgroundColor: const Color(0xFF0E110F),
      indicatorColor: limeDim,
      indicatorShape: sharpShape,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: const Color(0xFF0E110F),
      indicatorColor: limeDim,
      indicatorShape: sharpShape,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      titleSpacing: 16,
    ),
  );
}

ThemeData _buildShadcnTheme(bool dark) {
  final bg = dark ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
  final surface = dark ? const Color(0xFF111113) : const Color(0xFFFFFFFF);
  final surfaceHigh = dark ? const Color(0xFF1C1C20) : const Color(0xFFF4F4F5);
  final border = dark ? const Color(0xFF27272A) : const Color(0xFFE4E4E7);
  final primary = dark ? const Color(0xFFFAFAFA) : const Color(0xFF18181B);
  final onPrimary = dark ? const Color(0xFF18181B) : const Color(0xFFFAFAFA);
  final primaryContainer =
      dark ? const Color(0xFF27272A) : const Color(0xFFE4E4E7);
  final onPrimaryContainer =
      dark ? const Color(0xFFFAFAFA) : const Color(0xFF09090B);
  final textMain = dark ? const Color(0xFFFAFAFA) : const Color(0xFF09090B);
  final textMuted = dark ? const Color(0xFFA1A1AA) : const Color(0xFF71717A);

  final scheme = ColorScheme(
    brightness: dark ? Brightness.dark : Brightness.light,
    primary: primary,
    onPrimary: onPrimary,
    primaryContainer: primaryContainer,
    onPrimaryContainer: onPrimaryContainer,
    secondary: dark ? const Color(0xFFA1A1AA) : const Color(0xFF52525B),
    onSecondary: onPrimary,
    secondaryContainer: surfaceHigh,
    onSecondaryContainer: textMain,
    tertiary: const Color(0xFF2563EB),
    onTertiary: Colors.white,
    surface: surface,
    onSurface: textMain,
    onSurfaceVariant: textMuted,
    surfaceContainerHighest: surfaceHigh,
    outline: dark ? const Color(0xFF3F3F46) : const Color(0xFFD4D4D8),
    outlineVariant: border,
    error: const Color(0xFFE11D48),
    onError: Colors.white,
  );

  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: 'SmileySans',
    fontFamilyFallback: _kFontFallback,
  );

  final cleanShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(8),
  );

  return base.copyWith(
    scaffoldBackgroundColor: bg,
    cardTheme: CardThemeData(
      elevation: 0,
      color: surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: border, width: 1),
      ),
      margin: EdgeInsets.zero,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: cleanShape),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: cleanShape,
        side: BorderSide(color: border),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(cleanShape),
        side: WidgetStatePropertyAll(BorderSide(color: border)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: surfaceHigh,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: primary, width: 1.5),
      ),
    ),
    dividerTheme: DividerThemeData(color: border, thickness: 1),
    navigationBarTheme: NavigationBarThemeData(
      height: 60,
      backgroundColor: surface,
      indicatorColor: primaryContainer,
      indicatorShape: cleanShape,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: surface,
      indicatorColor: primaryContainer,
      indicatorShape: cleanShape,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      titleSpacing: 16,
    ),
  );
}

ShadColorScheme _buildCyberShadColorScheme() {
  return const ShadColorScheme(
    background: Color(0xFF0B0D0C),
    foreground: Color(0xFFF1F5EE),
    card: Color(0xFF121513),
    cardForeground: Color(0xFFF1F5EE),
    popover: Color(0xFF121513),
    popoverForeground: Color(0xFFF1F5EE),
    primary: Color(0xFFD4FF3E),
    primaryForeground: Color(0xFF0B0D0C),
    secondary: Color(0xFF1A1F1B),
    secondaryForeground: Color(0xFFD4FF3E),
    muted: Color(0xFF1A1F1B),
    mutedForeground: Color(0xFF8B9789),
    accent: Color(0xFF232B14),
    accentForeground: Color(0xFFD4FF3E),
    destructive: Color(0xFFFF4D6D),
    destructiveForeground: Colors.white,
    border: Color(0xFF2D362B),
    input: Color(0xFF2D362B),
    ring: Color(0xFFD4FF3E),
    selection: Color(0xFF3A4A1C),
  );
}

ShadThemeData buildShadTheme(SeedTheme seed, bool dark) {
  final isCyber = seed == SeedTheme.cyber;
  final effectiveDark = isCyber ? true : dark;
  final colorScheme = switch (seed) {
    SeedTheme.cyber => _buildCyberShadColorScheme(),
    SeedTheme.shadcn => effectiveDark
        ? const ShadZincColorScheme.dark(
            background: Color(0xFF09090B),
            card: Color(0xFF111113),
          )
        : const ShadZincColorScheme.light(
            background: Color(0xFFFAFAFA),
            card: Color(0xFFFFFFFF),
          ),
    SeedTheme.blue => effectiveDark
        ? const ShadBlueColorScheme.dark()
        : const ShadBlueColorScheme.light(),
    SeedTheme.teal => effectiveDark
        ? const ShadGreenColorScheme.dark()
        : const ShadGreenColorScheme.light(),
    SeedTheme.amber => effectiveDark
        ? const ShadOrangeColorScheme.dark()
        : const ShadOrangeColorScheme.light(),
    SeedTheme.violet => effectiveDark
        ? const ShadVioletColorScheme.dark()
        : const ShadVioletColorScheme.light(),
  };

  return ShadThemeData(
    brightness: effectiveDark ? Brightness.dark : Brightness.light,
    colorScheme: colorScheme,
    radius: BorderRadius.circular(isCyber ? 4 : 10),
    textTheme: ShadTextTheme(family: 'SmileySans'),
  );
}

ThemeData buildAppTheme(SeedTheme seed, bool dark) {
  if (seed == SeedTheme.cyber) {
    return _buildCyberDarkTheme();
  }
  if (seed == SeedTheme.shadcn) {
    return _buildShadcnTheme(dark);
  }

  final scheme = ColorScheme.fromSeed(
    seedColor: seedToColor(seed),
    brightness: dark ? Brightness.dark : Brightness.light,
  );

  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: 'SmileySans',
    fontFamilyFallback: _kFontFallback,
  );

  return base.copyWith(
    scaffoldBackgroundColor:
        dark ? const Color(0xFF101318) : const Color(0xFFF3F5F9),
    cardTheme: CardThemeData(
      elevation: 0,
      color: dark ? const Color(0xFF191D24) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: dark ? 0.25 : 0.35),
        ),
      ),
      margin: EdgeInsets.zero,
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.65),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(999),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(999),
        borderSide: BorderSide(color: scheme.primary, width: 1.5),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 64,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      backgroundColor: dark ? const Color(0xFF161A20) : Colors.white,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? const Color(0xFF101318) : const Color(0xFFF3F5F9),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      titleSpacing: 16,
    ),
  );
}

const TextStyle kMonoStyle = TextStyle(
  fontFamily: 'JetBrainsMono',
  fontFamilyFallback: [
    'SmileySans',
    'Microsoft YaHei UI',
    'Noto Sans CJK SC',
    'monospace',
  ],
  fontFeatures: [FontFeature.tabularFigures()],
);

const TextStyle kDisplayNumStyle = TextStyle(
  fontFamily: 'Teko',
  fontWeight: FontWeight.w600,
  fontFamilyFallback: [
    'JetBrainsMono',
    'SmileySans',
    'Microsoft YaHei UI',
    'Noto Sans CJK SC',
    'monospace',
  ],
  fontFeatures: [FontFeature.tabularFigures()],
);

void showAppToast(BuildContext context, String msg, {bool isError = false}) {
  final toaster = ShadToaster.maybeOf(context);
  if (toaster != null) {
    toaster.show(
      isError
          ? ShadToast.destructive(
              title: const Text('操作提示'),
              description: Text(msg),
              duration: const Duration(milliseconds: 2600),
            )
          : ShadToast(
              description: Text(msg),
              duration: const Duration(milliseconds: 2200),
            ),
    );
    return;
  }

  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        msg,
        style: TextStyle(
          color: isError ? Colors.white : null,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
      ),
      backgroundColor: isError ? const Color(0xFFE11D48) : null,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      duration: const Duration(milliseconds: 2400),
    ),
  );
}
