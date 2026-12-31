import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../theme/app_theme.dart';
import '../ui/app_glyphs.dart';

/// Authentic FlClash / iOS 27 continuous-corner card sitting on `SurfaceLevel`.
class PrismCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? color;
  final Color? borderColor;
  final double borderWidth;
  final List<BoxShadow>? shadows;
  final Clip clipBehavior;

  const PrismCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.radius = AppCorner.lg,
    this.color,
    this.borderColor,
    this.borderWidth = 1.0,
    this.shadows,
    this.clipBehavior = Clip.antiAlias,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final nextLevel = context.raisedSurfaceLevel;
    final bg = color ?? nextLevel.colorOf(cs);
    final side = borderColor != null
        ? BorderSide(color: borderColor!, width: borderWidth)
        : (dark
            ? BorderSide(
                color: cs.onSurface.withValues(alpha: 0.08),
                width: 0.75,
              )
            : BorderSide(
                color: cs.onSurface.withValues(alpha: 0.06),
                width: 0.75,
              ));

    Widget content = Padding(padding: padding, child: child);
    content = SurfaceScope(level: nextLevel, child: content);

    final shape = AppShape.all(radius).copyWith(side: side);
    final box = Surface(
      color: bg,
      shape: shape,
      clipBehavior: clipBehavior,
      child: content,
    );

    if (shadows != null && shadows!.isNotEmpty) {
      return DecoratedBox(
        decoration: ShapeDecoration(
          shape: AppShape.all(radius),
          shadows: shadows,
        ),
        child: box,
      );
    }
    return box;
  }
}

/// Nested tinted container block inside a card (superellipse corners, hairline border).
class PrismInsetBox extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final double radius;
  final Color? color;
  final Color? borderColor;
  final double borderWidth;

  const PrismInsetBox({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(10),
    this.margin,
    this.radius = 12,
    this.color,
    this.borderColor,
    this.borderWidth = 0.8,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final bg = color ??
        cs.surfaceContainerHighest.withValues(alpha: dark ? 0.55 : 0.62);
    final side = borderColor != null
        ? BorderSide(color: borderColor!, width: borderWidth)
        : BorderSide(
            color: cs.onSurface.withValues(alpha: dark ? 0.07 : 0.06),
            width: 0.6,
          );
    final box = DecoratedBox(
      decoration: ShapeDecoration(
        color: bg,
        shape: AppShape.all(radius).copyWith(side: side),
      ),
      child: Padding(padding: padding, child: child),
    );
    if (margin != null) {
      return Padding(padding: margin!, child: box);
    }
    return box;
  }
}

/// Compact pill status badge matching FlClash's status chips.
class PrismBadge extends StatelessWidget {
  final String label;
  final Color? color;
  final Color? backgroundColor;
  final Widget? leading;
  final bool mono;
  final double fontSize;
  final EdgeInsetsGeometry padding;

