import 'dart:math' as math;

import 'package:flutter/widget_previews.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

const TextStyle _kPreviewMono = TextStyle(
  fontFamily: 'Teko',
  fontWeight: FontWeight.w600,
  fontFeatures: [FontFeature.tabularFigures()],
);

ShadThemeData _previewShadTheme({required bool cyber, required bool dark}) {
  if (cyber) {
    return ShadThemeData(
      brightness: Brightness.dark,
      radius: BorderRadius.circular(4),
      textTheme: ShadTextTheme(family: 'SmileySans'),
      colorScheme: const ShadColorScheme(
        background: Color(0xFF0B0D0C),
        foreground: Color(0xFFF1F5EE),
        card: Color(0xFF121513),
        cardForeground: Color(0xFFF1F5EE),
        popover: Color(0xFF121513),
        popoverForeground: Color(0xFFF1F5EE),
        primary: Color(0xFFD4FF3E),
        primaryForeground: Color(0xFF0B0D0C),
        secondary: Color(0xFF1A1F1B),
        secondaryForeground: Color(0xFFD4FF3E),
        muted: Color(0xFF1A1F1B),
        mutedForeground: Color(0xFF8B9789),
        accent: Color(0xFF232B14),
        accentForeground: Color(0xFFD4FF3E),
        destructive: Color(0xFFFF4D6D),
        destructiveForeground: Colors.white,
        border: Color(0xFF2D362B),
        input: Color(0xFF2D362B),
        ring: Color(0xFFD4FF3E),
        selection: Color(0xFF3A4A1C),
      ),
    );
  }
  return ShadThemeData(
    brightness: dark ? Brightness.dark : Brightness.light,
    radius: BorderRadius.circular(10),
    textTheme: ShadTextTheme(family: 'SmileySans'),
    colorScheme: dark
        ? const ShadZincColorScheme.dark(
            background: Color(0xFF09090B),
            card: Color(0xFF111113),
          )
        : const ShadZincColorScheme.light(
            background: Color(0xFFFAFAFA),
            card: Color(0xFFFFFFFF),
          ),
  );
}

Widget _wrapTheme({
  required bool cyber,
  required bool dark,
  required Widget child,
}) {
  final shadTheme = _previewShadTheme(cyber: cyber, dark: dark);
  return ShadTheme(
    data: shadTheme,
    child: Container(
      color: shadTheme.colorScheme.background,
      padding: const EdgeInsets.all(12),
      child: child,
    ),
  );
}

