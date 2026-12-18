import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'screens/home_screen.dart';
import 'services/power_controller.dart';
import 'theme/app_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    ChangeNotifierProvider(
      create: (_) => PowerController(),
      child: const LlcPowerApp(),
    ),
  );
}

class LlcPowerApp extends StatelessWidget {
  const LlcPowerApp({super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<PowerController>();
    return MaterialApp(
      title: 'LLC 数控电源控制台',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      theme: buildAppTheme(ctrl.seedTheme, false),
      darkTheme: buildAppTheme(ctrl.seedTheme, true),
      themeMode: ctrl.darkMode ? ThemeMode.dark : ThemeMode.light,
      home: const HomeScreen(),
    );
  }
}
