import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../theme/app_theme.dart';
import '../ui/app_glyphs.dart';
import 'prism_components.dart';

/// Compact, high-visibility dual-tile display bar for dual-NTC temperature
/// (`TA`/`TB`) and cooling fan PWM duty/mode inside the mobile sticky header.
class ThermalFanStrip extends StatelessWidget {
  final double? ta;
  final double? tb;
  final int? fan;
  final bool fanManual;
  final int otpLimit01C;
  final bool isOtpFault;
  final bool dark;

  const ThermalFanStrip({
    super.key,
    required this.ta,
    required this.tb,
    required this.fan,
    required this.fanManual,
    this.otpLimit01C = 850,
    this.isOtpFault = false,
    required this.dark,
  });

  static Color _coolAccent(bool dark) =>
      dark ? const Color(0xFF22D3EE) : const Color(0xFF0E7490);

  static Color _idleFanAccent(bool dark) =>
      dark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

  static Color _idleFanText(bool dark) =>
      dark ? const Color(0xFFE2E8F0) : const Color(0xFF334155);

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final hasA = ta != null && ta!.isFinite;
    final hasB = tb != null && tb!.isFinite;
    final double? maxTemp = (hasA && hasB)
        ? (ta! >= tb! ? ta! : tb!)
        : (hasA ? ta! : (hasB ? tb! : null));

    final otpC = (otpLimit01C > 0 ? otpLimit01C : 850) / 10.0;
    final hotThreshold = math.min(70.0, math.max(0.0, otpC - 10.0));
    final warmThreshold = math.min(50.0, math.max(0.0, hotThreshold - 10.0));

    final Color tempAccent;
    final String tempHint;
    final bool emphasizeTempHint;
    if (maxTemp == null) {
      tempAccent = isOtpFault ? AppAccents.danger(dark) : cs.onSurfaceVariant;
      tempHint = isOtpFault ? '过温' : '--';
      emphasizeTempHint = isOtpFault;
    } else if (isOtpFault || maxTemp >= otpC) {
      tempAccent = AppAccents.danger(dark);
      tempHint = '过温';
      emphasizeTempHint = true;
    } else if (maxTemp >= hotThreshold) {
      tempAccent = AppAccents.danger(dark);
      tempHint = '高温';
      emphasizeTempHint = true;
    } else if (maxTemp >= warmThreshold) {
      tempAccent = AppAccents.warning(dark);
      tempHint = '升温';
      emphasizeTempHint = true;
    } else {
      tempAccent = _coolAccent(dark);
      tempHint = 'OTP ${otpC.toStringAsFixed(0)}°';
      emphasizeTempHint = false;
    }

    Color probeColor(double? t) {
      if (t == null || !t.isFinite) {
        return isOtpFault ? AppAccents.danger(dark) : cs.onSurfaceVariant;
      }
      if (isOtpFault || t >= otpC || t >= hotThreshold) {
        return AppAccents.danger(dark);
      }
      if (t >= warmThreshold) {
        return AppAccents.warning(dark);
      }
      return _coolAccent(dark);
    }

    final tempRatio = maxTemp != null ? (maxTemp / otpC).clamp(0.0, 1.0) : 0.0;
    final tempHotAlert =
        isOtpFault || (maxTemp != null && maxTemp >= hotThreshold);
    final tempTooltip =
        '温度 TA: ${hasA ? '${ta!.toStringAsFixed(1)}°C' : '--'} · '
        'TB: ${hasB ? '${tb!.toStringAsFixed(1)}°C' : '--'} · '
        'OTP: ${otpC.toStringAsFixed(1)}°C';

    final colorA = probeColor(ta);
    final colorB = probeColor(tb);

    final hasFan = fan != null;
    final duty = hasFan ? fan!.clamp(0, 100) : 0;
    final fanRunning = hasFan && duty > 0;
    final fanAccent = !hasFan
        ? cs.onSurfaceVariant
        : (fanRunning ? AppAccents.current(dark) : _idleFanAccent(dark));
    final fanNumColor = !hasFan
        ? cs.onSurfaceVariant
        : (fanRunning ? AppAccents.current(dark) : _idleFanText(dark));
    final String fanHint;
    if (!hasFan) {
      fanHint = '--';
    } else if (duty == 0) {
      fanHint = '停转';
    } else if (duty < 40) {
      fanHint = '低速';
    } else if (duty < 80) {
      fanHint = '运转';
    } else if (duty < 100) {
      fanHint = '高速';
    } else {
      fanHint = '满速';
    }
    final fanTooltip =
        '风扇 PWM: ${hasFan ? '$duty%' : '--'} · 模式: ${fanManual ? '手动' : '自动'}';
    final modeColor =
        fanManual ? AppAccents.warning(dark) : fanAccent;

