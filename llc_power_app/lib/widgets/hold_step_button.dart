import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

/// A tonal circular glyph button that fires [onStep] on tap,
/// and repeats with gentle acceleration while long-pressed.
class HoldStepButton extends StatefulWidget {
  final Glyph glyph;
  final String? tooltip;
  final VoidCallback onStep;

  const HoldStepButton({
    super.key,
    required this.glyph,
    required this.onStep,
    this.tooltip,
  });

  @override
  State<HoldStepButton> createState() => _HoldStepButtonState();
}

class _HoldStepButtonState extends State<HoldStepButton> {
  Timer? _timer;
  int _ticks = 0;

  void _startHold() {
    _stopHold();
    _ticks = 0;
    HapticFeedback.selectionClick();
    widget.onStep();
    _timer = Timer.periodic(const Duration(milliseconds: 110), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      _ticks++;
      if (_ticks > 8) {
        widget.onStep();
      }
      widget.onStep();
    });
  }

  void _stopHold() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    _stopHold();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final child = GestureDetector(
      onLongPressStart: (_) => _startHold(),
      onLongPressEnd: (_) => _stopHold(),
      onLongPressCancel: _stopHold,
      child: PressRegion(
        onTap: () {
          HapticFeedback.selectionClick();
          widget.onStep();
        },
        shape: AppShape.circle,
        fill: cs.surfaceContainerHighest.withValues(alpha: dark ? 0.85 : 0.9),
        overlay: PressRegion.pressOverlay,
        child: SizedBox(
          width: 34,
          height: 34,
          child: Center(
            child: GlyphIcon(
              widget.glyph,
              size: 16,
              color: cs.onSurface,
            ),
          ),
        ),
      ),
    );
    if (widget.tooltip != null) {
      return Tooltip(message: widget.tooltip!, child: child);
    }
    return child;
  }
}
