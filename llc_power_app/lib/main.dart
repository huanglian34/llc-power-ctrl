import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import 'providers/app_providers.dart';
import 'screens/home_screen.dart';
import 'theme/app_theme.dart';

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
    final (seedTheme, darkMode) = ref.watch(
      settingsProvider.select((s) => (s.seedTheme, s.darkMode)),
    );
    return ShadApp(
      title: 'LLC 数控电源控制台',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      theme: buildShadTheme(seedTheme, false),
      darkTheme: buildShadTheme(seedTheme, true),
      themeMode: darkMode ? ThemeMode.dark : ThemeMode.light,
      materialThemeBuilder: (context, _) => buildAppTheme(seedTheme, darkMode),
      home: const HomeScreen(),
    );
  }
}
