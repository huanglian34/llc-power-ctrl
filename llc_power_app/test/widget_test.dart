import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:llc_power_app/main.dart';
import 'package:llc_power_app/services/power_controller.dart';

void main() {
  testWidgets('LlcPowerApp renders navigation bar with 3 tabs', (tester) async {
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => PowerController(autoInit: false),
        child: const LlcPowerApp(),
      ),
    );
    await tester.pump();

    expect(find.text('连接 BLE 设备'), findsOneWidget);
    expect(find.text('监控台'), findsOneWidget);
    expect(find.text('校准'), findsOneWidget);
    expect(find.text('调试'), findsOneWidget);
  });
}
