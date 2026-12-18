import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/protocol.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';

class _FramePreview {
  final bool ok;
  final String info;
  final String hex;

  const _FramePreview({required this.ok, required this.info, required this.hex});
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
        showAppToast(context, e.toString().replaceFirst('Exception: ', ''),
            isError: true);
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
    _exec(() => ref
        .read(powerSessionProvider)
        .sendCustom(_sendMode, _freeCtrl.text, appendCrlf: _appendCrlf));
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
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final stats = logsState.stats;

    if (!_slotsInitialized) {
      _localSlots = List<CustomSlot>.from(customSlots);
      _slotsInitialized = true;
    }

    final filteredRaw = _dirFilter == 'ALL'
        ? logsState.rawLogs
        : logsState.rawLogs.where((e) => e.dir == _dirFilter).toList();
    final preview = _buildPreview();
    final isDesktop = MediaQuery.sizeOf(context).width >= 1024;

    final monitorBox = Container(
      height: isDesktop ? null : 210,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(14),
      ),
      child: _monitorTab == 'raw'
          ? (filteredRaw.isEmpty
              ? Center(
                  child: Text('等待串口/蓝牙收发数据...',
                      style: TextStyle(
                          fontSize: 12, color: cs.onSurfaceVariant)))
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
                          style: kMonoStyle.copyWith(fontSize: 11, height: 1.35),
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
                                    ? (dark
                                        ? Colors.lightBlue.shade300
                                        : Colors.blue.shade700)
                                    : (dark
                                        ? Colors.green.shade300
                                        : Colors.green.shade700),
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
                  child: Text('暂无系统事件或 ACK 记录...',
                      style: TextStyle(
                          fontSize: 12, color: cs.onSurfaceVariant)))
              : ListView.builder(
                  reverse: true,
                  itemCount: logsState.logs.length,
                  itemBuilder: (_, idx) {
                    final item = logsState.logs[logsState.logs.length - 1 - idx];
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
                )),
    );

    final monitorCard = Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('协议监视器',
                    style:
                        TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  style:
                      const ButtonStyle(visualDensity: VisualDensity.compact),
                  segments: const [
                    ButtonSegment(
                        value: 'raw',
                        label: Text('原始收发', style: TextStyle(fontSize: 11))),
                    ButtonSegment(
                        value: 'event',
                        label: Text('系统/ACK', style: TextStyle(fontSize: 11))),
                  ],
                  selected: {_monitorTab},
                  onSelectionChanged: (s) =>
                      setState(() => _monitorTab = s.first),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: _paused ? '继续' : '暂停',
                  icon:
                      Icon(_paused ? Icons.play_arrow : Icons.pause, size: 18),
                  onPressed: () => setState(() => _paused = !_paused),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: '复制当前日志',
                  icon: const Icon(Icons.copy, size: 17),
                  onPressed: () {
                    final text = _monitorTab == 'raw'
                        ? filteredRaw
                            .map((e) =>
                                '[${e.ts}] ${e.dir}(${e.len}B): ${_viewMode == 'ASCII' ? e.ascii : e.hex}')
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
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: '清空',
                  icon: const Icon(Icons.delete_outline, size: 18),
                  onPressed: () => ref
                      .read(logsProvider.notifier)
                      .clear(_monitorTab == 'raw' ? 'raw' : 'main'),
                ),
              ],
            ),
            if (_monitorTab == 'raw') ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final d in const ['ALL', 'TX', 'RX'])
                    ChoiceChip(
                      label: Text(d == 'ALL' ? '全部' : '仅 $d',
                          style: const TextStyle(fontSize: 11)),
                      selected: _dirFilter == d,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => setState(() => _dirFilter = d),
                    ),
                  for (final m in const ['HEX', 'ASCII', 'BOTH'])
                    ChoiceChip(
                      label: Text(m == 'BOTH' ? 'Hex+Asc' : m,
                          style: const TextStyle(fontSize: 11)),
                      selected: _viewMode == m,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => setState(() => _viewMode = m),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 6),
            Text(
              'TX ${stats.txCount}(${stats.txBytes}B) · RX ${stats.rxCount}(${stats.rxBytes}B) · CRC错 ${stats.crcErrors}',
              style: kMonoStyle.copyWith(
                  fontSize: 10, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            if (isDesktop) Expanded(child: monitorBox) else monitorBox,
          ],
        ),
      ),
    );

    final senderCard = Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Text('自由发送',
                        style: TextStyle(
                            fontSize: 14, fontWeight: FontWeight.bold)),
                    const Spacer(),
                    if (_sendHistory.isNotEmpty)
                      PopupMenuButton<String>(
                        tooltip: '发送历史',
                        icon: const Icon(Icons.history, size: 18),
                        onSelected: (v) => setState(() => _freeCtrl.text = v),
                        itemBuilder: (_) => _sendHistory
                            .map((h) => PopupMenuItem(
                                value: h,
                                child: Text(h,
                                    style: kMonoStyle.copyWith(fontSize: 12))))
                            .toList(),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  style:
                      const ButtonStyle(visualDensity: VisualDensity.compact),
                  segments: const [
                    ButtonSegment(
                        value: 'FRAME',
                        label: Text('自动封帧', style: TextStyle(fontSize: 12))),
                    ButtonSegment(
                        value: 'HEX',
                        label: Text('原始 Hex', style: TextStyle(fontSize: 12))),
                    ButtonSegment(
                        value: 'ASCII',
                        label: Text('ASCII', style: TextStyle(fontSize: 12))),
                  ],
                  selected: {_sendMode},
                  onSelectionChanged: (s) {
                    setState(() => _sendMode = s.first);
                    if (_repeatEn) _syncRepeatTimer();
                  },
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    if (_sendMode == 'ASCII') ...[
                      SizedBox(
                        width: 24,
                        height: 24,
                        child: Checkbox(
                          value: _appendCrlf,
                          onChanged: (v) =>
                              setState(() => _appendCrlf = v ?? true),
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                      const Text('追加 \\r\\n', style: TextStyle(fontSize: 11)),
                      const SizedBox(width: 12),
                    ],
                    SizedBox(
                      width: 24,
                      height: 24,
                      child: Checkbox(
                        value: _repeatEn,
                        onChanged: connected
                            ? (v) {
                                setState(() => _repeatEn = v ?? false);
                                _syncRepeatTimer();
                              }
                            : null,
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                    const Text('定时循环', style: TextStyle(fontSize: 11)),
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 68,
                      child: TextField(
                        controller: _repeatMsCtrl,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.right,
                        style: kMonoStyle.copyWith(fontSize: 12),
                        onChanged: (_) {
                          if (_repeatEn) _syncRepeatTimer();
                        },
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text('ms',
                        style: TextStyle(
                            fontSize: 11, color: cs.onSurfaceVariant)),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _freeCtrl,
                        style: kMonoStyle.copyWith(
                            fontSize: 12, fontWeight: FontWeight.w600),
                        decoration: const InputDecoration(
                          hintText: 'FRAME: 01 或 04 C0 12 FF FF',
                        ),
                        onChanged: (_) => setState(() {}),
                        onSubmitted: (_) => _sendFree(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: (!connected || !preview.ok) ? null : _sendFree,
                      icon: const Icon(Icons.send, size: 15),
                      label: const Text('发送'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        preview.info,
                        style: kMonoStyle.copyWith(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: preview.ok
                              ? (dark
                                  ? Colors.green.shade300
                                  : Colors.green.shade700)
                              : Colors.red.shade600,
                        ),
                      ),
                      if (preview.hex.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(preview.hex,
                            style: kMonoStyle.copyWith(fontSize: 11)),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
    );

    final quickCmdCard = Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('快捷协议命令 (v1.0)',
                    style:
                        TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                const SizedBox(height: 10),
                _QuickCmdGroup(
                  title: '电源与保护',
                  children: [
                    _QuickBtn('开启 ON', Colors.green, connected,
                        () => _exec(() => session.setPower(true))),
                    _QuickBtn('关闭 OFF', Colors.red, connected,
                        () => _exec(() => session.setPower(false))),
                    _QuickBtn('清故障', null, connected,
                        () => _exec(() => session.sysAction(kSysActClearFault))),
                    _QuickBtn('电流校零', null, connected,
                        () => _exec(() => session.sysAction(kSysActCalZero))),
                  ],
                ),
                const SizedBox(height: 8),
                _QuickCmdGroup(
                  title: '查询与推送',
                  children: [
                    _QuickBtn('查遥测', cs.primary, connected,
                        () => _exec(() => session.queryTelemetry())),
                    _QuickBtn('读 ADC', null, connected,
                        () => _exec(() => session.sysAction(kSysActGetAdcRaw))),
                    _QuickBtn('设备信息', null, connected,
                        () => _exec(() => session.sysAction(kSysActGetInfo))),
                    _QuickBtn('推 250ms', null, connected,
                        () => _exec(() => session.setStream(250))),
                    _QuickBtn('停推 0ms', null, connected,
                        () => _exec(() => session.setStream(0))),
                  ],
                ),
                const SizedBox(height: 8),
                _QuickCmdGroup(
                  title: '风扇与存储',
                  children: [
                    _QuickBtn('风扇自动', null, connected,
                        () => _exec(() => session.setFan(false, 0))),
                    _QuickBtn('风扇 50%', null, connected,
                        () => _exec(() => session.setFan(true, 50))),
                    _QuickBtn('校准存 Flash', null, connected,
                        () => _exec(() => session.sysAction(kSysActSaveCalib))),
                  ],
                ),
              ],
            ),
          ),
    );

    final slotListChildren = [
      for (var i = 0; i < _localSlots.length; i++)
        _SlotRow(
          key: ValueKey('slot_$i'),
          slot: _localSlots[i],
          connected: connected,
          onChanged: (next) => setState(() => _localSlots[i] = next),
          onSend: () => _exec(() => session.sendCustom(
              _localSlots[i].mode, _localSlots[i].data,
              appendCrlf: _appendCrlf)),
          onDelete: () => setState(() => _localSlots.removeAt(i)),
        ),
    ];

    final slotsCard = Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text('自定义命令槽 (${_localSlots.length})',
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.bold)),
                const Spacer(),
                FilledButton.tonalIcon(
                  onPressed: () {
                    setState(() {
                      _localSlots.add(const CustomSlot(
                          name: '新命令', mode: 'FRAME', data: '01'));
                    });
                  },
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size(0, 30),
                  ),
                  icon: const Icon(Icons.add, size: 15),
                  label: const Text('新增', style: TextStyle(fontSize: 11)),
                ),
                const SizedBox(width: 6),
                FilledButton.icon(
                  onPressed: () => _exec(
                      () => ref
                          .read(settingsProvider.notifier)
                          .saveCustomSlots(_localSlots),
                      '自定义命令槽已保存到本地'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size(0, 30),
                  ),
                  icon: const Icon(Icons.save, size: 15),
                  label: const Text('保存', style: TextStyle(fontSize: 11)),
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
      ),
    );

    if (isDesktop) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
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
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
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
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title,
            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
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
    return FilledButton.tonal(
      onPressed: enabled ? onPressed : null,
      style: FilledButton.styleFrom(
        backgroundColor: tint?.withValues(alpha: 0.16),
        foregroundColor: tint,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        minimumSize: const Size(0, 32),
      ),
      child: Text(label, style: const TextStyle(fontSize: 12)),
    );
  }
}

