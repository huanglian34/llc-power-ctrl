import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

/// A tonal circular icon button that fires [onStep] on tap,
/// and repeats with gentle acceleration while long-pressed.
class HoldStepButton extends StatefulWidget {
  final IconData icon;
  final String? tooltip;
  final VoidCallback onStep;

  const HoldStepButton({
    super.key,
    required this.icon,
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
      // Accelerate after 8 ticks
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
    final cs = Theme.of(context).colorScheme;
    final child = GestureDetector(
      onLongPressStart: (_) => _startHold(),
      onLongPressEnd: (_) => _stopHold(),
      onLongPressCancel: _stopHold,
      child: Material(
        color: cs.secondaryContainer,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            widget.onStep();
          },
          child: SizedBox(
            width: 34,
            height: 34,
            child: Icon(widget.icon, size: 16, color: cs.onSecondaryContainer),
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
