import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:llc_power_app/providers/app_providers.dart';
import 'package:llc_power_app/screens/settings_screen.dart';
import 'package:llc_power_app/theme/app_theme.dart';

void main() {
  testWidgets('SettingsScreen renders grouped sections and updates settings',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = ProviderContainer(
      overrides: [autoInitProvider.overrideWithValue(false)],
    );
    addTearDown(container.dispose);

    var checkUpdateCalled = 0;
    var systemInfoCalled = 0;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: ShadApp(
          theme: buildShadTheme(SeedTheme.shadcn, false),
          darkTheme: buildShadTheme(SeedTheme.shadcn, true),
          materialThemeBuilder: (_, _) => buildAppTheme(SeedTheme.shadcn, false),
          home: SettingsScreen(
            onCheckUpdate: (_) async => checkUpdateCalled++,
            onShowSystemInfo: (_) async => systemInfoCalled++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('设置'), findsOneWidget);
    expect(find.text('外观与主题'), findsOneWidget);
    expect(find.text('显示与采集'), findsOneWidget);
    expect(find.text('快速设定管理'), findsOneWidget);

    // Switch filter mode
    await tester.tap(find.text('原始'));
    await tester.pump();
    expect(
      container.read(settingsProvider).displayFilterMode,
      DisplayFilterMode.off,
    );

    // Switch theme preset
    await tester.tap(find.text('科技蓝'));
    await tester.pump();
    expect(container.read(settingsProvider).seedTheme, SeedTheme.blue);

    // Toggle dark mode
    await tester.tap(find.text('深色模式'));
    await tester.pump();
    expect(container.read(settingsProvider).darkMode, isTrue);

    // Open voltage preset editor from Settings
    await tester.ensureVisible(find.text('电压快速设定（5 组）'));
    await tester.tap(find.text('电压快速设定（5 组）'));
    await tester.pumpAndSettle();
    expect(find.text('自定义快速设定电压'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    // Scroll to bottom sections and verify callbacks
    await tester.scrollUntilVisible(
      find.text('软件与设备信息'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('安全与防护'), findsOneWidget);
    expect(find.text('软件与关于'), findsOneWidget);

    await tester.tap(find.text('检查'));
    await tester.pump();
    expect(checkUpdateCalled, 1);

    await tester.tap(find.text('软件与设备信息'));
    await tester.pump();
    expect(systemInfoCalled, 1);

    // Open update source dialog and configure custom mirror
    await tester.tap(find.text('更新源'));
    await tester.pumpAndSettle();
    expect(find.text('更新源设置'), findsOneWidget);
    await tester.tap(find.text('自定义镜像前缀'));
    await tester.pump();
    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(find.text('选择自定义镜像时请先填写镜像前缀地址'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'edgeone.gh-proxy.com');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(
      container.read(settingsProvider).updateSourceMode,
      UpdateSourceMode.customMirror,
    );
    expect(
      container.read(settingsProvider).customUpdateMirror,
      'https://edgeone.gh-proxy.com/',
    );
  });
}
