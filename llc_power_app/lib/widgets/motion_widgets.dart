import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// Keeps all tab children alive (preserving form drafts & scroll positions)
/// while animating tab switches with a subtle fade + slide transition.
class AnimatedTabStack extends StatefulWidget {
  final int index;
  final List<Widget> children;
  final Duration duration;
  final Axis slideAxis;

  const AnimatedTabStack({
    super.key,
    required this.index,
    required this.children,
    this.duration = const Duration(milliseconds: 220),
    this.slideAxis = Axis.horizontal,
  });

  @override
  State<AnimatedTabStack> createState() => _AnimatedTabStackState();
}

class _AnimatedTabStackState extends State<AnimatedTabStack>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late Animation<double> _fade;
  late Animation<Offset> _slide;
  int _direction = 1;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: widget.duration,
      value: 1.0,
    );
    _rebuildAnimations();
  }

  void _rebuildAnimations() {
    final curved = CurvedAnimation(
      parent: _ctrl,
      curve: Curves.easeOutCubic,
    );
    _fade = Tween<double>(begin: 0.0, end: 1.0).animate(curved);
    final beginOffset = widget.slideAxis == Axis.horizontal
        ? Offset(0.025 * _direction, 0)
        : Offset(0, 0.02 * _direction);
    _slide = Tween<Offset>(
      begin: beginOffset,
      end: Offset.zero,
    ).animate(curved);
  }

  @override
  void didUpdateWidget(covariant AnimatedTabStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      _direction = widget.index >= oldWidget.index ? 1 : -1;
      _rebuildAnimations();
      _ctrl.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        for (var i = 0; i < widget.children.length; i++)
          Offstage(
            offstage: i != widget.index,
            child: TickerMode(
              enabled: i == widget.index,
              child: FadeTransition(
                opacity: i == widget.index ? _fade : kAlwaysCompleteAnimation,
                child: SlideTransition(
                  position: i == widget.index
                      ? _slide
                      : const AlwaysStoppedAnimation<Offset>(Offset.zero),
                  child: widget.children[i],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Animated status dot with optional pulsing halo (for connecting / online state).
class PulseStatusDot extends StatefulWidget {
  final Color color;
  final bool pulse;
  final double size;

  const PulseStatusDot({
    super.key,
    required this.color,
    this.pulse = false,
    this.size = 8,
  });

  @override
  State<PulseStatusDot> createState() => _PulseStatusDotState();
}

class _PulseStatusDotState extends State<PulseStatusDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    if (widget.pulse) {
      _ctrl.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant PulseStatusDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pulse != oldWidget.pulse) {
      if (widget.pulse) {
        _ctrl.repeat();
      } else {
        _ctrl.stop();
        _ctrl.reset();
      }
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final outer = widget.size * 2.0;
    return SizedBox(
      width: outer,
      height: outer,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (widget.pulse)
            AnimatedBuilder(
              animation: _ctrl,
              builder: (_, _) {
                final t = Curves.easeOut.transform(_ctrl.value);
                return Container(
                  width: widget.size + (outer - widget.size) * t,
                  height: widget.size + (outer - widget.size) * t,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: widget.color.withValues(alpha: (1.0 - t) * 0.45),
                  ),
                );
              },
            ),
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: widget.size,
            height: widget.size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: widget.color,
              boxShadow: widget.pulse
                  ? [
                      BoxShadow(
                        color: widget.color.withValues(alpha: 0.45),
                        blurRadius: 6,
                      ),
                    ]
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// Thin 2.5px indeterminate progress bar that smoothly fades in while connecting/scanning.
class ConnectingProgressBar extends StatelessWidget {
  final bool active;
  final Color? color;

  const ConnectingProgressBar({
    super.key,
    required this.active,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final barColor = color ?? cs.primary;
    return SizedBox(
      height: 2.5,
      child: AnimatedOpacity(
        opacity: active ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 200),
        child: active
            ? Theme(
                data: Theme.of(context).copyWith(
                  colorScheme: cs.copyWith(primary: barColor),
                ),
                child: LinearProgressIndicator(
                  minHeight: 2.5,
                  backgroundColor: barColor.withValues(alpha: 0.14),
                ),
              )
            : const SizedBox.shrink(),
      ),
    );
  }
}

/// Standardized smooth fade + subtle slide transition for sub-tabs & dock panels.
class SmoothSwitchTransition extends StatelessWidget {
  final Widget child;
  final Duration duration;

  const SmoothSwitchTransition({
    super.key,
    required this.child,
    this.duration = const Duration(milliseconds: 200),
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, anim) {
        final offset = Tween<Offset>(
          begin: const Offset(0, 0.02),
          end: Offset.zero,
        ).animate(anim);
        return FadeTransition(
          opacity: anim,
          child: SlideTransition(position: offset, child: child),
        );
      },
      child: child,
    );
  }
}
