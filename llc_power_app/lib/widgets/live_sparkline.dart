import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../models/power_models.dart';
import '../theme/app_theme.dart';
import '../ui/app_glyphs.dart';
import 'prism_components.dart';

/// Vertical axis scaling mode for live V/I waveforms.
enum WaveformScaleMode {
  /// Full physical range (`0 ~ max rating`, expanding if a reading overshoots).
  overview,

  /// Tight auto-zoom around the visible window's min/max for fine ripple/detail.
  detail,
}

/// Horizontal sample window for live V/I waveforms.
enum WaveformWindow {
  /// All buffered history (up to 3600 points, min/max envelope downsampled).
  all,

  /// Latest 120 frames (~30s at 4Hz).
  w120,

  /// Latest 30 frames (~7.5s at 4Hz).
  w30,
}

/// Compact plotted channel series with timestamps and exact un-decimated extrema.
class WaveformChannelData {
  final List<double> values;
  final List<int> timestampsMs;
  final double? minValue;
  final double? maxValue;

  const WaveformChannelData({
    this.values = const [],
    this.timestampsMs = const [],
    this.minValue,
    this.maxValue,
  });

  bool get isEmpty => values.isEmpty;

  int get spanMs =>
      timestampsMs.length >= 2 ? (timestampsMs.last - timestampsMs.first) : 0;
}

/// Extracts a channel series from [src], preserving exact min/max peaks per
/// bucket whenever `src.length > maxPoints`.
WaveformChannelData downsampleHistoryChannel(
  List<HistoryPoint> src, {
  required double Function(HistoryPoint) valueOf,
  int maxPoints = 180,
}) {
  final len = src.length;
  if (len == 0) return const WaveformChannelData();

  var globalMin = valueOf(src.first);
  var globalMax = globalMin;
  for (var i = 1; i < len; i++) {
    final v = valueOf(src[i]);
    if (v < globalMin) globalMin = v;
    if (v > globalMax) globalMax = v;
  }

  if (maxPoints <= 2 || len <= maxPoints) {
    return WaveformChannelData(
      values: [for (final p in src) valueOf(p)],
      timestampsMs: [for (final p in src) p.t],
      minValue: globalMin,
      maxValue: globalMax,
    );
  }

  final bucketCount = math.max(1, maxPoints ~/ 2);
  final values = <double>[];
  final timestamps = <int>[];
  for (var b = 0; b < bucketCount; b++) {
    final start = (b * len) ~/ bucketCount;
    final end = ((b + 1) * len) ~/ bucketCount;
    if (start >= end) continue;
    var minIdx = start;
    var maxIdx = start;
    var minV = valueOf(src[start]);
    var maxV = minV;
    for (var i = start + 1; i < end; i++) {
      final v = valueOf(src[i]);
      if (v < minV) {
        minV = v;
        minIdx = i;
      }
      if (v > maxV) {
        maxV = v;
        maxIdx = i;
      }
    }
    if (minIdx == maxIdx) {
      values.add(minV);
      timestamps.add(src[minIdx].t);
    } else if (minIdx < maxIdx) {
      values.add(minV);
      timestamps.add(src[minIdx].t);
      values.add(maxV);
      timestamps.add(src[maxIdx].t);
    } else {
      values.add(maxV);
      timestamps.add(src[maxIdx].t);
      values.add(minV);
      timestamps.add(src[minIdx].t);
    }
  }

  return WaveformChannelData(
    values: values,
    timestampsMs: timestamps,
    minValue: globalMin,
    maxValue: globalMax,
  );
}

const _kExpandGlyph = Glyph([
  GlyphPolyline(
    [
      GlyphVertex(14.5, 4.5),
      GlyphVertex(19.5, 4.5),
      GlyphVertex(19.5, 9.5),
    ],
    role: GlyphRole.line,
  ),
  GlyphPolyline(
    [
      GlyphVertex(19.5, 4.5),
      GlyphVertex(13.5, 10.5),
    ],
    role: GlyphRole.line,
  ),
  GlyphPolyline(
    [
      GlyphVertex(9.5, 19.5),
      GlyphVertex(4.5, 19.5),
      GlyphVertex(4.5, 14.5),
    ],
    role: GlyphRole.line,
  ),
  GlyphPolyline(
    [
      GlyphVertex(4.5, 19.5),
      GlyphVertex(10.5, 13.5),
    ],
    role: GlyphRole.line,
  ),
]);