  const PrismBadge({
    super.key,
    required this.label,
    this.color,
    this.backgroundColor,
    this.leading,
    this.mono = false,
    this.fontSize = 10.5,
    this.padding = const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final fg = color ?? cs.onSurfaceVariant;
    final bg = backgroundColor ??
        (color != null
            ? color!.withValues(
                alpha: cs.brightness == Brightness.dark ? 0.2 : 0.12,
              )
            : cs.surfaceContainerHighest);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: bg,
        shape: AppShape.full,
      ),
      child: Padding(
        padding: padding,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leading != null) ...[
              leading!,
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: (mono ? kMonoStyle : const TextStyle()).copyWith(
                  fontSize: fontSize,
                  fontWeight: FontWeight.w600,
                  height: 1.15,
                  color: fg,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum PrismButtonVariant { primary, tonal, outline, ghost, destructive, success }

/// Unified pill button wrapping `prism_ui`'s `FilledButton` / `OutlinedButton` / `TextButton`.
class PrismButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final Glyph? glyph;
  final bool loading;
  final PrismButtonVariant variant;
  final double height;
  final EdgeInsetsGeometry? padding;
  final double fontSize;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final bool expand;

  const PrismButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.glyph,
    this.loading = false,
    this.variant = PrismButtonVariant.primary,
    this.height = 36,
    this.padding,
    this.fontSize = 12,
    this.backgroundColor,
    this.foregroundColor,
    this.expand = false,
  });

  const PrismButton.tonal({
    super.key,
    required this.label,
    required this.onPressed,
    this.glyph,
    this.loading = false,
    this.height = 34,
    this.padding,
    this.fontSize = 12,
    this.backgroundColor,
    this.foregroundColor,
    this.expand = false,
  }) : variant = PrismButtonVariant.tonal;

  const PrismButton.outline({
    super.key,
    required this.label,
    required this.onPressed,
    this.glyph,
    this.loading = false,
    this.height = 34,
    this.padding,
    this.fontSize = 12,
    this.backgroundColor,
    this.foregroundColor,
    this.expand = false,
  }) : variant = PrismButtonVariant.outline;

  const PrismButton.ghost({
    super.key,
    required this.label,
    required this.onPressed,
    this.glyph,
    this.loading = false,
    this.height = 32,
    this.padding,
    this.fontSize = 12,
    this.backgroundColor,
    this.foregroundColor,
    this.expand = false,
  }) : variant = PrismButtonVariant.ghost;

  const PrismButton.destructive({
    super.key,
    required this.label,
    required this.onPressed,
    this.glyph,
    this.loading = false,
    this.height = 34,
    this.padding,
    this.fontSize = 12,
    this.backgroundColor,
    this.foregroundColor,
    this.expand = false,
  }) : variant = PrismButtonVariant.destructive;

  const PrismButton.success({
    super.key,
    required this.label,
    required this.onPressed,
    this.glyph,
    this.loading = false,
    this.height = 34,
    this.padding,
    this.fontSize = 12,
    this.backgroundColor,
    this.foregroundColor,
    this.expand = false,
  }) : variant = PrismButtonVariant.success;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final enabled = onPressed != null && !loading;

    final Color bg;
    final Color fg;
    BorderSide? side;

    switch (variant) {
      case PrismButtonVariant.primary:
        bg = backgroundColor ?? cs.primary;
        fg = foregroundColor ?? cs.onPrimary;
      case PrismButtonVariant.tonal:
        bg = backgroundColor ?? cs.primaryContainer;
        fg = foregroundColor ?? cs.onPrimaryContainer;
      case PrismButtonVariant.outline:
        bg = backgroundColor ?? Colors.transparent;
        fg = foregroundColor ?? cs.onSurface;
        side = BorderSide(
          color: cs.onSurface.withValues(alpha: dark ? 0.18 : 0.14),
          width: 1,
        );
      case PrismButtonVariant.ghost:
        bg = backgroundColor ?? Colors.transparent;
        fg = foregroundColor ?? cs.onSurfaceVariant;
      case PrismButtonVariant.destructive:
        bg = backgroundColor ?? AppAccents.danger(dark);
        fg = foregroundColor ?? Colors.white;
      case PrismButtonVariant.success:
        bg = backgroundColor ?? AppAccents.success(dark);
        fg = foregroundColor ?? Colors.white;
    }

    final iconWidget = loading
        ? ActivityIndicator(size: fontSize + 2)
        : (glyph != null ? GlyphIcon(glyph!, size: fontSize + 2.5) : null);

    final effPadding =
        padding ?? EdgeInsets.symmetric(horizontal: height <= 30 ? 10 : 14);
    final labelText = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );

