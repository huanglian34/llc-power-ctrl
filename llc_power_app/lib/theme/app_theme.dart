import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../models/power_models.dart';

class SeedOption {
  final SeedTheme seed;
  final Color color;
  final String title;

  const SeedOption(this.seed, this.color, this.title);
}

const List<SeedOption> kSeedOptions = [
  SeedOption(SeedTheme.shadcn, Color(0xFF007AFF), '棱镜蓝'),
  SeedOption(SeedTheme.cyber, Color(0xFFD4FF3E), '机能黑'),
  SeedOption(SeedTheme.blue, Color(0xFF1A73E8), '科技蓝'),
  SeedOption(SeedTheme.teal, Color(0xFF00897B), '仪器绿'),
  SeedOption(SeedTheme.amber, Color(0xFFEA580C), '暖陶橙'),
  SeedOption(SeedTheme.violet, Color(0xFF7C4DFF), '紫罗兰'),
];

Color seedToColor(SeedTheme seed) {
  return kSeedOptions
      .firstWhere((e) => e.seed == seed, orElse: () => kSeedOptions.first)
      .color;
}

ColorStyle toPrismColorStyle(AppColorStyle style) => switch (style) {
      AppColorStyle.vivid => ColorStyle.vivid,
      AppColorStyle.tinted => ColorStyle.tinted,
      AppColorStyle.soft => ColorStyle.soft,
      AppColorStyle.monochrome => ColorStyle.monochrome,
    };

LiquidGlassQuality? toLiquidGlassQuality(AppGlassMode mode) => switch (mode) {
      AppGlassMode.none => null,
      AppGlassMode.standard => LiquidGlassQuality.standard,
      AppGlassMode.ultra => LiquidGlassQuality.ultra,
    };

const List<String> kFontFallback = [
  'SmileySans',
  'Microsoft YaHei UI',
  'Microsoft YaHei',
  'PingFang SC',
  'Noto Sans CJK SC',
  'Segoe UI',
];

ThemeData buildAppTheme(
  SeedTheme seed,
  bool dark, {
  AppColorStyle colorStyle = AppColorStyle.vivid,
  bool pureBlack = false,
}) {
  final isCyber = seed == SeedTheme.cyber;
  final effectiveDark = isCyber ? true : dark;
  final brightness = effectiveDark ? Brightness.dark : Brightness.light;
  final prismStyle = toPrismColorStyle(colorStyle);

  ColorScheme scheme;
  if (isCyber) {
    final base = ColorScheme.fromSeed(
      seedColor: const Color(0xFFB4E600),
      brightness: Brightness.dark,
      style: ColorStyle.tinted,
    );
    scheme = base.copyWith(
      primary: const Color(0xFFD4FF3E),
      onPrimary: const Color(0xFF0B0D0C),
      primaryContainer: const Color(0xFF232B14),
      onPrimaryContainer: const Color(0xFFD4FF3E),
      surface: const Color(0xFF0B0D0C),
      surfaceContainerLowest: const Color(0xFF090B0A),
      surfaceContainerLow: const Color(0xFF0E120F),
      surfaceContainer: const Color(0xFF141815),
      surfaceContainerHigh: const Color(0xFF1B201C),
      surfaceContainerHighest: const Color(0xFF222923),
      surfaceBright: const Color(0xFF2A322B),
      onSurface: const Color(0xFFF1F5EE),
      onSurfaceVariant: const Color(0xFF8F9C8D),
      outline: const Color(0xFF3E4A3B),
      outlineVariant: const Color(0xFF2B3429),
    );
  } else {
    scheme = ColorScheme.fromSeed(
      seedColor: seedToColor(seed),
      brightness: brightness,
      style: prismStyle,
    );
  }

  if (pureBlack && effectiveDark) {
    scheme = scheme.toPureBlack(true);
  }

  return ThemeData(
    colorScheme: scheme,
    brightness: brightness,
    fontFamily: 'SmileySans',
    fontFamilyFallback: kFontFallback,
  );
}

/// Semantic engineering accents aligned with both light and dark Prism schemes.
abstract final class AppAccents {
  static Color voltage(bool dark) =>
      dark ? const Color(0xFF34D399) : const Color(0xFF059669);

  static Color current(bool dark) =>
      dark ? const Color(0xFF60A5FA) : const Color(0xFF007AFF);

  static Color power(bool dark) =>
      dark ? const Color(0xFFFBBF24) : const Color(0xFFD97706);

  static Color success(bool dark) =>
      dark ? const Color(0xFF34C759) : const Color(0xFF059669);

  static Color warning(bool dark) =>
      dark ? const Color(0xFFFFB020) : const Color(0xFFD97706);

  static Color danger(bool dark) =>
      dark ? const Color(0xFFFF4D6D) : const Color(0xFFE11D48);

  static Color info(bool dark) =>
      dark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB);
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

/// Shows a floating Liquid-Glass notification banner via `prism_ui`'s `BannerHost`.
void showAppToast(BuildContext context, String msg, {bool isError = false}) {
  BannerHost.maybeOf(context)?.show(
    msg,
    level: isError ? BannerLevel.error : BannerLevel.info,
  );
}