const _kCollapseGlyph = Glyph([
  GlyphPolyline(
    [
      GlyphVertex(13.5, 5.5),
      GlyphVertex(13.5, 10.5),
      GlyphVertex(18.5, 10.5),
    ],
    role: GlyphRole.line,
  ),
  GlyphPolyline(
    [
      GlyphVertex(13.5, 10.5),
      GlyphVertex(19.5, 4.5),
    ],
    role: GlyphRole.line,
  ),
  GlyphPolyline(
    [
      GlyphVertex(10.5, 18.5),
      GlyphVertex(10.5, 13.5),
      GlyphVertex(5.5, 13.5),
    ],
    role: GlyphRole.line,
  ),
  GlyphPolyline(
    [
      GlyphVertex(10.5, 13.5),
      GlyphVertex(4.5, 19.5),
    ],
    role: GlyphRole.line,
  ),
]);

/// Lightweight sparkline painted directly on Canvas (sub-millisecond at 4Hz).
class MiniSparkline extends StatelessWidget {
  final List<double> values;
  final Color color;
  final double height;
  final double strokeWidth;
  final double? yMinOverride;
  final double? yMaxOverride;
  final double minSpan;
  final bool clampNonNegative;
  final double? targetValue;
  final bool showMidGrid;
  final bool showBounds;
  final String unit;
  final int? cursorIndex;

