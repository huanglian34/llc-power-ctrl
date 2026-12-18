import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:llc_power_app/main.dart';
import 'package:llc_power_app/providers/app_providers.dart';

void main() {
  testWidgets('LlcPowerApp renders navigation bar with 3 tabs', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          autoInitProvider.overrideWithValue(false),
        ],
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
