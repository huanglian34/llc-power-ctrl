import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../core/protocol.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
import '../widgets/dac_control_panel.dart';
import '../widgets/hold_step_button.dart';
import '../widgets/live_sparkline.dart';
import '../widgets/motion_widgets.dart';
import '../widgets/voltage_presets_dialog.dart';

class DashboardTab extends ConsumerStatefulWidget {
  final VoidCallback onOpenCalib;
  final bool isActive;

  const DashboardTab({
    super.key,
    required this.onOpenCalib,
    this.isActive = true,
  });

  @override
  ConsumerState<DashboardTab> createState() => _DashboardTabState();
}

class _DashboardTabState extends ConsumerState<DashboardTab> {
  late final TextEditingController _vCtrl;
  late final TextEditingController _iCtrl;

  bool _fanExpanded = false;
  bool _headerTrendExpanded = true;
  int _selectedParamId = kParams.first.id;
  final TextEditingController _paramCtrl =
      TextEditingController(text: '${kParams.first.defaultValue}');
  final TextEditingController _mtuCtrl = TextEditingController(text: '247');

  int _auxIndex = 0; // Desktop aux dock: 0: fan_param, 1: dac, 2: diag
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
  }

  void _syncDraftText(TextEditingController controller, double value) {
    final parsed = double.tryParse(controller.text);
    if (parsed == null || (parsed - value).abs() > 1e-6) {
      controller.text = value.toStringAsFixed(2);
    }
  }

  @override
  void dispose() {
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
        showAppToast(context, e.toString().replaceFirst('Exception: ', ''),
            isError: true);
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
    final isCyber =
        ref.read(settingsProvider.select((s) => s.seedTheme == SeedTheme.cyber));

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final shadCs = ShadTheme.of(ctx).colorScheme;
        final dark = Theme.of(ctx).brightness == Brightness.dark;
        final accent = turnOn
            ? const Color(0xFF059669)
            : const Color(0xFFE11D48);
        final radius = isCyber ? 8.0 : 20.0;
        final innerRadius = isCyber ? 6.0 : 12.0;

        return Dialog(
          backgroundColor: shadCs.card,
          surfaceTintColor: Colors.transparent,
          elevation: dark ? 16 : 8,
          insetPadding:
              const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radius),
            side: BorderSide(
              color: shadCs.border.withValues(alpha: dark ? 0.9 : 0.75),
            ),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: dark ? 0.2 : 0.12),
                          borderRadius: BorderRadius.circular(isCyber ? 6 : 10),
                        ),
                        child: Icon(
                          turnOn ? LucideIcons.power : LucideIcons.powerOff,
                          size: 18,
                          color: accent,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          turnOn ? '确认开启高压输出？' : '确认关闭高压输出？',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: shadCs.foreground,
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
                      height: 1.4,
                      color: shadCs.mutedForeground,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: shadCs.muted.withValues(alpha: dark ? 0.65 : 0.55),
                      borderRadius: BorderRadius.circular(innerRadius),
                      border: Border.all(
                        color: shadCs.border.withValues(alpha: 0.8),
                      ),
                    ),
                    child: turnOn
                        ? Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '当前设定目标',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: shadCs.mutedForeground,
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
                                  color: shadCs.mutedForeground,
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
                        child: SizedBox(
                          height: 38,
                          child: ShadButton.outline(
                            width: double.infinity,
                            onPressed: () => Navigator.of(ctx).pop(false),
                            child: const Text(
                              '取消',
                              style: TextStyle(fontSize: 12.5),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: SizedBox(
                          height: 38,
                          child: ShadButton(
                            width: double.infinity,
                            backgroundColor: accent,
                            hoverBackgroundColor: turnOn
                                ? const Color(0xFF047857)
                                : const Color(0xFFBE123C),
                            foregroundColor: Colors.white,
                            leading: Icon(
                              turnOn ? LucideIcons.power : LucideIcons.powerOff,
                              size: 14,
                            ),
                            onPressed: () => Navigator.of(ctx).pop(true),
                            child: Text(
                              turnOn ? '确认开启 ON' : '确认关闭 OFF',
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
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
    final isCyber =
        ref.read(settingsProvider.select((s) => s.seedTheme == SeedTheme.cyber));
    final unit = isCurrent ? 'A' : 'V';
    final label = isCurrent ? '限流电流' : '目标电压';
    final dacLabel = isCurrent ? 'DAC_CC' : 'DAC_CV';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final shadCs = ShadTheme.of(ctx).colorScheme;
        final dark = Theme.of(ctx).brightness == Brightness.dark;
        final accent = isCurrent
            ? (dark ? const Color(0xFF60A5FA) : const Color(0xFF1A73E8))
            : (dark ? const Color(0xFF34D399) : const Color(0xFF0F9D58));
        final radius = isCyber ? 8.0 : 20.0;
        final innerRadius = isCyber ? 6.0 : 12.0;

        return Dialog(
          backgroundColor: shadCs.card,
          surfaceTintColor: Colors.transparent,
          elevation: dark ? 16 : 8,
          insetPadding:
              const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radius),
            side: BorderSide(
              color: shadCs.border.withValues(alpha: dark ? 0.9 : 0.75),
            ),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: dark ? 0.18 : 0.12),
                          borderRadius: BorderRadius.circular(isCyber ? 6 : 10),
                        ),
                        child: Icon(
                          isCurrent ? LucideIcons.gauge : LucideIcons.zap,
                          size: 18,
                          color: accent,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          '确认下发$label？',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: shadCs.foreground,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: shadCs.muted.withValues(alpha: dark ? 0.65 : 0.55),
                      borderRadius: BorderRadius.circular(innerRadius),
                      border: Border.all(
                        color: shadCs.border.withValues(alpha: 0.8),
                      ),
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
                                color: shadCs.mutedForeground,
                              ),
                            ),
                            Text(
                              '${targetValue.toStringAsFixed(2)} $unit',
                              style: kDisplayNumStyle.copyWith(
                                fontSize: 24,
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
                                color: shadCs.mutedForeground,
                              ),
                            ),
                            Text(
                              '${calcDacV.toStringAsFixed(4)} V',
                              style: kMonoStyle.copyWith(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: shadCs.foreground,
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
                                  color: shadCs.mutedForeground,
                                ),
                              ),
                              Text(
                                '${lastSentValue.toStringAsFixed(2)} $unit',
                                style: kMonoStyle.copyWith(
                                  fontSize: 11.5,
                                  color: shadCs.mutedForeground,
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
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.amber.withValues(alpha: dark ? 0.18 : 0.12),
                        borderRadius: BorderRadius.circular(isCyber ? 6 : 9),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            LucideIcons.triangleAlert,
                            size: 14,
                            color: dark
                                ? Colors.amber.shade300
                                : Colors.amber.shade800,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '当前电源正在输出中，确认后将立即改变输出$label。',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: dark
                                    ? Colors.amber.shade200
                                    : Colors.amber.shade900,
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
                        child: SizedBox(
                          height: 38,
                          child: ShadButton.outline(
                            width: double.infinity,
                            onPressed: () => Navigator.of(ctx).pop(false),
                            child: const Text(
                              '取消',
                              style: TextStyle(fontSize: 12.5),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: SizedBox(
                          height: 38,
                          child: ShadButton(
                            width: double.infinity,
                            onPressed: () => Navigator.of(ctx).pop(true),
                            child: const Text(
                              '确认下发',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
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
    final isDesktop = screenW >= 1024;
    if (isDesktop) {
      return _buildDesktopLayout(context);
    }
    return _buildMobileLayout(context);
  }

  // ========================================================================
  // MOBILE LAYOUT: Sticky Compact Header + 3 Swipeable Sub-Tabs
  // ========================================================================
  Widget _buildMobileLayout(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;

    return DefaultTabController(
      length: 3,
      child: Column(
        children: [
          // 1. Sticky Compact Instrument Header (ONLY rebuilds on DisplayTelemetry)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: RepaintBoundary(
              child: Consumer(
                builder: (context, ref, _) {
                  final tel = widget.isActive
                      ? ref.watch(telemetryProvider.select((t) => t.display))
                      : ref.read(telemetryProvider).display;
                  final stats = widget.isActive
                      ? ref.watch(logsProvider.select((l) => l.stats))
                      : ref.read(logsProvider).stats;
                  return _buildMobileStickyHeader(context, tel, stats, cs, dark);
                },
              ),
            ),
          ),

          // 2. Pill Sub-Tab Bar (Swipeable)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Container(
              height: 38,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(999),
              ),
              child: TabBar(
                indicatorSize: TabBarIndicatorSize.tab,
                dividerColor: Colors.transparent,
                indicator: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: BorderRadius.circular(999),
                ),
                labelColor: cs.onPrimaryContainer,
                unselectedLabelColor: cs.onSurfaceVariant,
                labelStyle:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                unselectedLabelStyle:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                tabs: const [
                  Tab(text: '快捷控压'),
                  Tab(text: '遥测 & ADC'),
                  Tab(text: '参数 & 通信'),
                ],
              ),
            ),
          ),

          // 3. Swipeable Sub-Tab Content
          Expanded(
            child: TabBarView(
              children: [
                // Sub-Tab 1: Quick V/I & Fan Control (isolated from 4Hz telemetry!)
                _buildMobileQuickControlTab(context, cs, dark),

                // Sub-Tab 2: Telemetry + 6-Ch ADC + Low-Level DAC
                _buildMobileTelemetryAdcTab(context, cs, dark),

                // Sub-Tab 3: Params + Stream + BLE MTU + CSV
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
    ColorScheme cs,
    bool dark,
  ) {
    final vColor = dark ? const Color(0xFF34D399) : const Color(0xFF0F9D58);
    final iColor = dark ? const Color(0xFF60A5FA) : const Color(0xFF1A73E8);
    final pColor = dark ? const Color(0xFFFBBF24) : const Color(0xFFD97706);
    final isRunning = tel.isRunning;
    final hasFault = tel.hasFault;
    final cardShape = Theme.of(context).cardTheme.shape;
    final cardRadius = cardShape is RoundedRectangleBorder
        ? cardShape.borderRadius
        : BorderRadius.circular(20);
    final liveBorderColor = hasFault
        ? const Color(0xFFE11D48)
        : isRunning
            ? (dark ? const Color(0xFF34D399) : const Color(0xFF059669))
            : null;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      decoration: liveBorderColor != null
          ? BoxDecoration(
              borderRadius: cardRadius,
              boxShadow: [
                BoxShadow(
                  color: liveBorderColor.withValues(alpha: dark ? 0.28 : 0.18),
                  blurRadius: 10,
                  spreadRadius: 0.5,
                ),
              ],
            )
          : null,
      child: Card(
        shape: liveBorderColor != null
            ? RoundedRectangleBorder(
                borderRadius: cardRadius,
                side: BorderSide(color: liveBorderColor, width: 1.6),
              )
            : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          children: [
            // Row 1: VOUT | IOUT | POWER
            Row(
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
                    width: 1,
                    height: 30,
                    color: cs.outlineVariant.withValues(alpha: 0.4)),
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
                    width: 1,
                    height: 30,
                    color: cs.outlineVariant.withValues(alpha: 0.4)),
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
            // Row 2: Embedded compact V/I trend strip (collapsible)
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              child: _headerTrendExpanded
                  ? Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Consumer(
                        builder: (_, ref, _) {
                          final history = widget.isActive
                              ? ref.watch(
                                  telemetryProvider.select((t) => t.history))
                              : ref.read(telemetryProvider).history;
                          return InlineLiveTrendStrip(
                            history: history,
                            dark: dark,
                          );
                        },
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            const SizedBox(height: 8),
            // Row 3: Status chips + Trend toggle + Sticky ON/OFF toggle button
            Row(
              children: [
                // State dot + label
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: tel.hasFault
                        ? Colors.red.withValues(alpha: 0.15)
                        : cs.surfaceContainerHighest.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: tel.stateCode == 2
                              ? Colors.green
                              : tel.stateCode == 3
                                  ? Colors.red
                                  : tel.stateCode == 1
                                      ? Colors.amber
                                      : cs.outline,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        tel.hasFault ? tel.faults.join('/') : tel.state,
                        style: kDisplayNumStyle.copyWith(
                          fontSize: 14,
                          letterSpacing: 0.6,
                          height: 1.0,
                          color: tel.hasFault ? Colors.red : cs.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 5),
                // CV/CC chip
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  decoration: BoxDecoration(
                    color: tel.ccMode
                        ? Colors.amber.withValues(alpha: 0.18)
                        : cs.primaryContainer,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    tel.ccMode ? 'CC' : 'CV',
                    style: kMonoStyle.copyWith(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: tel.ccMode
                          ? Colors.amber.shade800
                          : cs.onPrimaryContainer,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                // Compact temp & fan readout
                Expanded(
                  child: Text(
                    '${tel.ta != null ? '${tel.ta!.toStringAsFixed(0)}°' : '--'} '
                    '· 风${tel.fan != null ? '${tel.fan}%' : '--'}',
                    style: kMonoStyle.copyWith(
                        fontSize: 10, color: cs.onSurfaceVariant),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                // Toggle embedded V/I trend strip
                Tooltip(
                  message: _headerTrendExpanded ? '收起实时趋势图' : '展开实时趋势图',
                  child: InkWell(
                    onTap: () => setState(
                        () => _headerTrendExpanded = !_headerTrendExpanded),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: _headerTrendExpanded
                            ? cs.primaryContainer.withValues(alpha: 0.7)
                            : cs.surfaceContainerHighest.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        Icons.show_chart,
                        size: 15,
                        color: _headerTrendExpanded
                            ? cs.onPrimaryContainer
                            : cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                // Sticky Master ON/OFF Pill
                if (isRunning)
                  ShadButton.destructive(
                    size: ShadButtonSize.sm,
                    height: 32,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    onPressed: () => _requestPowerToggle(false),
                    leading: const Icon(LucideIcons.powerOff, size: 14),
                    child: const Text(
                      '关闭 OFF',
                      style:
                          TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                    ),
                  )
                else
                  ShadButton(
                    size: ShadButtonSize.sm,
                    height: 32,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    backgroundColor: const Color(0xFF059669),
                    hoverBackgroundColor: const Color(0xFF047857),
                    foregroundColor: Colors.white,
                    onPressed: () => _requestPowerToggle(true),
                    leading: const Icon(LucideIcons.power, size: 14),
                    child: const Text(
                      '开启 ON',
                      style:
                          TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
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

  Widget _buildMobileQuickControlTab(
    BuildContext context,
    ColorScheme cs,
    bool dark,
  ) {
    return Consumer(
      builder: (context, ref, _) {
        final info = ref.watch(deviceInfoProvider);
        final ctrl = ref.watch(controlDraftProvider);
        final isenseMvPerA = ref.watch(
          paramsProvider.select((p) => p[kParamIsenseMvPerA] ?? 100),
        );
        final session = ref.read(powerSessionProvider);
        return ListView(
          padding: const EdgeInsets.fromLTRB(12, 2, 12, 20),
          children: [
            // Quick actions + auto-send toggle
            Row(
              children: [
                InkWell(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    ref.read(controlDraftProvider.notifier).toggleViAutoSend();
                  },
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: ctrl.viAutoSend
                          ? cs.primaryContainer
                          : cs.surfaceContainerHighest.withValues(alpha: 0.65),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          ctrl.viAutoSend
                              ? Icons.flash_on
                              : Icons.touch_app_outlined,
                          size: 14,
                          color: ctrl.viAutoSend
                              ? cs.onPrimaryContainer
                              : cs.onSurfaceVariant,
                        ),
                        const SizedBox(width: 4),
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
                ShadButton.outline(
                  size: ShadButtonSize.sm,
                  height: 30,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    _exec(() => session.sysAction(kSysActClearFault), '已清故障');
                  },
                  leading: const Icon(LucideIcons.rotateCcw, size: 13),
                  child: const Text('清故障', style: TextStyle(fontSize: 11)),
                ),
                const SizedBox(width: 6),
                ShadButton.outline(
                  size: ShadButtonSize.sm,
                  height: 30,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    _exec(
                        () => session.sysAction(kSysActCalZero), '空载电流校零完成');
                  },
                  child: const Text('校零', style: TextStyle(fontSize: 11)),
                ),
              ],
            ),
            const SizedBox(height: 10),

            // VOUT & IOUT Card
            _buildViControlCard(info, isenseMvPerA, cs, dark),
            const SizedBox(height: 10),

            // Compact Collapsible Fan Control Card (keeps core V/I on 1 screen)
            Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: Column(
                  children: [
                    Row(
                      children: [
                        InkWell(
                          onTap: () =>
                              setState(() => _fanExpanded = !_fanExpanded),
                          borderRadius: BorderRadius.circular(8),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.air,
                                  size: 15, color: Colors.lightBlue),
                              const SizedBox(width: 5),
                              const Text('风扇 PWM',
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold)),
                              const SizedBox(width: 6),
                              Text('${ctrl.fanDuty}%',
                                  style: kDisplayNumStyle.copyWith(
                                      fontSize: 14,
                                      letterSpacing: 0.4,
                                      height: 1.0,
                                      color: cs.primary)),
                              const SizedBox(width: 2),
                              Icon(
                                _fanExpanded
                                    ? Icons.expand_less
                                    : Icons.expand_more,
                                size: 16,
                                color: cs.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                        const Spacer(),
                        ShadButton.outline(
                          size: ShadButtonSize.sm,
                          height: 28,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          onPressed: () =>
                              _exec(() => session.setFan(false, 0)),
                          child: const Text('自动', style: TextStyle(fontSize: 11)),
                        ),
                        const SizedBox(width: 6),
                        ShadButton(
                          size: ShadButtonSize.sm,
                          height: 28,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          onPressed: () =>
                              _exec(() => session.setFan(true, ctrl.fanDuty)),
                          child: const Text('手动', style: TextStyle(fontSize: 11)),
                        ),
                      ],
                    ),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOutCubic,
                      child: _fanExpanded
                          ? Slider(
                              min: 0,
                              max: 100,
                              divisions: 100,
                              value: ctrl.fanDuty.toDouble(),
                              onChanged: (v) => ref
                                  .read(controlDraftProvider.notifier)
                                  .setFanDuty(v.round()),
                              onChangeEnd: (v) {
                                if (ctrl.viAutoSend) {
                                  _exec(() => session.setFan(true, v.round()));
                                }
                              },
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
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
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 20),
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
                      paramsProvider.select((p) => p[kParamVddaMv] ?? 3300))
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
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('底层 DAC 直调 (0 ~ 2.5V)',
                    style:
                        TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                DacControlPanel(onOpenCalib: widget.onOpenCalib),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMobileParamsCommTab(BuildContext context, ColorScheme cs) {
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
          padding: const EdgeInsets.fromLTRB(12, 2, 12, 20),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: _buildParamCalibSection(pv, cs),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: _buildCommMtuSection(status, cs),
              ),
            ),
          ],
        );
      },
    );
  }

  // ========================================================================
  // DESKTOP LAYOUT (width >= 1024): Full-Viewport 8:4 2-Column Workbench
  // ========================================================================
  Widget _buildDesktopLayout(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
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
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            flex: 8,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                RepaintBoundary(
                  child: Consumer(
                    builder: (_, ref, _) {
                      final tel = widget.isActive
                          ? ref.watch(
                              telemetryProvider.select((t) => t.display))
                          : ref.read(telemetryProvider).display;
                      final hist = widget.isActive
                          ? ref.watch(
                              telemetryProvider.select((t) => t.history))
                          : ref.read(telemetryProvider).history;
                      final stats = widget.isActive
                          ? ref.watch(logsProvider.select((l) => l.stats))
                          : ref.read(logsProvider).stats;
                      return _buildDesktopKpiRow(
                          tel, info, stats, hist, cs, dark);
                    },
                  ),
                ),
                const SizedBox(height: 12),
                RepaintBoundary(
                  child: Consumer(
                    builder: (_, ref, _) {
                      final tel = widget.isActive
                          ? ref.watch(telemetryProvider.select((t) => t.raw))
                          : ref.read(telemetryProvider).raw;
                      final adc = widget.isActive
                          ? ref.watch(telemetryProvider.select((t) => t.adcRaw))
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
                const SizedBox(height: 12),
                Expanded(
                  child: RepaintBoundary(
                    child: Consumer(
                      builder: (_, ref, _) {
                        final logsState = (widget.isActive && !_logPaused)
                            ? ref.watch(logsProvider)
                            : ref.read(logsProvider);
                        return _buildDesktopLogPanel(logsState, cs, dark);
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 4,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Consumer(
                  builder: (_, ref, _) {
                    final tel = widget.isActive
                        ? ref.watch(telemetryProvider.select((t) => t.raw))
                        : ref.read(telemetryProvider).raw;
                    return _buildMasterPowerCard(tel, dark);
                  },
                ),
                const SizedBox(height: 12),
                _buildViControlCard(
                  info,
                  pv[kParamIsenseMvPerA] ?? 100,
                  cs,
                  dark,
                ),
                const SizedBox(height: 12),
                Expanded(child: _buildDesktopAuxCard(pv, cs)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ======================== Shared Widgets ========================

  Widget _buildDesktopKpiRow(
    TelemetryData tel,
    DeviceInfo info,
    CommStats stats,
    List<HistoryPoint> hist,
    ColorScheme cs,
    bool dark,
  ) {
    final vColor = dark ? const Color(0xFF34D399) : const Color(0xFF0F9D58);
    final iColor = dark ? const Color(0xFF60A5FA) : const Color(0xFF1A73E8);
    final pColor = dark ? const Color(0xFFFBBF24) : const Color(0xFFD97706);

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

    final cards = [
      _KpiCard(
        title: '实测输出电压',
        icon: Icons.bolt,
        accent: vColor,
        value: tel.vout != null
            ? tel.vout!.toStringAsFixed(2).padLeft(5, '0')
            : '--.--',
        unit: 'V',
        sparkline: MiniSparkline(values: vSpark, color: vColor, height: 18),
        footer: Row(
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: vPct,
                  minHeight: 4,
                  color: vColor,
                  backgroundColor: cs.surfaceContainerHighest,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Consumer(
              builder: (_, ref, _) {
                final targetV = widget.isActive
                    ? ref.watch(controlDraftProvider.select((c) => c.targetV))
                    : ref.read(controlDraftProvider).targetV;
                return Text('设定 ${targetV.toStringAsFixed(1)}V',
                    style: kMonoStyle.copyWith(
                        fontSize: 10, color: cs.onSurfaceVariant));
              },
            ),
          ],
        ),
      ),
      _KpiCard(
        title: '实测输出电流',
        icon: Icons.show_chart,
        accent: iColor,
        value: tel.iout != null
            ? tel.iout!.toStringAsFixed(2).padLeft(5, '0')
            : '--.--',
        unit: 'A',
        sparkline: MiniSparkline(values: iSpark, color: iColor, height: 18),
        footer: Row(
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: iPct,
                  minHeight: 4,
                  color: iColor,
                  backgroundColor: cs.surfaceContainerHighest,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Consumer(
              builder: (_, ref, _) {
                final targetI = widget.isActive
                    ? ref.watch(controlDraftProvider.select((c) => c.targetI))
                    : ref.read(controlDraftProvider).targetI;
                return Text('限流 ${targetI.toStringAsFixed(1)}A',
                    style: kMonoStyle.copyWith(
                        fontSize: 10, color: cs.onSurfaceVariant));
              },
            ),
          ],
        ),
      ),
      _KpiCard(
        title: '实时输出功率',
        icon: Icons.speed,
        accent: pColor,
        value: tel.power != null
            ? tel.power!.toStringAsFixed(1).padLeft(5, '0')
            : '---.-',
        unit: 'W',
        footer: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('工作模式',
                style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant)),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: tel.ccMode
                    ? Colors.amber.withValues(alpha: 0.18)
                    : cs.primaryContainer,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                tel.ccMode ? 'CC 限流' : 'CV 恒压',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: tel.ccMode
                      ? Colors.amber.shade800
                      : cs.onPrimaryContainer,
                ),
              ),
            ),
          ],
        ),
      ),
      Builder(
        builder: (context) {
          final cardShape = Theme.of(context).cardTheme.shape;
          final cardRadius = cardShape is RoundedRectangleBorder
              ? cardShape.borderRadius
              : BorderRadius.circular(20);
          final statusBorder = tel.hasFault
              ? const Color(0xFFE11D48)
              : tel.isRunning
                  ? (dark ? const Color(0xFF34D399) : const Color(0xFF059669))
                  : null;
          return Card(
            shape: statusBorder != null
                ? RoundedRectangleBorder(
                    borderRadius: cardRadius,
                    side: BorderSide(color: statusBorder, width: 1.6),
                  )
                : null,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('电源运行状态',
                          style: TextStyle(
                              fontSize: 11, color: cs.onSurfaceVariant)),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: tel.hasFault
                          ? Colors.red.withValues(alpha: 0.15)
                          : Colors.green.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      tel.hasFault ? tel.faults.join('/') : '系统正常',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: tel.hasFault
                            ? Colors.red.shade600
                            : Colors.green.shade700,
                      ),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: tel.stateCode == 2
                          ? Colors.green
                          : tel.stateCode == 3
                              ? Colors.red
                              : tel.stateCode == 1
                                  ? Colors.amber
                                  : cs.outline,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tel.state,
                      overflow: TextOverflow.ellipsis,
                      style: kDisplayNumStyle.copyWith(
                          fontSize: 26, letterSpacing: 0.8, height: 1.0),
                    ),
                  ),
                ],
              ),
              Text(
                '帧计数 RX ${stats.rxCount} · CRC错 ${stats.crcErrors}',
                style: kMonoStyle.copyWith(
                    fontSize: 10, color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );
      },
      ),
    ];

    return SizedBox(
      height: 126,
      child: Row(
        children: [
          for (var i = 0; i < cards.length; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            Expanded(child: cards[i]),
          ],
        ],
      ),
    );
  }

  Widget _buildMasterPowerCard(TelemetryData tel, bool dark) {
    final session = ref.read(powerSessionProvider);
    return ShadCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          Row(
            children: [
              const Text('主输出控制',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
              const Spacer(),
              ShadButton.outline(
                size: ShadButtonSize.sm,
                height: 30,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                onPressed: () =>
                    _exec(() => session.sysAction(kSysActClearFault), '已清故障'),
                leading: const Icon(LucideIcons.rotateCcw, size: 13),
                child: const Text('清故障', style: TextStyle(fontSize: 11)),
              ),
              const SizedBox(width: 6),
              ShadButton.outline(
                size: ShadButtonSize.sm,
                height: 30,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                onPressed: () =>
                    _exec(() => session.sysAction(kSysActCalZero), '空载电流校零完成'),
                child: const Text('电流校零', style: TextStyle(fontSize: 11)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: ShadButton(
                  height: 38,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  backgroundColor: tel.isRunning
                      ? const Color(0xFF059669)
                      : Colors.green.withValues(alpha: dark ? 0.2 : 0.14),
                  hoverBackgroundColor: const Color(0xFF059669),
                  foregroundColor: tel.isRunning
                      ? Colors.white
                      : (dark
                          ? Colors.green.shade300
                          : Colors.green.shade800),
                  onPressed: () => _requestPowerToggle(true),
                  leading: const Icon(LucideIcons.power, size: 15),
                  child: const Text('开启输出 ON',
                      style:
                          TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ShadButton(
                  height: 38,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  backgroundColor: !tel.isRunning
                      ? const Color(0xFFE11D48)
                      : Colors.red.withValues(alpha: dark ? 0.2 : 0.14),
                  hoverBackgroundColor: const Color(0xFFE11D48),
                  foregroundColor: !tel.isRunning
                      ? Colors.white
                      : (dark ? Colors.red.shade300 : Colors.red.shade700),
                  onPressed: () => _requestPowerToggle(false),
                  leading: const Icon(LucideIcons.powerOff, size: 15),
                  child: const Text('关闭输出 OFF',
                      style:
                          TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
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
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
            ),
            const Spacer(),
            Tooltip(
              message: '编辑 5 组自定义快速设定',
              child: InkWell(
                onTap: () => onEdit(null),
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.75),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        LucideIcons.slidersHorizontal,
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
                      child: InkWell(
                        onTap: () => onSelect(v),
                        onLongPress: () => onEdit(idx),
                        borderRadius: BorderRadius.circular(10),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          height: 30,
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          decoration: BoxDecoration(
                            color: active
                                ? accentColor.withValues(
                                    alpha: dark ? 0.22 : 0.14)
                                : cs.surfaceContainerHighest
                                    .withValues(alpha: 0.8),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: active
                                  ? accentColor.withValues(alpha: 0.8)
                                  : cs.outlineVariant.withValues(alpha: 0.35),
                              width: active ? 1.2 : 0.8,
                            ),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              formatLabel(v),
                              style: kMonoStyle.copyWith(
                                fontSize: 11.5,
                                fontWeight:
                                    active ? FontWeight.bold : FontWeight.w600,
                                color: active ? accentColor : cs.onSurface,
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
    final vColor = dark ? const Color(0xFF34D399) : const Color(0xFF0F9D58);
    final iColor = dark ? const Color(0xFF60A5FA) : const Color(0xFF1A73E8);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // VOUT header + customizable 5-slot quick presets
            _buildQuickPresetSection(
              title: '目标电压 (VOUT)',
              presets: vPresets,
              currentTarget: ctrl.targetV,
              accentColor: vColor,
              formatLabel: formatPresetVoltage,
              onSelect: _selectVoutPreset,
              onEdit: (idx) =>
                  showVoltagePresetsDialog(context, focusIndex: idx),
              cs: cs,
              dark: dark,
            ),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                activeTrackColor: vColor,
                thumbColor: vColor,
                trackHeight: 4,
              ),
              child: Slider(
                min: info.voutMinV,
                max: info.voutMaxV,
                value: ctrl.targetV.clamp(info.voutMinV, info.voutMaxV),
                onChanged: (v) {
                  ref.read(controlDraftProvider.notifier).setTargetV(v);
                  _vCtrl.text = v.toStringAsFixed(2);
                },
                onChangeEnd: (v) {
                  if (ctrl.viAutoSend) _applyVout(v, false);
                },
              ),
            ),
            Row(
              children: [
                HoldStepButton(
                  icon: Icons.remove,
                  tooltip: '-0.1V (长按连续步进)',
                  onStep: () => _stepV(-0.1),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: TextField(
                    controller: _vCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    textAlign: TextAlign.center,
                    style: kDisplayNumStyle.copyWith(
                        fontSize: 20, letterSpacing: 0.6),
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
                  icon: Icons.add,
                  tooltip: '+0.1V (长按连续步进)',
                  onStep: () => _stepV(0.1),
                ),
                const SizedBox(width: 6),
                ShadButton(
                  size: ShadButtonSize.sm,
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  onPressed: () => _applyVout(),
                  child: const Text('下发', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Consumer(
              builder: (_, ref, _) {
                final (dacCv, adcCvRaw) = widget.isActive
                    ? ref.watch(telemetryProvider
                        .select((t) => (t.raw.dacCv, t.adcRaw.dacCv)))
                    : (
                        ref.read(telemetryProvider).raw.dacCv,
                        ref.read(telemetryProvider).adcRaw.dacCv,
                      );
                final vddaMv = widget.isActive
                    ? ref.watch(
                        paramsProvider.select((p) => p[kParamVddaMv] ?? 3300))
                    : (ref.read(paramsProvider)[kParamVddaMv] ?? 3300);
                final adcV = adcCvRaw != null
                    ? (adcCvRaw * vddaMv) / 4095000.0
                    : null;
                return Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '计算: ${calcCv.toStringAsFixed(4)}V',
                      style: kMonoStyle.copyWith(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: vColor),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(
                        color: cs.primaryContainer.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        adcV != null
                            ? '回采: ${adcV.toStringAsFixed(3)}V'
                            : '回采: -.---V',
                        style: kMonoStyle.copyWith(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: cs.onPrimaryContainer,
                        ),
                      ),
                    ),
                    Text(
                      dacCv != null
                          ? '当前: ${dacCv.toStringAsFixed(3)}V'
                          : '当前: -.---V',
                      style: kMonoStyle.copyWith(
                          fontSize: 11, color: cs.onSurfaceVariant),
                    ),
                  ],
                );
              },
            ),

            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Divider(height: 1),
            ),

            // IOUT header + customizable 5-slot quick presets
            _buildQuickPresetSection(
              title: '限流电流 (IOUT)',
              presets: iPresets,
              currentTarget: ctrl.targetI,
              accentColor: iColor,
              formatLabel: formatPresetCurrent,
              onSelect: _selectIoutPreset,
              onEdit: (idx) =>
                  showCurrentPresetsDialog(context, focusIndex: idx),
              cs: cs,
              dark: dark,
            ),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                activeTrackColor: iColor,
                thumbColor: iColor,
                trackHeight: 4,
              ),
              child: Slider(
                min: 0.2,
                max: info.ioutMaxA,
                value: ctrl.targetI.clamp(0.2, info.ioutMaxA),
                onChanged: (v) {
                  ref.read(controlDraftProvider.notifier).setTargetI(v);
                  _iCtrl.text = v.toStringAsFixed(2);
                },
                onChangeEnd: (v) {
                  if (ctrl.viAutoSend) _applyIout(v, false);
                },
              ),
            ),
            Row(
              children: [
                HoldStepButton(
                  icon: Icons.remove,
                  tooltip: '-0.5A (长按连续步进)',
                  onStep: () => _stepI(-0.5),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: TextField(
                    controller: _iCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    textAlign: TextAlign.center,
                    style: kDisplayNumStyle.copyWith(
                        fontSize: 20, letterSpacing: 0.6),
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
                  icon: Icons.add,
                  tooltip: '+0.5A (长按连续步进)',
                  onStep: () => _stepI(0.5),
                ),
                const SizedBox(width: 6),
                ShadButton(
                  size: ShadButtonSize.sm,
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  onPressed: () => _applyIout(),
                  child: const Text('下发', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Consumer(
              builder: (_, ref, _) {
                final (dacCc, adcCcRaw) = widget.isActive
                    ? ref.watch(telemetryProvider
                        .select((t) => (t.raw.dacCc, t.adcRaw.dacCc)))
                    : (
                        ref.read(telemetryProvider).raw.dacCc,
                        ref.read(telemetryProvider).adcRaw.dacCc,
                      );
                final vddaMv = widget.isActive
                    ? ref.watch(
                        paramsProvider.select((p) => p[kParamVddaMv] ?? 3300))
                    : (ref.read(paramsProvider)[kParamVddaMv] ?? 3300);
                final adcV = adcCcRaw != null
                    ? (adcCcRaw * vddaMv) / 4095000.0
                    : null;
                return Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '计算: ${calcCc.toStringAsFixed(4)}V',
                      style: kMonoStyle.copyWith(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: iColor),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(
                        color: cs.primaryContainer.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        adcV != null
                            ? '回采: ${adcV.toStringAsFixed(3)}V'
                            : '回采: -.---V',
                        style: kMonoStyle.copyWith(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: cs.onPrimaryContainer,
                        ),
                      ),
                    ),
                    Text(
                      dacCc != null
                          ? '当前: ${dacCc.toStringAsFixed(3)}V'
                          : '当前: -.---V',
                      style: kMonoStyle.copyWith(
                          fontSize: 11, color: cs.onSurfaceVariant),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDesktopAuxCard(Map<int, int> pv, ColorScheme cs) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<int>(
              showSelectedIcon: false,
              style: const ButtonStyle(visualDensity: VisualDensity.compact),
              segments: const [
                ButtonSegment(
                    value: 0,
                    label: Text('风扇/标定', style: TextStyle(fontSize: 11))),
                ButtonSegment(
                    value: 1,
                    label: Text('底层 DAC', style: TextStyle(fontSize: 11))),
                ButtonSegment(
                    value: 2,
                    label: Text('通信/MTU', style: TextStyle(fontSize: 11))),
              ],
              selected: {_auxIndex},
              onSelectionChanged: (s) => setState(() => _auxIndex = s.first),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: SingleChildScrollView(
                child: SmoothSwitchTransition(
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
                ),
              ),
            ),
          ],
        ),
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
    final vColor = dark ? const Color(0xFF34D399) : const Color(0xFF0F9D58);

    final hwTiles = [
      _MiniInfoTile(
        label: '温度 TA / TB',
        icon: Icons.thermostat,
        iconColor: Colors.redAccent,
        value:
            '${tel.ta != null ? '${tel.ta!.toStringAsFixed(1)}°' : '--'} / '
            '${tel.tb != null ? '${tel.tb!.toStringAsFixed(1)}°' : '--'}',
      ),
      _MiniInfoTile(
        label: '风扇 PWM',
        icon: Icons.air,
        iconColor: Colors.lightBlue,
        value:
            '${tel.fan != null ? '${tel.fan}%' : '--%'} (${tel.fanManual ? '手动' : '自动'})',
      ),
      _MiniInfoTile(
        label: 'DAC_CV / CC 设定',
        icon: Icons.tune,
        iconColor: vColor,
        value:
            '${tel.dacCv?.toStringAsFixed(3) ?? '-.---'} / ${tel.dacCc?.toStringAsFixed(3) ?? '-.---'}V',
      ),
      _MiniInfoTile(
        label: 'ADC 回采 CV / CC',
        icon: Icons.memory,
        iconColor: cs.primary,
        value: '$liveDcvMv / $liveDccMv mV',
      ),
    ];

    final adcTiles = [
      _AdcTile('CH0 VOUT', 'PA4', adc.vout, vddaMv),
      _AdcTile('CH1 DAC_CV', 'PA5', adc.dacCv, vddaMv),
      _AdcTile('CH2 IOUT', 'PA6', adc.iout, vddaMv),
      _AdcTile('CH3 DAC_CC', 'PA7', adc.dacCc, vddaMv),
      _AdcTile('CH4 TEMP_A', 'PB0', adc.tempA, vddaMv),
      _AdcTile('CH5 TEMP_B', 'PB1', adc.tempB, vddaMv),
    ];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('详细遥测与 12-bit 原始 ADC (0x85)',
                    style:
                        TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                const Spacer(),
                if (isDesktop) ...[
                  Text(
                    '量程 ${info.voutMinV.toStringAsFixed(2)}~${info.voutMaxV.toStringAsFixed(2)}V · '
                    '${info.ioutMaxA.toStringAsFixed(1)}A · I0=${info.izero}',
                    style: kMonoStyle.copyWith(
                        fontSize: 11, color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(width: 8),
                ],
                FilledButton.tonal(
                  onPressed: () => _exec(
                      () => ref.read(powerSessionProvider).sysAction(kSysActGetAdcRaw)),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size(0, 28),
                  ),
                  child: const Text('读 ADC', style: TextStyle(fontSize: 11)),
                ),
              ],
            ),
            if (!isDesktop) ...[
              const SizedBox(height: 4),
              Text(
                '量程 ${info.voutMinV.toStringAsFixed(2)}~${info.voutMaxV.toStringAsFixed(2)}V · '
                '${info.ioutMaxA.toStringAsFixed(1)}A · I0=${info.izero}',
                style: kMonoStyle.copyWith(
                    fontSize: 11, color: cs.onSurfaceVariant),
              ),
            ],
            const SizedBox(height: 10),
            if (isDesktop) ...[
              Row(
                children: [
                  for (var i = 0; i < hwTiles.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(child: hwTiles[i]),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (var i = 0; i < adcTiles.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(child: adcTiles[i]),
                  ],
                ],
              ),
            ] else ...[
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
      ),
    );
  }

  Widget _buildDesktopLogPanel(
      LogsState logsState, ColorScheme cs, bool dark) {
    final stats = logsState.stats;
    final body = _logMode == 0
        ? Row(
            children: [
              Expanded(
                flex: 7,
                child: _LogBox(
                  title: '串口 / BLE 原始收发 (Raw TX / RX)',
                  badge: 'TX ${stats.txCount} · RX ${stats.rxCount}',
                  child: _buildRawLogList(logsState.rawLogs, cs, dark),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 5,
                child: _LogBox(
                  title: '系统事件 (ACK / 诊断)',
                  badge: 'CRC_ERR ${stats.crcErrors}',
                  child: _buildEventLogList(logsState.logs, cs, dark),
                ),
              ),
            ],
          )
        : _logMode == 1
            ? _LogBox(
                title: '串口 / BLE 原始收发 (Raw TX / RX)',
                badge: 'TX ${stats.txCount} · RX ${stats.rxCount}',
                child: _buildRawLogList(logsState.rawLogs, cs, dark),
              )
            : _LogBox(
                title: '系统事件 (ACK / 诊断)',
                badge: 'CRC_ERR ${stats.crcErrors}',
                child: _buildEventLogList(logsState.logs, cs, dark),
              );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('通信与事件日志',
                    style:
                        TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                SegmentedButton<int>(
                  showSelectedIcon: false,
                  style:
                      const ButtonStyle(visualDensity: VisualDensity.compact),
                  segments: const [
                    ButtonSegment(
                        value: 0,
                        label: Text('分栏同显', style: TextStyle(fontSize: 11))),
                    ButtonSegment(
                        value: 1,
                        label: Text('原始收发', style: TextStyle(fontSize: 11))),
                    ButtonSegment(
                        value: 2,
                        label: Text('系统事件', style: TextStyle(fontSize: 11))),
                  ],
                  selected: {_logMode},
                  onSelectionChanged: (s) =>
                      setState(() => _logMode = s.first),
                ),
                if (_logMode != 2)
                  ChoiceChip(
                    label: Text(_rawView == 'BOTH' ? 'Hex+Asc' : _rawView,
                        style: const TextStyle(fontSize: 11)),
                    selected: true,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) {
                      setState(() {
                        _rawView = _rawView == 'HEX'
                            ? 'ASCII'
                            : (_rawView == 'ASCII' ? 'BOTH' : 'HEX');
                      });
                    },
                  ),
                Text(
                  'TX ${stats.txBytes}B · RX ${stats.rxBytes}B',
                  style: kMonoStyle.copyWith(
                      fontSize: 11, color: cs.onSurfaceVariant),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: _logPaused ? '继续' : '暂停',
                  icon: Icon(_logPaused ? Icons.play_arrow : Icons.pause,
                      size: 17),
                  onPressed: () => setState(() => _logPaused = !_logPaused),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: '清空',
                  icon: const Icon(Icons.delete_outline, size: 17),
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
            ),
            const SizedBox(height: 8),
            Expanded(
              child: SmoothSwitchTransition(
                child: KeyedSubtree(
                  key: ValueKey('log_mode_$_logMode'),
                  child: body,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFanAndParamSection(Map<int, int> pv, ColorScheme cs) {
    final session = ref.read(powerSessionProvider);
    final fanDuty =
        ref.watch(controlDraftProvider.select((c) => c.fanDuty));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('风扇占空比 (25 kHz PWM)',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            Text('$fanDuty%',
                style: kMonoStyle.copyWith(
                    fontWeight: FontWeight.bold, color: cs.primary)),
          ],
        ),
        Slider(
          min: 0,
          max: 100,
          divisions: 100,
          value: fanDuty.toDouble(),
          onChanged: (v) =>
              ref.read(controlDraftProvider.notifier).setFanDuty(v.round()),
        ),
        Row(
          children: [
            Expanded(
              child: FilledButton.tonal(
                onPressed: () => _exec(() => session.setFan(false, 0)),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 34)),
                child: const Text('自动温控', style: TextStyle(fontSize: 12)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton(
                onPressed: () => _exec(() => session.setFan(true, fanDuty)),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 34)),
                child: Text('设手动 $fanDuty%',
                    style: const TextStyle(fontSize: 12)),
              ),
            ),
          ],
        ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 10),
          child: Divider(height: 1),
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
        const Text('在线参数标定',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        DropdownButtonFormField<int>(
          initialValue: _selectedParamId,
          isExpanded: true,
          decoration: const InputDecoration(
            contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          ),
          items: kParams
              .map((p) => DropdownMenuItem<int>(
                    value: p.id,
                    child: Text(
                      '[0x${p.id.toRadixString(16).padLeft(2, '0').toUpperCase()}] ${p.name}',
                      style: const TextStyle(fontSize: 12),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ))
              .toList(),
          onChanged: (pid) {
            if (pid == null) return;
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
              child: TextField(
                controller: _paramCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                    signed: true, decimal: false),
                textAlign: TextAlign.right,
                onTap: () => _selectAll(_paramCtrl),
                style: kMonoStyle.copyWith(
                    fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 6),
            FilledButton.tonal(
              onPressed: () => _exec(() => session.paramGet(_selectedParamId)),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                minimumSize: const Size(0, 34),
              ),
              child: const Text('读取', style: TextStyle(fontSize: 12)),
            ),
            const SizedBox(width: 6),
            FilledButton(
              onPressed: () {
                final v = int.tryParse(_paramCtrl.text.trim());
                if (v == null) {
                  showAppToast(context, '请输入整数参数值', isError: true);
                  return;
                }
                _exec(() => session.paramSet(_selectedParamId, v), '参数已写入');
              },
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                minimumSize: const Size(0, 34),
              ),
              child: const Text('写入', style: TextStyle(fontSize: 12)),
            ),
          ],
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
        const Text('通信周期与 BLE MTU',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        Text('自动遥测推送周期 (CMD 0x07)',
            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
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
                  child: FilledButton.tonal(
                    onPressed: () => _exec(() => session.setStream(item.$1)),
                    style: FilledButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(0, 30),
                    ),
                    child: Text(item.$2, style: const TextStyle(fontSize: 11)),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('BLE MTU 管理',
                      style:
                          TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  FilledButton.tonal(
                    onPressed: () => _exec(() async {
                      final res = await connNotifier.readBleMtu();
                      _mtuCtrl.text = '${res['ble_mtu']}';
                      if (mounted) {
                        showAppToast(context,
                            '设备 MTU=${res['ble_mtu']}B，最大载荷=${res['ble_max_payload']}B');
                      }
                    }),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: const Size(0, 26),
                    ),
                    child: const Text('读取 MTU', style: TextStyle(fontSize: 11)),
                  ),
                ],
              ),
              const SizedBox(height: 6),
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
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () {
                        _mtuCtrl.text = '23';
                        _exec(() async {
                          final res = await connNotifier.negotiateBleMtu(23);
                          if (mounted) {
                            showAppToast(context,
                                '已切换兼容模式：发送分片 ${res['ble_tx_chunk']}B');
                          }
                        });
                      },
                      style: OutlinedButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(0, 30)),
                      child: const Text('23B 兼容',
                          style: TextStyle(fontSize: 11)),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: FilledButton.tonal(
                      onPressed: () => _exec(() async {
                        final res = await connNotifier.negotiateBleMtu(null);
                        _mtuCtrl.text = '${res['ble_mtu']}';
                        if (mounted) {
                          showAppToast(context,
                              '已启用最大 MTU=${res['ble_mtu']}B (分片 ${res['ble_tx_chunk']}B)');
                        }
                      }),
                      style: FilledButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(0, 30)),
                      child: const Text('自动协商最大',
                          style: TextStyle(fontSize: 11)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _mtuCtrl,
                      keyboardType: TextInputType.number,
                      textAlign: TextAlign.right,
                      onTap: () => _selectAll(_mtuCtrl),
                      style: kMonoStyle.copyWith(
                          fontSize: 12, fontWeight: FontWeight.w600),
                      decoration: const InputDecoration(hintText: '23~517'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  FilledButton(
                    onPressed: () {
                      final v = int.tryParse(_mtuCtrl.text.trim());
                      if (v == null || v < 23 || v > 517) {
                        showAppToast(context, '请输入 23 ~ 517 之间的 ATT_MTU',
                            isError: true);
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
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: const Size(0, 32),
                    ),
                    child: const Text('协商/应用', style: TextStyle(fontSize: 11)),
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
                  child: OutlinedButton.icon(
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
                    style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 32)),
                    icon: const Icon(Icons.download, size: 15),
                    label: Text('导出遥测 CSV ($historyCount)',
                        style: const TextStyle(fontSize: 11)),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton.outlined(
                  onPressed: historyCount == 0
                      ? null
                      : () =>
                          ref.read(telemetryProvider.notifier).clearHistory(),
                  visualDensity: VisualDensity.compact,
                  tooltip: '清空历史曲线数据',
                  icon: const Icon(Icons.delete_outline, size: 16),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildRawLogList(
      List<RawLogEntry> items, ColorScheme cs, bool dark) {
    if (items.isEmpty) {
      return Center(
        child: Text('等待串口/蓝牙收发数据...',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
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
                        ? (dark ? Colors.lightBlue.shade300 : Colors.blue.shade700)
                        : (dark ? Colors.green.shade300 : Colors.green.shade700),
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
        child: Text('暂无系统事件...',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
      );
    }
    final display = items.reversed.toList();
    return ListView.builder(
      reverse: true,
      itemCount: display.length,
      itemBuilder: (context, idx) {
        final item = display[idx];
        final Color c;
        switch (item.level) {
          case LogLevel.ok:
            c = dark ? Colors.green.shade300 : Colors.green.shade700;
          case LogLevel.err:
            c = dark ? Colors.red.shade300 : Colors.red.shade600;
          case LogLevel.warn:
            c = dark ? Colors.amber.shade300 : Colors.amber.shade800;
          case LogLevel.info:
            c = cs.onSurface;
        }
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
                TextSpan(text: item.msg, style: TextStyle(color: c)),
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
    final cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label,
            style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant)),
        const SizedBox(height: 2),
        Row(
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
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(title,
                  style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurfaceVariant)),
              Text(badge,
                  style: kMonoStyle.copyWith(
                      fontSize: 10, color: cs.onSurfaceVariant)),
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
  final IconData icon;
  final Color accent;
  final String value;
  final String unit;
  final Widget? sparkline;
  final Widget footer;

  const _KpiCard({
    required this.title,
    required this.icon,
    required this.accent,
    required this.value,
    required this.unit,
    this.sparkline,
    required this.footer,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ShadCard(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(title,
                  style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Icon(icon, size: 13, color: accent),
              ),
            ],
          ),
          Row(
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
          ?sparkline,
          footer,
        ],
      ),
    );
  }
}

class _MiniInfoTile extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color iconColor;
  final String value;

  const _MiniInfoTile({
    required this.label,
    required this.icon,
    required this.iconColor,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              Icon(icon, size: 13, color: iconColor),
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
    final cs = Theme.of(context).colorScheme;
    final mv = raw != null ? ((raw! * vddaMv) / 4095.0).round() : null;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(12),
      ),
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
              Text(pin,
                  style: kMonoStyle.copyWith(
                      fontSize: 9, color: cs.onSurfaceVariant)),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            raw != null ? '$raw' : '----',
            style: kDisplayNumStyle.copyWith(
                fontSize: 18, letterSpacing: 0.5, height: 1.0),
          ),
          Text(
            mv != null ? '$mv mV' : '-- mV',
            style:
                kMonoStyle.copyWith(fontSize: 10, color: cs.onSurfaceVariant),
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
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 6),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: [
          Text(label,
              style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant)),
          const SizedBox(height: 2),
          Text(value,
              style: kMonoStyle.copyWith(
                  fontSize: 11, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }
}
