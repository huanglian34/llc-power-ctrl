import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../models/power_models.dart';
import '../theme/app_theme.dart';

/// Lightweight sparkline painted directly on Canvas (sub-millisecond at 4Hz).
class MiniSparkline extends StatelessWidget {
  final List<double> values;
  final Color color;
  final double height;
  final double strokeWidth;

  const MiniSparkline({
    super.key,
    required this.values,
    required this.color,
    this.height = 24,
    this.strokeWidth = 1.6,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _SparklinePainter(
          values: values,
          color: color,
          strokeWidth: strokeWidth,
          gridColor:
              Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.28),
        ),
      ),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  final List<double> values;
  final Color color;
  final double strokeWidth;
  final Color gridColor;

  _SparklinePainter({
    required this.values,
    required this.color,
    required this.strokeWidth,
    required this.gridColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    // Subtle baseline
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 0.8;
    canvas.drawLine(
      Offset(0, size.height - 1),
      Offset(size.width, size.height - 1),
      gridPaint,
    );

    if (values.length < 2) return;

    var minVal = values.first;
    var maxVal = values.first;
    for (final v in values) {
      if (v < minVal) minVal = v;
      if (v > maxVal) maxVal = v;
    }
    final span = math.max(maxVal - minVal, 0.25);
    final padY = 2.5;
    final drawH = math.max(size.height - padY * 2, 1.0);
    final stepX = size.width / (values.length - 1);

    final linePath = Path();
    final fillPath = Path();

    for (var i = 0; i < values.length; i++) {
      final x = i * stepX;
      final norm = ((values[i] - minVal) / span).clamp(0.0, 1.0);
      final y = size.height - padY - norm * drawH;
      if (i == 0) {
        linePath.moveTo(x, y);
        fillPath.moveTo(x, size.height);
        fillPath.lineTo(x, y);
      } else {
        linePath.lineTo(x, y);
        fillPath.lineTo(x, y);
      }
    }
    fillPath.lineTo(size.width, size.height);
    fillPath.close();

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          color.withValues(alpha: 0.24),
          color.withValues(alpha: 0.01),
        ],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawPath(fillPath, fillPaint);

    final strokePaint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(linePath, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter oldDelegate) {
    return oldDelegate.values != values ||
        oldDelegate.color != color ||
        oldDelegate.strokeWidth != strokeWidth;
  }
}

/// Compact dual-channel V/I trend card for Mobile Telemetry tab.
class LiveTrendCard extends StatelessWidget {
  final List<HistoryPoint> history;
  final bool dark;

  const LiveTrendCard({
    super.key,
    required this.history,
    required this.dark,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final vColor = dark ? const Color(0xFF34D399) : const Color(0xFF0F9D58);
    final iColor = dark ? const Color(0xFF60A5FA) : const Color(0xFF1A73E8);

    final recent =
        history.length > 120 ? history.sublist(history.length - 120) : history;
    final vList = recent.map((e) => e.vout).toList(growable: false);
    final iList = recent.map((e) => e.iout).toList(growable: false);

    String minMaxStr(List<double> arr, String unit) {
      if (arr.isEmpty) return '-- / -- $unit';
      var lo = arr.first;
      var hi = arr.first;
      for (final v in arr) {
        if (v < lo) lo = v;
        if (v > hi) hi = v;
      }
      return '${lo.toStringAsFixed(2)} ~ ${hi.toStringAsFixed(2)} $unit';
    }

    return ShadCard(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.timeline, size: 15, color: cs.primary),
                const SizedBox(width: 6),
                const Text(
                  '实时电压 / 电流趋势',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                Text(
                  recent.isEmpty ? '等待采样...' : '最近 ${recent.length} 帧',
                  style: kMonoStyle.copyWith(
                    fontSize: 10,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('VOUT',
                              style: kMonoStyle.copyWith(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: vColor)),
                          Flexible(
                            child: Text(
                              minMaxStr(vList, 'V'),
                              style: kMonoStyle.copyWith(
                                  fontSize: 9.5, color: cs.onSurfaceVariant),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      MiniSparkline(values: vList, color: vColor, height: 34),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('IOUT',
                              style: kMonoStyle.copyWith(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: iColor)),
                          Flexible(
                            child: Text(
                              minMaxStr(iList, 'A'),
                              style: kMonoStyle.copyWith(
                                  fontSize: 9.5, color: cs.onSurfaceVariant),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      MiniSparkline(values: iList, color: iColor, height: 34),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
    );
  }
}

/// Borderless compact dual-channel V/I trend strip designed to embed directly
/// inside the sticky instrument header card.
class InlineLiveTrendStrip extends StatelessWidget {
  final List<HistoryPoint> history;
  final bool dark;

  const InlineLiveTrendStrip({
    super.key,
    required this.history,
    required this.dark,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final vColor = dark ? const Color(0xFF34D399) : const Color(0xFF0F9D58);
    final iColor = dark ? const Color(0xFF60A5FA) : const Color(0xFF1A73E8);

    final recent =
        history.length > 100 ? history.sublist(history.length - 100) : history;
    final vList = recent.map((e) => e.vout).toList(growable: false);
    final iList = recent.map((e) => e.iout).toList(growable: false);

    String minMaxStr(List<double> arr, String unit) {
      if (arr.isEmpty) return '-- / -- $unit';
      var lo = arr.first;
      var hi = arr.first;
      for (final v in arr) {
        if (v < lo) lo = v;
        if (v > hi) hi = v;
      }
      return '${lo.toStringAsFixed(2)}~${hi.toStringAsFixed(2)}$unit';
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: dark ? 0.35 : 0.45),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('VOUT',
                        style: kMonoStyle.copyWith(
                            fontSize: 9.5,
                            fontWeight: FontWeight.bold,
                            color: vColor)),
                    Flexible(
                      child: Text(
                        minMaxStr(vList, 'V'),
                        style: kMonoStyle.copyWith(
                            fontSize: 9, color: cs.onSurfaceVariant),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                MiniSparkline(
                  values: vList,
                  color: vColor,
                  height: 24,
                  strokeWidth: 1.5,
                ),
              ],
            ),
          ),
          Container(
            width: 1,
            height: 32,
            margin: const EdgeInsets.symmetric(horizontal: 10),
            color: cs.outlineVariant.withValues(alpha: 0.35),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('IOUT',
                        style: kMonoStyle.copyWith(
                            fontSize: 9.5,
                            fontWeight: FontWeight.bold,
                            color: iColor)),
                    Flexible(
                      child: Text(
                        minMaxStr(iList, 'A'),
                        style: kMonoStyle.copyWith(
                            fontSize: 9, color: cs.onSurfaceVariant),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                MiniSparkline(
                  values: iList,
                  color: iColor,
                  height: 24,
                  strokeWidth: 1.5,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