class _SlotRow extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  initialValue: slot.name,
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w600),
                  decoration: const InputDecoration(hintText: '命令名称'),
                  onChanged: (v) => onChanged(slot.copyWith(name: v)),
                ),
              ),
              const SizedBox(width: 6),
              DropdownButton<String>(
                value: slot.mode,
                underline: const SizedBox.shrink(),
                isDense: true,
                style: kMonoStyle.copyWith(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: cs.onSurface),
                items: const [
                  DropdownMenuItem(value: 'FRAME', child: Text('FRAME')),
                  DropdownMenuItem(value: 'HEX', child: Text('HEX')),
                  DropdownMenuItem(value: 'ASCII', child: Text('ASCII')),
                ],
                onChanged: (m) {
                  if (m != null) onChanged(slot.copyWith(mode: m));
                },
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.delete_outline,
                    size: 18, color: cs.onSurfaceVariant),
                onPressed: onDelete,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  initialValue: slot.data,
                  style: kMonoStyle.copyWith(fontSize: 12),
                  decoration: const InputDecoration(hintText: '数据内容'),
                  onChanged: (v) => onChanged(slot.copyWith(data: v)),
                ),
              ),
              const SizedBox(width: 6),
              FilledButton.tonal(
                onPressed: connected ? onSend : null,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  minimumSize: const Size(0, 34),
                ),
                child: const Text('发送', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