    return Row(
      children: [
        Expanded(
          flex: 11,
          child: Tooltip(
            message: tempTooltip,
            child: _MetricPillTile(
              accent: tempAccent,
              emphasizeBorder: tempHotAlert,
              dark: dark,
              leading: DecoratedBox(
                decoration: ShapeDecoration(
                  color: tempAccent.withValues(alpha: dark ? 0.22 : 0.14),
                  shape: AppShape.all(8),
                ),
                child: SizedBox.square(
                  dimension: 28,
                  child: Center(
                    child: GlyphIcon(
                      AppGlyphs.thermometer,
                      size: 16,
                      color: tempAccent,
                    ),
                  ),
                ),
              ),
              label: '温度',
              topTrailing: emphasizeTempHint
                  ? DecoratedBox(
                      decoration: ShapeDecoration(
                        color: tempAccent.withValues(alpha: dark ? 0.24 : 0.16),
                        shape: AppShape.full,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1.5,
                        ),
                        child: Text(
                          tempHint,
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w700,
                            height: 1.05,
                            color: tempAccent,
                          ),
                        ),
                      ),
                    )
                  : Text(
                      tempHint,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: kMonoStyle.copyWith(
                        fontSize: 9,
                        fontWeight: FontWeight.w600,
                        height: 1.1,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
              body: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    _DualTempReadout(
                      probe: 'A',
                      value: hasA ? ta!.toStringAsFixed(1) : '--',
                      hasValue: hasA,
                      color: colorA,
                      labelColor: cs.onSurfaceVariant,
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: SizedBox(
                        width: 1,
                        height: 13,
                        child: ColoredBox(
                          color: tempAccent.withValues(
                            alpha: dark ? 0.28 : 0.22,
                          ),
                        ),
                      ),
                    ),
                    _DualTempReadout(
                      probe: 'B',
                      value: hasB ? tb!.toStringAsFixed(1) : '--',
                      hasValue: hasB,
                      color: colorB,
                      labelColor: cs.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
              progress: tempRatio,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 9,
          child: Tooltip(
            message: fanTooltip,
            child: _MetricPillTile(
              accent: fanAccent,
              emphasizeBorder: fanRunning,
              dark: dark,
              leading: DecoratedBox(
                decoration: ShapeDecoration(
                  color: fanAccent.withValues(alpha: dark ? 0.2 : 0.12),
                  shape: AppShape.all(8),
                ),
                child: SizedBox.square(
                  dimension: 28,
                  child: Center(
                    child: _SpinningFanGlyph(
                      duty: duty,
                      size: 16,
                      color: fanAccent,
                    ),
                  ),
                ),
              ),
              label: '风扇',
              topTrailing: hasFan
                  ? DecoratedBox(
                      decoration: ShapeDecoration(
                        color: modeColor.withValues(
                          alpha: fanManual
                              ? (dark ? 0.24 : 0.16)
                              : (dark ? 0.18 : 0.11),
                        ),
                        shape: AppShape.full,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1.5,
                        ),
                        child: Text(
                          fanManual ? '手动' : '自动',
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w700,
                            height: 1.05,
                            color: modeColor,
                          ),
                        ),
                      ),
                    )
                  : Text(
                      '--',
                      style: kMonoStyle.copyWith(
                        fontSize: 9,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
              body: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            hasFan ? '$duty' : '--',
                            style: kDisplayNumStyle.copyWith(
                              fontSize: 20,
                              letterSpacing: 0.4,
                              height: 0.95,
                              color: fanNumColor,
                            ),
                          ),
                          const SizedBox(width: 2),
                          Text(
                            '%',
                            style: kMonoStyle.copyWith(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              height: 1.0,
                              color: fanNumColor.withValues(alpha: 0.85),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    fanHint,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight:
                          duty >= 80 ? FontWeight.w700 : FontWeight.w600,
                      height: 1.1,
                      color: fanRunning ? fanAccent : cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              progress: hasFan ? duty / 100.0 : 0.0,
            ),
          ),
        ),
      ],
    );
  }
}

class _DualTempReadout extends StatelessWidget {
  final String probe;
  final String value;
  final bool hasValue;
  final Color color;
  final Color labelColor;

  const _DualTempReadout({
    required this.probe,
    required this.value,
    required this.hasValue,
    required this.color,
    required this.labelColor,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          probe,
          style: kMonoStyle.copyWith(
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
            height: 1.0,
            color: hasValue ? color.withValues(alpha: 0.85) : labelColor,
          ),
        ),
        const SizedBox(width: 2.5),
        Text(
          value,
          style: kDisplayNumStyle.copyWith(
            fontSize: 20,
            letterSpacing: 0.3,
            height: 0.95,
            color: color,
          ),
        ),
        if (hasValue)
          Text(
            '°',
            style: kMonoStyle.copyWith(
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
              height: 1.0,
              color: color.withValues(alpha: 0.85),
            ),
          ),
      ],
    );
  }
}

class _MetricPillTile extends StatelessWidget {
  final Color accent;
  final bool emphasizeBorder;
  final bool dark;
  final Widget leading;
  final String label;
  final Widget topTrailing;
  final Widget body;
  final double progress;