    final Widget btn = PressRegion(
      onTap: enabled ? onPressed : null,
      shape: AppShape.full,
      fill: enabled
          ? bg
          : (variant == PrismButtonVariant.outline ||
                  variant == PrismButtonVariant.ghost
              ? Colors.transparent
              : cs.onSurface.withValues(alpha: 0.1)),
      overlay: PressRegion.pressOverlay,
      child: FocusRing(
        shape: AppShape.full,
        fill: enabled ? bg : null,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            shape: AppShape.full.copyWith(
              side: side == null
                  ? BorderSide.none
                  : (enabled
                      ? side
                      : BorderSide(
                          color: cs.onSurface.withValues(alpha: 0.1),
                        )),
            ),
          ),
          child: SizedBox(
            height: height,
            width: expand ? double.infinity : null,
            child: Padding(
              padding: effPadding,
              child: IconTheme.merge(
                data: IconThemeData(
                  color: enabled ? fg : cs.onSurface.withValues(alpha: 0.36),
                  size: fontSize + 2.5,
                ),
                child: DefaultTextStyle(
                  style: TextStyle(
                    fontFamily: Theme.of(context).fontFamily,
                    fontFamilyFallback: Theme.of(context).fontFamilyFallback,
                    fontSize: fontSize,
                    fontWeight: FontWeight.w600,
                    height: 1.15,
                    color: enabled ? fg : cs.onSurface.withValues(alpha: 0.36),
                  ),
                  child: Row(
                    mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (iconWidget != null) ...[
                        iconWidget,
                        const SizedBox(width: 6),
                      ],
                      Flexible(child: labelText),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    return btn;
  }
}

/// Compact circular/pill icon button using `prism_ui`'s `IconButton`.
class PrismIconBtn extends StatelessWidget {
  final Glyph glyph;
  final VoidCallback? onPressed;
  final String? tooltip;
  final bool tonal;
  final bool outline;
  final bool selected;
  final double size;
  final double iconSize;
  final Color? color;
  final Color? backgroundColor;
  final bool showDot;

  const PrismIconBtn({
    super.key,
    required this.glyph,
    required this.onPressed,
    this.tooltip,
    this.tonal = false,
    this.outline = false,
    this.selected = false,
    this.size = 34,
    this.iconSize = 18,
    this.color,
    this.backgroundColor,
    this.showDot = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final bg = backgroundColor ??
        (selected
            ? cs.primaryContainer
            : tonal
                ? cs.surfaceContainerHighest.withValues(alpha: dark ? 0.8 : 0.9)
                : Colors.transparent);
    final fg = color ??
        (selected ? cs.onPrimaryContainer : cs.onSurfaceVariant);

    final iconWidget = Stack(
      clipBehavior: Clip.none,
      children: [
        GlyphIcon(glyph, size: iconSize),
        if (showDot)
          Positioned(
            right: -2,
            top: -2,
            child: Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: AppAccents.success(dark),
                shape: BoxShape.circle,
              ),
            ),
          ),
      ],
    );

    final enabled = onPressed != null;
    final button = PressRegion(
      onTap: onPressed,
      shape: AppShape.full,
      fill: enabled
          ? bg
          : (tonal ? cs.onSurface.withValues(alpha: 0.06) : Colors.transparent),
      overlay: PressRegion.pressOverlay,
      child: FocusRing(
        shape: AppShape.full,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            shape: AppShape.full.copyWith(
              side: outline
                  ? BorderSide(
                      color: cs.onSurface.withValues(
                        alpha: dark ? 0.16 : 0.14,
                      ),
                    )
                  : BorderSide.none,
            ),
          ),
          child: SizedBox.square(
            dimension: size,
            child: Center(
              child: IconTheme.merge(
                data: IconThemeData(
                  color: enabled ? fg : cs.onSurface.withValues(alpha: 0.34),
                  size: iconSize,
                ),
                child: iconWidget,
              ),
            ),
          ),
        ),
      ),
    );
    if (tooltip != null && tooltip!.isNotEmpty) {
      return Tooltip(message: tooltip!, child: button);
    }
    return button;
  }
}

/// Clean filled rounded `prism_ui` text field styled to match FlClash inputs.
class PrismTextField extends StatelessWidget {
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String? hintText;
  final String? suffixText;
  final Widget? prefixIcon;
  final Widget? suffixIcon;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final TextAlign textAlign;
  final TextStyle? style;
  final bool enabled;
  final double height;
  final double radius;
  final EdgeInsetsGeometry? contentPadding;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onTap;
  final Color? fillColor;

  const PrismTextField({
    super.key,
    this.controller,
    this.focusNode,
    this.hintText,
    this.suffixText,
    this.prefixIcon,
    this.suffixIcon,
    this.keyboardType,
    this.inputFormatters,
    this.textAlign = TextAlign.start,
    this.style,
    this.enabled = true,
    this.height = 38,
    this.radius = 12,
    this.contentPadding,
    this.onChanged,
    this.onSubmitted,
    this.onTap,
    this.fillColor,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final fill = fillColor ??
        cs.surfaceContainerHighest.withValues(alpha: dark ? 0.65 : 0.72);
    final baseBorder = AppInputBorder(
      borderRadius: BorderRadius.circular(radius),
      borderSide: BorderSide(
        color: cs.onSurface.withValues(alpha: dark ? 0.1 : 0.08),
        width: 0.8,
      ),
    );
    final focusedBorder = AppInputBorder(
      borderRadius: BorderRadius.circular(radius),
      borderSide: BorderSide(color: cs.primary, width: 1.5),
    );

    return TextField(
      controller: controller,
      focusNode: focusNode,
      enabled: enabled,
      keyboardType: keyboardType,
      inputFormatters: inputFormatters,
      textAlign: textAlign,
      textAlignVertical: TextAlignVertical.center,
      maxLines: 1,
      style: (style ?? const TextStyle(fontSize: 13)).copyWith(
        color: enabled ? cs.onSurface : cs.onSurface.withValues(alpha: 0.45),
      ),
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      onTap: onTap,
      decoration: InputDecoration(
        constraints: BoxConstraints.tightFor(height: height),
        filled: true,
        fillColor: fill,
        hintText: hintText,
        suffixText: suffixText,
        prefixIcon: prefixIcon,
        suffixIcon: suffixIcon,
        contentPadding: contentPadding ??
            const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
        border: baseBorder,
        enabledBorder: baseBorder,
        disabledBorder: baseBorder,
        focusedBorder: focusedBorder,
      ),
    );
  }
}

/// Sleek popup dropdown replacing Material's `DropdownButton` using `PopupAnchor`.
class PrismDropdown<T> extends StatelessWidget {
  final T? value;
  final List<(T value, String label, String? subtitle)> items;
  final String placeholder;
  final bool enabled;
  final ValueChanged<T> onChanged;
  final double height;
  final double radius;
  final Color? fillColor;
  final TextStyle? textStyle;
  final bool compact;

  const PrismDropdown({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.placeholder = '请选择',
    this.enabled = true,
    this.height = 36,
    this.radius = 12,
    this.fillColor,
    this.textStyle,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final selected = items.where((e) => e.$1 == value).firstOrNull;
    final labelText = selected?.$2 ?? placeholder;

    final trigger = DecoratedBox(
      decoration: ShapeDecoration(
        color: fillColor ??
            cs.surfaceContainerHighest.withValues(alpha: dark ? 0.55 : 0.65),
        shape: AppShape.all(radius).copyWith(
          side: BorderSide(
            color: cs.onSurface.withValues(alpha: dark ? 0.08 : 0.07),
            width: 0.7,
          ),
        ),
      ),
      child: SizedBox(
        height: height,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  labelText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: (textStyle ?? const TextStyle(fontSize: 12)).copyWith(
                    color: selected != null
                        ? (enabled
                            ? cs.onSurface
                            : cs.onSurface.withValues(alpha: 0.45))
                        : cs.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              GlyphIcon(
                Glyphs.chevronDown,
                size: 14,
                color: cs.onSurfaceVariant.withValues(
                  alpha: enabled ? 1 : 0.4,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (!enabled || items.isEmpty) {
      return trigger;
    }

    return PopupAnchor(
      placement: PopupPlacement.overAnchorEnd,
      targetBuilder: (open) => PressRegion(
        onTap: open,
        shape: AppShape.all(radius),
        overlay: PressRegion.hoverOverlay,
        child: trigger,
      ),
      popupBuilder: (_) => PopupMenu(
        items: [
          for (final item in items)
            PopupMenuItem(
              label: item.$2,
              subtitle: item.$3,
              checked: item.$1 == value,
              onPressed: () => onChanged(item.$1),
            ),
        ],
      ),
    );
  }
}

/// Thin superellipse progress bar supporting custom fill color.
class PrismProgressBar extends StatelessWidget {
  final double? value;
  final double height;
  final Color? color;
  final Color? trackColor;

  const PrismProgressBar({
    super.key,
    required this.value,
    this.height = 5,
    this.color,
    this.trackColor,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final fill = color ?? cs.primary;
    final track = trackColor ?? cs.surfaceContainerHighest;

    if (value == null) {
      return Theme(
        data: Theme.of(context).copyWith(colorScheme: cs.copyWith(primary: fill)),
        child: LinearProgressIndicator(
          value: null,
          minHeight: height,
          backgroundColor: track,
        ),
      );
    }

    final clamped = value!.clamp(0.0, 1.0);
    return ClipRSuperellipse(
      borderRadius: AppRadius.full,
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: ColoredBox(
          color: track,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: FractionallySizedBox(
              widthFactor: clamped,
              heightFactor: 1.0,
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: fill,
                  shape: AppShape.full,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// FlClash-style inset-grouped card container with subtle hairline dividers.
class PrismGroupCard extends StatelessWidget {
  final List<Widget> children;
  final double radius;
  final double dividerIndent;

  const PrismGroupCard({
    super.key,
    required this.children,
    this.radius = AppCorner.listGroup,
    this.dividerIndent = 58,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        items.add(
          Padding(
            padding: EdgeInsets.only(left: dividerIndent),
            child: Container(
              height: 0.6,
              color: cs.onSurface.withValues(alpha: dark ? 0.1 : 0.08),
            ),
          ),
        );
      }
      items.add(children[i]);
    }
    return PrismCard(
      padding: EdgeInsets.zero,
      radius: radius,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: items,
      ),
    );
  }
}

/// Icon badge plate styled after FlClash / iOS Settings colored square plates.
class PrismIconPlate extends StatelessWidget {
  final Glyph glyph;
  final Color color;
  final double size;
  final double iconSize;
  final double radius;

  const PrismIconPlate({
    super.key,
    required this.glyph,
    required this.color,
    this.size = 32,
    this.iconSize = 17,
    this.radius = 9,
  });

  @override
  Widget build(BuildContext context) {
    final dark = context.colorScheme.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: color.withValues(alpha: dark ? 0.2 : 0.13),
        shape: AppShape.all(radius),
      ),
      child: SizedBox.square(
        dimension: size,
        child: Center(
          child: GlyphIcon(glyph, size: iconSize, color: color),
        ),
      ),
    );
  }
}

/// Section header styled for FlClash inset-grouped views.
class PrismSectionHeader extends StatelessWidget {
  final String title;
  final Glyph? glyph;
  final Widget? trailing;

  const PrismSectionHeader({
    super.key,
    required this.title,
    this.glyph,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
      child: Row(
        children: [
          if (glyph != null) ...[
            GlyphIcon(glyph!, size: 15, color: cs.onSurfaceVariant),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: cs.onSurfaceVariant,
                letterSpacing: 0.2,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Floating spring-animated modal dialog matching `prism_ui`'s alert geometry.
Future<T?> showPrismModal<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool dismissible = true,
}) {
  return showFloatingDialog<T>(
    context: context,
    dismissible: dismissible,
    child: _PrismModalFrame(child: Builder(builder: builder)),
  );
}

class _PrismModalFrame extends StatelessWidget {
  final Widget child;

  const _PrismModalFrame({required this.child});

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final bg = SurfaceLevel.floatingOf(cs).colorOf(cs);
    final shape = AppShape.all(AppCorner.xl).copyWith(
      side: BorderSide(
        color: cs.onSurface.withValues(alpha: dark ? 0.12 : 0.08),
        width: 0.9,
      ),
    );

    return AnimatedPadding(
      padding: MediaQuery.viewInsetsOf(context) +
          const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOutCubic,
      child: MediaQuery.removeViewInsets(
        removeLeft: true,
        removeTop: true,
        removeRight: true,
        removeBottom: true,
        context: context,
        child: Align(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: DecoratedBox(
              decoration: ShapeDecoration(
                shape: AppShape.all(AppCorner.xl),
                shadows: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: dark ? 0.45 : 0.16),
                    blurRadius: 32,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              child: Surface(
                key: const ValueKey('prism_modal_surface'),
                color: bg,
                shape: shape,
                clipBehavior: Clip.antiAlias,
                child: SurfaceScope(
                  level: SurfaceLevel.floatingOf(cs),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Hairline horizontal divider using `prism_ui`'s subtle opacity.
class PrismDivider extends StatelessWidget {
  final double height;
  final double indent;

  const PrismDivider({super.key, this.height = 1, this.indent = 0});

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return SizedBox(
      height: height,
      child: Center(
        child: Padding(
          padding: EdgeInsets.only(left: indent),
          child: Container(
            height: 0.6,
            color: cs.onSurface.withValues(alpha: 0.1),
          ),
        ),
      ),
    );
  }
}

/// Subtle tactile pill toggle chip replacing Material's `ChoiceChip` / `FilterChip`.
class PrismFilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final double height;
  final double fontSize;
  final bool mono;

  const PrismFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.height = 28,
    this.fontSize = 11,
    this.mono = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final enabled = onTap != null;
    final bg = selected
        ? cs.primaryContainer
        : cs.surfaceContainerHighest.withValues(alpha: dark ? 0.55 : 0.68);
    final fg = selected
        ? cs.onPrimaryContainer
        : (enabled ? cs.onSurfaceVariant : cs.onSurface.withValues(alpha: 0.35));

    return PressRegion(
      onTap: onTap,
      shape: AppShape.full,
      fill: bg,
      overlay: PressRegion.pressOverlay,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          shape: AppShape.full.copyWith(
            side: BorderSide(
              color: selected
                  ? cs.primary.withValues(alpha: 0.45)
                  : cs.onSurface.withValues(alpha: 0.08),
              width: selected ? 1.0 : 0.7,
            ),
          ),
        ),
        child: SizedBox(
          height: height,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Center(
              widthFactor: 1,
              child: Text(
                label,
                maxLines: 1,
                style: (mono ? kMonoStyle : const TextStyle()).copyWith(
                  fontSize: fontSize,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: fg,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact pill segmented control styled smoothly without oversized overhang
/// for dense instrument toolbars (uses `prism_ui`'s fluid color tokens).
class PrismSegmentBar<T> extends StatelessWidget {
  final List<(T value, String label)> segments;
  final T value;
  final ValueChanged<T>? onChanged;
  final double height;
  final double fontSize;

  const PrismSegmentBar({
    super.key,
    required this.segments,
    required this.value,
    required this.onChanged,
    this.height = 34,
    this.fontSize = 11.5,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final trackColor =
        cs.surfaceContainerHighest.withValues(alpha: dark ? 0.7 : 0.8);
    final selectedBg = dark ? cs.primary : cs.surfaceBright;
    final selectedFg = dark ? cs.onPrimary : cs.onSurface;
    final enabled = onChanged != null;

    return DecoratedBox(
      decoration: ShapeDecoration(
        color: trackColor,
        shape: AppShape.full.copyWith(
          side: BorderSide(
            color: cs.onSurface.withValues(alpha: dark ? 0.08 : 0.06),
            width: 0.7,
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: SizedBox(
          height: height - 6,
          child: Row(
            children: [
              for (final seg in segments)
                Expanded(
                  child: PressRegion(
                    onTap: enabled ? () => onChanged!(seg.$1) : null,
                    shape: AppShape.full,
                    overlay: PressRegion.hoverOverlay,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.center,
                      decoration: ShapeDecoration(
                        color: seg.$1 == value
                            ? selectedBg
                            : Colors.transparent,
                        shape: AppShape.full,
                        shadows: seg.$1 == value && !dark
                            ? [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.08),
                                  blurRadius: 6,
                                  offset: const Offset(0, 1),
                                ),
                              ]
                            : null,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            seg.$2,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: fontSize,
                              fontWeight: seg.$1 == value
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: seg.$1 == value
                                  ? selectedFg
                                  : cs.onSurfaceVariant.withValues(
                                      alpha: enabled ? 1 : 0.45,
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Interactive pressable app logo badge matching FlClash's crisp rounded icon.
class AppLogoBadge extends StatelessWidget {
  final double size;
  final double radius;

  const AppLogoBadge({super.key, required this.size, required this.radius});

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: AppShape.all(radius).copyWith(
          side: BorderSide(
            color: cs.primary.withValues(alpha: dark ? 0.35 : 0.2),
            width: 1,
          ),
        ),
        shadows: [
          BoxShadow(
            color: cs.primary.withValues(alpha: dark ? 0.22 : 0.16),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: ClipRSuperellipse(
        borderRadius: AppRadius.all(radius),
        child: Image.asset(
          'assets/icons/app_logo.png',
          width: size,
          height: size,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
        ),
      ),
    );
  }
}

/// Convenient alias for `AppGlyphs.rotateCcw` etc. when consumers need a quick icon row.
Widget prismClearErrorNotice(BuildContext context, String text) {
  final dark = context.colorScheme.brightness == Brightness.dark;
  final accent = AppAccents.danger(dark);
  return PrismInsetBox(
    radius: 10,
    color: accent.withValues(alpha: dark ? 0.18 : 0.1),
    borderColor: accent.withValues(alpha: 0.35),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    child: Row(
      children: [
        GlyphIcon(AppGlyphs.warning, size: 14, color: accent),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 11.5, color: accent),
          ),
        ),
      ],
    ),
  );
}

/// FlClash / iOS-style capsule slider wrapping `prism_ui`'s [Slider] so
/// keyboard arrows, semantics, snapping, and floating labels stay native,
/// while avoiding `_GappedSliderShape`'s oversized 44px bar thumb and
/// solid-stripe merged tick dots at high `divisions` counts (e.g. 100/377/500).
class PrismSlider extends StatelessWidget {
  final double value;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final double min;
  final double max;
  final int? divisions;
  final String? label;
  final Color? accentColor;

  const PrismSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.onChangeEnd,
    this.min = 0,
    this.max = 1,
    this.divisions,
    this.label,
    this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final active = accentColor ?? cs.primary;
    final shape = PrismSliderShape(
      activeColor: active,
      inactiveColor: cs.onSurface.withValues(alpha: dark ? 0.16 : 0.10),
      thumbColor: dark ? cs.surfaceBright : Colors.white,
      disabledActiveColor: cs.onSurface.withValues(alpha: 0.28),
      disabledInactiveColor: cs.onSurface.withValues(alpha: 0.08),
      shadowColor: Colors.black.withValues(alpha: dark ? 0.45 : 0.20),
    );
    return Slider(
      value: value,
      onChanged: onChanged,
      onChangeEnd: onChangeEnd,
      min: min,
      max: max,
      divisions: divisions,
      label: label,
      shape: shape,
    );
  }
}

/// Sleek capsule track with an elevated circular thumb and adaptive tick dots.
class PrismSliderShape extends SliderShape {
  final Color activeColor;
  final Color inactiveColor;
  final Color thumbColor;
  final Color disabledActiveColor;
  final Color disabledInactiveColor;
  final Color shadowColor;

  const PrismSliderShape({
    required this.activeColor,
    required this.inactiveColor,
    required this.thumbColor,
    required this.disabledActiveColor,
    required this.disabledInactiveColor,
    required this.shadowColor,
  });

  static const _trackHeight = 6.0;
  static const _restThumbRadius = 9.0;
  static const _activeThumbRadius = 10.0;
  static const _haloExtraRadius = 5.0;
  static const _hitHeight = 32.0;
  static const _minTickSpacing = 14.0;
  static const _tickRadius = 1.5;

  @override
  double get height => _hitHeight;

  @override
  double get thumbInset => _activeThumbRadius;

  @override
  void paint(
    Canvas canvas,
    Size size, {
    required double value,
    required double activation,
    required bool enabled,
    required int? divisions,
    required TextDirection textDirection,
  }) {
    final ltr = textDirection == TextDirection.ltr;
    final centerY = size.height / 2;
    final trackTop = centerY - _trackHeight / 2;
    final trackRadius = const Radius.circular(_trackHeight / 2);
    final travel = size.width - thumbInset * 2;
    final thumbX = thumbInset + travel * (ltr ? value : 1 - value);

    final active = enabled ? activeColor : disabledActiveColor;
    final inactive = enabled ? inactiveColor : disabledInactiveColor;

    // Full pill inactive track.
    final trackRect = Rect.fromLTWH(0, trackTop, size.width, _trackHeight);
    canvas.drawRRect(
      RRect.fromRectAndRadius(trackRect, trackRadius),
      Paint()..color = inactive,
    );

    // Active filled track from origin edge to thumb center (flush at 0% / 100%).
    final activeRect = ltr
        ? Rect.fromLTRB(
            0,
            trackTop,
            value <= 0
                ? 0
                : (value >= 1 ? size.width : thumbX),
            trackTop + _trackHeight,
          )
        : Rect.fromLTRB(
            value <= 0
                ? size.width
                : (value >= 1 ? 0 : thumbX),
            trackTop,
            size.width,
            trackTop + _trackHeight,
          );
    if (activeRect.width > 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(activeRect, trackRadius),
        Paint()..color = active,
      );
    }

    // Draw subtle ticks only when spacing keeps them cleanly separated.
    if (divisions != null &&
        divisions > 0 &&
        travel / divisions >= _minTickSpacing) {
      final activeTick = Colors.white.withValues(alpha: enabled ? 0.55 : 0.25);
      final inactiveTick = enabled
          ? activeColor.withValues(alpha: 0.28)
          : disabledActiveColor.withValues(alpha: 0.35);
      for (var i = 1; i < divisions; i++) {
        final tickX = thumbInset + travel * (i / divisions);
        if ((tickX - thumbX).abs() < _restThumbRadius + 2) {
          continue;
        }
        final isLeft = tickX < thumbX;
        canvas.drawCircle(
          Offset(tickX, centerY),
          _tickRadius,
          Paint()..color = (isLeft == ltr) ? activeTick : inactiveTick,
        );
      }
    }

    final thumbRadius =
        _restThumbRadius + (_activeThumbRadius - _restThumbRadius) * activation;
    final center = Offset(thumbX, centerY);

    // Soft press/drag halo ring.
    if (activation > 0 && enabled) {
      canvas.drawCircle(
        center,
        thumbRadius + _haloExtraRadius * activation,
        Paint()..color = activeColor.withValues(alpha: 0.16 * activation),
      );
    }

    // Elevated circular knob shadow.
    canvas.drawCircle(
      center.translate(0, 1.5),
      thumbRadius + 0.5,
      Paint()
        ..color = shadowColor.withValues(alpha: shadowColor.a * (enabled ? 1 : 0.5))
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
    );

    // Knob fill.
    canvas.drawCircle(
      center,
      thumbRadius,
      Paint()..color = enabled ? thumbColor : disabledInactiveColor,
    );

    // Crisp accent border ring for instant channel color identity.
    final ringWidth = 1.8 + 0.5 * activation;
    canvas.drawCircle(
      center,
      thumbRadius - ringWidth / 2,
      Paint()
        ..color = active
        ..style = PaintingStyle.stroke
        ..strokeWidth = ringWidth,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PrismSliderShape &&
          other.activeColor == activeColor &&
          other.inactiveColor == inactiveColor &&
          other.thumbColor == thumbColor &&
          other.disabledActiveColor == disabledActiveColor &&
          other.disabledInactiveColor == disabledInactiveColor &&
          other.shadowColor == shadowColor;

  @override
  int get hashCode => Object.hash(
        activeColor,
        inactiveColor,
        thumbColor,
        disabledActiveColor,
        disabledInactiveColor,
        shadowColor,
      );
}
