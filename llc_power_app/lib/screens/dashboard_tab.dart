import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core/protocol.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
import '../ui/app_glyphs.dart';
import '../widgets/dac_control_panel.dart';
import '../widgets/hold_step_button.dart';
import '../widgets/live_sparkline.dart';
import '../widgets/motion_widgets.dart';
import '../widgets/prism_components.dart';
import '../widgets/thermal_fan_strip.dart';
import '../widgets/voltage_presets_dialog.dart';

class DashboardTab extends ConsumerStatefulWidget {
  final VoidCallback onOpenCalib;
  final bool isActive;
  final bool keyboardOpen;

  const DashboardTab({
    super.key,
    required this.onOpenCalib,
    this.isActive = true,
    this.keyboardOpen = false,
  });

  @override
  ConsumerState<DashboardTab> createState() => _DashboardTabState();
}

class _DashboardTabState extends ConsumerState<DashboardTab> {
  late final TextEditingController _vCtrl;
  late final TextEditingController _iCtrl;
  late final FocusNode _vFocus;
  late final FocusNode _iFocus;

  bool _fanExpanded = false;
  bool _headerTrendExpanded = true;
  int _mobileSubTab = 0; // 0: quick, 1: telemetry/adc, 2: params/comm
  int _selectedParamId = kParams.first.id;
  final TextEditingController _paramCtrl =
      TextEditingController(text: '${kParams.first.defaultValue}');
  final TextEditingController _mtuCtrl = TextEditingController(text: '247');

  int _auxIndex = 0; // Desktop aux dock: 0: fan_param, 1: dac, 2: comm
  int _desktopLowerTab = 0; // Desktop lower pane: 0=combo, 1=waveform, 2=logs
  int _logMode = 0; // Desktop log: 0=split, 1=raw, 2=event
  String _rawView = 'HEX'; // HEX | ASCII | BOTH
  bool _logPaused = false;

  int? _lastSyncedParamVal;

  @override
  void initState() {
    super.initState();
    final ctrl = ref.read(controlDraftProvider);
    _vCtrl = TextEditingController(text: ctrl.targetV.toStringAsFixed(2));
    _iCtrl = TextEditingController(text: ctrl.targetI.toStringAsFixed(2));
    _vFocus = FocusNode()
      ..addListener(() {
        if (mounted) {
          ref.read(controlDraftProvider.notifier).setEditing(v: _vFocus.hasFocus);
        }
      });
    _iFocus = FocusNode()
      ..addListener(() {
        if (mounted) {
          ref.read(controlDraftProvider.notifier).setEditing(i: _iFocus.hasFocus);
        }
      });
  }

  void _syncDraftText(TextEditingController controller, double value) {
    final parsed = double.tryParse(controller.text);
    if (parsed == null || (parsed - value).abs() > 1e-6) {
      controller.text = value.toStringAsFixed(2);
    }
  }

  @override
  void dispose() {
    _vFocus.dispose();
    _iFocus.dispose();
    _vCtrl.dispose();
    _iCtrl.dispose();
    _paramCtrl.dispose();
    _mtuCtrl.dispose();
    super.dispose();
  }

  Future<void> _exec(Future<void> Function() fn, [String? okMsg]) async {
    try {
      await fn();
      if (mounted && okMsg != null) {
        showAppToast(context, okMsg);
      }
    } catch (e) {
      if (mounted) {
        showAppToast(
          context,
          e.toString().replaceFirst('Exception: ', ''),
          isError: true,
        );
      }
    }
  }

  void _selectAll(TextEditingController c) {
    c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
  }

