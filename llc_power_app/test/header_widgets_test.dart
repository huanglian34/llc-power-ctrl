import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:llc_power_app/models/power_models.dart';
import 'package:llc_power_app/theme/app_theme.dart';
import 'package:llc_power_app/widgets/live_sparkline.dart';
import 'package:llc_power_app/widgets/thermal_fan_strip.dart';
import 'package:prism_ui/prism_ui.dart';

Widget _host(Widget child, {bool dark = false, double width = 332, Key? key}) {
  final theme = buildAppTheme(SeedTheme.shadcn, dark);
  return Directionality(
    key: key,
    textDirection: TextDirection.ltr,
    child: Theme(
      data: theme,
      child: Overlay(
        key: ValueKey('overlay-$dark-$width-$key'),
        initialEntries: [
          OverlayEntry(
            builder: (_) => Center(
              child: SizedBox(
                width: width,
                child: Surface(
                  color: SurfaceLevel.card.colorOf(theme.colorScheme),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

List<HistoryPoint> _makeHistory(int count, {double baseV = 62.5}) {
  final startMs = DateTime(2026, 12, 31, 10, 0, 0).millisecondsSinceEpoch;
  return List<HistoryPoint>.generate(count, (i) {
    final v = i == count ~/ 3
        ? baseV + 11.7
        : (i == count ~/ 2 ? baseV - 3.1 : baseV + (i % 5) * 0.04);
    final a = (i % 4 == 0) ? 0.01 : 0.00;
    return HistoryPoint(
      t: startMs + i * 250,
      ts: '10:00:00',
      vout: v,
      iout: a,
      power: v * a,
    );
  });
}

void main() {
  test('downsampleHistoryChannel preserves exact extrema and chronological order', () {
    final pts = <HistoryPoint>[
      for (var i = 0; i < 400; i++)
        HistoryPoint(
          t: 1000 + i * 250,
          ts: '10:00:00',
          vout: i == 123 ? 74.18 : (i == 125 ? 41.20 : 60.0),
          iout: i == 250 ? 12.5 : 0.01,
          power: 0.0,
        ),
    ];

    final v = downsampleHistoryChannel(
      pts,
      valueOf: (p) => p.vout,
      maxPoints: 100,
    );
    final a = downsampleHistoryChannel(
      pts,
      valueOf: (p) => p.iout,
      maxPoints: 100,
    );

    expect(v.values.length, lessThanOrEqualTo(100));
    expect(v.minValue, closeTo(41.20, 1e-6));
    expect(v.maxValue, closeTo(74.18, 1e-6));
    expect(v.values.contains(74.18), isTrue);
    expect(v.values.contains(41.20), isTrue);
    for (var i = 1; i < v.timestampsMs.length; i++) {
      expect(v.timestampsMs[i], greaterThanOrEqualTo(v.timestampsMs[i - 1]));
    }

    expect(a.maxValue, closeTo(12.5, 1e-6));
    expect(a.values.contains(12.5), isTrue);
  });

  testWidgets('ThermalFanStrip renders cool idle, active cooling, and OTP states cleanly', (tester) async {
    await tester.pumpWidget(
      _host(
        const ThermalFanStrip(
          ta: 27.3,
          tb: 26.8,
          fan: 0,
          fanManual: false,
          otpLimit01C: 850,
          dark: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('温度'), findsOneWidget);
    expect(find.text('A'), findsOneWidget);
    expect(find.text('27.3'), findsOneWidget);
    expect(find.text('B'), findsOneWidget);
    expect(find.text('26.8'), findsOneWidget);
    expect(find.text('OTP 85°'), findsOneWidget);
    expect(find.text('风扇'), findsOneWidget);
    expect(find.text('自动'), findsOneWidget);
    expect(find.text('0'), findsOneWidget);
    expect(find.text('停转'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      _host(
        const ThermalFanStrip(
          ta: 52.4,
          tb: 73.2,
          fan: 100,
          fanManual: true,
          otpLimit01C: 850,
          dark: true,
        ),
        dark: true,
        width: 308,
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('52.4'), findsOneWidget);
    expect(find.text('73.2'), findsOneWidget);
    expect(find.text('高温'), findsOneWidget);
    expect(find.text('手动'), findsOneWidget);
    expect(find.text('100'), findsOneWidget);
    expect(find.text('满速'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Single probe connected renders "--" for missing channel cleanly.
    await tester.pumpWidget(
      _host(
        const ThermalFanStrip(
          ta: 26.5,
          tb: null,
          fan: 45,
          fanManual: false,
          otpLimit01C: 850,
          dark: false,
        ),
        width: 308,
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('26.5'), findsOneWidget);
    expect(find.text('--'), findsOneWidget);
    expect(find.text('运转'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('InlineLiveTrendStrip switches scale, window, height, and scrubs', (tester) async {
    final hist = _makeHistory(120);
    await tester.pumpWidget(
      _host(
        InlineLiveTrendStrip(
          history: hist,
          voutMaxV: 77.0,
          ioutMaxA: 25.0,
          targetV: 62.5,
          targetI: 5.0,
          dark: false,
        ),
        width: 332,
      ),
    );
    await tester.pump();
    expect(find.text('整体'), findsOneWidget);
    expect(find.text('局部'), findsOneWidget);
    expect(find.text('全部'), findsOneWidget);
    expect(find.text('120'), findsOneWidget);
    expect(find.text('30'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('整体'));
    await tester.pump();
    await tester.tap(find.text('30'));
    await tester.pump();
    await tester.tap(find.text('全部'));
    await tester.pump();
    await tester.tap(find.byTooltip('展开波形高度'));
    await tester.pump();
    expect(find.byTooltip('收起波形高度'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Drag across VOUT waveform to verify synchronized scrub readout.
    final voutBox = find.byType(MiniSparkline).first;
    final gesture = await tester.startGesture(tester.getCenter(voutBox));
    await gesture.moveBy(const Offset(25, 0));
    await tester.pump();
    expect(find.textContaining('10:00:'), findsNWidgets(2));
    await gesture.up();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
