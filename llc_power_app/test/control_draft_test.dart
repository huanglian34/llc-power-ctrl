import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:llc_power_app/main.dart';
import 'package:llc_power_app/providers/app_providers.dart';

class _RecordingPowerSession extends PowerSession {
  final List<(double?, double?)> sentVi = [];
  final List<bool> sentPower = [];

  @override
  Future<void> setVi({double? vout, double? iout}) async {
    sentVi.add((vout, iout));
    onViTargetApplied?.call(vout, iout);
  }

  @override
  Future<void> setPower(bool on) async {
    sentPower.add(on);
  }
}

class _SeededTelemetryNotifier extends TelemetryNotifier {
  final TelemetryState _initial;

  _SeededTelemetryNotifier(this._initial);

  @override
  TelemetryState build() => _initial;
}

void main() {
  test('ControlDraftNotifier persists and syncs applied V/I targets', () {
    final container = ProviderContainer(
      overrides: [autoInitProvider.overrideWithValue(false)],
    );
    addTearDown(container.dispose);

    expect(container.read(controlDraftProvider).targetV, 48.0);
    expect(container.read(controlDraftProvider).targetI, 5.0);

    final notifier = container.read(controlDraftProvider.notifier);
    notifier.setTargetV(55.5);
    notifier.setTargetI(8.5);
    notifier.setFanDuty(75);
    notifier.toggleViAutoSend();

    var st = container.read(controlDraftProvider);
    expect(st.targetV, 55.5);
    expect(st.targetI, 8.5);
    expect(st.fanDuty, 75);
    expect(st.viAutoSend, isTrue);

    notifier.markViApplied(vout: 62.0);
    st = container.read(controlDraftProvider);
    expect(st.targetV, 62.0);
    expect(st.lastSentV, 62.0);
    expect(st.targetI, 8.5);
    expect(st.lastSentI, isNull);
  });

  testWidgets(
      'Dashboard voltage/current drafts survive tab switch and mobile/desktop resize',
      (tester) async {
    final container = ProviderContainer(
      overrides: [autoInitProvider.overrideWithValue(false)],
    );
    addTearDown(container.dispose);

    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const LlcPowerApp(),
      ),
    );
    await tester.pumpAndSettle();

    // Update target voltage & current via provider (also triggers text sync).
    final notifier = container.read(controlDraftProvider.notifier);
    notifier.setTargetV(60.25);
    notifier.setTargetI(12.50);
    notifier.setFanDuty(80);
    await tester.pump();

    expect(find.text('60.25'), findsOneWidget);
    expect(find.text('12.50'), findsOneWidget);

    // Switch main tab: 监控台 -> 校准 -> 调试 -> 监控台
    await tester.tap(find.text('校准'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('调试'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('监控台'));
    await tester.pumpAndSettle();

    expect(find.text('60.25'), findsOneWidget);
    expect(find.text('12.50'), findsOneWidget);
    expect(find.text('80%'), findsOneWidget);

    // Switch across 860px / 1024px breakpoint (mobile -> desktop -> mobile)
    tester.view.physicalSize = const Size(1440, 960);
    await tester.pumpAndSettle();

    expect(find.text('60.25'), findsOneWidget);
    expect(find.text('12.50'), findsOneWidget);
    expect(container.read(controlDraftProvider).fanDuty, 80);

    // Simulate external confirmed setVi ACK (e.g., from VoutLutCalibPanel)
    notifier.markViApplied(vout: 72.0);
    await tester.pump();
    expect(find.text('72.00'), findsOneWidget);

    // Back to mobile
    tester.view.physicalSize = const Size(800, 900);
    await tester.pumpAndSettle();
    expect(find.text('72.00'), findsOneWidget);
    expect(find.text('12.50'), findsOneWidget);
  });

  testWidgets(
      'Quick presets adjust values only and 下发 requires confirmation dialog',
      (tester) async {
    final session = _RecordingPowerSession();
    final container = ProviderContainer(
      overrides: [
        autoInitProvider.overrideWithValue(false),
        powerSessionProvider.overrideWithValue(session),
      ],
    );
    addTearDown(container.dispose);

    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const LlcPowerApp(),
      ),
    );
    await tester.pumpAndSettle();

    // Tap voltage & current presets -> must NOT send yet
    await tester.tap(find.text('60V'));
    await tester.pump();
    expect(container.read(controlDraftProvider).targetV, 60.0);
    expect(find.text('60.00'), findsOneWidget);
    expect(session.sentVi, isEmpty);

    await tester.tap(find.text('10A'));
    await tester.pump();
    expect(container.read(controlDraftProvider).targetI, 10.0);
    expect(find.text('10.00'), findsOneWidget);
    expect(session.sentVi, isEmpty);

    // Tap first 下发 (voltage) -> shows confirmation dialog, cancel sends nothing
    final sendButtons = find.text('下发');
    await tester.tap(sendButtons.first);
    await tester.pumpAndSettle();
    expect(find.text('确认下发目标电压？'), findsOneWidget);
    expect(find.text('60.00 V'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(session.sentVi, isEmpty);

    // Tap 下发 again -> confirm actually calls setVi
    await tester.tap(sendButtons.first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认下发'));
    await tester.pumpAndSettle();
    expect(session.sentVi, [(60.0, null)]);

    // Current 下发 -> confirms and sends iout only
    await tester.tap(sendButtons.at(1));
    await tester.pumpAndSettle();
    expect(find.text('确认下发限流电流？'), findsOneWidget);
    expect(find.text('10.00 A'), findsOneWidget);
    await tester.tap(find.text('确认下发'));
    await tester.pumpAndSettle();
    expect(session.sentVi, [(60.0, null), (null, 10.0)]);
  });

  testWidgets('Master ON and OFF both require confirmation dialog',
      (tester) async {
    final session = _RecordingPowerSession();
    final container = ProviderContainer(
      overrides: [
        autoInitProvider.overrideWithValue(false),
        powerSessionProvider.overrideWithValue(session),
        telemetryProvider.overrideWith(
          () => _SeededTelemetryNotifier(
            const TelemetryState(
              raw: TelemetryData(vout: 48.0, iout: 2.0, power: 96.0, stateCode: 0, state: 'STANDBY'),
              display: TelemetryData(vout: 48.0, iout: 2.0, power: 96.0, stateCode: 0, state: 'STANDBY'),
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const LlcPowerApp(),
      ),
    );
    await tester.pumpAndSettle();

    // ON flow: cancel sends nothing, confirm sends true
    await tester.tap(find.text('开启 ON'));
    await tester.pumpAndSettle();
    expect(find.text('确认开启高压输出？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(session.sentPower, isEmpty);

    await tester.tap(find.text('开启 ON'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认开启 ON'));
    await tester.pumpAndSettle();
    expect(session.sentPower, [true]);

    // Switch telemetry to RUNNING to show 关闭 OFF button
    final runContainer = ProviderContainer(
      overrides: [
        autoInitProvider.overrideWithValue(false),
        powerSessionProvider.overrideWithValue(session),
        telemetryProvider.overrideWith(
          () => _SeededTelemetryNotifier(
            const TelemetryState(
              raw: TelemetryData(vout: 48.0, iout: 2.0, power: 96.0, stateCode: 2, state: 'RUNNING'),
              display: TelemetryData(vout: 48.0, iout: 2.0, power: 96.0, stateCode: 2, state: 'RUNNING'),
            ),
          ),
        ),
      ],
    );
    addTearDown(runContainer.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: runContainer,
        child: const LlcPowerApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('关闭 OFF'));
    await tester.pumpAndSettle();
    expect(find.text('确认关闭高压输出？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(session.sentPower, [true]);

    await tester.tap(find.text('关闭 OFF'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认关闭 OFF'));
    await tester.pumpAndSettle();
    expect(session.sentPower, [true, false]);
  });
}
