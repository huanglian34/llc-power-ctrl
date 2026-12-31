import 'dart:math' as math;

import 'package:flutter/widget_previews.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import 'models/power_models.dart';
import 'theme/app_theme.dart';
import 'ui/app_glyphs.dart';
import 'ui/app_localizations.dart';
import 'widgets/prism_components.dart';

Widget _wrapTheme({
  required SeedTheme seed,
  required bool dark,
  AppColorStyle style = AppColorStyle.vivid,
  required Widget child,
}) {
  final theme = buildAppTheme(seed, dark, colorStyle: style);
  return Directionality(
    textDirection: TextDirection.ltr,
    child: Localizations(
      locale: const Locale('zh', 'CN'),
      delegates: appLocalizationsDelegates,
      child: Theme(
        data: theme,
        child: Surface(
          color: SurfaceLevel.page.colorOf(theme.colorScheme),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: child,
          ),
        ),
      ),
    ),
  );
}

Widget _buildInstrumentHeader({
  required SeedTheme seed,
  required bool dark,
  required bool isRunning,
}) {
  final vColor = AppAccents.voltage(dark);
  final iColor = AppAccents.current(dark);
  final pColor = AppAccents.power(dark);

  return _wrapTheme(
    seed: seed,
    dark: dark,
    child: Builder(
      builder: (context) {
        final cs = context.colorScheme;
        final liveBorder = isRunning ? AppAccents.success(dark) : null;
        return PrismCard(
          radius: AppCorner.lg,
          padding: const EdgeInsets.all(12),
          borderColor: liveBorder,
          borderWidth: liveBorder != null ? 1.5 : 1.0,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: _ReadoutCell('实测电压', '48.02', 'V', vColor, cs),
                  ),
                  Container(
                    width: 0.8,
                    height: 30,
                    color: cs.onSurface.withValues(alpha: 0.1),
                  ),
                  Expanded(
                    child: _ReadoutCell('实测电流', '05.40', 'A', iColor, cs),
                  ),
                  Container(
                    width: 0.8,
                    height: 30,
                    color: cs.onSurface.withValues(alpha: 0.1),
                  ),
                  Expanded(
                    child: _ReadoutCell('实时功率', '259.3', 'W', pColor, cs),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  PrismBadge(
                    label: isRunning ? '● RUN' : '● STANDBY',
                    color: isRunning
                        ? AppAccents.success(dark)
                        : cs.onSurfaceVariant,
                    mono: true,
                  ),
                  const SizedBox(width: 6),
                  PrismBadge(
                    label: 'CV 恒压',
                    color: cs.primary,
                    mono: true,
                  ),
                  const Spacer(),
                  if (isRunning)
                    PrismButton.destructive(
                      label: '关闭 OFF',
                      glyph: AppGlyphs.powerOff,
                      height: 30,
                      fontSize: 11,
                      onPressed: () {},
                    )
                  else
                    PrismButton.success(
                      label: '开启 ON',
                      glyph: AppGlyphs.power,
                      height: 30,
                      fontSize: 11,
                      onPressed: () {},
                    ),
                ],
              ),
            ],
          ),
        );
      },
    ),
  );
}

class _ReadoutCell extends StatelessWidget {
  final String label;
  final String value;
  final String unit;
  final Color color;
  final ColorScheme cs;

  const _ReadoutCell(this.label, this.value, this.unit, this.color, this.cs);

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 2),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              value,
              style: kDisplayNumStyle.copyWith(fontSize: 24, color: color),
            ),
            const SizedBox(width: 2),
            Text(
              unit,
              style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ],
    );
  }
}

class _PreviewWavePainter extends CustomPainter {
  final Color color;
  final double phase;

  _PreviewWavePainter(this.color, this.phase);

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    for (var i = 0; i <= 40; i++) {
      final x = size.width * i / 40;
      final y = size.height * 0.5 +
          math.sin(i * 0.35 + phase) * size.height * 0.25;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..strokeWidth = 1.8
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

@Preview(
  name: '仪表顶栏 · 棱镜蓝浅色',
  group: 'LLC 监控台',
  size: Size(390, 130),
  brightness: Brightness.light,
)
Widget instrumentHeaderPrismLight() =>
    _buildInstrumentHeader(seed: SeedTheme.shadcn, dark: false, isRunning: false);

@Preview(
  name: '仪表顶栏 · 机能黑深色 (RUN)',
  group: 'LLC 监控台',
  size: Size(390, 130),
  brightness: Brightness.dark,
)
Widget instrumentHeaderCyberDark() =>
    _buildInstrumentHeader(seed: SeedTheme.cyber, dark: true, isRunning: true);

@Preview(
  name: '实时 V/I 趋势波形',
  group: 'LLC 监控台',
  size: Size(390, 120),
  brightness: Brightness.dark,
)
Widget liveWavePreview() {
  return _wrapTheme(
    seed: SeedTheme.shadcn,
    dark: true,
    child: PrismCard(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'VOUT 47.98 ~ 48.04 V',
                  style: kMonoStyle.copyWith(
                    fontSize: 10,
                    color: AppAccents.voltage(true),
                  ),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: 38,
                  width: double.infinity,
                  child: CustomPaint(
                    painter: _PreviewWavePainter(AppAccents.voltage(true), 0.0),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'IOUT 5.36 ~ 5.44 A',
                  style: kMonoStyle.copyWith(
                    fontSize: 10,
                    color: AppAccents.current(true),
                  ),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: 38,
                  width: double.infinity,
                  child: CustomPaint(
                    painter: _PreviewWavePainter(AppAccents.current(true), 1.4),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

@Preview(
  name: 'Prism 快捷操作按钮组',
  group: 'Prism 控件',
  size: Size(390, 110),
  brightness: Brightness.light,
)
Widget prismControlsPreview() {
  return _wrapTheme(
    seed: SeedTheme.shadcn,
    dark: false,
    child: PrismCard(
      padding: const EdgeInsets.all(12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          PrismButton(label: '下发 48.00V', height: 32, onPressed: () {}),
          PrismButton.outline(
            label: '清故障',
            glyph: AppGlyphs.rotateCcw,
            height: 32,
            onPressed: () {},
          ),
          PrismButton.tonal(label: '电流校零', height: 32, onPressed: () {}),
          PrismButton.destructive(
            label: '急停 OFF',
            glyph: AppGlyphs.powerOff,
            height: 32,
            onPressed: () {},
          ),
        ],
      ),
    ),
  );
}
