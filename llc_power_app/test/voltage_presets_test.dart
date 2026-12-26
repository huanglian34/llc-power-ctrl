import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:llc_power_app/core/protocol.dart';
import 'package:llc_power_app/providers/app_providers.dart';
import 'package:llc_power_app/theme/app_theme.dart';
import 'package:llc_power_app/widgets/voltage_presets_dialog.dart';

void main() {
  test('formatPresetVoltage and formatPresetCurrent trim trailing zeros cleanly',
      () {
    expect(formatPresetVoltage(48.0), '48V');
    expect(formatPresetVoltage(54.5), '54.5V');
    expect(formatPresetVoltage(48.25), '48.25V');
    expect(formatPresetVoltage(60.004), '60V');
    expect(formatPresetCurrent(5.0), '5A');
    expect(formatPresetCurrent(2.5), '2.5A');
    expect(formatPresetCurrent(0.75), '0.75A');
  });

  test('SettingsRepository saves, reloads, and sanitizes 5 V/I presets',
      () async {
    SharedPreferences.setMockInitialValues({});
    final repo = SettingsRepository();

    final initial = await repo.load();
    expect(initial.voltagePresets, kDefaultVoltagePresets);
    expect(initial.voltagePresets.length, 5);
    expect(initial.currentPresets, kDefaultCurrentPresets);
    expect(initial.currentPresets.length, 5);

    await repo.saveVoltagePresets([40.0, 46.5, 52.25, 58.0, 75.0]);
    await repo.saveCurrentPresets([1.0, 3.5, 6.25, 12.0, 22.0]);
    final loaded = await repo.load();
    expect(loaded.voltagePresets, [40.0, 46.5, 52.25, 58.0, 75.0]);
    expect(loaded.currentPresets, [1.0, 3.5, 6.25, 12.0, 22.0]);

    // Corrupt / short / negative entries fall back to defaults per slot.
    final normalizedV =
        SettingsRepository.normalizeVoltagePresets([45.126, -1, 'bad']);
    expect(normalizedV.length, 5);
    expect(normalizedV[0], 45.13);
    expect(normalizedV[1], kDefaultVoltagePresets[1]);
    expect(normalizedV[2], kDefaultVoltagePresets[2]);
    expect(normalizedV[3], kDefaultVoltagePresets[3]);
    expect(normalizedV[4], kDefaultVoltagePresets[4]);

    final normalizedI =
        SettingsRepository.normalizeCurrentPresets([0.555, 0, null]);
    expect(normalizedI.length, 5);
    expect(normalizedI[0], 0.56);
    expect(normalizedI[1], kDefaultCurrentPresets[1]);
    expect(normalizedI[2], kDefaultCurrentPresets[2]);
  });

  testWidgets('VoltagePresetsDialog validates, fills current, and saves on mobile',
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
    container.read(controlDraftProvider.notifier).setTargetV(53.5);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: ShadApp(
          theme: buildShadTheme(SeedTheme.shadcn, false),
          materialThemeBuilder: (_, _) => buildAppTheme(SeedTheme.shadcn, false),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => showVoltagePresetsDialog(context),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final dialogCard = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(Material),
    );
    final rect = tester.getRect(dialogCard.first);
    expect(rect.left, greaterThanOrEqualTo(18));
    expect(rect.right, lessThanOrEqualTo(372));
    expect(find.text('自定义快速设定电压'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(5));

    // Reject out-of-range input.
    await tester.enterText(find.byType(TextField).at(0), '99');
    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(find.textContaining('第 1 组电压需在'), findsOneWidget);

    // Fill slot 1 from current target voltage (53.5V) and set slot 2 to 66.25V.
    await tester.tap(find.text('当前').first);
    await tester.pump();
    await tester.enterText(find.byType(TextField).at(1), '66.25');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final saved = container.read(settingsProvider).voltagePresets;
    expect(saved[0], 53.5);
    expect(saved[1], 66.25);
    expect(saved.length, 5);
  });

  testWidgets('CurrentPresetsDialog validates, fills current, and saves on mobile',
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
    container.read(controlDraftProvider.notifier).setTargetI(7.5);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: ShadApp(
          theme: buildShadTheme(SeedTheme.shadcn, false),
          materialThemeBuilder: (_, _) => buildAppTheme(SeedTheme.shadcn, false),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => showCurrentPresetsDialog(context),
                  child: const Text('open_i'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open_i'));
    await tester.pumpAndSettle();

    expect(find.text('自定义快速设定电流'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(5));

    // Reject out-of-range input (< 0.2A or > 25A).
    await tester.enterText(find.byType(TextField).at(0), '0.1');
    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(find.textContaining('第 1 组电流需在'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(0), '30');
    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(find.textContaining('第 1 组电流需在'), findsOneWidget);

    // Fill slot 1 from current target current (7.5A) and set slot 2 to 12.25A.
    await tester.tap(find.text('当前').first);
    await tester.pump();
    await tester.enterText(find.byType(TextField).at(1), '12.25');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final saved = container.read(settingsProvider).currentPresets;
    expect(saved[0], 7.5);
    expect(saved[1], 12.25);
    expect(saved.length, 5);
  });
}
