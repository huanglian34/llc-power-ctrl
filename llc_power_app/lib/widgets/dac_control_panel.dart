import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart';

import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
import '../ui/app_glyphs.dart';
import 'prism_components.dart';

class DacControlPanel extends ConsumerStatefulWidget {
  final VoidCallback onOpenCalib;

  const DacControlPanel({super.key, required this.onOpenCalib});

  @override
  ConsumerState<DacControlPanel> createState() => _DacControlPanelState();
}

class _DacControlPanelState extends ConsumerState<DacControlPanel>
    with AutomaticKeepAliveClientMixin {
  bool _autoApply = false;
  int _syncToken = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final (dacCv, dacCc) = ref.watch(
      telemetryProvider.select((t) => (t.raw.dacCv, t.raw.dacCc)),
    );
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final vColor = AppAccents.voltage(dark);
    final iColor = AppAccents.current(dark);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            PressRegion(
              onTap: () => setState(() => _autoApply = !_autoApply),
              shape: AppShape.sm,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: FittedBox(
                      child: Checkbox(
                        value: _autoApply,
                        onChanged: (v) =>
                            setState(() => _autoApply = v ?? false),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '松手自动下发',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const Spacer(),
            PrismButton.tonal(
              label: '校准工作台',
              glyph: AppGlyphs.calibrate,
              height: 30,
              fontSize: 11,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              onPressed: widget.onOpenCalib,
            ),
            const SizedBox(width: 6),
            PrismIconBtn(
              glyph: AppGlyphs.refresh,
              tonal: true,
              size: 30,
              iconSize: 15,
              tooltip: '同步下位机当前 DAC 设定值',
              onPressed: () => setState(() => _syncToken++),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _DacChannelCard(
          channel: 'cv',
          label: 'DAC_CV',
          actual: dacCv,
          accentColor: vColor,
          autoApplyOnRelease: _autoApply,
          syncToken: _syncToken,
        ),
        const SizedBox(height: 10),
        _DacChannelCard(
          channel: 'cc',
          label: 'DAC_CC',
          actual: dacCc,
          accentColor: iColor,
          autoApplyOnRelease: _autoApply,
          syncToken: _syncToken,
        ),
      ],
    );
  }
}

class _DacChannelCard extends ConsumerStatefulWidget {
  final String channel;
  final String label;
  final double? actual;
  final Color accentColor;
  final bool autoApplyOnRelease;
  final int syncToken;

  const _DacChannelCard({
    required this.channel,
    required this.label,
    required this.actual,
    required this.accentColor,
    required this.autoApplyOnRelease,
    required this.syncToken,
  });

  @override
  ConsumerState<_DacChannelCard> createState() => _DacChannelCardState();
}

class _DacChannelCardState extends ConsumerState<_DacChannelCard> {
  late double _draftNum;
  late TextEditingController _textCtrl;
  bool _busy = false;
  double? _lastActual;

  @override
  void initState() {
    super.initState();
    _draftNum = widget.actual ?? (widget.channel == 'cv' ? 2.5 : 0.0);
    _lastActual = widget.actual;
    _textCtrl = TextEditingController(text: _draftNum.toStringAsFixed(4));
  }

  @override
  void didUpdateWidget(covariant _DacChannelCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.actual != null && widget.actual != _lastActual) {
      _lastActual = widget.actual;
      _draftNum = widget.actual!;
      _textCtrl.text = _draftNum.toStringAsFixed(4);
    }
    if (widget.syncToken != oldWidget.syncToken && widget.actual != null) {
      _draftNum = widget.actual!;
      _textCtrl.text = _draftNum.toStringAsFixed(4);
    }
  }

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  double _clamp(double v) =>
      double.parse(v.clamp(0.0, 2.5).toStringAsFixed(4));

  Future<void> _send(double val) async {
    final clamped = _clamp(val);
    setState(() {
      _draftNum = clamped;
      _textCtrl.text = clamped.toStringAsFixed(4);
      _busy = true;
    });
    final session = ref.read(powerSessionProvider);
    try {
      if (widget.channel == 'cv') {
        await session.setDac(cv: clamped);
      } else {
        await session.setDac(cc: clamped);
      }
      if (mounted) {
        showAppToast(
          context,
          '已下发 ${widget.label} = ${clamped.toStringAsFixed(4)} V',
        );
      }
    } catch (e) {
      if (mounted) {
        showAppToast(
          context,
          e.toString().replaceFirst('Exception: ', ''),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _step(double delta) {
    final base = double.tryParse(_textCtrl.text) ?? _draftNum;
    final next = _clamp(base + delta);
    setState(() {
      _draftNum = next;
      _textCtrl.text = next.toStringAsFixed(4);
    });
    if (widget.autoApplyOnRelease) {
      _send(next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final isDirty =
        widget.actual != null && (widget.actual! - _draftNum).abs() >= 0.0005;

    return PrismInsetBox(
      radius: 16,
      child: Column(
        children: [
          Row(
            children: [
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '实际 ${widget.actual != null ? '${widget.actual!.toStringAsFixed(4)}V' : '-.----V'}',
                style: kMonoStyle.copyWith(
                  fontSize: 11,
                  color: cs.onSurfaceVariant,
                ),
              ),
              const Spacer(),
              Text(
                '${_draftNum.toStringAsFixed(4)} V',
                style: kMonoStyle.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: widget.accentColor,
                ),
              ),
              if (isDirty) ...[
                const SizedBox(width: 4),
                Text(
                  '(未下发)',
                  style: TextStyle(
                    fontSize: 10,
                    color: AppAccents.warning(dark),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 2),
          PrismSlider(
            min: 0.0,
            max: 2.5,
            divisions: 500,
            accentColor: widget.accentColor,
            value: _draftNum.clamp(0.0, 2.5),
            onChanged: (v) {
              setState(() {
                _draftNum = _clamp(v);
                _textCtrl.text = _draftNum.toStringAsFixed(4);
              });
            },
            onChangeEnd: (v) {
              if (widget.autoApplyOnRelease) {
                _send(v);
              }
            },
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              PrismIconBtn(
                glyph: AppGlyphs.remove,
                tonal: true,
                size: 32,
                iconSize: 15,
                tooltip: '-0.01V',
                onPressed: () => _step(-0.01),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: PrismTextField(
                  controller: _textCtrl,
                  height: 34,
                  radius: 10,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  textAlign: TextAlign.right,
                  style: kMonoStyle.copyWith(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                  onChanged: (s) {
                    final v = double.tryParse(s);
                    if (v != null) {
                      setState(() => _draftNum = _clamp(v));
                    }
                  },
                  onSubmitted: (s) {
                    final v = double.tryParse(s);
                    if (v == null) {
                      showAppToast(
                        context,
                        '请输入合法的 ${widget.label} 电压 (0~2.5V)',
                        isError: true,
                      );
                      return;
                    }
                    _send(v);
                  },
                ),
              ),
              const SizedBox(width: 6),
              PrismIconBtn(
                glyph: AppGlyphs.add,
                tonal: true,
                size: 32,
                iconSize: 15,
                tooltip: '+0.01V',
                onPressed: () => _step(0.01),
              ),
              const SizedBox(width: 6),
              PrismButton(
                label: _busy ? '发送中' : (widget.channel == 'cv' ? '设 CV' : '设 CC'),
                loading: _busy,
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                onPressed: _busy
                    ? null
                    : () {
                        final v = double.tryParse(_textCtrl.text);
                        if (v == null) {
                          showAppToast(
                            context,
                            '请输入合法的 ${widget.label} 电压 (0~2.5V)',
                            isError: true,
                          );
                          return;
                        }
                        _send(v);
                      },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
