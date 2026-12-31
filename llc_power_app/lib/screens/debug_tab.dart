import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core/protocol.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
import '../ui/app_glyphs.dart';
import '../widgets/prism_components.dart';

class _FramePreview {
  final bool ok;
  final String info;
  final String hex;

  const _FramePreview({
    required this.ok,
    required this.info,
    required this.hex,
  });
}

class DebugTab extends ConsumerStatefulWidget {
  final bool isActive;

  const DebugTab({super.key, this.isActive = true});

  @override
  ConsumerState<DebugTab> createState() => _DebugTabState();
}

class _DebugTabState extends ConsumerState<DebugTab> {
  String _monitorTab = 'raw'; // raw | event
  String _dirFilter = 'ALL'; // ALL | TX | RX
  String _viewMode = 'HEX'; // HEX | ASCII | BOTH
  bool _paused = false;

  String _sendMode = 'FRAME'; // FRAME | HEX | ASCII
  bool _appendCrlf = true;
  final TextEditingController _freeCtrl = TextEditingController(text: '01');
  final TextEditingController _repeatMsCtrl =
      TextEditingController(text: '500');
  bool _repeatEn = false;
  Timer? _repeatTimer;

  final List<String> _sendHistory = [];
  List<CustomSlot> _localSlots = [];
  bool _slotsInitialized = false;

  @override
  void dispose() {
    _repeatTimer?.cancel();
    _freeCtrl.dispose();
    _repeatMsCtrl.dispose();
    super.dispose();
  }