  Future<void> _requestPowerToggle(bool turnOn) async {
    final session = ref.read(powerSessionProvider);
    final ctrl = ref.read(controlDraftProvider);
    final tel = ref.read(telemetryProvider).raw;

    final ok = await showPrismModal<bool>(
      context: context,
      builder: (ctx) {
        final cs = ctx.colorScheme;
        final dark = cs.brightness == Brightness.dark;
        final accent =
            turnOn ? AppAccents.success(dark) : AppAccents.danger(dark);

        return SizedBox(
          width: 348,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    PrismIconPlate(
                      glyph: turnOn ? AppGlyphs.power : AppGlyphs.powerOff,
                      color: accent,
                      size: 36,
                      iconSize: 18,
                      radius: 10,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        turnOn ? '确认开启高压输出？' : '确认关闭高压输出？',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: cs.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  turnOn
                      ? '请确认负载接线安全，确认后将开启主输出。'
                      : '确认后将立即关断主输出并回到待机状态。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                PrismInsetBox(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 11,
                  ),
                  child: turnOn
                      ? Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              '当前设定目标',
                              style: TextStyle(
                                fontSize: 12,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            Text(
                              '${ctrl.targetV.toStringAsFixed(2)} V / ${ctrl.targetI.toStringAsFixed(2)} A',
                              style: kMonoStyle.copyWith(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: accent,
                              ),
                            ),
                          ],
                        )
                      : Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              '当前实测输出',
                              style: TextStyle(
                                fontSize: 12,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            Text(
                              '${tel.vout?.toStringAsFixed(2) ?? '--.--'} V / ${tel.iout?.toStringAsFixed(2) ?? '--.--'} A',
                              style: kMonoStyle.copyWith(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: accent,
                              ),
                            ),
                          ],
                        ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: PrismButton.outline(
                        label: '取消',
                        height: 38,
                        expand: true,
                        onPressed: () => Navigator.of(ctx).pop(false),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: PrismButton(
                        label: turnOn ? '确认开启 ON' : '确认关闭 OFF',
                        glyph: turnOn ? AppGlyphs.power : AppGlyphs.powerOff,
                        height: 38,
                        expand: true,
                        variant: turnOn
                            ? PrismButtonVariant.success
                            : PrismButtonVariant.destructive,
                        onPressed: () => Navigator.of(ctx).pop(true),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );

    if (ok == true && mounted) {
      HapticFeedback.heavyImpact();
      await _exec(() => session.setPower(turnOn));
    }
  }

  void _selectVoutPreset(double value) {
    final info = ref.read(deviceInfoProvider);
    final clamped = value.clamp(info.voutMinV, info.voutMaxV);
    HapticFeedback.selectionClick();
    ref.read(controlDraftProvider.notifier).setTargetV(clamped);
    _vCtrl.text = clamped.toStringAsFixed(2);
  }

  void _selectIoutPreset(double value) {
    final info = ref.read(deviceInfoProvider);
    final clamped = value.clamp(0.2, info.ioutMaxA);
    HapticFeedback.selectionClick();
    ref.read(controlDraftProvider.notifier).setTargetI(clamped);
    _iCtrl.text = clamped.toStringAsFixed(2);
  }

  Future<bool> _confirmViSend({
    required bool isCurrent,
    required double targetValue,
    required double calcDacV,
    required double? lastSentValue,
  }) async {
    final isRunning = ref.read(telemetryProvider).raw.isRunning;
    final unit = isCurrent ? 'A' : 'V';
    final label = isCurrent ? '限流电流' : '目标电压';
    final dacLabel = isCurrent ? 'DAC_CC' : 'DAC_CV';

    final ok = await showPrismModal<bool>(
      context: context,
      builder: (ctx) {
        final cs = ctx.colorScheme;
        final dark = cs.brightness == Brightness.dark;
        final accent =
            isCurrent ? AppAccents.current(dark) : AppAccents.voltage(dark);
        final warnColor = AppAccents.warning(dark);

        return SizedBox(
          width: 348,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    PrismIconPlate(
                      glyph: isCurrent ? AppGlyphs.gauge : AppGlyphs.bolt,
                      color: accent,
                      size: 36,
                      iconSize: 18,
                      radius: 10,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        '确认下发$label？',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: cs.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                PrismInsetBox(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '即将下发$label',
                            style: TextStyle(
                              fontSize: 12,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          Text(
                            '${targetValue.toStringAsFixed(2)} $unit',
                            style: kDisplayNumStyle.copyWith(
                              fontSize: 26,
                              height: 1.0,
                              color: accent,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '预估 $dacLabel',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          Text(
                            '${calcDacV.toStringAsFixed(4)} V',
                            style: kMonoStyle.copyWith(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: cs.onSurface,
                            ),
                          ),
                        ],
                      ),
                      if (lastSentValue != null) ...[
                        const SizedBox(height: 4),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              '上次已下发',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            Text(
                              '${lastSentValue.toStringAsFixed(2)} $unit',
                              style: kMonoStyle.copyWith(
                                fontSize: 11.5,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                if (isRunning) ...[
                  const SizedBox(height: 10),
                  PrismInsetBox(
                    radius: 10,
                    color: warnColor.withValues(alpha: dark ? 0.18 : 0.12),
                    borderColor: warnColor.withValues(alpha: 0.35),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    child: Row(
                      children: [
                        GlyphIcon(
                          AppGlyphs.warning,
                          size: 14,
                          color: warnColor,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '当前电源正在输出中，确认后将立即改变输出$label。',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: warnColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: PrismButton.outline(
                        label: '取消',
                        height: 38,
                        expand: true,
                        onPressed: () => Navigator.of(ctx).pop(false),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: PrismButton(
                        label: '确认下发',
                        height: 38,
                        expand: true,
                        onPressed: () => Navigator.of(ctx).pop(true),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
    return ok == true;
  }

  Future<void> _applyVout([double? override, bool confirm = true]) async {
    final parsed = override ?? double.tryParse(_vCtrl.text);
    if (parsed == null) {
      showAppToast(context, '请输入合法的电压数值', isError: true);
      return;
    }
    final info = ref.read(deviceInfoProvider);
    final clamped = parsed.clamp(info.voutMinV, info.voutMaxV);
    ref.read(controlDraftProvider.notifier).setTargetV(clamped);
    _vCtrl.text = clamped.toStringAsFixed(2);
    if (confirm) {
      final lastSentV = ref.read(controlDraftProvider).lastSentV;
      final calcCv = calcDacCvFromVout(
        clamped,
        voutMinV: info.voutMinV,
        voutMaxV: info.voutMaxV,
      );
      final ok = await _confirmViSend(
        isCurrent: false,
        targetValue: clamped,
        calcDacV: calcCv,
        lastSentValue: lastSentV,
      );
      if (!ok || !mounted) return;
    }
    HapticFeedback.lightImpact();
    await _exec(() => ref.read(powerSessionProvider).setVi(vout: clamped));
  }

  Future<void> _applyIout([double? override, bool confirm = true]) async {
    final parsed = override ?? double.tryParse(_iCtrl.text);
    if (parsed == null) {
      showAppToast(context, '请输入合法的电流数值', isError: true);
      return;
    }
    final info = ref.read(deviceInfoProvider);
    final clamped = parsed.clamp(0.2, info.ioutMaxA);
    ref.read(controlDraftProvider.notifier).setTargetI(clamped);
    _iCtrl.text = clamped.toStringAsFixed(2);
    if (confirm) {
      final lastSentI = ref.read(controlDraftProvider).lastSentI;
      final isenseMvPerA = ref.read(paramsProvider)[kParamIsenseMvPerA] ?? 100;
      final calcCc = calcDacCcFromIout(clamped, isenseMvPerA);
      final ok = await _confirmViSend(
        isCurrent: true,
        targetValue: clamped,
        calcDacV: calcCc,
        lastSentValue: lastSentI,
      );
      if (!ok || !mounted) return;
    }
    HapticFeedback.lightImpact();
    await _exec(() => ref.read(powerSessionProvider).setVi(iout: clamped));
  }

  void _stepV(double delta) {
    final info = ref.read(deviceInfoProvider);
    final ctrl = ref.read(controlDraftProvider);
    final cur = double.tryParse(_vCtrl.text) ?? ctrl.targetV;
    final next = (cur + delta).clamp(info.voutMinV, info.voutMaxV);
    ref.read(controlDraftProvider.notifier).setTargetV(next);
    _vCtrl.text = next.toStringAsFixed(2);
    if (ctrl.viAutoSend) {
      _exec(() => ref.read(powerSessionProvider).setVi(vout: next));
    }
  }

  void _stepI(double delta) {
    final info = ref.read(deviceInfoProvider);
    final ctrl = ref.read(controlDraftProvider);
    final cur = double.tryParse(_iCtrl.text) ?? ctrl.targetI;
    final next = (cur + delta).clamp(0.2, info.ioutMaxA);
    ref.read(controlDraftProvider.notifier).setTargetI(next);
    _iCtrl.text = next.toStringAsFixed(2);
    if (ctrl.viAutoSend) {
      _exec(() => ref.read(powerSessionProvider).setVi(iout: next));
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<ControlDraftState>(controlDraftProvider, (prev, next) {
      if (prev?.targetV != next.targetV) {
        _syncDraftText(_vCtrl, next.targetV);
      }
      if (prev?.targetI != next.targetI) {
        _syncDraftText(_iCtrl, next.targetI);
      }
    });
    final screenW = MediaQuery.sizeOf(context).width;
    if (screenW >= 1024) {
      return _buildDesktopLayout(context);
    }
    return _buildMobileLayout(context);
  }

  WaveformScaleMode _parseScaleMode(String raw) =>
      raw == 'overview' ? WaveformScaleMode.overview : WaveformScaleMode.detail;

  WaveformWindow _parseWindow(String raw) => switch (raw) {
        'all' => WaveformWindow.all,
        'w30' => WaveformWindow.w30,
        _ => WaveformWindow.w120,
      };

  // ========================================================================
  // MOBILE LAYOUT: Sticky Compact Header + Pill SegmentedControl Sub-Tabs
  // ========================================================================
  Widget _buildMobileLayout(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final keyboardOpen =
        widget.keyboardOpen || MediaQuery.viewInsetsOf(context).bottom > 100;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
            child: RepaintBoundary(
              child: Consumer(
                builder: (context, ref, _) {
                  final tel = widget.isActive
                      ? ref.watch(telemetryProvider.select((t) => t.display))
                      : ref.read(telemetryProvider).display;
                  final stats = widget.isActive
                      ? ref.watch(logsProvider.select((l) => l.stats))
                      : ref.read(logsProvider).stats;
                  final connected = widget.isActive
                      ? ref.watch(
                          connectionProvider.select((c) => c.status.connected),
                        )
                      : ref.read(connectionProvider).status.connected;
                  final otp01C = widget.isActive
                      ? ref.watch(
                          paramsProvider.select(
                            (p) => p[kParamOtpLimit01C] ?? 850,
                          ),
                        )
                      : (ref.read(paramsProvider)[kParamOtpLimit01C] ?? 850);
                  return _buildMobileStickyHeader(
                    context,
                    tel,
                    stats,
                    otp01C,
                    connected,
                    keyboardOpen,
                    cs,
                    dark,
                  );
                },
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: PrismSegmentBar<int>(
              height: 36,
              fontSize: 12,
              segments: const [
                (0, '快捷控压'),
                (1, '遥测 & ADC'),
                (2, '参数 & 通信'),
              ],
              value: _mobileSubTab,
              onChanged: (idx) => setState(() => _mobileSubTab = idx),
            ),
          ),
          Expanded(
            child: AnimatedTabStack(
              index: _mobileSubTab,
              children: [
                _buildMobileQuickControlTab(context, cs, dark),
                _buildMobileTelemetryAdcTab(context, cs, dark),
                _buildMobileParamsCommTab(context, cs),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMobileStickyHeader(
    BuildContext context,
    TelemetryData tel,
    CommStats stats,
    int otpLimit01C,
    bool connected,
    bool keyboardOpen,
    ColorScheme cs,
    bool dark,
  ) {
    final vColor = AppAccents.voltage(dark);
    final iColor = AppAccents.current(dark);
    final pColor = AppAccents.power(dark);
    final isRunning = tel.isRunning;
    final hasFault = tel.hasFault;
    final hasStaleTelemetry = !connected &&
        (tel.vout != null ||
            tel.iout != null ||
            tel.power != null ||
            tel.stateCode != 0);
    final liveBorderColor = !connected
        ? (hasStaleTelemetry
            ? AppAccents.warning(dark).withValues(alpha: dark ? 0.55 : 0.45)
            : null)
        : (hasFault
            ? AppAccents.danger(dark)
            : isRunning
                ? AppAccents.success(dark)
                : null);

    return PrismCard(
      radius: AppCorner.lg,
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 10),
      borderColor: liveBorderColor,
      borderWidth: liveBorderColor != null ? 1.5 : 1.0,
      shadows: (connected && liveBorderColor != null)
          ? [
              BoxShadow(
                color: liveBorderColor.withValues(alpha: dark ? 0.25 : 0.16),
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
            ]
          : null,
      child: Column(
        children: [
          Opacity(
            opacity: hasStaleTelemetry ? 0.58 : 1.0,
            child: Row(
              children: [
                Expanded(
                  child: _CompactReadout(
                    label: '实测电压',
                    value: tel.vout != null
                        ? tel.vout!.toStringAsFixed(2).padLeft(5, '0')
                        : '--.--',
                    unit: 'V',
                    color: vColor,
                  ),
                ),
                Container(
                  width: 0.8,
                  height: 30,
                  color: cs.onSurface.withValues(alpha: 0.1),
                ),
                Expanded(
                  child: _CompactReadout(
                    label: '实测电流',
                    value: tel.iout != null
                        ? tel.iout!.toStringAsFixed(2).padLeft(5, '0')
                        : '--.--',
                    unit: 'A',
                    color: iColor,
                  ),
                ),
                Container(
                  width: 0.8,
                  height: 30,
                  color: cs.onSurface.withValues(alpha: 0.1),
                ),
                Expanded(
                  child: _CompactReadout(
                    label: '实时功率',
                    value: tel.power != null
                        ? tel.power!.toStringAsFixed(1).padLeft(5, '0')
                        : '---.-',
                    unit: 'W',
                    color: pColor,
                  ),
                ),
              ],
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            child: (_headerTrendExpanded && !keyboardOpen)
                ? Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Consumer(
                      builder: (_, ref, _) {
                        final history = widget.isActive
                            ? ref.watch(
                                telemetryProvider.select((t) => t.history),
                              )
                            : ref.read(telemetryProvider).history;
                        final info = widget.isActive
                            ? ref.watch(deviceInfoProvider)
                            : ref.read(deviceInfoProvider);
                        final targetV = widget.isActive
                            ? ref.watch(
                                controlDraftProvider.select((c) => c.targetV),
                              )
                            : ref.read(controlDraftProvider).targetV;
                        final targetI = widget.isActive
                            ? ref.watch(
                                controlDraftProvider.select((c) => c.targetI),
                              )
                            : ref.read(controlDraftProvider).targetI;
                        final (scaleRaw, windowRaw, trendTall) = ref.watch(
                          settingsProvider.select(
                            (s) => (
                              s.trendScaleMode,
                              s.trendWindow,
                              s.trendTall,
                            ),
                          ),
                        );
                        final scaleMode = _parseScaleMode(scaleRaw);
                        final trendWindow = _parseWindow(windowRaw);
                        final telNotifier =
                            ref.read(telemetryProvider.notifier);
                        final settingsNotifier =
                            ref.read(settingsProvider.notifier);
                        final overviewV = trendWindow == WaveformWindow.all
                            ? telNotifier.buildTrendChannel(isCurrent: false)
                            : null;
                        final overviewI = trendWindow == WaveformWindow.all
                            ? telNotifier.buildTrendChannel(isCurrent: true)
                            : null;
                        return Opacity(
                          opacity: hasStaleTelemetry ? 0.65 : 1.0,
                          child: InlineLiveTrendStrip(
                            history: history,
                            overviewVout: overviewV,
                            overviewIout: overviewI,
                            voutMaxV: info.voutMaxV,
                            ioutMaxA: info.ioutMaxA,
                            targetV: targetV,
                            targetI: targetI,
                            scaleMode: scaleMode,
                            onScaleModeChanged: (m) =>
                                settingsNotifier.saveTrendPreferences(
                              scaleMode: m.name,
                            ),
                            window: trendWindow,
                            onWindowChanged: (w) =>
                                settingsNotifier.saveTrendPreferences(
                              window: w.name,
                            ),
                            expanded: trendTall,
                            onExpandedChanged: (e) =>
                                settingsNotifier.saveTrendPreferences(tall: e),
                            dark: dark,
                          ),
                        );
                      },
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            child: !keyboardOpen
                ? Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Opacity(
                      opacity: hasStaleTelemetry ? 0.68 : 1.0,
                      child: ThermalFanStrip(
                        ta: tel.ta,
                        tb: tel.tb,
                        fan: tel.fan,
                        fanManual: tel.fanManual,
                        otpLimit01C: otpLimit01C,
                        isOtpFault: tel.faults.contains('OTP'),
                        dark: dark,
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              if (hasStaleTelemetry) ...[
                PrismBadge(
                  label: '离线',
                  color: AppAccents.warning(dark),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                ),
                const SizedBox(width: 5),
              ],
              Flexible(
                child: PrismBadge(
                  label: tel.hasFault ? tel.faults.join('/') : tel.state,
                  color: !connected
                      ? cs.onSurfaceVariant
                      : tel.hasFault
                          ? AppAccents.danger(dark)
                          : (tel.stateCode == 2
                              ? AppAccents.success(dark)
                              : tel.stateCode == 1
                                  ? AppAccents.warning(dark)
                                  : cs.onSurfaceVariant),
                  mono: true,
                  leading: Container(
                    width: 6.5,
                    height: 6.5,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: !connected
                          ? cs.outline
                          : tel.stateCode == 2
                              ? AppAccents.success(dark)
                              : tel.stateCode == 3
                                  ? AppAccents.danger(dark)
                                  : tel.stateCode == 1
                                      ? AppAccents.warning(dark)
                                      : cs.outline,
                    ),
                  ),
                ),
              ),
              if (!hasStaleTelemetry) ...[
                const SizedBox(width: 5),
                PrismBadge(
                  label: tel.ccMode ? 'CC' : 'CV',
                  color: tel.ccMode ? AppAccents.warning(dark) : cs.primary,
                  mono: true,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                ),
              ],
              const Spacer(),
              PrismIconBtn(
                glyph: AppGlyphs.chart,
                size: 28,
                iconSize: 15,
                tonal: true,
                selected: _headerTrendExpanded && !keyboardOpen,
                tooltip: _headerTrendExpanded ? '收起实时趋势图' : '展开实时趋势图',
                onPressed: () => setState(
                  () => _headerTrendExpanded = !_headerTrendExpanded,
                ),
              ),
              const SizedBox(width: 6),
              if (isRunning)
                PrismButton.destructive(
                  label: '关闭 OFF',
                  glyph: AppGlyphs.powerOff,
                  height: 32,
                  fontSize: 11,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  onPressed: () => _requestPowerToggle(false),
                )
              else
                PrismButton.success(
                  label: '开启 ON',
                  glyph: AppGlyphs.power,
                  height: 32,
                  fontSize: 11,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  onPressed: () => _requestPowerToggle(true),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMobileQuickControlTab(
    BuildContext context,
    ColorScheme cs,
    bool dark,
  ) {
    final bottomPad = context.bottomInset + 20;
    return Consumer(
      builder: (context, ref, _) {
        final info = ref.watch(deviceInfoProvider);
        final ctrl = ref.watch(controlDraftProvider);
        final isenseMvPerA = ref.watch(
          paramsProvider.select((p) => p[kParamIsenseMvPerA] ?? 100),
        );
        final session = ref.read(powerSessionProvider);
        return ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(14, 2, 14, bottomPad),
          children: [
            Row(
              children: [
                PressRegion(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    ref.read(controlDraftProvider.notifier).toggleViAutoSend();
                  },
                  shape: AppShape.full,
                  fill: ctrl.viAutoSend
                      ? cs.primaryContainer
                      : cs.surfaceContainerHighest.withValues(alpha: 0.72),
                  overlay: PressRegion.pressOverlay,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 6,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        GlyphIcon(
                          ctrl.viAutoSend ? AppGlyphs.bolt : AppGlyphs.touch,
                          size: 13,
                          color: ctrl.viAutoSend
                              ? cs.onPrimaryContainer
                              : cs.onSurfaceVariant,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          ctrl.viAutoSend ? '松手即下发: 开' : '松手即下发: 关',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: ctrl.viAutoSend
                                ? cs.onPrimaryContainer
                                : cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const Spacer(),
                PrismButton.outline(
                  label: '清故障',
                  glyph: AppGlyphs.rotateCcw,
                  height: 30,
                  fontSize: 11,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    _exec(() => session.sysAction(kSysActClearFault), '已清故障');
                  },
                ),
                const SizedBox(width: 6),
                PrismButton.outline(
                  label: '校零',
                  height: 30,
                  fontSize: 11,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    _exec(
                      () => session.sysAction(kSysActCalZero),
                      '空载电流校零完成',
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 10),
            _buildViControlCard(info, isenseMvPerA, cs, dark),
            const SizedBox(height: 10),
            PrismCard(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              child: Column(
                children: [
                  Row(
                    children: [
                      PressRegion(
                        onTap: () =>
                            setState(() => _fanExpanded = !_fanExpanded),
                        shape: AppShape.sm,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              GlyphIcon(
                                AppGlyphs.fan,
                                size: 15,
                                color: AppAccents.current(dark),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '风扇 PWM',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.bold,
                                  color: cs.onSurface,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '${ctrl.fanDuty}%',
                                style: kDisplayNumStyle.copyWith(
                                  fontSize: 16,
                                  height: 1.0,
                                  color: cs.primary,
                                ),
                              ),
                              const SizedBox(width: 4),
                              GlyphIcon(
                                _fanExpanded
                                    ? Glyphs.chevronDown
                                    : Glyphs.chevronForward,
                                size: 13,
                                color: cs.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const Spacer(),
                      PrismButton.outline(
                        label: '自动',
                        height: 28,
                        fontSize: 11,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        onPressed: () => _exec(() async {
                          await session.setFan(false, 0);
                          ref
                              .read(controlDraftProvider.notifier)
                              .markUserCfgDirty();
                        }),
                      ),
                      const SizedBox(width: 6),
                      PrismButton(
                        label: '手动',
                        height: 28,
                        fontSize: 11,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        onPressed: () => _exec(() async {
                          await session.setFan(true, ctrl.fanDuty);
                          ref
                              .read(controlDraftProvider.notifier)
                              .markUserCfgDirty();
                        }),
                      ),
                    ],
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    child: _fanExpanded
                        ? Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: PrismSlider(
                              min: 0,
                              max: 100,
                              divisions: 100,
                              value: ctrl.fanDuty.toDouble(),
                              label: '${ctrl.fanDuty}%',
                              onChanged: (v) => ref
                                  .read(controlDraftProvider.notifier)
                                  .setFanDuty(v.round()),
                              onChangeEnd: (v) {
                                if (ctrl.viAutoSend) {
                                  _exec(() => session.setFan(true, v.round()));
                                }
                              },
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildMobileTelemetryAdcTab(
    BuildContext context,
    ColorScheme cs,
    bool dark,
  ) {
    final bottomPad = context.bottomInset + 20;
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(14, 2, 14, bottomPad),
      children: [
        RepaintBoundary(
          child: Consumer(
            builder: (context, ref, _) {
              final tel = widget.isActive
                  ? ref.watch(telemetryProvider.select((t) => t.raw))
                  : ref.read(telemetryProvider).raw;
              final adc = widget.isActive
                  ? ref.watch(telemetryProvider.select((t) => t.adcRaw))
                  : ref.read(telemetryProvider).adcRaw;
              final info = widget.isActive
                  ? ref.watch(deviceInfoProvider)
                  : ref.read(deviceInfoProvider);
              final vddaMv = widget.isActive
                  ? ref.watch(
                      paramsProvider.select((p) => p[kParamVddaMv] ?? 3300),
                    )
                  : (ref.read(paramsProvider)[kParamVddaMv] ?? 3300);
              return _buildTelemetryAdcCard(
                tel,
                adc,
                info,
                vddaMv,
                cs,
                dark,
                isDesktop: false,
              );
            },
          ),
        ),
        const SizedBox(height: 12),
        PrismCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '底层 DAC 直调 (0 ~ 2.5V)',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.bold,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(height: 10),
              DacControlPanel(onOpenCalib: widget.onOpenCalib),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMobileParamsCommTab(BuildContext context, ColorScheme cs) {
    final bottomPad = context.bottomInset + 20;
    return Consumer(
      builder: (context, ref, _) {
        final pv = widget.isActive
            ? ref.watch(paramsProvider)
            : ref.read(paramsProvider);
        final status = widget.isActive
            ? ref.watch(connectionProvider.select((c) => c.status))
            : ref.read(connectionProvider).status;
        final liveParamVal = pv[_selectedParamId];
        if (liveParamVal != null && liveParamVal != _lastSyncedParamVal) {
          _lastSyncedParamVal = liveParamVal;
          _paramCtrl.text = '$liveParamVal';
        }

        return ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(14, 2, 14, bottomPad),
          children: [
            PrismCard(child: _buildParamCalibSection(pv, cs)),
            const SizedBox(height: 12),
            PrismCard(child: _buildCommMtuSection(status, cs)),
          ],
        );
      },
    );
  }

  // ========================================================================
  // DESKTOP LAYOUT (width >= 1024): Adaptive Left Workbench + Fixed Right Rail
  // ========================================================================
  Widget _buildDesktopLayout(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final pv = widget.isActive
        ? ref.watch(paramsProvider)
        : ref.read(paramsProvider);
    final info = widget.isActive
        ? ref.watch(deviceInfoProvider)
        : ref.read(deviceInfoProvider);
    final liveParamVal = pv[_selectedParamId];
    if (liveParamVal != null && liveParamVal != _lastSyncedParamVal) {
      _lastSyncedParamVal = liveParamVal;
      _paramCtrl.text = '$liveParamVal';
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final rightWidth = constraints.maxWidth >= 1220
              ? 396.0
              : (constraints.maxWidth >= 1020 ? 368.0 : 340.0);

          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    RepaintBoundary(
                      child: Consumer(
                        builder: (_, ref, _) {
                          final tel = widget.isActive
                              ? ref.watch(
                                  telemetryProvider.select((t) => t.display),
                                )
                              : ref.read(telemetryProvider).display;
                          final hist = widget.isActive
                              ? ref.watch(
                                  telemetryProvider.select((t) => t.history),
                                )
                              : ref.read(telemetryProvider).history;
                          final stats = widget.isActive
                              ? ref.watch(logsProvider.select((l) => l.stats))
                              : ref.read(logsProvider).stats;
                          final connected = widget.isActive
                              ? ref.watch(
                                  connectionProvider
                                      .select((c) => c.status.connected),
                                )
                              : ref.read(connectionProvider).status.connected;
                          return _buildDesktopKpiRow(
                            tel,
                            info,
                            stats,
                            hist,
                            connected,
                            cs,
                            dark,
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 10),
                    RepaintBoundary(
                      child: Consumer(
                        builder: (_, ref, _) {
                          final tel = widget.isActive
                              ? ref
                                  .watch(telemetryProvider.select((t) => t.raw))
                              : ref.read(telemetryProvider).raw;
                          final adc = widget.isActive
                              ? ref.watch(
                                  telemetryProvider.select((t) => t.adcRaw),
                                )
                              : ref.read(telemetryProvider).adcRaw;
                          return _buildTelemetryAdcCard(
                            tel,
                            adc,
                            info,
                            pv[kParamVddaMv] ?? 3300,
                            cs,
                            dark,
                            isDesktop: true,
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: RepaintBoundary(
                        child: _buildDesktopLowerWorkspace(info, cs, dark),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(
                width: rightWidth,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Keep master power ON/OFF always pinned for safety.
                    Consumer(
                      builder: (_, ref, _) {
                        final tel = widget.isActive
                            ? ref.watch(telemetryProvider.select((t) => t.raw))
                            : ref.read(telemetryProvider).raw;
                        final connected = widget.isActive
                            ? ref.watch(
                                connectionProvider
                                    .select((c) => c.status.connected),
                              )
                            : ref.read(connectionProvider).status.connected;
                        return _buildMasterPowerCard(
                          tel,
                          cs,
                          dark,
                          connected: connected,
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    // Scroll V/I controls and aux tools together so aux never
                    // gets crushed into a ~100px peephole on 840px-tall windows.
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _buildViControlCard(
                              info,
                              pv[kParamIsenseMvPerA] ?? 100,
                              cs,
                              dark,
                            ),
                            const SizedBox(height: 10),
                            _buildDesktopAuxCard(pv, cs, scrollable: false),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  // ======================== Shared Widgets ========================

  Widget _buildDesktopKpiRow(
    TelemetryData tel,
    DeviceInfo info,
    CommStats stats,
    List<HistoryPoint> hist,
    bool connected,
    ColorScheme cs,
    bool dark,
  ) {
    final vColor = AppAccents.voltage(dark);
    final iColor = AppAccents.current(dark);
    final pColor = AppAccents.power(dark);

    final vSpan = (info.voutMaxV - info.voutMinV).clamp(1.0, 1000.0);
    final vPct = tel.vout != null
        ? ((tel.vout! - info.voutMinV) / vSpan).clamp(0.0, 1.0)
        : 0.0;
    final iPct = tel.iout != null
        ? (tel.iout! / info.ioutMaxA.clamp(1.0, 1000.0)).clamp(0.0, 1.0)
        : 0.0;

    final recentHist =
        hist.length > 80 ? hist.sublist(hist.length - 80) : hist;
    final vSpark = recentHist.map((e) => e.vout).toList(growable: false);
    final iSpark = recentHist.map((e) => e.iout).toList(growable: false);

    final hasStaleTelemetry = !connected &&
        (tel.vout != null ||
            tel.iout != null ||
            tel.power != null ||
            tel.stateCode != 0);
    final statusBorder = !connected
        ? (hasStaleTelemetry
            ? AppAccents.warning(dark).withValues(alpha: dark ? 0.55 : 0.45)
            : null)
        : (tel.hasFault
            ? AppAccents.danger(dark)
            : tel.isRunning
                ? AppAccents.success(dark)
                : null);

    final cards = [
      _KpiCard(
        title: '实测输出电压',
        glyph: AppGlyphs.bolt,
        accent: vColor,
        value: tel.vout != null
            ? tel.vout!.toStringAsFixed(2).padLeft(5, '0')
            : '--.--',
        unit: 'V',
        sparkline: MiniSparkline(values: vSpark, color: vColor, height: 22),
        footer: Row(
          children: [
            Expanded(
              child: PrismProgressBar(value: vPct, height: 4, color: vColor),
            ),
            const SizedBox(width: 6),
            Consumer(
              builder: (_, ref, _) {
                final targetV = widget.isActive
                    ? ref.watch(controlDraftProvider.select((c) => c.targetV))
                    : ref.read(controlDraftProvider).targetV;
                return Text(
                  '设定 ${targetV.toStringAsFixed(1)}V',
                  style: kMonoStyle.copyWith(
                    fontSize: 10,
                    color: cs.onSurfaceVariant,
                  ),
                );
              },
            ),
          ],
        ),
      ),
      _KpiCard(
        title: '实测输出电流',
        glyph: AppGlyphs.activity,
        accent: iColor,
        value: tel.iout != null
            ? tel.iout!.toStringAsFixed(2).padLeft(5, '0')
            : '--.--',
        unit: 'A',
        sparkline: MiniSparkline(values: iSpark, color: iColor, height: 22),
        footer: Row(
          children: [
            Expanded(
              child: PrismProgressBar(value: iPct, height: 4, color: iColor),
            ),
            const SizedBox(width: 6),
            Consumer(
              builder: (_, ref, _) {
                final targetI = widget.isActive
                    ? ref.watch(controlDraftProvider.select((c) => c.targetI))
                    : ref.read(controlDraftProvider).targetI;
                return Text(
                  '限流 ${targetI.toStringAsFixed(1)}A',
                  style: kMonoStyle.copyWith(
                    fontSize: 10,
                    color: cs.onSurfaceVariant,
                  ),
                );
              },
            ),
          ],
        ),
      ),
      _KpiCard(
        title: '实时输出功率',
        glyph: AppGlyphs.speed,
        accent: pColor,
        value: tel.power != null
            ? tel.power!.toStringAsFixed(1).padLeft(5, '0')
            : '---.-',
        unit: 'W',
        footer: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '工作模式',
              style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant),
            ),
            PrismBadge(
              label: tel.ccMode ? 'CC 限流' : 'CV 恒压',
              color: tel.ccMode ? AppAccents.warning(dark) : cs.primary,
            ),
          ],
        ),
      ),
      PrismCard(
        radius: AppCorner.lg,
        padding: const EdgeInsets.all(12),
        borderColor: statusBorder,
        borderWidth: statusBorder != null ? 1.5 : 1.0,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Text(
                  '电源运行状态',
                  style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: PrismBadge(
                      label: !connected
                          ? (hasStaleTelemetry ? '离线 · 冻结' : '未连接')
                          : (tel.hasFault ? tel.faults.join('/') : '系统正常'),
                      color: !connected
                          ? (hasStaleTelemetry
                              ? AppAccents.warning(dark)
                              : cs.onSurfaceVariant)
                          : (tel.hasFault
                              ? AppAccents.danger(dark)
                              : AppAccents.success(dark)),
                    ),
                  ),
                ),
              ],
            ),
            Row(
              children: [
                PulseStatusDot(
                  size: 8,
                  pulse: connected && tel.isRunning,
                  color: !connected
                      ? cs.outline
                      : (tel.stateCode == 2
                          ? AppAccents.success(dark)
                          : tel.stateCode == 3
                              ? AppAccents.danger(dark)
                              : tel.stateCode == 1
                                  ? AppAccents.warning(dark)
                                  : cs.outline),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    tel.state,
                    overflow: TextOverflow.ellipsis,
                    style: kDisplayNumStyle.copyWith(
                      fontSize: 26,
                      letterSpacing: 0.8,
                      height: 1.0,
                      color: cs.onSurface,
                    ),
                  ),
                ),
              ],
            ),
            Text(
              '帧计数 RX ${stats.rxCount} · CRC错 ${stats.crcErrors}',
              style: kMonoStyle.copyWith(
                fontSize: 10,
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    ];

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 124),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < cards.length; i++) ...[
              if (i > 0) const SizedBox(width: 10),
              Expanded(child: cards[i]),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildMasterPowerCard(
    TelemetryData tel,
    ColorScheme cs,
    bool dark, {
    bool connected = true,
  }) {
    final session = ref.read(powerSessionProvider);
    final isRunning = tel.isRunning;
    final hasFault = tel.hasFault;
    final stateBadgeColor = !connected
        ? cs.onSurfaceVariant
        : (hasFault
            ? AppAccents.danger(dark)
            : isRunning
                ? AppAccents.success(dark)
                : cs.onSurfaceVariant);
    final stateBadgeLabel = !connected
        ? '未连接'
        : (hasFault ? '故障' : (isRunning ? '输出中' : '已待机'));

    return PrismCard(
      borderColor: (connected && isRunning)
          ? AppAccents.success(dark).withValues(alpha: dark ? 0.55 : 0.45)
          : null,
      child: Column(
        children: [
          Row(
            children: [
              Text(
                '主输出控制',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(width: 8),
              PrismBadge(label: stateBadgeLabel, color: stateBadgeColor),
              const Spacer(),
              PrismButton.outline(
                label: '清故障',
                glyph: AppGlyphs.rotateCcw,
                height: 28,
                fontSize: 11,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                onPressed: () =>
                    _exec(() => session.sysAction(kSysActClearFault), '已清故障'),
              ),
              const SizedBox(width: 6),
              PrismButton.outline(
                label: '电流校零',
                height: 28,
                fontSize: 11,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                onPressed: () =>
                    _exec(() => session.sysAction(kSysActCalZero), '空载电流校零完成'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: isRunning
                    ? PrismButton.tonal(
                        label: '开启中 ON',
                        glyph: AppGlyphs.power,
                        height: 38,
                        expand: true,
                        backgroundColor: AppAccents.success(dark)
                            .withValues(alpha: dark ? 0.22 : 0.14),
                        foregroundColor: AppAccents.success(dark),
                        onPressed: () => _requestPowerToggle(true),
                      )
                    : PrismButton(
                        label: '开启输出 ON',
                        glyph: AppGlyphs.power,
                        height: 38,
                        expand: true,
                        backgroundColor: AppAccents.success(dark),
                        foregroundColor: Colors.white,
                        onPressed: () => _requestPowerToggle(true),
                      ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: isRunning
                    ? PrismButton.destructive(
                        label: '紧急关闭 OFF',
                        glyph: AppGlyphs.powerOff,
                        height: 38,
                        expand: true,
                        onPressed: () => _requestPowerToggle(false),
                      )
                    : PrismButton.outline(
                        label: '关闭输出 OFF',
                        glyph: AppGlyphs.powerOff,
                        height: 38,
                        expand: true,
                        foregroundColor: cs.onSurfaceVariant,
                        onPressed: () => _requestPowerToggle(false),
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildQuickPresetSection({
    required String title,
    required List<double> presets,
    required double currentTarget,
    required Color accentColor,
    required String Function(double) formatLabel,
    required void Function(double) onSelect,
    required void Function(int? focusIndex) onEdit,
    required ColorScheme cs,
    required bool dark,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.bold,
                color: cs.onSurface,
              ),
            ),
            const Spacer(),
            Tooltip(
              message: '编辑 5 组自定义快速设定',
              child: PressRegion(
                onTap: () => onEdit(null),
                shape: AppShape.full,
                fill: cs.surfaceContainerHighest.withValues(alpha: 0.72),
                overlay: PressRegion.pressOverlay,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      GlyphIcon(
                        AppGlyphs.sliders,
                        size: 11.5,
                        color: cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '快速设定',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            for (var idx = 0; idx < presets.length; idx++) ...[
              if (idx > 0) const SizedBox(width: 5),
              Expanded(
                child: Builder(
                  builder: (_) {
                    final v = presets[idx];
                    final active = (currentTarget - v).abs() < 0.01;
                    return Tooltip(
                      message: 'P${idx + 1}: 点击填入，长按编辑',
                      child: GestureDetector(
                        onLongPress: () => onEdit(idx),
                        child: PressRegion(
                          onTap: () => onSelect(v),
                          shape: AppShape.all(10),
                          overlay: PressRegion.pressOverlay,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            height: 31,
                            alignment: Alignment.center,
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            decoration: ShapeDecoration(
                              color: active
                                  ? accentColor.withValues(
                                      alpha: dark ? 0.22 : 0.14,
                                    )
                                  : cs.surfaceContainerHighest
                                      .withValues(alpha: 0.65),
                              shape: AppShape.all(10).copyWith(
                                side: BorderSide(
                                  color: active
                                      ? accentColor.withValues(alpha: 0.78)
                                      : cs.onSurface.withValues(alpha: 0.07),
                                  width: active ? 1.2 : 0.7,
                                ),
                              ),
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                formatLabel(v),
                                style: kMonoStyle.copyWith(
                                  fontSize: 11.5,
                                  fontWeight: active
                                      ? FontWeight.bold
                                      : FontWeight.w600,
                                  color: active ? accentColor : cs.onSurface,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 2),
      ],
    );
  }

  Widget _buildViControlCard(
    DeviceInfo info,
    int isenseMvPerA,
    ColorScheme cs,
    bool dark,
  ) {
    final ctrl = ref.watch(controlDraftProvider);
    final (vPresets, iPresets) = ref.watch(
      settingsProvider.select((s) => (s.voltagePresets, s.currentPresets)),
    );
    final previewV = double.tryParse(_vCtrl.text) ?? ctrl.targetV;
    final previewI = double.tryParse(_iCtrl.text) ?? ctrl.targetI;
    final calcCv = calcDacCvFromVout(
      previewV,
      voutMinV: info.voutMinV,
      voutMaxV: info.voutMaxV,
    );
    final calcCc = calcDacCcFromIout(previewI, isenseMvPerA);
    final vColor = AppAccents.voltage(dark);
    final iColor = AppAccents.current(dark);

    return PrismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildQuickPresetSection(
            title: '目标电压 (VOUT)',
            presets: vPresets,
            currentTarget: ctrl.targetV,
            accentColor: vColor,
            formatLabel: formatPresetVoltage,
            onSelect: _selectVoutPreset,
            onEdit: (idx) => showVoltagePresetsDialog(context, focusIndex: idx),
            cs: cs,
            dark: dark,
          ),
          const SizedBox(height: 4),
          PrismSlider(
            min: info.voutMinV,
            max: info.voutMaxV,
            accentColor: vColor,
            value: ctrl.targetV.clamp(info.voutMinV, info.voutMaxV),
            onChanged: (v) {
              ref.read(controlDraftProvider.notifier).setTargetV(v);
              _vCtrl.text = v.toStringAsFixed(2);
            },
            onChangeEnd: (v) {
              if (ctrl.viAutoSend) _applyVout(v, false);
            },
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              HoldStepButton(
                glyph: AppGlyphs.remove,
                tooltip: '-0.1V (长按连续步进)',
                onStep: () => _stepV(-0.1),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: PrismTextField(
                  controller: _vCtrl,
                  focusNode: _vFocus,
                  height: 36,
                  radius: 10,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  textAlign: TextAlign.center,
                  style: kDisplayNumStyle.copyWith(
                    fontSize: 21,
                    letterSpacing: 0.6,
                  ),
                  onTap: () => _selectAll(_vCtrl),
                  onChanged: (text) {
                    final parsed = double.tryParse(text);
                    if (parsed != null) {
                      ref
                          .read(controlDraftProvider.notifier)
                          .setTargetV(parsed);
                    } else {
                      setState(() {});
                    }
                  },
                  onSubmitted: (_) => _applyVout(),
                ),
              ),
              const SizedBox(width: 6),
              HoldStepButton(
                glyph: AppGlyphs.add,
                tooltip: '+0.1V (长按连续步进)',
                onStep: () => _stepV(0.1),
              ),
              const SizedBox(width: 6),
              PrismButton(
                label: '下发',
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                onPressed: () => _applyVout(),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Consumer(
            builder: (_, ref, _) {
              final (dacCv, adcCvRaw) = widget.isActive
                  ? ref.watch(
                      telemetryProvider
                          .select((t) => (t.raw.dacCv, t.adcRaw.dacCv)),
                    )
                  : (
                      ref.read(telemetryProvider).raw.dacCv,
                      ref.read(telemetryProvider).adcRaw.dacCv,
                    );
              final vddaMv = widget.isActive
                  ? ref.watch(
                      paramsProvider.select((p) => p[kParamVddaMv] ?? 3300),
                    )
                  : (ref.read(paramsProvider)[kParamVddaMv] ?? 3300);
              final adcV =
                  adcCvRaw != null ? (adcCvRaw * vddaMv) / 4095000.0 : null;
              return Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                runSpacing: 4,
                children: [
                  Text(
                    '计算: ${calcCv.toStringAsFixed(4)}V',
                    style: kMonoStyle.copyWith(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: vColor,
                    ),
                  ),
                  PrismBadge(
                    label: adcV != null
                        ? '回采: ${adcV.toStringAsFixed(3)}V'
                        : '回采: -.---V',
                    color: cs.primary,
                    mono: true,
                    fontSize: 10,
                  ),
                  Text(
                    ctrl.appliedV != null
                        ? (ctrl.isVDirty
                            ? '生效: ${ctrl.appliedV!.toStringAsFixed(2)}V (未下发)'
                            : '生效: ${ctrl.appliedV!.toStringAsFixed(2)}V')
                        : (dacCv != null
                            ? '当前: ${dacCv.toStringAsFixed(3)}V'
                            : '当前: -.---V'),
                    style: kMonoStyle.copyWith(
                      fontSize: 10.5,
                      fontWeight:
                          ctrl.isVDirty ? FontWeight.w700 : FontWeight.normal,
                      color: ctrl.isVDirty
                          ? AppAccents.warning(dark)
                          : cs.onSurfaceVariant,
                    ),
                  ),
                ],
              );
            },
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 11),
            child: PrismDivider(),
          ),
          _buildQuickPresetSection(
            title: '限流电流 (IOUT)',
            presets: iPresets,
            currentTarget: ctrl.targetI,
            accentColor: iColor,
            formatLabel: formatPresetCurrent,
            onSelect: _selectIoutPreset,
            onEdit: (idx) => showCurrentPresetsDialog(context, focusIndex: idx),
            cs: cs,
            dark: dark,
          ),
          const SizedBox(height: 4),
          PrismSlider(
            min: 0.2,
            max: info.ioutMaxA,
            accentColor: iColor,
            value: ctrl.targetI.clamp(0.2, info.ioutMaxA),
            onChanged: (v) {
              ref.read(controlDraftProvider.notifier).setTargetI(v);
              _iCtrl.text = v.toStringAsFixed(2);
            },
            onChangeEnd: (v) {
              if (ctrl.viAutoSend) _applyIout(v, false);
            },
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              HoldStepButton(
                glyph: AppGlyphs.remove,
                tooltip: '-0.5A (长按连续步进)',
                onStep: () => _stepI(-0.5),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: PrismTextField(
                  controller: _iCtrl,
                  focusNode: _iFocus,
                  height: 36,
                  radius: 10,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  textAlign: TextAlign.center,
                  style: kDisplayNumStyle.copyWith(
                    fontSize: 21,
                    letterSpacing: 0.6,
                  ),
                  onTap: () => _selectAll(_iCtrl),
                  onChanged: (text) {
                    final parsed = double.tryParse(text);
                    if (parsed != null) {
                      ref
                          .read(controlDraftProvider.notifier)
                          .setTargetI(parsed);
                    } else {
                      setState(() {});
                    }
                  },
                  onSubmitted: (_) => _applyIout(),
                ),
              ),
              const SizedBox(width: 6),
              HoldStepButton(
                glyph: AppGlyphs.add,
                tooltip: '+0.5A (长按连续步进)',
                onStep: () => _stepI(0.5),
              ),
              const SizedBox(width: 6),
              PrismButton(
                label: '下发',
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                onPressed: () => _applyIout(),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Consumer(
            builder: (_, ref, _) {
              final (dacCc, adcCcRaw) = widget.isActive
                  ? ref.watch(
                      telemetryProvider
                          .select((t) => (t.raw.dacCc, t.adcRaw.dacCc)),
                    )
                  : (
                      ref.read(telemetryProvider).raw.dacCc,
                      ref.read(telemetryProvider).adcRaw.dacCc,
                    );
              final vddaMv = widget.isActive
                  ? ref.watch(
                      paramsProvider.select((p) => p[kParamVddaMv] ?? 3300),
                    )
                  : (ref.read(paramsProvider)[kParamVddaMv] ?? 3300);
              final adcV =
                  adcCcRaw != null ? (adcCcRaw * vddaMv) / 4095000.0 : null;
              return Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                runSpacing: 4,
                children: [
                  Text(
                    '计算: ${calcCc.toStringAsFixed(4)}V',
                    style: kMonoStyle.copyWith(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: iColor,
                    ),
                  ),
                  PrismBadge(
                    label: adcV != null
                        ? '回采: ${adcV.toStringAsFixed(3)}V'
                        : '回采: -.---V',
                    color: cs.primary,
                    mono: true,
                    fontSize: 10,
                  ),
                  Text(
                    ctrl.appliedI != null
                        ? (ctrl.isIDirty
                            ? '生效: ${ctrl.appliedI!.toStringAsFixed(2)}A (未下发)'
                            : '生效: ${ctrl.appliedI!.toStringAsFixed(2)}A')
                        : (dacCc != null
                            ? '当前: ${dacCc.toStringAsFixed(3)}V'
                            : '当前: -.---V'),
                    style: kMonoStyle.copyWith(
                      fontSize: 10.5,
                      fontWeight:
                          ctrl.isIDirty ? FontWeight.w700 : FontWeight.normal,
                      color: ctrl.isIDirty
                          ? AppAccents.warning(dark)
                          : cs.onSurfaceVariant,
                    ),
                  ),
                ],
              );
            },
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 6),
            child: PrismDivider(),
          ),
          Consumer(
            builder: (_, ref, _) {
              final connected = widget.isActive
                  ? ref.watch(
                      connectionProvider.select((c) => c.status.connected),
                    )
                  : ref.read(connectionProvider).status.connected;
              final dispV = ctrl.appliedV ?? ctrl.targetV;
              final dispI = ctrl.appliedI ?? ctrl.targetI;
              return Tooltip(
                message: '仅待机态 (STANDBY) 可写入 Flash，上电保持关断输出',
                child: PrismInsetBox(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 5,
                  ),
                  color: ctrl.configDirty
                      ? AppAccents.warning(dark)
                          .withValues(alpha: dark ? 0.14 : 0.08)
                      : null,
                  borderColor: ctrl.configDirty
                      ? AppAccents.warning(dark)
                          .withValues(alpha: dark ? 0.38 : 0.28)
                      : null,
                  child: Row(
                    children: [
                      GlyphIcon(
                        AppGlyphs.save,
                        size: 13,
                        color: ctrl.configDirty
                            ? AppAccents.warning(dark)
                            : cs.primary,
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: '上电默认 ',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: cs.onSurface,
                                ),
                              ),
                              TextSpan(
                                text:
                                    '${dispV.toStringAsFixed(2)}V / ${dispI.toStringAsFixed(2)}A',
                                style: kMonoStyle.copyWith(
                                  fontSize: 10,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (ctrl.configDirty) ...[
                        const SizedBox(width: 4),
                        PrismBadge(
                          label: '未存',
                          color: AppAccents.warning(dark),
                          fontSize: 9,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1.5,
                          ),
                        ),
                      ],
                      const SizedBox(width: 6),
                      PrismButton.outline(
                        label: '设置',
                        height: 24,
                        fontSize: 10.5,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        onPressed: () => _showBootDefaultDialog(info),
                      ),
                      const SizedBox(width: 4),
                      PrismButton.tonal(
                        label: '存当前',
                        height: 24,
                        fontSize: 10.5,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        onPressed:
                            connected ? _saveCurrentAsBootDefault : null,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _saveCurrentAsBootDefault() async {
    final connected = ref.read(connectionProvider).status.connected;
    if (!connected) {
      showAppToast(context, '请先连接设备', isError: true);
      return;
    }
    final isStandby = ref.read(telemetryProvider).raw.isStandby;
    if (!isStandby) {
      showAppToast(
        context,
        '请先关闭输出进入待机态 (STANDBY) 再写入 Flash',
        isError: true,
      );
      return;
    }
    final ctrl = ref.read(controlDraftProvider);
    final vStr = (ctrl.appliedV ?? ctrl.targetV).toStringAsFixed(2);
    final iStr = (ctrl.appliedI ?? ctrl.targetI).toStringAsFixed(2);
    await _exec(() async {
      await ref.read(powerSessionProvider).sysAction(kSysActSaveUserCfg);
      ref.read(controlDraftProvider.notifier).markUserCfgSaved();
    }, '已保存上电默认：$vStr V / $iStr A');
  }

  Future<void> _showBootDefaultDialog(DeviceInfo info) async {
    final ctrl = ref.read(controlDraftProvider);
    final result = await showPrismModal<(double, double)>(
      context: context,
      builder: (_) => _BootDefaultDialogBody(
        info: info,
        initialV: ctrl.appliedV ?? ctrl.targetV,
        initialI: ctrl.appliedI ?? ctrl.targetI,
        draftV: ctrl.targetV,
        draftI: ctrl.targetI,
        selectAll: _selectAll,
      ),
    );

    if (result == null || !mounted) return;
    final connected = ref.read(connectionProvider).status.connected;
    if (!connected) {
      showAppToast(context, '请先连接设备', isError: true);
      return;
    }
    if (!ref.read(telemetryProvider).raw.isStandby) {
      showAppToast(
        context,
        '请先关闭输出进入待机态 (STANDBY) 再写入 Flash',
        isError: true,
      );
      return;
    }
    final (bootV, bootI) = result;
    await _exec(() async {
      final session = ref.read(powerSessionProvider);
      await session.setVi(vout: bootV, iout: bootI);
      await session.sysAction(kSysActSaveUserCfg);
      ref.read(controlDraftProvider.notifier).markUserCfgSaved();
    }, '上电默认已保存：${bootV.toStringAsFixed(2)} V / ${bootI.toStringAsFixed(2)} A');
  }

  Widget _buildDesktopAuxCard(
    Map<int, int> pv,
    ColorScheme cs, {
    bool scrollable = true,
  }) {
    final content = SmoothSwitchTransition(
      child: KeyedSubtree(
        key: ValueKey('aux_$_auxIndex'),
        child: switch (_auxIndex) {
          0 => _buildFanAndParamSection(pv, cs),
          1 => DacControlPanel(onOpenCalib: widget.onOpenCalib),
          _ => Consumer(
              builder: (_, ref, _) {
                final status = ref.watch(
                  connectionProvider.select((c) => c.status),
                );
                return _buildCommMtuSection(status, cs);
              },
            ),
        },
      ),
    );

    return PrismCard(
      child: Column(
        mainAxisSize: scrollable ? MainAxisSize.max : MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PrismSegmentBar<int>(
            height: 32,
            fontSize: 11,
            segments: const [
              (0, '风扇/标定'),
              (1, '底层 DAC'),
              (2, '通信/MTU'),
            ],
            value: _auxIndex,
            onChanged: (idx) => setState(() => _auxIndex = idx),
          ),
          const SizedBox(height: 10),
          if (scrollable)
            Expanded(child: SingleChildScrollView(child: content))
          else
            content,
        ],
      ),
    );
  }

  Widget _buildTelemetryAdcCard(
    TelemetryData tel,
    AdcRawData adc,
    DeviceInfo info,
    int vddaMv,
    ColorScheme cs,
    bool dark, {
    required bool isDesktop,
  }) {
    final liveDcvMv = adc.dacCv != null
        ? ((adc.dacCv! * vddaMv) / 4095.0).round()
        : info.dcvMv;
    final liveDccMv = adc.dacCc != null
        ? ((adc.dacCc! * vddaMv) / 4095.0).round()
        : info.dccMv;

    final hwTiles = [
      _MiniInfoTile(
        label: '温度 TA / TB',
        glyph: AppGlyphs.thermometer,
        iconColor: AppAccents.danger(dark),
        value:
            '${tel.ta != null ? '${tel.ta!.toStringAsFixed(1)}°' : '--'} / '
            '${tel.tb != null ? '${tel.tb!.toStringAsFixed(1)}°' : '--'}',
      ),
      _MiniInfoTile(
        label: '风扇 PWM',
        glyph: AppGlyphs.fan,
        iconColor: AppAccents.current(dark),
        value:
            '${tel.fan != null ? '${tel.fan}%' : '--%'} (${tel.fanManual ? '手动' : '自动'})',
      ),
      _MiniInfoTile(
        label: 'DAC_CV / CC 设定',
        glyph: AppGlyphs.sliders,
        iconColor: AppAccents.voltage(dark),
        value:
            '${tel.dacCv?.toStringAsFixed(3) ?? '-.---'} / ${tel.dacCc?.toStringAsFixed(3) ?? '-.---'}V',
      ),
      _MiniInfoTile(
        label: 'ADC 回采 CV / CC',
        glyph: AppGlyphs.chip,
        iconColor: cs.primary,
        value: '$liveDcvMv / $liveDccMv mV',
      ),
    ];

    final adcTiles = [
      _AdcTile('CH0 VOUT', 'PA7', adc.vout, vddaMv),
      _AdcTile('CH1 DAC_CV', 'PA5', adc.dacCv, vddaMv),
      _AdcTile('CH2 IOUT', 'PA6', adc.iout, vddaMv),
      _AdcTile('CH3 DAC_CC', 'PA4', adc.dacCc, vddaMv),
      _AdcTile('CH4 TEMP_A', 'PB0', adc.tempA, vddaMv),
      _AdcTile('CH5 TEMP_B', 'PB1', adc.tempB, vddaMv),
    ];

    return PrismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '详细遥测与 12-bit 原始 ADC (0x85)',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: cs.onSurface,
                      ),
                    ),
                    if (isDesktop)
                      Text(
                        '量程 ${info.voutMinV.toStringAsFixed(2)}~${info.voutMaxV.toStringAsFixed(2)}V · '
                        '${info.ioutMaxA.toStringAsFixed(1)}A · I0=${info.izero}',
                        style: kMonoStyle.copyWith(
                          fontSize: 10.5,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              PrismButton.tonal(
                label: '读 ADC',
                height: 28,
                fontSize: 11,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                onPressed: () => _exec(
                  () =>
                      ref.read(powerSessionProvider).sysAction(kSysActGetAdcRaw),
                ),
              ),
            ],
          ),
          if (!isDesktop) ...[
            const SizedBox(height: 4),
            Text(
              '量程 ${info.voutMinV.toStringAsFixed(2)}~${info.voutMaxV.toStringAsFixed(2)}V · '
              '${info.ioutMaxA.toStringAsFixed(1)}A · I0=${info.izero}',
              style: kMonoStyle.copyWith(
                fontSize: 10.5,
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 10),
          if (isDesktop)
            LayoutBuilder(
              builder: (_, box) {
                final wideHw = box.maxWidth >= 600;
                final wideAdc = box.maxWidth >= 660;
                return Column(
                  children: [
                    if (wideHw)
                      Row(
                        children: [
                          for (var i = 0; i < hwTiles.length; i++) ...[
                            if (i > 0) const SizedBox(width: 8),
                            Expanded(child: hwTiles[i]),
                          ],
                        ],
                      )
                    else ...[
                      Row(
                        children: [
                          Expanded(child: hwTiles[0]),
                          const SizedBox(width: 8),
                          Expanded(child: hwTiles[1]),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(child: hwTiles[2]),
                          const SizedBox(width: 8),
                          Expanded(child: hwTiles[3]),
                        ],
                      ),
                    ],
                    const SizedBox(height: 8),
                    if (wideAdc)
                      Row(
                        children: [
                          for (var i = 0; i < adcTiles.length; i++) ...[
                            if (i > 0) const SizedBox(width: 8),
                            Expanded(child: adcTiles[i]),
                          ],
                        ],
                      )
                    else ...[
                      Row(
                        children: [
                          Expanded(child: adcTiles[0]),
                          const SizedBox(width: 8),
                          Expanded(child: adcTiles[1]),
                          const SizedBox(width: 8),
                          Expanded(child: adcTiles[2]),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(child: adcTiles[3]),
                          const SizedBox(width: 8),
                          Expanded(child: adcTiles[4]),
                          const SizedBox(width: 8),
                          Expanded(child: adcTiles[5]),
                        ],
                      ),
                    ],
                  ],
                );
              },
            )
          else ...[
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 2.35,
              children: hwTiles,
            ),
            const SizedBox(height: 8),
            GridView.count(
              crossAxisCount: 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 1.55,
              children: adcTiles,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDesktopTrendStrip(DeviceInfo info, bool dark) {
    return Consumer(
      builder: (_, ref, _) {
        final history = widget.isActive
            ? ref.watch(telemetryProvider.select((t) => t.history))
            : ref.read(telemetryProvider).history;
        final targetV = widget.isActive
            ? ref.watch(controlDraftProvider.select((c) => c.targetV))
            : ref.read(controlDraftProvider).targetV;
        final targetI = widget.isActive
            ? ref.watch(controlDraftProvider.select((c) => c.targetI))
            : ref.read(controlDraftProvider).targetI;
        final (scaleRaw, windowRaw, trendTall) = ref.watch(
          settingsProvider.select(
            (s) => (s.trendScaleMode, s.trendWindow, s.trendTall),
          ),
        );
        final scaleMode = _parseScaleMode(scaleRaw);
        final trendWindow = _parseWindow(windowRaw);
        final telNotifier = ref.read(telemetryProvider.notifier);
        final settingsNotifier = ref.read(settingsProvider.notifier);
        final overviewV = trendWindow == WaveformWindow.all
            ? telNotifier.buildTrendChannel(isCurrent: false)
            : null;
        final overviewI = trendWindow == WaveformWindow.all
            ? telNotifier.buildTrendChannel(isCurrent: true)
            : null;
        return InlineLiveTrendStrip(
          history: history,
          overviewVout: overviewV,
          overviewIout: overviewI,
          voutMaxV: info.voutMaxV,
          ioutMaxA: info.ioutMaxA,
          targetV: targetV,
          targetI: targetI,
          scaleMode: scaleMode,
          onScaleModeChanged: (m) =>
              settingsNotifier.saveTrendPreferences(scaleMode: m.name),
          window: trendWindow,
          onWindowChanged: (w) =>
              settingsNotifier.saveTrendPreferences(window: w.name),
          expanded: trendTall,
          onExpandedChanged: (e) =>
              settingsNotifier.saveTrendPreferences(tall: e),
          dark: dark,
        );
      },
    );
  }

  Widget _buildDesktopExpandedWaveform(
    DeviceInfo info,
    ColorScheme cs,
    bool dark,
  ) {
    return Consumer(
      builder: (_, ref, _) {
        final history = widget.isActive
            ? ref.watch(telemetryProvider.select((t) => t.history))
            : ref.read(telemetryProvider).history;
        final targetV = widget.isActive
            ? ref.watch(controlDraftProvider.select((c) => c.targetV))
            : ref.read(controlDraftProvider).targetV;
        final targetI = widget.isActive
            ? ref.watch(controlDraftProvider.select((c) => c.targetI))
            : ref.read(controlDraftProvider).targetI;
        final (scaleRaw, windowRaw) = ref.watch(
          settingsProvider.select((s) => (s.trendScaleMode, s.trendWindow)),
        );
        final isOverview = _parseScaleMode(scaleRaw) == WaveformScaleMode.overview;
        final win = _parseWindow(windowRaw);
        final src = switch (win) {
          WaveformWindow.w30 => history.length > 30
              ? history.sublist(history.length - 30)
              : history,
          WaveformWindow.w120 => history.length > 120
              ? history.sublist(history.length - 120)
              : history,
          WaveformWindow.all => history,
        };
        final vChan = downsampleHistoryChannel(
          src,
          valueOf: (p) => p.vout,
          maxPoints: 260,
        );
        final iChan = downsampleHistoryChannel(
          src,
          valueOf: (p) => p.iout,
          maxPoints: 260,
        );
        final vColor = AppAccents.voltage(dark);
        final iColor = AppAccents.current(dark);

        String statLabel(WaveformChannelData ch, String unit) {
          if (ch.isEmpty || ch.minValue == null || ch.maxValue == null) {
            return '等待采样...';
          }
          return '范围 ${ch.minValue!.toStringAsFixed(2)} ~ ${ch.maxValue!.toStringAsFixed(2)} $unit';
        }

        Widget chartBox({
          required String title,
          required WaveformChannelData ch,
          required Color color,
          required String unit,
          required double? target,
          required double maxOverride,
          required double minSpan,
        }) {
          return Expanded(
            child: PrismInsetBox(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text(
                        title,
                        style: kMonoStyle.copyWith(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: color,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          statLabel(ch, unit),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: kMonoStyle.copyWith(
                            fontSize: 10.5,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                      if (target != null)
                        Text(
                          '目标 ${target.toStringAsFixed(2)} $unit',
                          style: kMonoStyle.copyWith(
                            fontSize: 10,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (_, box) => MiniSparkline(
                        values: ch.values,
                        color: color,
                        height: box.maxHeight.clamp(48.0, 260.0),
                        strokeWidth: 1.9,
                        yMinOverride: isOverview ? 0.0 : null,
                        yMaxOverride: isOverview ? maxOverride : null,
                        minSpan: minSpan,
                        clampNonNegative: true,
                        targetValue: target,
                        showMidGrid: true,
                        showBounds: true,
                        unit: unit,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        return LayoutBuilder(
          builder: (_, box) {
            final chartRow = Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                chartBox(
                  title: 'VOUT 波形',
                  ch: vChan,
                  color: vColor,
                  unit: 'V',
                  target: targetV,
                  maxOverride: info.voutMaxV > 10 ? info.voutMaxV : 10,
                  minSpan: isOverview ? 1.0 : 0.05,
                ),
                const SizedBox(width: 10),
                chartBox(
                  title: 'IOUT 波形',
                  ch: iChan,
                  color: iColor,
                  unit: 'A',
                  target: targetI,
                  maxOverride: info.ioutMaxA > 1 ? info.ioutMaxA : 1,
                  minSpan: isOverview ? 0.5 : 0.02,
                ),
              ],
            );
            if (box.maxHeight < 210) {
              return SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildDesktopTrendStrip(info, dark),
                    const SizedBox(height: 8),
                    SizedBox(height: 140, child: chartRow),
                  ],
                ),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildDesktopTrendStrip(info, dark),
                const SizedBox(height: 8),
                Expanded(child: chartRow),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildDesktopLogBody(LogsState logsState, ColorScheme cs, bool dark) {
    final stats = logsState.stats;
    if (_logMode == 0) {
      return Row(
        children: [
          Expanded(
            flex: 7,
            child: _LogBox(
              title: '原始收发 (Raw TX/RX)',
              badge: 'TX ${stats.txCount} · RX ${stats.rxCount}',
              child: _buildRawLogList(logsState.rawLogs, cs, dark),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 5,
            child: _LogBox(
              title: '系统事件 (ACK/诊断)',
              badge: 'CRC_ERR ${stats.crcErrors}',
              child: _buildEventLogList(logsState.logs, cs, dark),
            ),
          ),
        ],
      );
    }
    if (_logMode == 1) {
      return _LogBox(
        title: '串口 / BLE 原始收发 (Raw TX / RX)',
        badge: 'TX ${stats.txCount} · RX ${stats.rxCount}',
        child: _buildRawLogList(logsState.rawLogs, cs, dark),
      );
    }
    return _LogBox(
      title: '系统事件 (ACK / 诊断)',
      badge: 'CRC_ERR ${stats.crcErrors}',
      child: _buildEventLogList(logsState.logs, cs, dark),
    );
  }

  Widget _buildDesktopLowerWorkspace(
    DeviceInfo info,
    ColorScheme cs,
    bool dark,
  ) {
    final showLogs = _desktopLowerTab != 1;
    return PrismCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 216,
                    child: PrismSegmentBar<int>(
                      height: 30,
                      fontSize: 11,
                      segments: const [
                        (0, '波形+日志'),
                        (1, '实时波形'),
                        (2, '通信日志'),
                      ],
                      value: _desktopLowerTab,
                      onChanged: (v) => setState(() => _desktopLowerTab = v),
                    ),
                  ),
                  if (showLogs) ...[
                    SizedBox(
                      width: 176,
                      child: PrismSegmentBar<int>(
                        height: 28,
                        fontSize: 10.5,
                        segments: const [
                          (0, '分栏'),
                          (1, '收发'),
                          (2, '事件'),
                        ],
                        value: _logMode,
                        onChanged: (v) => setState(() => _logMode = v),
                      ),
                    ),
                    if (_logMode != 2)
                      PrismFilterChip(
                        label: _rawView == 'BOTH' ? 'Hex+Asc' : _rawView,
                        selected: true,
                        height: 26,
                        mono: true,
                        onTap: () {
                          setState(() {
                            _rawView = _rawView == 'HEX'
                                ? 'ASCII'
                                : (_rawView == 'ASCII' ? 'BOTH' : 'HEX');
                          });
                        },
                      ),
                  ],
                ],
              ),
              Consumer(
                builder: (_, ref, _) {
                  final stats = (widget.isActive && !_logPaused)
                      ? ref.watch(logsProvider.select((l) => l.stats))
                      : ref.read(logsProvider).stats;
                  final historyCount = ref.watch(
                    telemetryProvider.select((t) => t.historyCount),
                  );
                  return Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (showLogs)
                        Text(
                          'TX ${stats.txBytes}B · RX ${stats.rxBytes}B',
                          style: kMonoStyle.copyWith(
                            fontSize: 10.5,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      PrismButton.outline(
                        label: '导出CSV($historyCount)',
                        glyph: AppGlyphs.download,
                        height: 28,
                        fontSize: 10.5,
                        padding: const EdgeInsets.symmetric(horizontal: 9),
                        onPressed: historyCount == 0
                            ? null
                            : () => _exec(() async {
                                final csv = ref
                                    .read(telemetryProvider.notifier)
                                    .exportHistoryCsv();
                                final path = await ref
                                    .read(csvExportServiceProvider)
                                    .shareCsv('llc_telemetry.csv', csv);
                                ref
                                    .read(logsProvider.notifier)
                                    .addLog('CSV 已导出: $path', LogLevel.ok);
                                if (mounted) {
                                  showAppToast(context, '已导出 CSV: $path');
                                }
                              }),
                      ),
                      if (showLogs) ...[
                        PrismIconBtn(
                          glyph: _logPaused ? AppGlyphs.play : AppGlyphs.pause,
                          size: 28,
                          iconSize: 14,
                          tonal: true,
                          tooltip: _logPaused ? '继续' : '暂停',
                          onPressed: () =>
                              setState(() => _logPaused = !_logPaused),
                        ),
                        PrismIconBtn(
                          glyph: AppGlyphs.trash,
                          size: 28,
                          iconSize: 14,
                          tonal: true,
                          tooltip: '清空',
                          onPressed: () {
                            final logsNotifier = ref.read(logsProvider.notifier);
                            if (_logMode == 1) {
                              logsNotifier.clear('raw');
                            } else if (_logMode == 2) {
                              logsNotifier.clear('main');
                            } else {
                              logsNotifier.clear('raw');
                              logsNotifier.clear('main');
                            }
                          },
                        ),
                      ],
                    ],
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: SmoothSwitchTransition(
              child: KeyedSubtree(
                key: ValueKey('lower_${_desktopLowerTab}_$_logMode'),
                child: switch (_desktopLowerTab) {
                  0 => LayoutBuilder(
                      builder: (_, box) {
                        final logsWidget = Consumer(
                          builder: (_, ref, _) {
                            final logsState = (widget.isActive && !_logPaused)
                                ? ref.watch(logsProvider)
                                : ref.read(logsProvider);
                            return _buildDesktopLogBody(logsState, cs, dark);
                          },
                        );
                        if (box.maxHeight < 190) {
                          return SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _buildDesktopTrendStrip(info, dark),
                                const SizedBox(height: 8),
                                SizedBox(height: 160, child: logsWidget),
                              ],
                            ),
                          );
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _buildDesktopTrendStrip(info, dark),
                            const SizedBox(height: 8),
                            Expanded(child: logsWidget),
                          ],
                        );
                      },
                    ),
                  1 => _buildDesktopExpandedWaveform(info, cs, dark),
                  _ => Consumer(
                      builder: (_, ref, _) {
                        final logsState = (widget.isActive && !_logPaused)
                            ? ref.watch(logsProvider)
                            : ref.read(logsProvider);
                        return _buildDesktopLogBody(logsState, cs, dark);
                      },
                    ),
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFanAndParamSection(Map<int, int> pv, ColorScheme cs) {
    final session = ref.read(powerSessionProvider);
    final fanDuty = ref.watch(controlDraftProvider.select((c) => c.fanDuty));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '风扇占空比 (25 kHz PWM)',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            Text(
              '$fanDuty%',
              style: kMonoStyle.copyWith(
                fontWeight: FontWeight.bold,
                color: cs.primary,
              ),
            ),
          ],
        ),
        PrismSlider(
          min: 0,
          max: 100,
          divisions: 100,
          value: fanDuty.toDouble(),
          label: '$fanDuty%',
          onChanged: (v) =>
              ref.read(controlDraftProvider.notifier).setFanDuty(v.round()),
        ),
        Row(
          children: [
            Expanded(
              child: PrismButton.tonal(
                label: '自动温控',
                height: 32,
                expand: true,
                onPressed: () => _exec(() => session.setFan(false, 0)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: PrismButton(
                label: '设手动 $fanDuty%',
                height: 32,
                expand: true,
                onPressed: () => _exec(() => session.setFan(true, fanDuty)),
              ),
            ),
          ],
        ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 11),
          child: PrismDivider(),
        ),
        _buildParamCalibSection(pv, cs),
      ],
    );
  }

  Widget _buildParamCalibSection(Map<int, int> pv, ColorScheme cs) {
    final session = ref.read(powerSessionProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '在线参数标定',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.bold,
            color: cs.onSurface,
          ),
        ),
        const SizedBox(height: 8),
        PrismDropdown<int>(
          value: _selectedParamId,
          items: [
            for (final p in kParams)
              (
                p.id,
                '[0x${p.id.toRadixString(16).padLeft(2, '0').toUpperCase()}] ${p.name}',
                '默认 ${p.defaultValue} ${p.unit}',
              ),
          ],
          onChanged: (pid) {
            final def = kParams.firstWhere((e) => e.id == pid);
            final cached = pv[pid] ?? def.defaultValue;
            setState(() {
              _selectedParamId = pid;
              _lastSyncedParamVal = cached;
              _paramCtrl.text = '$cached';
            });
          },
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: PrismTextField(
                controller: _paramCtrl,
                height: 34,
                radius: 10,
                keyboardType: const TextInputType.numberWithOptions(
                  signed: true,
                  decimal: false,
                ),
                textAlign: TextAlign.right,
                onTap: () => _selectAll(_paramCtrl),
                style: kMonoStyle.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 6),
            PrismButton.tonal(
              label: '读取',
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              onPressed: () => _exec(() => session.paramGet(_selectedParamId)),
            ),
            const SizedBox(width: 6),
            PrismButton(
              label: '写入',
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              onPressed: () {
                final v = int.tryParse(_paramCtrl.text.trim());
                if (v == null) {
                  showAppToast(context, '请输入整数参数值', isError: true);
                  return;
                }
                _exec(() async {
                  await session.paramSet(_selectedParamId, v);
                  ref.read(controlDraftProvider.notifier).markUserCfgDirty();
                }, '参数已写入 RAM（保存开机默认请点下方按钮）');
              },
            ),
          ],
        ),
        const SizedBox(height: 10),
        Consumer(
          builder: (_, ref, _) {
            final dirty = ref.watch(
              controlDraftProvider.select((c) => c.configDirty),
            );
            final connected = ref.watch(
              connectionProvider.select((c) => c.status.connected),
            );
            final dark = cs.brightness == Brightness.dark;
            return Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                PrismButton.tonal(
                  label: dirty ? '保存为开机默认 *' : '保存为开机默认',
                  glyph: AppGlyphs.save,
                  height: 30,
                  fontSize: 11,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  onPressed: !connected
                      ? null
                      : () => _exec(() async {
                            await session.sysAction(kSysActSaveUserCfg);
                            ref
                                .read(controlDraftProvider.notifier)
                                .markUserCfgSaved();
                          }, '已保存当前参数与开机 V/I 到 Flash'),
                ),
                PrismButton.outline(
                  label: '同步设备',
                  glyph: AppGlyphs.refresh,
                  height: 30,
                  fontSize: 11,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  onPressed: !connected
                      ? null
                      : () => _exec(
                            () => ref
                                .read(connectionProvider.notifier)
                                .syncFromDevice(forceOverwriteDraft: true),
                            '已从下位机重新同步',
                          ),
                ),
                PrismButton.outline(
                  label: '恢复默认',
                  glyph: AppGlyphs.rotateCcw,
                  height: 30,
                  fontSize: 11,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  onPressed: !connected
                      ? null
                      : () => _exec(() async {
                            await session.sysAction(kSysActResetUserCfg);
                            await ref
                                .read(connectionProvider.notifier)
                                .syncFromDevice(forceOverwriteDraft: true);
                          }, '已恢复默认保护阈值与开机 V/I'),
                ),
                if (dirty)
                  PrismBadge(
                    label: '未存Flash',
                    color: AppAccents.warning(dark),
                    fontSize: 10,
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildCommMtuSection(ConnectionStatus status, ColorScheme cs) {
    final session = ref.read(powerSessionProvider);
    final connNotifier = ref.read(connectionProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '通信周期与 BLE MTU',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.bold,
            color: cs.onSurface,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          '自动遥测推送周期 (CMD 0x07)',
          style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (final item in const [
              (100, '100ms'),
              (250, '250ms'),
              (500, '500ms'),
              (0, '停止'),
            ])
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: PrismButton.tonal(
                    label: item.$2,
                    height: 30,
                    fontSize: 11,
                    padding: EdgeInsets.zero,
                    expand: true,
                    onPressed: () => _exec(() => session.setStream(item.$1)),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        PrismInsetBox(
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'BLE MTU 管理',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: cs.onSurface,
                    ),
                  ),
                  PrismButton.tonal(
                    label: '读取 MTU',
                    height: 26,
                    fontSize: 10.5,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    onPressed: () => _exec(() async {
                      final res = await connNotifier.readBleMtu();
                      _mtuCtrl.text = '${res['ble_mtu']}';
                      if (mounted) {
                        showAppToast(
                          context,
                          '设备 MTU=${res['ble_mtu']}B，最大载荷=${res['ble_max_payload']}B',
                        );
                      }
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _MtuStatTile(
                      label: 'ATT_MTU',
                      value: status.connected && status.bleMtu != null
                          ? '${status.bleMtu} B'
                          : '--',
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _MtuStatTile(
                      label: '最大载荷',
                      value: status.connected
                          ? '${status.bleMaxPayload} B'
                          : '--',
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _MtuStatTile(
                      label: '发送分片',
                      value: status.connected ? '${status.bleTxChunk} B' : '--',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: PrismButton.outline(
                      label: '23B 兼容',
                      height: 30,
                      fontSize: 11,
                      expand: true,
                      padding: EdgeInsets.zero,
                      onPressed: () {
                        _mtuCtrl.text = '23';
                        _exec(() async {
                          final res = await connNotifier.negotiateBleMtu(23);
                          if (mounted) {
                            showAppToast(
                              context,
                              '已切换兼容模式：发送分片 ${res['ble_tx_chunk']}B',
                            );
                          }
                        });
                      },
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: PrismButton.tonal(
                      label: '自动协商最大',
                      height: 30,
                      fontSize: 11,
                      expand: true,
                      padding: EdgeInsets.zero,
                      onPressed: () => _exec(() async {
                        final res = await connNotifier.negotiateBleMtu(null);
                        _mtuCtrl.text = '${res['ble_mtu']}';
                        if (mounted) {
                          showAppToast(
                            context,
                            '已启用最大 MTU=${res['ble_mtu']}B (分片 ${res['ble_tx_chunk']}B)',
                          );
                        }
                      }),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: PrismTextField(
                      controller: _mtuCtrl,
                      height: 32,
                      radius: 10,
                      keyboardType: TextInputType.number,
                      textAlign: TextAlign.right,
                      onTap: () => _selectAll(_mtuCtrl),
                      hintText: '23~517',
                      style: kMonoStyle.copyWith(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  PrismButton(
                    label: '协商/应用',
                    height: 32,
                    fontSize: 11,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    onPressed: () {
                      final v = int.tryParse(_mtuCtrl.text.trim());
                      if (v == null || v < 23 || v > 517) {
                        showAppToast(
                          context,
                          '请输入 23 ~ 517 之间的 ATT_MTU',
                          isError: true,
                        );
                        return;
                      }
                      _exec(() async {
                        final res = await connNotifier.negotiateBleMtu(v);
                        if (mounted) {
                          final clamped = res['clamped'] == true;
                          showAppToast(
                            context,
                            clamped
                                ? '设备上限 ${res['ble_mtu']}B，已按 ${res['ble_tx_chunk']}B 分片'
                                : 'MTU=${res['ble_mtu']}B，发送分片=${res['ble_tx_chunk']}B',
                          );
                        }
                      });
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Consumer(
          builder: (_, ref, _) {
            final historyCount = ref.watch(
              telemetryProvider.select((t) => t.historyCount),
            );
            return Row(
              children: [
                Expanded(
                  child: PrismButton.outline(
                    label: '导出遥测 CSV ($historyCount)',
                    glyph: AppGlyphs.download,
                    height: 32,
                    fontSize: 11,
                    expand: true,
                    onPressed: historyCount == 0
                        ? null
                        : () => _exec(() async {
                            final csv = ref
                                .read(telemetryProvider.notifier)
                                .exportHistoryCsv();
                            final path = await ref
                                .read(csvExportServiceProvider)
                                .shareCsv('llc_telemetry.csv', csv);
                            ref
                                .read(logsProvider.notifier)
                                .addLog('CSV 已导出: $path', LogLevel.ok);
                            if (mounted) {
                              showAppToast(context, '已导出 CSV: $path');
                            }
                          }),
                  ),
                ),
                const SizedBox(width: 6),
                PrismIconBtn(
                  glyph: AppGlyphs.trash,
                  outline: true,
                  size: 32,
                  iconSize: 15,
                  tooltip: '清空历史曲线数据',
                  onPressed: historyCount == 0
                      ? null
                      : () =>
                          ref.read(telemetryProvider.notifier).clearHistory(),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildRawLogList(List<RawLogEntry> items, ColorScheme cs, bool dark) {
    if (items.isEmpty) {
      return Center(
        child: Text(
          '等待串口/蓝牙收发数据...',
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
        ),
      );
    }
    final display = items.reversed.toList();
    return ListView.builder(
      reverse: true,
      itemCount: display.length,
      itemBuilder: (context, idx) {
        final item = display[idx];
        final body = _rawView == 'HEX'
            ? item.hex
            : (_rawView == 'ASCII'
                ? item.ascii
                : '${item.hex}  |  ${item.ascii}');
        return Padding(
          padding: const EdgeInsets.only(bottom: 3),
          child: Text.rich(
            TextSpan(
              style: kMonoStyle.copyWith(fontSize: 11, height: 1.35),
              children: [
                TextSpan(
                  text: '[${item.ts}] ',
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
                TextSpan(
                  text: '${item.dir}(${item.len}B): $body',
                  style: TextStyle(
                    fontWeight: FontWeight.w500,
                    color: item.dir == 'TX'
                        ? AppAccents.current(dark)
                        : AppAccents.voltage(dark),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildEventLogList(List<LogEntry> items, ColorScheme cs, bool dark) {
    if (items.isEmpty) {
      return Center(
        child: Text(
          '暂无系统事件...',
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
        ),
      );
    }
    final display = items.reversed.toList();
    return ListView.builder(
      reverse: true,
      itemCount: display.length,
      itemBuilder: (context, idx) {
        final item = display[idx];
        final color = switch (item.level) {
          LogLevel.ok => AppAccents.success(dark),
          LogLevel.err => AppAccents.danger(dark),
          LogLevel.warn => AppAccents.warning(dark),
          LogLevel.info => cs.onSurface,
        };
        return Padding(
          padding: const EdgeInsets.only(bottom: 3),
          child: Text.rich(
            TextSpan(
              style: kMonoStyle.copyWith(fontSize: 11, height: 1.35),
              children: [
                TextSpan(
                  text: '[${item.ts}] ',
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
                TextSpan(text: item.msg, style: TextStyle(color: color)),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _CompactReadout extends StatelessWidget {
  final String label;
  final String value;
  final String unit;
  final Color color;

  const _CompactReadout({
    required this.label,
    required this.value,
    required this.unit,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                value,
                style: kDisplayNumStyle.copyWith(
                  fontSize: 28,
                  letterSpacing: 0.6,
                  color: color,
                  height: 0.95,
                ),
              ),
              const SizedBox(width: 2),
              Text(
                unit,
                style: kMonoStyle.copyWith(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LogBox extends StatelessWidget {
  final String title;
  final String badge;
  final Widget child;

  const _LogBox({
    required this.title,
    required this.badge,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return PrismInsetBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                badge,
                style: kMonoStyle.copyWith(
                  fontSize: 10,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Expanded(child: child),
        ],
      ),
    );
  }
}

class _KpiCard extends StatelessWidget {
  final String title;
  final Glyph glyph;
  final Color accent;
  final String value;
  final String unit;
  final Widget? sparkline;
  final Widget footer;

  const _KpiCard({
    required this.title,
    required this.glyph,
    required this.accent,
    required this.value,
    required this.unit,
    this.sparkline,
    required this.footer,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return PrismCard(
      radius: AppCorner.lg,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                title,
                style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
              ),
              PrismIconPlate(
                glyph: glyph,
                color: accent,
                size: 24,
                iconSize: 13,
                radius: 7,
              ),
            ],
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  value,
                  style: kDisplayNumStyle.copyWith(
                    fontSize: 30,
                    letterSpacing: 0.4,
                    color: accent,
                    height: 1.0,
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  unit,
                  style: kMonoStyle.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          ?sparkline,
          footer,
        ],
      ),
    );
  }
}

class _MiniInfoTile extends StatelessWidget {
  final String label;
  final Glyph glyph;
  final Color iconColor;
  final String value;

  const _MiniInfoTile({
    required this.label,
    required this.glyph,
    required this.iconColor,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return PrismInsetBox(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              GlyphIcon(glyph, size: 13, color: iconColor),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: kMonoStyle.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: cs.onSurface,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _AdcTile extends StatelessWidget {
  final String name;
  final String pin;
  final int? raw;
  final int vddaMv;

  const _AdcTile(this.name, this.pin, this.raw, this.vddaMv);

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final mv = raw != null ? ((raw! * vddaMv) / 4095.0).round() : null;
    return PrismInsetBox(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  name,
                  style: TextStyle(fontSize: 9, color: cs.onSurfaceVariant),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                pin,
                style: kMonoStyle.copyWith(
                  fontSize: 9,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            raw != null ? '$raw' : '----',
            style: kDisplayNumStyle.copyWith(
              fontSize: 18,
              letterSpacing: 0.5,
              height: 1.0,
              color: cs.onSurface,
            ),
          ),
          Text(
            mv != null ? '$mv mV' : '-- mV',
            style: kMonoStyle.copyWith(
              fontSize: 10,
              color: cs.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _MtuStatTile extends StatelessWidget {
  final String label;
  final String value;

  const _MtuStatTile({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: SurfaceLevel.card.colorOf(cs),
        shape: AppShape.all(10),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
        child: Column(
          children: [
            Text(
              label,
              style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 2),
            Text(
              value,
              style: kMonoStyle.copyWith(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: cs.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BootDefaultDialogBody extends StatefulWidget {
  final DeviceInfo info;
  final double initialV;
  final double initialI;
  final double draftV;
  final double draftI;
  final void Function(TextEditingController) selectAll;

  const _BootDefaultDialogBody({
    required this.info,
    required this.initialV,
    required this.initialI,
    required this.draftV,
    required this.draftI,
    required this.selectAll,
  });

  @override
  State<_BootDefaultDialogBody> createState() => _BootDefaultDialogBodyState();
}

class _BootDefaultDialogBodyState extends State<_BootDefaultDialogBody> {
  late final TextEditingController _vCtrl;
  late final TextEditingController _iCtrl;
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    _vCtrl = TextEditingController(text: widget.initialV.toStringAsFixed(2));
    _iCtrl = TextEditingController(text: widget.initialI.toStringAsFixed(2));
  }

  @override
  void dispose() {
    _vCtrl.dispose();
    _iCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final info = widget.info;
    final v = double.tryParse(_vCtrl.text.trim());
    final i = double.tryParse(_iCtrl.text.trim());
    if (v == null || !v.isFinite || v < info.voutMinV || v > info.voutMaxV) {
      setState(
        () => _errorMsg =
            '默认电压需在 ${info.voutMinV.toStringAsFixed(2)} ~ ${info.voutMaxV.toStringAsFixed(2)} V 范围内',
      );
      return;
    }
    if (i == null || !i.isFinite || i < 0 || i > info.ioutMaxA) {
      setState(
        () => _errorMsg =
            '默认电流需在 0.00 ~ ${info.ioutMaxA.toStringAsFixed(2)} A 范围内',
      );
      return;
    }
    Navigator.of(context).pop((v, i));
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final info = widget.info;
    return SizedBox(
      width: 348,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                PrismIconPlate(
                  glyph: AppGlyphs.save,
                  color: cs.primary,
                  size: 34,
                  iconSize: 17,
                  radius: 10,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '设置上电默认电压 / 电流',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: cs.onSurface,
                    ),
                  ),
                ),
                PrismIconBtn(
                  glyph: Glyphs.close,
                  size: 28,
                  iconSize: 14,
                  tooltip: '关闭',
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 10),
            PrismInsetBox(
              padding: const EdgeInsets.all(10),
              child: Text(
                '仅待机态 (STANDBY) 允许写入 Flash。保存时会同时更新当前生效 V/I 并保留现有 OVP/OCP/OTP 与风扇设置；下次上电仍保持关断输出。',
                style: TextStyle(
                  fontSize: 11,
                  height: 1.4,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '默认电压 (${info.voutMinV.toStringAsFixed(1)}~${info.voutMaxV.toStringAsFixed(1)}V)',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 5),
                      PrismTextField(
                        controller: _vCtrl,
                        height: 38,
                        radius: 10,
                        suffixText: 'V',
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        textAlign: TextAlign.right,
                        style: kDisplayNumStyle.copyWith(fontSize: 20),
                        onTap: () => widget.selectAll(_vCtrl),
                        onSubmitted: (_) => _submit(),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '默认电流 (0~${info.ioutMaxA.toStringAsFixed(1)}A)',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 5),
                      PrismTextField(
                        controller: _iCtrl,
                        height: 38,
                        radius: 10,
                        suffixText: 'A',
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        textAlign: TextAlign.right,
                        style: kDisplayNumStyle.copyWith(fontSize: 20),
                        onTap: () => widget.selectAll(_iCtrl),
                        onSubmitted: (_) => _submit(),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (_errorMsg != null) ...[
              const SizedBox(height: 8),
              Text(
                _errorMsg!,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppAccents.danger(dark),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                PrismButton.ghost(
                  label: '填入当前输入',
                  height: 32,
                  fontSize: 11.5,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  onPressed: () {
                    _vCtrl.text = widget.draftV.toStringAsFixed(2);
                    _iCtrl.text = widget.draftI.toStringAsFixed(2);
                    setState(() => _errorMsg = null);
                  },
                ),
                const Spacer(),
                PrismButton.outline(
                  label: '取消',
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 8),
                PrismButton(
                  label: '写入并存 Flash',
                  glyph: AppGlyphs.save,
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  onPressed: _submit,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