Widget _buildInstrumentHeader({
  required bool cyber,
  required bool dark,
  required bool isRunning,
}) {
  final vColor = dark ? const Color(0xFF34D399) : const Color(0xFF0F9D58);
  final iColor = dark ? const Color(0xFF60A5FA) : const Color(0xFF1A73E8);
  final pColor = dark ? const Color(0xFFFBBF24) : const Color(0xFFD97706);

  return _wrapTheme(
    cyber: cyber,
    dark: dark,
    child: Builder(
      builder: (context) {
        final cs = ShadTheme.of(context).colorScheme;
        return ShadCard(
          padding: const EdgeInsets.all(12),
          border: isRunning
              ? ShadBorder.all(
                  color: dark ? const Color(0xFF34D399) : const Color(0xFF059669),
                  width: 1.5,
                )
              : null,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: _ReadoutCell('实测电压', '48.02', 'V', vColor, cs),
                  ),
                  Container(width: 1, height: 30, color: cs.border),
                  Expanded(
                    child: _ReadoutCell('实测电流', '05.40', 'A', iColor, cs),
                  ),
                  Container(width: 1, height: 30, color: cs.border),
                  Expanded(
                    child: _ReadoutCell('实时功率', '259.3', 'W', pColor, cs),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  ShadBadge.secondary(
                    child: Text(
                      isRunning ? '● RUN' : '● STANDBY',
                      style: _kPreviewMono.copyWith(fontSize: 11),
                    ),
                  ),
                  const SizedBox(width: 6),
                  const ShadBadge.outline(
                    child: Text('CV 恒压', style: TextStyle(fontSize: 10)),
                  ),
                  const Spacer(),
                  if (isRunning)
                    ShadButton.destructive(
                      size: ShadButtonSize.sm,
                      height: 30,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      onPressed: () {},
                      leading: const Icon(LucideIcons.powerOff, size: 13),
                      child: const Text('关闭 OFF',
                          style: TextStyle(fontSize: 11)),
                    )
                  else
                    ShadButton(
                      size: ShadButtonSize.sm,
                      height: 30,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      backgroundColor: const Color(0xFF059669),
                      foregroundColor: Colors.white,
                      onPressed: () {},
                      leading: const Icon(LucideIcons.power, size: 13),
                      child: const Text('开启 ON',
                          style: TextStyle(fontSize: 11)),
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
  final ShadColorScheme cs;

  const _ReadoutCell(this.label, this.value, this.unit, this.color, this.cs);

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: TextStyle(fontSize: 10, color: cs.mutedForeground)),
        const SizedBox(height: 2),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              value,
              style: _kPreviewMono.copyWith(fontSize: 19, color: color),
            ),
            const SizedBox(width: 2),
            Text(unit,
                style: TextStyle(fontSize: 10, color: cs.mutedForeground)),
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
  name: '仪表顶栏 · 极简工程白',
  group: 'LLC 监控台',
  size: Size(390, 130),
  brightness: Brightness.light,
)
Widget instrumentHeaderShadcnLight() =>
    _buildInstrumentHeader(cyber: false, dark: false, isRunning: false);

@Preview(
  name: '仪表顶栏 · 机能黑 (RUN)',
  group: 'LLC 监控台',
  size: Size(390, 130),
  brightness: Brightness.dark,
)
Widget instrumentHeaderCyberDark() =>
    _buildInstrumentHeader(cyber: true, dark: true, isRunning: true);

@Preview(
  name: '实时 V/I 趋势波形',
  group: 'LLC 监控台',
  size: Size(390, 120),
  brightness: Brightness.dark,
)
Widget liveWavePreview() {
  return _wrapTheme(
    cyber: false,
    dark: true,
    child: ShadCard(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('VOUT 47.98 ~ 48.04 V',
                    style: _kPreviewMono.copyWith(
                        fontSize: 10, color: const Color(0xFF34D399))),
                const SizedBox(height: 6),
                SizedBox(
                  height: 38,
                  width: double.infinity,
                  child: CustomPaint(
                    painter:
                        _PreviewWavePainter(const Color(0xFF34D399), 0.0),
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
                Text('IOUT 5.36 ~ 5.44 A',
                    style: _kPreviewMono.copyWith(
                        fontSize: 10, color: const Color(0xFF60A5FA))),
                const SizedBox(height: 6),
                SizedBox(
                  height: 38,
                  width: double.infinity,
                  child: CustomPaint(
                    painter:
                        _PreviewWavePainter(const Color(0xFF60A5FA), 1.4),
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
  name: 'Shadcn 快捷操作按钮组',
  group: 'Shadcn 控件',
  size: Size(390, 110),
  brightness: Brightness.light,
)
Widget shadControlsPreview() {
  return _wrapTheme(
    cyber: false,
    dark: false,
    child: ShadCard(
      padding: const EdgeInsets.all(12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          ShadButton(
            size: ShadButtonSize.sm,
            onPressed: () {},
            child: const Text('下发 48.00V'),
          ),
          ShadButton.outline(
            size: ShadButtonSize.sm,
            onPressed: () {},
            leading: const Icon(LucideIcons.rotateCcw, size: 13),
            child: const Text('清故障'),
          ),
          ShadButton.secondary(
            size: ShadButtonSize.sm,
            onPressed: () {},
            child: const Text('电流校零'),
          ),
          ShadButton.destructive(
            size: ShadButtonSize.sm,
            onPressed: () {},
            leading: const Icon(LucideIcons.powerOff, size: 13),
            child: const Text('急停 OFF'),
          ),
        ],
      ),
    ),
  );
}