  void _syncRepeatTimer() {
    _repeatTimer?.cancel();
    _repeatTimer = null;
    final connected = ref.read(connectionProvider).status.connected;
    if (!_repeatEn || !connected) {
      if (_repeatEn && !connected) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _repeatEn = false);
        });
      }
      return;
    }
    final ms = (int.tryParse(_repeatMsCtrl.text) ?? 500).clamp(50, 60000);
    _repeatTimer = Timer.periodic(Duration(milliseconds: ms), (_) {
      if (!ref.read(connectionProvider).status.connected) {
        _repeatTimer?.cancel();
        if (mounted) setState(() => _repeatEn = false);
        return;
      }
      ref
          .read(powerSessionProvider)
          .sendCustom(_sendMode, _freeCtrl.text, appendCrlf: _appendCrlf)
          .catchError((_) {
        _repeatTimer?.cancel();
        if (mounted) setState(() => _repeatEn = false);
      });
    });
  }

  _FramePreview _buildPreview() {
    final text = _freeCtrl.text.trim();
    if (text.isEmpty) {
      return const _FramePreview(ok: false, info: '输入要发送的内容...', hex: '');
    }
    if (_sendMode == 'ASCII') {
      final bytes = utf8.encode(text + (_appendCrlf ? '\r\n' : ''));
      return _FramePreview(
        ok: true,
        info: 'ASCII (${bytes.length} B)',
        hex: toHex(bytes),
      );
    }
    final parsed = parseHexBytes(text);
    if (parsed == null || parsed.isEmpty) {
      return const _FramePreview(
        ok: false,
        info: '十六进制格式有误（需偶数位 0-9 / A-F，空格分隔）',
        hex: '',
      );
    }
    if (_sendMode == 'HEX') {
      return _FramePreview(
        ok: true,
        info: '原始 Hex (${parsed.length} B)',
        hex: toHex(parsed),
      );
    }
    final payloadLen = parsed.length - 1;
    if (payloadLen > kMaxPayload) {
      return _FramePreview(
        ok: false,
        info: 'Payload 超出 14 字节上限（当前 $payloadLen B，全帧将超 20 B）',
        hex: '',
      );
    }
    final frame = packFrame(parsed[0], parsed.sublist(1));
    final crc = frame[frame.length - 2] | (frame[frame.length - 1] << 8);
    return _FramePreview(
      ok: true,
      info:
          '完整帧 (${frame.length}/20 B · CRC=0x${crc.toRadixString(16).padLeft(4, '0').toUpperCase()})',
      hex: toHex(frame),
    );
  }

  Future<void> _exec(Future<void> Function() fn, [String? okMsg]) async {
    try {
      await fn();
      if (mounted && okMsg != null) showAppToast(context, okMsg);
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

  void _sendFree() {
    final trimmed = _freeCtrl.text.trim();
    if (trimmed.isEmpty) {
      showAppToast(context, '发送内容不能为空', isError: true);
      return;
    }
    setState(() {
      _sendHistory.remove(trimmed);
      _sendHistory.insert(0, trimmed);
      if (_sendHistory.length > 20) _sendHistory.removeLast();
    });
    _exec(
      () => ref
          .read(powerSessionProvider)
          .sendCustom(_sendMode, _freeCtrl.text, appendCrlf: _appendCrlf),
    );
  }

  @override
  Widget build(BuildContext context) {
    final logsState = (widget.isActive && !_paused)
        ? ref.watch(logsProvider)
        : ref.read(logsProvider);
    final connected = widget.isActive
        ? ref.watch(connectionProvider.select((c) => c.status.connected))
        : ref.read(connectionProvider).status.connected;
    final customSlots = ref.watch(
      settingsProvider.select((s) => s.customSlots),
    );
    final session = ref.read(powerSessionProvider);
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final stats = logsState.stats;
    final bottomPad = context.bottomInset + 24;

    if (!_slotsInitialized) {
      _localSlots = List<CustomSlot>.from(customSlots);
      _slotsInitialized = true;
    }

    final filteredRaw = _dirFilter == 'ALL'
        ? logsState.rawLogs
        : logsState.rawLogs.where((e) => e.dir == _dirFilter).toList();
    final preview = _buildPreview();
    final isDesktop = MediaQuery.sizeOf(context).width >= 1024;

    final monitorBox = PrismInsetBox(
      radius: 14,
      child: SizedBox(
        height: isDesktop ? null : 210,
        child: _monitorTab == 'raw'
            ? (filteredRaw.isEmpty
                ? Center(
                    child: Text(
                      '等待串口/蓝牙收发数据...',
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  )
                : ListView.builder(
                    reverse: true,
                    itemCount: filteredRaw.length,
                    itemBuilder: (_, idx) {
                      final item = filteredRaw[filteredRaw.length - 1 - idx];
                      final body = _viewMode == 'HEX'
                          ? item.hex
                          : (_viewMode == 'ASCII'
                              ? item.ascii
                              : '${item.hex}  |  ${item.ascii}');
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Text.rich(
                          TextSpan(
                            style: kMonoStyle.copyWith(
                              fontSize: 11,
                              height: 1.35,
                              color: cs.onSurface,
                            ),
                            children: [
                              TextSpan(
                                text: '[${item.ts}] ',
                                style: TextStyle(color: cs.onSurfaceVariant),
                              ),
                              TextSpan(
                                text: '${item.dir}(${item.len}B): ',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: item.dir == 'TX'
                                      ? AppAccents.current(dark)
                                      : AppAccents.voltage(dark),
                                ),
                              ),
                              TextSpan(text: body),
                            ],
                          ),
                        ),
                      );
                    },
                  ))
            : (logsState.logs.isEmpty
                ? Center(
                    child: Text(
                      '暂无系统事件或 ACK 记录...',
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  )
                : ListView.builder(
                    reverse: true,
                    itemCount: logsState.logs.length,
                    itemBuilder: (_, idx) {
                      final item =
                          logsState.logs[logsState.logs.length - 1 - idx];
                      final c = switch (item.level) {
                        LogLevel.ok => AppAccents.success(dark),
                        LogLevel.err => AppAccents.danger(dark),
                        LogLevel.warn => AppAccents.warning(dark),
                        LogLevel.info => cs.onSurface,
                      };
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Text.rich(
                          TextSpan(
                            style: kMonoStyle.copyWith(
                              fontSize: 11,
                              height: 1.35,
                            ),
                            children: [
                              TextSpan(
                                text: '[${item.ts}] ',
                                style: TextStyle(color: cs.onSurfaceVariant),
                              ),
                              TextSpan(
                                text: item.msg,
                                style: TextStyle(color: c),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  )),
      ),
    );

    final monitorCard = PrismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Builder(
            builder: (_) {
              final segBar = PrismSegmentBar<String>(
                height: 30,
                fontSize: 11,
                segments: const [
                  ('raw', '原始收发'),
                  ('event', '系统/ACK'),
                ],
                value: _monitorTab,
                onChanged: (v) => setState(() => _monitorTab = v),
              );
              final actionBtns = <Widget>[
                PrismIconBtn(
                  glyph: _paused ? AppGlyphs.play : AppGlyphs.pause,
                  size: 28,
                  iconSize: 14,
                  tonal: true,
                  tooltip: _paused ? '继续' : '暂停',
                  onPressed: () => setState(() => _paused = !_paused),
                ),
                const SizedBox(width: 4),
                PrismIconBtn(
                  glyph: Glyphs.copy,
                  size: 28,
                  iconSize: 14,
                  tonal: true,
                  tooltip: '复制当前日志',
                  onPressed: () {
                    final text = _monitorTab == 'raw'
                        ? filteredRaw
                            .map(
                              (e) =>
                                  '[${e.ts}] ${e.dir}(${e.len}B): ${_viewMode == 'ASCII' ? e.ascii : e.hex}',
                            )
                            .join('\n')
                        : logsState.logs
                            .map((e) => '[${e.ts}] ${e.msg}')
                            .join('\n');
                    if (text.isEmpty) {
                      showAppToast(context, '当前没有可复制的日志', isError: true);
                      return;
                    }
                    Clipboard.setData(ClipboardData(text: text));
                    showAppToast(context, '日志已复制到剪贴板');
                  },
                ),
                const SizedBox(width: 4),
                PrismIconBtn(
                  glyph: AppGlyphs.trash,
                  size: 28,
                  iconSize: 14,
                  tonal: true,
                  tooltip: '清空',
                  onPressed: () => ref
                      .read(logsProvider.notifier)
                      .clear(_monitorTab == 'raw' ? 'raw' : 'main'),
                ),
              ];
              final titleText = Text(
                '协议监视器',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: cs.onSurface,
                ),
              );
              if (isDesktop) {
                return Row(
                  children: [
                    titleText,
                    const SizedBox(width: 10),
                    SizedBox(width: 156, child: segBar),
                    const Spacer(),
                    ...actionBtns,
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      titleText,
                      const Spacer(),
                      ...actionBtns,
                    ],
                  ),
                  const SizedBox(height: 8),
                  segBar,
                ],
              );
            },
          ),
          if (_monitorTab == 'raw') ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final d in const ['ALL', 'TX', 'RX'])
                  PrismFilterChip(
                    label: d == 'ALL' ? '全部' : '仅 $d',
                    selected: _dirFilter == d,
                    onTap: () => setState(() => _dirFilter = d),
                  ),
                for (final m in const ['HEX', 'ASCII', 'BOTH'])
                  PrismFilterChip(
                    label: m == 'BOTH' ? 'Hex+Asc' : m,
                    mono: true,
                    selected: _viewMode == m,
                    onTap: () => setState(() => _viewMode = m),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 6),
          Text(
            'TX ${stats.txCount}(${stats.txBytes}B) · RX ${stats.rxCount}(${stats.rxBytes}B) · CRC错 ${stats.crcErrors}',
            style: kMonoStyle.copyWith(
              fontSize: 10,
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          if (isDesktop) Expanded(child: monitorBox) else monitorBox,
        ],
      ),
    );

    final senderCard = PrismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                '自由发送',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: cs.onSurface,
                ),
              ),
              const Spacer(),
              if (_sendHistory.isNotEmpty)
                PopupAnchor(
                  placement: PopupPlacement.overAnchorEnd,
                  targetBuilder: (open) => PrismIconBtn(
                    glyph: AppGlyphs.history,
                    size: 28,
                    iconSize: 15,
                    tonal: true,
                    tooltip: '发送历史',
                    onPressed: open,
                  ),
                  popupBuilder: (_) => PopupMenu(
                    items: [
                      for (final h in _sendHistory)
                        PopupMenuItem(
                          label: h,
                          onPressed: () => setState(() => _freeCtrl.text = h),
                        ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          PrismSegmentBar<String>(
            height: 34,
            fontSize: 11.5,
            segments: const [
              ('FRAME', '自动封帧'),
              ('HEX', '原始 Hex'),
              ('ASCII', 'ASCII'),
            ],
            value: _sendMode,
            onChanged: (v) {
              setState(() => _sendMode = v);
              if (_repeatEn) _syncRepeatTimer();
            },
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              if (_sendMode == 'ASCII') ...[
                PressRegion(
                  onTap: () => setState(() => _appendCrlf = !_appendCrlf),
                  shape: AppShape.sm,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 26,
                        height: 26,
                        child: FittedBox(
                          child: Checkbox(
                            value: _appendCrlf,
                            onChanged: (v) =>
                                setState(() => _appendCrlf = v ?? true),
                          ),
                        ),
                      ),
                      const SizedBox(width: 2),
                      Text(
                        '追加 \\r\\n',
                        style: TextStyle(fontSize: 11, color: cs.onSurface),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
              ],
              PressRegion(
                onTap: connected
                    ? () {
                        setState(() => _repeatEn = !_repeatEn);
                        _syncRepeatTimer();
                      }
                    : null,
                shape: AppShape.sm,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 26,
                      height: 26,
                      child: FittedBox(
                        child: Checkbox(
                          value: _repeatEn,
                          onChanged: connected
                              ? (v) {
                                  setState(() => _repeatEn = v ?? false);
                                  _syncRepeatTimer();
                                }
                              : null,
                        ),
                      ),
                    ),
                    const SizedBox(width: 2),
                    Text(
                      '定时循环',
                      style: TextStyle(fontSize: 11, color: cs.onSurface),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 70,
                child: PrismTextField(
                  controller: _repeatMsCtrl,
                  height: 30,
                  radius: 8,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.right,
                  style: kMonoStyle.copyWith(fontSize: 12),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                  onChanged: (_) {
                    if (_repeatEn) _syncRepeatTimer();
                  },
                ),
              ),
              const SizedBox(width: 4),
              Text(
                'ms',
                style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: PrismTextField(
                  controller: _freeCtrl,
                  height: 36,
                  radius: 10,
                  hintText: 'FRAME: 01 或 04 C0 12 FF FF',
                  style: kMonoStyle.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _sendFree(),
                ),
              ),
              const SizedBox(width: 8),
              PrismButton(
                label: '发送',
                glyph: AppGlyphs.send,
                height: 36,
                onPressed: (!connected || !preview.ok) ? null : _sendFree,
              ),
            ],
          ),
          const SizedBox(height: 8),
          PrismInsetBox(
            radius: 10,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  preview.info,
                  style: kMonoStyle.copyWith(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: preview.ok
                        ? AppAccents.success(dark)
                        : AppAccents.danger(dark),
                  ),
                ),
                if (preview.hex.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    preview.hex,
                    style: kMonoStyle.copyWith(
                      fontSize: 11,
                      color: cs.onSurface,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );

    final quickCmdCard = PrismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '快捷协议命令 (v1.0)',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: cs.onSurface,
            ),
          ),
          const SizedBox(height: 10),
          _QuickCmdGroup(
            title: '电源与保护',
            children: [
              _QuickBtn(
                '开启 ON',
                AppAccents.success(dark),
                connected,
                () => _exec(() => session.setPower(true)),
              ),
              _QuickBtn(
                '关闭 OFF',
                AppAccents.danger(dark),
                connected,
                () => _exec(() => session.setPower(false)),
              ),
              _QuickBtn(
                '清故障',
                null,
                connected,
                () => _exec(() => session.sysAction(kSysActClearFault)),
              ),
              _QuickBtn(
                '电流校零',
                null,
                connected,
                () => _exec(() => session.sysAction(kSysActCalZero)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _QuickCmdGroup(
            title: '查询与推送',
            children: [
              _QuickBtn(
                '查遥测',
                cs.primary,
                connected,
                () => _exec(() => session.queryTelemetry()),
              ),
              _QuickBtn(
                '读 ADC',
                null,
                connected,
                () => _exec(() => session.sysAction(kSysActGetAdcRaw)),
              ),
              _QuickBtn(
                '设备信息',
                null,
                connected,
                () => _exec(() => session.sysAction(kSysActGetInfo)),
              ),
              _QuickBtn(
                '推 250ms',
                null,
                connected,
                () => _exec(() => session.setStream(250)),
              ),
              _QuickBtn(
                '停推 0ms',
                null,
                connected,
                () => _exec(() => session.setStream(0)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _QuickCmdGroup(
            title: '风扇与存储',
            children: [
              _QuickBtn(
                '风扇自动',
                null,
                connected,
                () => _exec(() => session.setFan(false, 0)),
              ),
              _QuickBtn(
                '风扇 50%',
                null,
                connected,
                () => _exec(() => session.setFan(true, 50)),
              ),
              _QuickBtn(
                '校准存 Flash',
                null,
                connected,
                () => _exec(() => session.sysAction(kSysActSaveCalib)),
              ),
            ],
          ),
        ],
      ),
    );

    final slotListChildren = [
      for (var i = 0; i < _localSlots.length; i++)
        _SlotRow(
          key: ValueKey('slot_$i'),
          slot: _localSlots[i],
          connected: connected,
          onChanged: (next) => setState(() => _localSlots[i] = next),
          onSend: () => _exec(
            () => session.sendCustom(
              _localSlots[i].mode,
              _localSlots[i].data,
              appendCrlf: _appendCrlf,
            ),
          ),
          onDelete: () => setState(() => _localSlots.removeAt(i)),
        ),
    ];

    final slotsCard = PrismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                '自定义命令槽 (${_localSlots.length})',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: cs.onSurface,
                ),
              ),
              const Spacer(),
              PrismButton.tonal(
                label: '新增',
                glyph: AppGlyphs.add,
                height: 30,
                fontSize: 11,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                onPressed: () {
                  setState(() {
                    _localSlots.add(
                      const CustomSlot(name: '新命令', mode: 'FRAME', data: '01'),
                    );
                  });
                },
              ),
              const SizedBox(width: 6),
              PrismButton(
                label: '保存',
                glyph: AppGlyphs.save,
                height: 30,
                fontSize: 11,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                onPressed: () => _exec(
                  () => ref
                      .read(settingsProvider.notifier)
                      .saveCustomSlots(_localSlots),
                  '自定义命令槽已保存到本地',
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (isDesktop)
            Expanded(child: ListView(children: slotListChildren))
          else
            ...slotListChildren,
        ],
      ),
    );

    if (isDesktop) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              flex: 7,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: monitorCard),
                  const SizedBox(height: 12),
                  senderCard,
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 5,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  quickCmdCard,
                  const SizedBox(height: 12),
                  Expanded(child: slotsCard),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(14, 4, 14, bottomPad),
      children: [
        monitorCard,
        const SizedBox(height: 12),
        senderCard,
        const SizedBox(height: 12),
        quickCmdCard,
        const SizedBox(height: 12),
        slotsCard,
      ],
    );
  }
}

class _QuickCmdGroup extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const _QuickCmdGroup({required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: children),
      ],
    );
  }
}

