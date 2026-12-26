import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../providers/app_providers.dart';
import '../theme/app_theme.dart';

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
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final vColor = dark ? const Color(0xFF34D399) : const Color(0xFF0F9D58);
    final iColor = dark ? const Color(0xFF60A5FA) : const Color(0xFF1A73E8);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            InkWell(
              onTap: () => setState(() => _autoApply = !_autoApply),
              borderRadius: BorderRadius.circular(8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: Checkbox(
                      value: _autoApply,
                      onChanged: (v) => setState(() => _autoApply = v ?? false),
                      visualDensity: VisualDensity.compact,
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
            FilledButton.tonalIcon(
              onPressed: widget.onOpenCalib,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                minimumSize: const Size(0, 30),
              ),
              icon: const Icon(Icons.build_outlined, size: 14),
              label: const Text('校准工作台', style: TextStyle(fontSize: 11)),
            ),
            const SizedBox(width: 6),
            IconButton.filledTonal(
              onPressed: () => setState(() => _syncToken++),
              tooltip: '同步下位机当前 DAC 设定值',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.sync, size: 16),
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
  bool _dragging = false;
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
      if (!_dragging) {
        _draftNum = widget.actual!;
        _textCtrl.text = _draftNum.toStringAsFixed(4);
      }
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
            context, '已下发 ${widget.label} = ${clamped.toStringAsFixed(4)} V');
      }
    } catch (e) {
      if (mounted) {
        showAppToast(context, e.toString().replaceFirst('Exception: ', ''),
            isError: true);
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
    final cs = Theme.of(context).colorScheme;
    final isDirty =
        widget.actual != null && (widget.actual! - _draftNum).abs() >= 0.0005;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Text(
                widget.label,
                style:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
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
                    color: Colors.amber.shade700,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: widget.accentColor,
              thumbColor: widget.accentColor,
              trackHeight: 4,
            ),
            child: Slider(
              min: 0.0,
              max: 2.5,
              divisions: 500,
              value: _draftNum.clamp(0.0, 2.5),
              onChangeStart: (_) => _dragging = true,
              onChanged: (v) {
                setState(() {
                  _draftNum = _clamp(v);
                  _textCtrl.text = _draftNum.toStringAsFixed(4);
                });
              },
              onChangeEnd: (v) {
                _dragging = false;
                if (widget.autoApplyOnRelease) {
                  _send(v);
                }
              },
            ),
          ),
          Row(
            children: [
              IconButton.filledTonal(
                onPressed: () => _step(-0.01),
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.remove, size: 16),
                tooltip: '-0.01V',
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  controller: _textCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  textAlign: TextAlign.right,
                  style: kMonoStyle.copyWith(
                      fontSize: 13, fontWeight: FontWeight.w600),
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
                          context, '请输入合法的 ${widget.label} 电压 (0~2.5V)',
                          isError: true);
                      return;
                    }
                    _send(v);
                  },
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filledTonal(
                onPressed: () => _step(0.01),
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.add, size: 16),
                tooltip: '+0.01V',
              ),
              const SizedBox(width: 6),
              FilledButton(
                onPressed: _busy
                    ? null
                    : () {
                        final v = double.tryParse(_textCtrl.text);
                        if (v == null) {
                          showAppToast(
                              context, '请输入合法的 ${widget.label} 电压 (0~2.5V)',
                              isError: true);
                          return;
                        }
                        _send(v);
                      },
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  minimumSize: const Size(0, 36),
                ),
                child: Text(
                  _busy ? '发送中' : (widget.channel == 'cv' ? '设 CV' : '设 CC'),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