  const _MetricPillTile({
    required this.accent,
    required this.emphasizeBorder,
    required this.dark,
    required this.leading,
    required this.label,
    required this.topTrailing,
    required this.body,
    required this.progress,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final fillAlpha = emphasizeBorder
        ? (dark ? 0.16 : 0.095)
        : (dark ? 0.11 : 0.068);
    final borderAlpha = emphasizeBorder
        ? (dark ? 0.42 : 0.30)
        : (dark ? 0.24 : 0.18);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.fromLTRB(8, 5, 9, 5),
      decoration: ShapeDecoration(
        color: accent.withValues(alpha: fillAlpha),
        shape: AppShape.all(10).copyWith(
          side: BorderSide(
            color: accent.withValues(alpha: borderAlpha),
            width: emphasizeBorder ? 1.0 : 0.8,
          ),
        ),
      ),
      child: Row(
        children: [
          leading,
          const SizedBox(width: 7),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        height: 1.1,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: topTrailing,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 1.5),
                body,
                const SizedBox(height: 3),
                PrismProgressBar(
                  value: progress,
                  height: 3.5,
                  color: accent,
                  trackColor: accent.withValues(alpha: dark ? 0.2 : 0.14),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Continuously rotates `AppGlyphs.fan` with speed tiered to PWM duty cycle
/// without phase jumps when duty changes. Fully idle at 0% or reduced motion.
class _SpinningFanGlyph extends StatefulWidget {
  final int duty;
  final double size;
  final Color color;

  const _SpinningFanGlyph({
    required this.duty,
    required this.size,
    required this.color,
  });

  @override
  State<_SpinningFanGlyph> createState() => _SpinningFanGlyphState();
}

class _SpinningFanGlyphState extends State<_SpinningFanGlyph>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final ValueNotifier<double> _turns = ValueNotifier<double>(0.0);
  Duration? _lastElapsed;
  bool _disableAnimations = false;

  double get _revSeconds {
    final d = widget.duty;
    if (d <= 0) return 0.0;
    if (d <= 35) return 2.2;
    if (d <= 69) return 1.3;
    return 0.7;
  }

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _disableAnimations = MediaQuery.disableAnimationsOf(context);
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant _SpinningFanGlyph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.duty != widget.duty) {
      _syncTicker();
    }
  }

  void _syncTicker() {
    final shouldSpin = widget.duty > 0 && !_disableAnimations;
    if (shouldSpin && !_ticker.isActive) {
      _lastElapsed = null;
      _ticker.start();
    } else if (!shouldSpin && _ticker.isActive) {
      _ticker.stop();
      _lastElapsed = null;
    }
  }

  void _onTick(Duration elapsed) {
    final rev = _revSeconds;
    if (rev <= 0) return;
    final prev = _lastElapsed;
    _lastElapsed = elapsed;
    if (prev == null) return;
    final dtSec = (elapsed - prev).inMicroseconds / 1e6;
    if (dtSec > 0 && dtSec < 0.25) {
      _turns.value = (_turns.value + dtSec / rev) % 1.0;
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _turns.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: _turns,
      builder: (_, turns, child) => Transform.rotate(
        angle: turns * 2.0 * math.pi,
        child: child,
      ),
      child: GlyphIcon(
        AppGlyphs.fan,
        size: widget.size,
        color: widget.color,
      ),
    );
  }
}