  const MiniSparkline({
    super.key,
    required this.values,
    required this.color,
    this.height = 24,
    this.strokeWidth = 1.6,
    this.yMinOverride,
    this.yMaxOverride,
    this.minSpan = 0.25,
    this.clampNonNegative = false,
    this.targetValue,
    this.showMidGrid = false,
    this.showBounds = false,
    this.unit = '',
    this.cursorIndex,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _SparklinePainter(
          values: values,
          color: color,
          strokeWidth: strokeWidth,
          gridColor: cs.onSurface.withValues(alpha: 0.08),
          labelColor: cs.onSurfaceVariant.withValues(alpha: 0.62),
          yMinOverride: yMinOverride,
          yMaxOverride: yMaxOverride,
          minSpan: minSpan,
          clampNonNegative: clampNonNegative,
          targetValue: targetValue,
          showMidGrid: showMidGrid,
          showBounds: showBounds,
          unit: unit,
          cursorIndex: cursorIndex,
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
  final Color labelColor;
  final double? yMinOverride;
  final double? yMaxOverride;
  final double minSpan;
  final bool clampNonNegative;
  final double? targetValue;
  final bool showMidGrid;
  final bool showBounds;
  final String unit;
  final int? cursorIndex;

  _SparklinePainter({
    required this.values,
    required this.color,
    required this.strokeWidth,
    required this.gridColor,
    required this.labelColor,
    required this.yMinOverride,
    required this.yMaxOverride,
    required this.minSpan,
    required this.clampNonNegative,
    required this.targetValue,
    required this.showMidGrid,
    required this.showBounds,
    required this.unit,
    required this.cursorIndex,
  });

  void _drawDashedHLine(Canvas canvas, double y, double width, Paint paint) {
    const dash = 3.0;
    const gap = 3.0;
    var x = 0.0;
    while (x < width) {
      final end = math.min(x + dash, width);
      canvas.drawLine(Offset(x, y), Offset(end, y), paint);
      x += dash + gap;
    }
  }

  String _formatBound(double v, double span) {
    final decimals = span >= 10
        ? (v == v.roundToDouble() ? 0 : 1)
        : (span >= 1.0 ? 1 : 2);
    return '${v.toStringAsFixed(decimals)}$unit';
  }

  /// Right-hand gutter reserved when `showBounds` is enabled so axis labels
  /// never collide with the live waveform or dense spikes.
  static const double kAxisGutterWidth = 30.0;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final plotW = showBounds
        ? math.max(size.width - kAxisGutterWidth, 1.0)
        : size.width;

    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 0.8;
    canvas.drawLine(
      Offset(0, size.height - 1),
      Offset(plotW, size.height - 1),
      gridPaint,
    );

    if (showMidGrid) {
      canvas.drawLine(
        Offset(0, 0.5),
        Offset(plotW, 0.5),
        gridPaint..strokeWidth = 0.6,
      );
      _drawDashedHLine(
        canvas,
        size.height * 0.5,
        plotW,
        gridPaint..strokeWidth = 0.6,
      );
    }

    if (values.isEmpty) return;

    var lo = values.first;
    var hi = values.first;
    for (final v in values) {
      if (v < lo) lo = v;
      if (v > hi) hi = v;
    }

    final double yMin;
    final double yMax;
    if (yMinOverride != null || yMaxOverride != null) {
      final rawMin = yMinOverride ?? lo;
      final rawMax = yMaxOverride ?? hi;
      final effMin = math.min(rawMin, lo);
      final effMax = math.max(rawMax, hi);
      final span = math.max(effMax - effMin, minSpan);
      yMin = effMin;
      yMax = effMin + span;
    } else {
      final rawSpan = hi - lo;
      if (rawSpan < minSpan) {
        final center = (lo + hi) * 0.5;
        var bMin = center - minSpan * 0.5;
        var bMax = center + minSpan * 0.5;
        if (clampNonNegative && lo >= 0 && bMin < 0) {
          bMin = 0.0;
          bMax = math.max(minSpan, hi * 1.12);
        }
        yMin = bMin;
        yMax = bMax;
      } else {
        final pad = rawSpan * 0.12;
        var bMin = lo - pad;
        final bMax = hi + pad;
        if (clampNonNegative && lo >= 0 && bMin < 0) {
          bMin = 0.0;
        }
        yMin = bMin;
        yMax = bMax;
      }
    }

    final span = math.max(yMax - yMin, 1e-6);
    const padY = 2.5;
    final drawH = math.max(size.height - padY * 2, 1.0);

    double yFor(double v) {
      final norm = ((v - yMin) / span).clamp(0.0, 1.0);
      return size.height - padY - norm * drawH;
    }

    if (targetValue != null &&
        targetValue!.isFinite &&
        targetValue! >= yMin &&
        targetValue! <= yMax &&
        (targetValue! - yMin) > span * 0.02) {
      final ty = yFor(targetValue!);
      final targetPaint = Paint()
        ..color = color.withValues(alpha: 0.42)
        ..strokeWidth = 0.9;
      _drawDashedHLine(canvas, ty, plotW, targetPaint);
    }

    if (values.length == 1) {
      final y = yFor(values.first);
      final dotPaint = Paint()..color = color;
      canvas.drawCircle(Offset(plotW * 0.5, y), 2.5, dotPaint);
    } else {
      final stepX = plotW / (values.length - 1);
      final linePath = Path();
      final fillPath = Path();

      for (var i = 0; i < values.length; i++) {
        final x = i * stepX;
        final y = yFor(values[i]);
        if (i == 0) {
          linePath.moveTo(x, y);
          fillPath.moveTo(x, size.height);
          fillPath.lineTo(x, y);
        } else {
          linePath.lineTo(x, y);
          fillPath.lineTo(x, y);
        }
      }
      fillPath.lineTo(plotW, size.height);
      fillPath.close();

      final fillPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            color.withValues(alpha: 0.24),
            color.withValues(alpha: 0.01),
          ],
        ).createShader(Rect.fromLTWH(0, 0, plotW, size.height));
      canvas.drawPath(fillPath, fillPaint);

      final strokePaint = Paint()
        ..color = color
        ..strokeWidth = strokeWidth
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      canvas.drawPath(linePath, strokePaint);

      if (cursorIndex != null &&
          cursorIndex! >= 0 &&
          cursorIndex! < values.length) {
        final cx = cursorIndex! * stepX;
        final cy = yFor(values[cursorIndex!]);
        final cursorPaint = Paint()
          ..color = color.withValues(alpha: 0.65)
          ..strokeWidth = 1.0;
        canvas.drawLine(Offset(cx, 0), Offset(cx, size.height), cursorPaint);
        canvas.drawCircle(
          Offset(cx, cy),
          3.8,
          Paint()..color = color.withValues(alpha: 0.22),
        );
        canvas.drawCircle(Offset(cx, cy), 2.3, Paint()..color = color);
      }
    }

    if (showBounds) {
      final style = kMonoStyle.copyWith(
        fontSize: 7.4,
        fontWeight: FontWeight.w600,
        height: 1.0,
        color: labelColor,
      );
      final maxTp = TextPainter(
        text: TextSpan(text: _formatBound(yMax, span), style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      maxTp.paint(canvas, Offset(size.width - maxTp.width, 0.5));

      final minTp = TextPainter(
        text: TextSpan(text: _formatBound(yMin, span), style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      minTp.paint(
        canvas,
        Offset(size.width - minTp.width, size.height - minTp.height - 1.5),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter oldDelegate) {
    return oldDelegate.values != values ||
        oldDelegate.color != color ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.gridColor != gridColor ||
        oldDelegate.labelColor != labelColor ||
        oldDelegate.yMinOverride != yMinOverride ||
        oldDelegate.yMaxOverride != yMaxOverride ||
        oldDelegate.minSpan != minSpan ||
        oldDelegate.clampNonNegative != clampNonNegative ||
        oldDelegate.targetValue != targetValue ||
        oldDelegate.showMidGrid != showMidGrid ||
        oldDelegate.showBounds != showBounds ||
        oldDelegate.unit != unit ||
        oldDelegate.cursorIndex != cursorIndex;
  }
}

/// Compact dual-channel V/I trend card for Telemetry views.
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
    final cs = context.colorScheme;
    final vColor = AppAccents.voltage(dark);
    final iColor = AppAccents.current(dark);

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

    return PrismCard(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GlyphIcon(AppGlyphs.chart, size: 15, color: cs.primary),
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
                        Text(
                          'VOUT',
                          style: kMonoStyle.copyWith(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: vColor,
                          ),
                        ),
                        Flexible(
                          child: Text(
                            minMaxStr(vList, 'V'),
                            style: kMonoStyle.copyWith(
                              fontSize: 9.5,
                              color: cs.onSurfaceVariant,
                            ),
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
                        Text(
                          'IOUT',
                          style: kMonoStyle.copyWith(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: iColor,
                          ),
                        ),
                        Flexible(
                          child: Text(
                            minMaxStr(iList, 'A'),
                            style: kMonoStyle.copyWith(
                              fontSize: 9.5,
                              color: cs.onSurfaceVariant,
                            ),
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

/// Interactive dual-channel V/I trend strip embedded inside the sticky header
/// card, supporting overview/detail Y-scaling, window selection, height toggle,
/// setpoint reference lines, and synchronized touch scrubbing.
class InlineLiveTrendStrip extends StatefulWidget {
  final List<HistoryPoint> history;
  final WaveformChannelData? overviewVout;
  final WaveformChannelData? overviewIout;
  final double voutMaxV;
  final double ioutMaxA;
  final double? targetV;
  final double? targetI;
  final WaveformScaleMode? scaleMode;
  final ValueChanged<WaveformScaleMode>? onScaleModeChanged;
  final WaveformWindow? window;
  final ValueChanged<WaveformWindow>? onWindowChanged;
  final bool? expanded;
  final ValueChanged<bool>? onExpandedChanged;
  final bool dark;

  const InlineLiveTrendStrip({
    super.key,
    required this.history,
    this.overviewVout,
    this.overviewIout,
    this.voutMaxV = 77.0,
    this.ioutMaxA = 25.0,
    this.targetV,
    this.targetI,
    this.scaleMode,
    this.onScaleModeChanged,
    this.window,
    this.onWindowChanged,
    this.expanded,
    this.onExpandedChanged,
    required this.dark,
  });

  @override
  State<InlineLiveTrendStrip> createState() => _InlineLiveTrendStripState();
}

class _InlineLiveTrendStripState extends State<InlineLiveTrendStrip> {
  WaveformScaleMode _localScale = WaveformScaleMode.detail;
  WaveformWindow _localWindow = WaveformWindow.w120;
  bool _localExpanded = false;
  double? _scrubFrac;

  WaveformScaleMode get _scale => widget.scaleMode ?? _localScale;
  WaveformWindow get _window => widget.window ?? _localWindow;
  bool get _expanded => widget.expanded ?? _localExpanded;

  void _setScale(WaveformScaleMode next) {
    if (_scale == next) return;
    if (widget.onScaleModeChanged != null) {
      widget.onScaleModeChanged!(next);
    } else {
      setState(() => _localScale = next);
    }
  }

  void _setWindow(WaveformWindow next) {
    if (_window == next) return;
    if (widget.onWindowChanged != null) {
      widget.onWindowChanged!(next);
    } else {
      setState(() => _localWindow = next);
    }
  }

  void _toggleExpanded() {
    final next = !_expanded;
    if (widget.onExpandedChanged != null) {
      widget.onExpandedChanged!(next);
    } else {
      setState(() => _localExpanded = next);
    }
  }

  WaveformChannelData _resolveChannel({required bool isCurrent}) {
    if (_window == WaveformWindow.all) {
      final supplied = isCurrent ? widget.overviewIout : widget.overviewVout;
      if (supplied != null && !supplied.isEmpty) {
        return supplied;
      }
      return downsampleHistoryChannel(
        widget.history,
        valueOf: isCurrent ? (p) => p.iout : (p) => p.vout,
      );
    }
    final cap = _window == WaveformWindow.w30 ? 30 : 120;
    final src = widget.history.length > cap
        ? widget.history.sublist(widget.history.length - cap)
        : widget.history;
    return downsampleHistoryChannel(
      src,
      valueOf: isCurrent ? (p) => p.iout : (p) => p.vout,
      maxPoints: cap,
    );
  }

  String _formatSpan(int ms) {
    if (ms <= 0) return '--';
    if (ms < 1000) return '${(ms / 1000).toStringAsFixed(1)}s';
    if (ms < 10000) return '${(ms / 1000).toStringAsFixed(1)}s';
    if (ms < 60000) return '${(ms / 1000).round()}s';
    final totalSec = ms ~/ 1000;
    final m = totalSec ~/ 60;
    final s = totalSec % 60;
    return '${m}m${s.toString().padLeft(2, '0')}s';
  }

  String _formatClock(int ms) {
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final ss = dt.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }

  String _rangeLabel(WaveformChannelData ch, String unit) {
    if (ch.isEmpty || ch.minValue == null || ch.maxValue == null) {
      return '--/--$unit';
    }
    return '${ch.minValue!.toStringAsFixed(2)}~${ch.maxValue!.toStringAsFixed(2)}$unit';
  }

  int? _cursorIndexFor(WaveformChannelData ch) {
    final frac = _scrubFrac;
    if (frac == null || ch.isEmpty) return null;
    if (ch.values.length == 1) return 0;
    return (frac * (ch.values.length - 1)).round().clamp(0, ch.values.length - 1);
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final dark = widget.dark;
    final vColor = AppAccents.voltage(dark);
    final iColor = AppAccents.current(dark);

    final vData = _resolveChannel(isCurrent: false);
    final iData = _resolveChannel(isCurrent: true);
    final isOverview = _scale == WaveformScaleMode.overview;
    final plotHeight = _expanded ? 74.0 : 32.0;
    const showBounds = true;
    final spanMs = math.max(vData.spanMs, iData.spanMs);

    final vCursor = _cursorIndexFor(vData);
    final iCursor = _cursorIndexFor(iData);

    return PrismInsetBox(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      radius: 10,
      color: cs.surfaceContainerHighest.withValues(alpha: dark ? 0.42 : 0.55),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              _MiniSegGroup<WaveformScaleMode>(
                value: _scale,
                onChanged: _setScale,
                items: const [
                  (WaveformScaleMode.overview, '整体'),
                  (WaveformScaleMode.detail, '局部'),
                ],
                dark: dark,
              ),
              Expanded(
                child: Center(
                  child: Text(
                    spanMs > 0 ? _formatSpan(spanMs) : '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: kMonoStyle.copyWith(
                      fontSize: 8.8,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              _MiniSegGroup<WaveformWindow>(
                value: _window,
                onChanged: _setWindow,
                items: const [
                  (WaveformWindow.all, '全部'),
                  (WaveformWindow.w120, '120'),
                  (WaveformWindow.w30, '30'),
                ],
                dark: dark,
                mono: false,
              ),
              const SizedBox(width: 5),
              Tooltip(
                message: _expanded ? '收起波形高度' : '展开波形高度',
                child: PressRegion(
                  onTap: _toggleExpanded,
                  shape: AppShape.all(6),
                  fill: _expanded
                      ? cs.primaryContainer
                      : cs.onSurface.withValues(alpha: dark ? 0.1 : 0.06),
                  overlay: PressRegion.pressOverlay,
                  child: SizedBox.square(
                    dimension: 20,
                    child: Center(
                      child: GlyphIcon(
                        _expanded ? _kCollapseGlyph : _kExpandGlyph,
                        size: 12,
                        color: _expanded
                            ? cs.onPrimaryContainer
                            : cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              Expanded(
                child: _buildChannelColumn(
                  label: 'VOUT',
                  unit: 'V',
                  color: vColor,
                  data: vData,
                  cursorIndex: vCursor,
                  height: plotHeight,
                  yMinOverride: isOverview ? 0.0 : null,
                  yMaxOverride:
                      isOverview ? math.max(widget.voutMaxV, 10.0) : null,
                  minSpan: isOverview ? 1.0 : 0.05,
                  targetValue: widget.targetV,
                  showBounds: showBounds,
                  cs: cs,
                ),
              ),
              Container(
                width: 0.8,
                height: plotHeight + 14,
                margin: const EdgeInsets.symmetric(horizontal: 9),
                color: cs.onSurface.withValues(alpha: 0.1),
              ),
              Expanded(
                child: _buildChannelColumn(
                  label: 'IOUT',
                  unit: 'A',
                  color: iColor,
                  data: iData,
                  cursorIndex: iCursor,
                  height: plotHeight,
                  yMinOverride: isOverview ? 0.0 : null,
                  yMaxOverride:
                      isOverview ? math.max(widget.ioutMaxA, 1.0) : null,
                  minSpan: isOverview ? 0.5 : 0.02,
                  targetValue: widget.targetI,
                  showBounds: showBounds,
                  cs: cs,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildChannelColumn({
    required String label,
    required String unit,
    required Color color,
    required WaveformChannelData data,
    required int? cursorIndex,
    required double height,
    required double? yMinOverride,
    required double? yMaxOverride,
    required double minSpan,
    required double? targetValue,
    required bool showBounds,
    required ColorScheme cs,
  }) {
    final scrubbing = cursorIndex != null && cursorIndex < data.values.length;
    final headerText = scrubbing
        ? '${data.values[cursorIndex].toStringAsFixed(2)}$unit'
            '${cursorIndex < data.timestampsMs.length ? ' ${_formatClock(data.timestampsMs[cursorIndex])}' : ''}'
        : _rangeLabel(data, unit);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: kMonoStyle.copyWith(
                fontSize: 9.5,
                fontWeight: FontWeight.bold,
                color: color,
              ),
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                headerText,
                style: kMonoStyle.copyWith(
                  fontSize: 8.8,
                  fontWeight: scrubbing ? FontWeight.w700 : FontWeight.w500,
                  color: scrubbing ? color : cs.onSurfaceVariant,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        LayoutBuilder(
          builder: (_, constraints) {
            final plotW = math.max(
              constraints.maxWidth -
                  (showBounds ? _SparklinePainter.kAxisGutterWidth : 0.0),
              1.0,
            );
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: data.isEmpty
                  ? null
                  : (d) => setState(
                        () => _scrubFrac =
                            (d.localPosition.dx / plotW).clamp(0.0, 1.0),
                      ),
              onHorizontalDragUpdate: data.isEmpty
                  ? null
                  : (d) => setState(
                        () => _scrubFrac =
                            (d.localPosition.dx / plotW).clamp(0.0, 1.0),
                      ),
              onHorizontalDragEnd: (_) => setState(() => _scrubFrac = null),
              onHorizontalDragCancel: () => setState(() => _scrubFrac = null),
              child: MiniSparkline(
                values: data.values,
                color: color,
                height: height,
                strokeWidth: _expanded ? 1.7 : 1.5,
                yMinOverride: yMinOverride,
                yMaxOverride: yMaxOverride,
                minSpan: minSpan,
                clampNonNegative: true,
                targetValue: targetValue,
                showMidGrid: _expanded || yMinOverride != null,
                showBounds: showBounds,
                unit: unit,
                cursorIndex: cursorIndex,
              ),
            );
          },
        ),
      ],
    );
  }
}

class _MiniSegGroup<T> extends StatelessWidget {
  final T value;
  final List<(T value, String label)> items;
  final ValueChanged<T> onChanged;
  final bool dark;
  final bool mono;

  const _MiniSegGroup({
    required this.value,
    required this.items,
    required this.onChanged,
    required this.dark,
    this.mono = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final activeBg = SurfaceLevel.card.colorOf(cs);
    final trackBg = cs.onSurface.withValues(alpha: dark ? 0.1 : 0.065);

    return DecoratedBox(
      decoration: ShapeDecoration(
        color: trackBg,
        shape: AppShape.full,
      ),
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final item in items)
              PressRegion(
                onTap: () => onChanged(item.$1),
                shape: AppShape.full,
                fill: item.$1 == value ? activeBg : Colors.transparent,
                overlay: PressRegion.pressOverlay,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6.5,
                    vertical: 2.2,
                  ),
                  child: Text(
                    item.$2,
                    maxLines: 1,
                    style: (mono ? kMonoStyle : const TextStyle()).copyWith(
                      fontSize: 9.2,
                      fontWeight: item.$1 == value
                          ? FontWeight.w700
                          : FontWeight.w500,
                      height: 1.15,
                      color: item.$1 == value
                          ? cs.onSurface
                          : cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
