import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

import 'package:llc_power_app/main.dart';
import 'package:llc_power_app/providers/app_providers.dart';
import 'package:llc_power_app/widgets/live_sparkline.dart';

void main() {
  Future<void> pumpDesktop(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          autoInitProvider.overrideWithValue(false),
        ],
        child: const LlcPowerApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Desktop 1360x840 dashboard renders cleanly with waveform, logs, and aux tabs',
      (tester) async {
    await pumpDesktop(tester, const Size(1360, 840));

    expect(find.text('实测输出电压'), findsOneWidget);
    expect(find.text('实测输出电流'), findsOneWidget);
    expect(find.text('实时输出功率'), findsOneWidget);
    expect(find.text('电源运行状态'), findsOneWidget);
    expect(find.text('主输出控制'), findsOneWidget);
    expect(find.text('未连接'), findsWidgets);
    expect(find.text('波形+日志'), findsOneWidget);
    expect(find.text('实时波形'), findsOneWidget);
    expect(find.text('通信日志'), findsOneWidget);
    expect(find.byType(InlineLiveTrendStrip), findsOneWidget);
    expect(find.textContaining('导出CSV'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Switch lower workspace tabs.
    await tester.tap(find.text('实时波形'));
    await tester.pumpAndSettle();
    expect(find.text('VOUT 波形'), findsOneWidget);
    expect(find.text('IOUT 波形'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('通信日志'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('波形+日志'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Switch right aux tabs inside scrollable panel.
    await tester.tap(find.text('底层 DAC'));
    await tester.pumpAndSettle();
    expect(find.text('DAC_CV'), findsOneWidget);
    expect(find.text('DAC_CC'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('通信/MTU'));
    await tester.pumpAndSettle();
    expect(find.text('BLE MTU 管理'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Desktop 1024x720 auto-collapses sidebar and avoids overflows',
      (tester) async {
    await pumpDesktop(tester, const Size(1024, 720));

    // Sidebar auto-collapses below 1180px so NavigationSidebar is compact.
    final sidebar = tester.widget<NavigationSidebar>(
      find.byType(NavigationSidebar),
    );
    expect(sidebar.expanded, isFalse);
    expect(find.text('实测输出电压'), findsOneWidget);
    expect(find.text('主输出控制'), findsOneWidget);
    expect(find.text('波形+日志'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Switch tabs at narrow desktop breakpoint too.
    await tester.tap(find.text('实时波形'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('通信日志'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('底层 DAC'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('通信/MTU'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