class _QuickBtn extends StatelessWidget {
  final String label;
  final Color? tint;
  final bool enabled;
  final VoidCallback onPressed;

  const _QuickBtn(this.label, this.tint, this.enabled, this.onPressed);

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    return PrismButton.tonal(
      label: label,
      height: 31,
      fontSize: 11.5,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      backgroundColor: tint?.withValues(alpha: dark ? 0.2 : 0.14),
      foregroundColor: tint,
      onPressed: enabled ? onPressed : null,
    );
  }
}

class _SlotRow extends StatefulWidget {
  final CustomSlot slot;
  final bool connected;
  final ValueChanged<CustomSlot> onChanged;
  final VoidCallback onSend;
  final VoidCallback onDelete;

  const _SlotRow({
    super.key,
    required this.slot,
    required this.connected,
    required this.onChanged,
    required this.onSend,
    required this.onDelete,
  });

  @override
  State<_SlotRow> createState() => _SlotRowState();
}

class _SlotRowState extends State<_SlotRow> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _dataCtrl;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.slot.name);
    _dataCtrl = TextEditingController(text: widget.slot.data);
  }

  @override
  void didUpdateWidget(covariant _SlotRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.slot.name != widget.slot.name &&
        _nameCtrl.text != widget.slot.name) {
      _nameCtrl.text = widget.slot.name;
    }
    if (oldWidget.slot.data != widget.slot.data &&
        _dataCtrl.text != widget.slot.data) {
      _dataCtrl.text = widget.slot.data;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _dataCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PrismInsetBox(
      margin: const EdgeInsets.only(bottom: 8),
      radius: 14,
      padding: const EdgeInsets.all(8),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: PrismTextField(
                  controller: _nameCtrl,
                  height: 32,
                  radius: 9,
                  hintText: '命令名称',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                  onChanged: (v) =>
                      widget.onChanged(widget.slot.copyWith(name: v)),
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 82,
                child: PrismDropdown<String>(
                  height: 32,
                  radius: 9,
                  compact: true,
                  value: widget.slot.mode,
                  textStyle: kMonoStyle.copyWith(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                  items: const [
                    ('FRAME', 'FRAME', null),
                    ('HEX', 'HEX', null),
                    ('ASCII', 'ASCII', null),
                  ],
                  onChanged: (m) =>
                      widget.onChanged(widget.slot.copyWith(mode: m)),
                ),
              ),
              const SizedBox(width: 4),
              PrismIconBtn(
                glyph: AppGlyphs.trash,
                size: 30,
                iconSize: 15,
                tooltip: '删除命令槽',
                onPressed: widget.onDelete,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: PrismTextField(
                  controller: _dataCtrl,
                  height: 32,
                  radius: 9,
                  hintText: '数据内容',
                  style: kMonoStyle.copyWith(fontSize: 12),
                  onChanged: (v) =>
                      widget.onChanged(widget.slot.copyWith(data: v)),
                ),
              ),
              const SizedBox(width: 6),
              PrismButton.tonal(
                label: '发送',
                height: 32,
                fontSize: 12,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                onPressed: widget.connected ? widget.onSend : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
