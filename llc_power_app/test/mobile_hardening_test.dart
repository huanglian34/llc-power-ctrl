import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:llc_power_app/main.dart';
import 'package:llc_power_app/providers/app_providers.dart';
import 'package:llc_power_app/screens/calib_tab.dart';
import 'package:llc_power_app/screens/debug_tab.dart';
import 'package:llc_power_app/screens/settings_screen.dart';
import 'package:llc_power_app/theme/app_theme.dart';
import 'package:llc_power_app/ui/app_localizations.dart';
import 'package:llc_power_app/widgets/prism_components.dart';
import 'package:llc_power_app/widgets/thermal_fan_strip.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SeededTelemetryNotifier extends TelemetryNotifier {
  final TelemetryState _initial;
  _SeededTelemetryNotifier(this._initial);

  @override
  TelemetryState build() => _initial;
}

Widget _mobileHarness(Widget child, {double textScale = 1.0}) {
  final theme = buildAppTheme(SeedTheme.shadcn, false);
  return ProviderScope(
    overrides: [autoInitProvider.overrideWithValue(false)],
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: Localizations(
        locale: const Locale('zh', 'CN'),
        delegates: appLocalizationsDelegates,
        child: Theme(
          data: theme,
          child: MediaQuery(
            data: MediaQueryData(
              size: const Size(360, 780),
              textScaler: TextScaler.linear(textScale),
            ),
            child: Overlay(
              initialEntries: [
                OverlayEntry(
                  builder: (_) => ViewScope(
                    size: const Size(360, 780),
                    isMobile: true,
                    child: Surface(
                      color: SurfaceLevel.page.colorOf(theme.colorScheme),
                      child: child,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  test('UpdateRepository.pickAssetForPlatform matches Android ABIs accurately', () {
    const arm64 = ReleaseAsset(
      name: 'llc_power_app-v1.0.3-arm64-v8a.apk',
      downloadUrl: 'https://example.com/arm64.apk',
      sizeBytes: 10,
    );
    const arm32 = ReleaseAsset(
      name: 'llc_power_app-v1.0.3-armeabi-v7a.apk',
      downloadUrl: 'https://example.com/arm32.apk',
      sizeBytes: 10,
    );
    const universal = ReleaseAsset(
      name: 'llc_power_app-v1.0.3.apk',
      downloadUrl: 'https://example.com/universal.apk',
      sizeBytes: 10,
    );

    expect(
      UpdateRepository.pickAssetForPlatform(
        const [arm32, arm64, universal],
        isAndroid: true,
        isWindows: false,
        androidAbis: const ['arm64-v8a', 'armeabi-v7a'],
      )?.name,
      arm64.name,
    );
    expect(
      UpdateRepository.pickAssetForPlatform(
        const [arm32, arm64, universal],
        isAndroid: true,
        isWindows: false,
        androidAbis: const ['armeabi-v7a'],
      )?.name,
      arm32.name,
    );
    expect(
      UpdateRepository.pickAssetForPlatform(
        const [arm64, universal],
        isAndroid: true,
        isWindows: false,
        androidAbis: const ['armeabi-v7a'],
      )?.name,
      universal.name,
    );
    expect(
      UpdateRepository.pickAssetForPlatform(
        const [arm64],
        isAndroid: true,
        isWindows: false,
        androidAbis: const ['armeabi-v7a'],
      ),
      isNull,
    );
  });

  test('SettingsRepository persists last BLE address and waveform preferences', () async {
    SharedPreferences.setMockInitialValues({});
    final repo = SettingsRepository();

    await repo.saveLastBleAddress('AA:BB:CC:DD:EE:FF');
    await repo.saveTrendPreferences(
      scaleMode: 'overview',
      window: 'all',
      tall: true,
    );

    final loaded = await repo.load();
    expect(loaded.lastBleAddress, 'AA:BB:CC:DD:EE:FF');
    expect(loaded.trendScaleMode, 'overview');
    expect(loaded.trendWindow, 'all');
    expect(loaded.trendTall, isTrue);
  });

  testWidgets('Offline state shows 离线 · 冻结 badge and keyboard hides dock & strip',
      (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    tester.view.viewInsets = FakeViewPadding.zero;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          autoInitProvider.overrideWithValue(false),
          telemetryProvider.overrideWith(
            () => _SeededTelemetryNotifier(
              const TelemetryState(
                raw: TelemetryData(
                  vout: 60.02,
                  iout: 0.21,
                  power: 12.6,
                  ta: 26.5,
                  tb: 26.0,
                  fan: 0,
                  stateCode: 2,
                  state: 'RUNNING',
                ),
                display: TelemetryData(
                  vout: 60.02,
                  iout: 0.21,
                  power: 12.6,
                  ta: 26.5,
                  tb: 26.0,
                  fan: 0,
                  stateCode: 2,
                  state: 'RUNNING',
                ),
              ),
            ),
          ),
        ],
        child: const LlcPowerApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('离线'), findsOneWidget);
    expect(find.byType(ThermalFanStrip), findsOneWidget);
    expect(find.text('校准'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Simulate Android soft keyboard opening.
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(find.byType(ThermalFanStrip), findsNothing);
    expect(find.byType(NavigationDock), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Mobile top bar clears Android status bar without leaving a large gap', (tester) async {
    tester.view.physicalSize = const Size(364, 800);
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(top: 43, bottom: 24);
    tester.view.viewPadding = const FakeViewPadding(top: 43, bottom: 24);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [autoInitProvider.overrideWithValue(false)],
        child: const LlcPowerApp(),
      ),
    );
    await tester.pumpAndSettle();

    final logoRect = tester.getRect(find.byType(AppLogoBadge).first);
    final headerCardRect = tester.getRect(find.byType(PrismCard).first);
    // Logo must stay strictly below the 43dp status bar.
    expect(logoRect.top, greaterThanOrEqualTo(43.0));
    // Gap between logo bottom and the status card top must stay compact (~17dp, not ~70dp).
    expect(headerCardRect.top - logoRect.bottom, lessThanOrEqualTo(24.0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('System back on secondary mobile tab returns to 监控台', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [autoInitProvider.overrideWithValue(false)],
        child: const LlcPowerApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('校准'));
    await tester.pumpAndSettle();
    expect(find.text('多点校准'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('快捷控压'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CalibTab fits 360px width at 1.2x text scale', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_mobileHarness(const CalibTab(), textScale: 1.2));
    await tester.pumpAndSettle();
  });

  testWidgets('DebugTab fits 360px width at 1.2x text scale', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_mobileHarness(const DebugTab(), textScale: 1.2));
    await tester.pumpAndSettle();
  });

  testWidgets('SettingsScreen fits 360px width at 1.2x text scale', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      _mobileHarness(
        SettingsScreen(
          onCheckUpdate: (_) async {},
          onShowSystemInfo: (_) async {},
        ),
        textScale: 1.2,
      ),
    );
    await tester.pumpAndSettle();
  });
}
