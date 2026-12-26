import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../core/protocol.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';

/// Formats a preset value compactly: `48.00 -> 48V`, `54.50 -> 54.5V`, `48.25 -> 48.25V`.
String formatPresetValue(double value, String unit) {
  final rounded = (value * 100).round() / 100.0;
  var text = rounded.toStringAsFixed(2);
  if (text.endsWith('.00')) {
    text = text.substring(0, text.length - 3);
  } else if (text.endsWith('0')) {
    text = text.substring(0, text.length - 1);
  }
  return '$text$unit';
}

String formatPresetVoltage(double value) => formatPresetValue(value, 'V');

String formatPresetCurrent(double value) => formatPresetValue(value, 'A');

Future<void> showVoltagePresetsDialog(
  BuildContext context, {
  int? focusIndex,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _QuickPresetsDialogBody(
      isCurrent: false,
      focusIndex: focusIndex,
    ),
  );
}

Future<void> showCurrentPresetsDialog(
  BuildContext context, {
  int? focusIndex,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _QuickPresetsDialogBody(
      isCurrent: true,
      focusIndex: focusIndex,
    ),
  );
}

class _QuickPresetsDialogBody extends ConsumerStatefulWidget {
  final bool isCurrent;
  final int? focusIndex;

  const _QuickPresetsDialogBody({
    required this.isCurrent,
    this.focusIndex,
  });

  @override
  ConsumerState<_QuickPresetsDialogBody> createState() =>
      _QuickPresetsDialogBodyState();
}

