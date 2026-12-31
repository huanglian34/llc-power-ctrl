import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart';

import 'providers/app_providers.dart';
import 'screens/home_screen.dart';
import 'theme/app_theme.dart';
import 'ui/app_localizations.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const ProviderScope(
      child: LlcPowerApp(),
    ),
  );
}

class LlcPowerApp extends ConsumerWidget {
  const LlcPowerApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (seedTheme, darkMode, colorStyle, pureBlack, glassMode) = ref.watch(
      settingsProvider.select(
        (s) => (
          s.seedTheme,
          s.darkMode,
          s.colorStyle,
          s.pureBlack,
          s.glassMode,
        ),
      ),
    );
    final effectiveDark = seedTheme == SeedTheme.cyber ? true : darkMode;
    return PrismApp(
      title: 'LLC 数控电源控制台',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      localizationsDelegates: appLocalizationsDelegates,
      theme: buildAppTheme(
        seedTheme,
        false,
        colorStyle: colorStyle,
        pureBlack: pureBlack,
      ),
      darkTheme: buildAppTheme(
        seedTheme,
        true,
        colorStyle: colorStyle,
        pureBlack: pureBlack,
      ),
      themeMode: effectiveDark ? ThemeMode.dark : ThemeMode.light,
      liquidGlass: toLiquidGlassQuality(glassMode),
      stackedBanners: true,
      bannerTopInset: 10,
      builder: (context, child) {
        final size = MediaQuery.sizeOf(context);
        return ViewScope(
          size: size,
          isMobile: size.width < 1024,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const HomeScreen(),
    );
  }
}