class _QuickPresetsDialogBodyState
    extends ConsumerState<_QuickPresetsDialogBody> {
  late final List<TextEditingController> _controllers;
  late final List<FocusNode> _focusNodes;
  String? _errorText;
  bool _saving = false;

  List<double> get _defaults =>
      widget.isCurrent ? kDefaultCurrentPresets : kDefaultVoltagePresets;

  String get _unit => widget.isCurrent ? 'A' : 'V';

  String get _label => widget.isCurrent ? '电流' : '电压';

  @override
  void initState() {
    super.initState();
    final settings = ref.read(settingsProvider);
    final presets =
        widget.isCurrent ? settings.currentPresets : settings.voltagePresets;
    _controllers = List.generate(_defaults.length, (i) {
      final v = i < presets.length ? presets[i] : _defaults[i];
      return TextEditingController(text: _formatForInput(v));
    });
    _focusNodes = List.generate(_defaults.length, (_) => FocusNode());

    final targetIdx = widget.focusIndex;
    if (targetIdx != null &&
        targetIdx >= 0 &&
        targetIdx < _focusNodes.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _focusNodes[targetIdx].requestFocus();
        final c = _controllers[targetIdx];
        c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
      });
    }
  }

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    for (final f in _focusNodes) {
      f.dispose();
    }
    super.dispose();
  }

  String _formatForInput(double value) {
    final rounded = (value * 100).round() / 100.0;
    var text = rounded.toStringAsFixed(2);
    if (text.endsWith('.00')) {
      return text.substring(0, text.length - 3);
    }
    if (text.endsWith('0')) {
      return text.substring(0, text.length - 1);
    }
    return text;
  }

  (double, double) _bounds(DeviceInfo info) =>
      widget.isCurrent ? (0.2, info.ioutMaxA) : (info.voutMinV, info.voutMaxV);

  double _currentTarget() {
    final draft = ref.read(controlDraftProvider);
    return widget.isCurrent ? draft.targetI : draft.targetV;
  }

  void _fillFromCurrent(int idx) {
    final (minVal, maxVal) = _bounds(ref.read(deviceInfoProvider));
    final clamped = _currentTarget().clamp(minVal, maxVal);
    setState(() {
      _controllers[idx].text = _formatForInput(clamped);
      _errorText = null;
    });
    HapticFeedback.selectionClick();
  }

  void _resetDefaults() {
    final (minVal, maxVal) = _bounds(ref.read(deviceInfoProvider));
    setState(() {
      for (var i = 0; i < _controllers.length; i++) {
        final v = _defaults[i].clamp(minVal, maxVal);
        _controllers[i].text = _formatForInput(v);
      }
      _errorText = null;
    });
  }

  Future<void> _save() async {
    final (minVal, maxVal) = _bounds(ref.read(deviceInfoProvider));
    final parsed = <double>[];

    for (var i = 0; i < _controllers.length; i++) {
      final raw = _controllers[i].text.trim();
      final val = double.tryParse(raw);
      if (val == null || !val.isFinite) {
        setState(() => _errorText = '第 ${i + 1} 组请输入合法的$_label数值');
        return;
      }
      if (val < minVal || val > maxVal) {
        setState(() => _errorText =
            '第 ${i + 1} 组$_label需在 ${minVal.toStringAsFixed(2)} ~ ${maxVal.toStringAsFixed(2)} $_unit 之间');
        return;
      }
      parsed.add((val * 100).round() / 100.0);
    }

    setState(() {
      _saving = true;
      _errorText = null;
    });
    final notifier = ref.read(settingsProvider.notifier);
    if (widget.isCurrent) {
      await notifier.saveCurrentPresets(parsed);
    } else {
      await notifier.saveVoltagePresets(parsed);
    }
    if (!mounted) return;
    HapticFeedback.lightImpact();
    showAppToast(context, '已保存 5 组快速设定$_label');
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final info = ref.watch(deviceInfoProvider);
    final (minVal, maxVal) = _bounds(info);
    final curTarget = ref.watch(
      controlDraftProvider.select(
        (c) => widget.isCurrent ? c.targetI : c.targetV,
      ),
    );
    final isCyber = ref.watch(
      settingsProvider.select((s) => s.seedTheme == SeedTheme.cyber),
    );
    final shadCs = ShadTheme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = widget.isCurrent
        ? (dark ? const Color(0xFF60A5FA) : const Color(0xFF1A73E8))
        : (dark ? const Color(0xFF34D399) : const Color(0xFF0F9D58));
    final dialogRadius = isCyber ? 8.0 : 20.0;

    return Dialog(
      backgroundColor: shadCs.card,
      surfaceTintColor: Colors.transparent,
      elevation: dark ? 16 : 8,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(dialogRadius),
        side: BorderSide(
          color: shadCs.border.withValues(alpha: dark ? 0.9 : 0.75),
        ),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: dark ? 0.18 : 0.12),
                      borderRadius: BorderRadius.circular(isCyber ? 6 : 10),
                    ),
                    child: Icon(
                      LucideIcons.slidersHorizontal,
                      size: 18,
                      color: accent,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '自定义快速设定$_label',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: shadCs.foreground,
                            height: 1.25,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '量程 ${minVal.toStringAsFixed(2)} ~ ${maxVal.toStringAsFixed(2)} $_unit · 当前 ${_formatForInput(curTarget)}$_unit',
                          style: kMonoStyle.copyWith(
                            fontSize: 11,
                            color: shadCs.mutedForeground,
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: 30,
                    height: 30,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      tooltip: '关闭',
                      icon: Icon(
                        LucideIcons.x,
                        size: 16,
                        color: shadCs.mutedForeground,
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // 5 preset rows
              for (var i = 0; i < _controllers.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                Row(
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: shadCs.muted,
                        borderRadius: BorderRadius.circular(isCyber ? 5 : 9),
                        border: Border.all(
                          color: shadCs.border.withValues(alpha: 0.7),
                        ),
                      ),
                      child: Text(
                        'P${i + 1}',
                        style: kMonoStyle.copyWith(
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                          color: shadCs.foreground,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _controllers[i],
                        focusNode: _focusNodes[i],
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(
                            RegExp(r'^\d*\.?\d{0,2}$'),
                          ),
                        ],
                        textAlign: TextAlign.right,
                        style: kMonoStyle.copyWith(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                        decoration: InputDecoration(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          suffixText: _unit,
                          suffixStyle: kMonoStyle.copyWith(
                            fontSize: 12,
                            color: shadCs.mutedForeground,
                          ),
                        ),
                        onTap: () {
                          final c = _controllers[i];
                          c.selection = TextSelection(
                            baseOffset: 0,
                            extentOffset: c.text.length,
                          );
                        },
                        onChanged: (_) {
                          if (_errorText != null) {
                            setState(() => _errorText = null);
                          }
                        },
                        onSubmitted: (_) {
                          if (i < _controllers.length - 1) {
                            _focusNodes[i + 1].requestFocus();
                          } else {
                            _save();
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 6),
                    Tooltip(
                      message: '填入当前目标$_label (${_formatForInput(curTarget)}$_unit)',
                      child: InkWell(
                        onTap: () => _fillFromCurrent(i),
                        borderRadius: BorderRadius.circular(isCyber ? 5 : 9),
                        child: Container(
                          height: 36,
                          padding: const EdgeInsets.symmetric(horizontal: 9),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: shadCs.muted.withValues(alpha: 0.7),
                            borderRadius: BorderRadius.circular(isCyber ? 5 : 9),
                            border: Border.all(
                              color: shadCs.border.withValues(alpha: 0.7),
                            ),
                          ),
                          child: Text(
                            '当前',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: shadCs.mutedForeground,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],

              if (_errorText != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: dark ? 0.18 : 0.1),
                    borderRadius: BorderRadius.circular(isCyber ? 6 : 9),
                  ),
                  child: Text(
                    _errorText!,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: dark ? Colors.red.shade300 : Colors.red.shade700,
                    ),
                  ),
                ),
              ] else ...[
                const SizedBox(height: 10),
                Text(
                  '点击监控台预设按钮仅快速调整数值，点击「下发」并确认后才会发送给电源；长按任意预设可快速修改。',
                  style: TextStyle(
                    fontSize: 11,
                    color: shadCs.mutedForeground,
                    height: 1.35,
                  ),
                ),
              ],

              const SizedBox(height: 14),

              // Footer actions
              Row(
                children: [
                  ShadButton.ghost(
                    size: ShadButtonSize.sm,
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    foregroundColor: shadCs.mutedForeground,
                    onPressed: _saving ? null : _resetDefaults,
                    child: const Text('恢复默认', style: TextStyle(fontSize: 12)),
                  ),
                  const Spacer(),
                  ShadButton.outline(
                    size: ShadButtonSize.sm,
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    onPressed:
                        _saving ? null : () => Navigator.of(context).pop(),
                    child: const Text('取消', style: TextStyle(fontSize: 12)),
                  ),
                  const SizedBox(width: 8),
                  ShadButton(
                    size: ShadButtonSize.sm,
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    enabled: !_saving,
                    onPressed: _save,
                    child: Text(
                      _saving ? '保存中...' : '保存',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
