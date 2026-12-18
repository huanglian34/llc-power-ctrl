import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../core/protocol.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
import 'motion_widgets.dart';

Future<void> showBleDeviceSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => const _BleDeviceSheetBody(),
  );
}

class _BleDeviceSheetBody extends ConsumerStatefulWidget {
  const _BleDeviceSheetBody();

  @override
  ConsumerState<_BleDeviceSheetBody> createState() => _BleDeviceSheetBodyState();
}

class _BleDeviceSheetBodyState extends ConsumerState<_BleDeviceSheetBody> {
  final TextEditingController _queryCtrl = TextEditingController();
  bool _hideUnknown = false;
  bool _onlyRecommended = false;
  final Set<String> _expanded = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final conn = ref.read(connectionProvider);
      if (conn.bleDevices.isEmpty && !conn.scanning && !conn.status.connected) {
        _runScan();
      }
    });
  }

  @override
  void dispose() {
    _queryCtrl.dispose();
    super.dispose();
  }

  Future<void> _runScan() async {
    try {
      final devs = await ref
          .read(connectionProvider.notifier)
          .scanBle(timeoutSeconds: 4);
      if (mounted) {
        showAppToast(context, '发现 ${devs.length} 个 BLE 设备');
      }
    } catch (e) {
      if (mounted) {
        showAppToast(context, e.toString().replaceFirst('Exception: ', ''),
            isError: true);
      }
    }
  }

  Future<void> _connect(String address, {String? name}) async {
    try {
      await ref.read(connectionProvider.notifier).connectBle(address);
      if (mounted) {
        final st = ref.read(connectionProvider).status;
        final label = (st.targetName.isNotEmpty &&
                st.targetName.toLowerCase() != 'unknown')
            ? st.targetName
            : ((name != null &&
                    name.isNotEmpty &&
                    name.toLowerCase() != 'unknown')
                ? name
                : address);
        showAppToast(context, '已连接 $label');
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        showAppToast(context, e.toString().replaceFirst('Exception: ', ''),
            isError: true);
      }
    }
  }

  void _copy(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    showAppToast(context, '已复制 $label');
  }

  List<BleDeviceItem> _filter(List<BleDeviceItem> devices) {
    final q = _queryCtrl.text.trim().toLowerCase();
    return devices.where((d) {
      if (_hideUnknown && d.name.toLowerCase() == 'unknown') return false;
      if (_onlyRecommended && !d.recommended) return false;
      if (q.isEmpty) return true;
      if (d.name.toLowerCase().contains(q)) return true;
      if (d.address.toLowerCase().contains(q)) return true;
      if (d.localName.toLowerCase().contains(q)) return true;
      if (d.serviceUuids.any((u) => u.contains(q))) return true;
      if (d.shortUuids.any((u) => u.toLowerCase().contains(q))) return true;
      if (d.manufacturerData
          .any((m) => m.companyId.toLowerCase().contains(q))) {
        return true;
      }
      return false;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final conn = ref.watch(connectionProvider);
    final cs = Theme.of(context).colorScheme;
    final status = conn.status;
    final filtered = _filter(conn.bleDevices);

    return DraggableScrollableSheet(
      initialChildSize: 0.78,
      minChildSize: 0.5,
      maxChildSize: 0.94,
      expand: false,
      builder: (context, scrollCtrl) {
        return Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  Icon(Icons.bluetooth, color: cs.primary, size: 20),
                  const SizedBox(width: 8),
                  const Text(
                    'BLE 蓝牙设备与广播数据',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(width: 8),
                  ShadBadge.secondary(
                    child: Text(
                      '${filtered.length}/${conn.bleDevices.length}',
                      style: kMonoStyle.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (status.connected)
                    ShadButton.destructive(
                      size: ShadButtonSize.sm,
                      height: 32,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      onPressed: () async {
                        await ref.read(connectionProvider.notifier).disconnect();
                        if (context.mounted) {
                          showAppToast(context, '已断开连接');
                        }
                      },
                      leading: const Icon(LucideIcons.unlink, size: 14),
                      child: const Text('断开', style: TextStyle(fontSize: 12)),
                    )
                  else
                    ShadButton(
                      size: ShadButtonSize.sm,
                      height: 32,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      enabled: !conn.scanning,
                      onPressed: _runScan,
                      leading: conn.scanning
                          ? const SizedBox(
                              width: 13,
                              height: 13,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(LucideIcons.refreshCw, size: 14),
                      child: Text(
                        conn.scanning ? '扫描中' : '扫描',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                ],
              ),
            ),

            // Connecting / Scanning animated progress strip
            ConnectingProgressBar(
              active: conn.connecting || conn.scanning,
              color: conn.connecting ? Colors.amber.shade700 : cs.primary,
            ),

            // Connecting banner
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: conn.connecting
                  ? Container(
                      width: double.infinity,
                      margin: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: Colors.amber.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: Colors.amber.shade700.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.amber.shade800,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              '正在连接 ${conn.selectedBleAddress} 并发现透传服务...',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Colors.amber.shade900,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    )
                  : const SizedBox.shrink(),
            ),

            // Connected strip
            if (status.connected)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.green.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            color: Colors.green,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '已连接 ${status.targetName.isNotEmpty ? status.targetName : status.target}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.green.shade700,
                          ),
                        ),
                      ],
                    ),
                    _MiniBadge(
                      text: 'RX:${shortUuid(status.bleNotifyUuid)}',
                      color: Colors.green,
                    ),
                    _MiniBadge(
                      text: 'TX:${shortUuid(status.bleWriteUuid)}',
                      color: Colors.blue,
                    ),
                    if (status.bleMtu != null)
                      _MiniBadge(
                        text: 'MTU ${status.bleMtu}',
                        color: cs.primary,
                      ),
                  ],
                ),
              ),

            // Search & filter row
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Column(
                children: [
                  TextField(
                    controller: _queryCtrl,
                    onChanged: (_) => setState(() {}),
                    style: const TextStyle(fontSize: 13),
                    decoration: InputDecoration(
                      hintText: '搜索名称 / MAC / UUID / 厂商ID...',
                      prefixIcon: const Icon(Icons.search, size: 18),
                      suffixIcon: _queryCtrl.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.close, size: 16),
                              onPressed: () {
                                _queryCtrl.clear();
                                setState(() {});
                              },
                            )
                          : null,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      FilterChip(
                        label: const Text('隐藏无名', style: TextStyle(fontSize: 12)),
                        selected: _hideUnknown,
                        onSelected: (v) => setState(() => _hideUnknown = v),
                        visualDensity: VisualDensity.compact,
                      ),
                      const SizedBox(width: 8),
                      FilterChip(
                        label: const Text('仅看透传/推荐', style: TextStyle(fontSize: 12)),
                        selected: _onlyRecommended,
                        onSelected: (v) => setState(() => _onlyRecommended = v),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                ],
              ),
            ),

            const Divider(height: 1),

            // Device list
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.bluetooth_searching,
                              size: 40, color: cs.outline),
                          const SizedBox(height: 10),
                          Text(
                            conn.scanning
                                ? '正在扫描周围蓝牙设备...'
                                : conn.bleDevices.isEmpty
                                    ? '暂无扫描结果，请点击右上角「扫描」'
                                    : '当前筛选条件下无匹配设备',
                            style: TextStyle(color: cs.outline, fontSize: 13),
                          ),
                        ],
                      ),
                    )
                  : ListView.separated(
                      controller: scrollCtrl,
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, idx) {
                        final d = filtered[idx];
                        final isCurrConn = status.connected &&
                            status.target.toLowerCase() ==
                                d.address.toLowerCase();
                        final isConnectingThis = conn.connecting &&
                            conn.selectedBleAddress.toLowerCase() ==
                                d.address.toLowerCase();
                        final isExp = _expanded.contains(d.address);

                        return AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          color: isConnectingThis
                              ? Colors.amber.withValues(alpha: 0.1)
                              : isCurrConn
                                  ? Colors.green.withValues(alpha: 0.08)
                                  : null,
                          child: Column(
                            children: [
                              ListTile(
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 4),
                                onTap: () {
                                  setState(() {
                                    if (isExp) {
                                      _expanded.remove(d.address);
                                    } else {
                                      _expanded.add(d.address);
                                    }
                                  });
                                },
                                title: Row(
                                  children: [
                                    Expanded(
                                      child: Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              d.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w600,
                                                fontSize: 14,
                                              ),
                                            ),
                                          ),
                                          if (d.recommended &&
                                              !isConnectingThis) ...[
                                            const SizedBox(width: 6),
                                            const _MiniBadge(
                                                text: '推荐',
                                                color: Colors.green),
                                          ],
                                          if (isCurrConn) ...[
                                            const SizedBox(width: 6),
                                            const _MiniBadge(
                                                text: '已连接',
                                                color: Colors.teal),
                                          ],
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    if (isConnectingThis)
                                      const _MiniBadge(
                                          text: '连接中', color: Colors.amber)
                                    else if (isCurrConn)
                                      ShadButton.destructive(
                                        size: ShadButtonSize.sm,
                                        height: 26,
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 10),
                                        onPressed: () async {
                                          await ref
                                              .read(connectionProvider.notifier)
                                              .disconnect();
                                          if (context.mounted) {
                                            showAppToast(context, '已断开连接');
                                          }
                                        },
                                        child: const Text('断开',
                                            style: TextStyle(fontSize: 11)),
                                      )
                                    else
                                      ShadButton(
                                        size: ShadButtonSize.sm,
                                        height: 26,
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 10),
                                        enabled: !conn.connecting,
                                        onPressed: () => _connect(
                                          d.address,
                                          name: d.name,
                                        ),
                                        child: const Text('连接',
                                            style: TextStyle(fontSize: 11)),
                                      ),
                                  ],
                                ),
                                subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const SizedBox(height: 2),
                                    Text(
                                      d.address,
                                      style: kMonoStyle.copyWith(
                                        fontSize: 11,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                    if (d.shortUuids.isNotEmpty ||
                                        d.manufacturerData.isNotEmpty) ...[
                                      const SizedBox(height: 4),
                                      Wrap(
                                        spacing: 4,
                                        runSpacing: 4,
                                        children: [
                                          for (final su
                                              in d.shortUuids.take(3))
                                            _MiniBadge(
                                              text: 'UUID:$su',
                                              color: Colors.indigo,
                                            ),
                                          for (final m in d.manufacturerData)
                                            _MiniBadge(
                                              text:
                                                  'Mfg:${m.companyId}(${m.len}B)',
                                              color: Colors.orange,
                                            ),
                                        ],
                                      ),
                                    ],
                                  ],
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    AnimatedSwitcher(
                                      duration:
                                          const Duration(milliseconds: 180),
                                      child: isConnectingThis
                                          ? Padding(
                                              key: const ValueKey('connecting'),
                                              padding: const EdgeInsets.only(
                                                  right: 6),
                                              child: SizedBox(
                                                width: 18,
                                                height: 18,
                                                child:
                                                    CircularProgressIndicator(
                                                  strokeWidth: 2,
                                                  color: Colors.amber.shade700,
                                                ),
                                              ),
                                            )
                                          : _SignalBadge(
                                              key: const ValueKey('signal'),
                                              rssi: d.rssi,
                                            ),
                                    ),
                                    const SizedBox(width: 4),
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      tooltip: '展开广播数据',
                                      icon: AnimatedRotation(
                                        turns: isExp ? 0.5 : 0.0,
                                        duration:
                                            const Duration(milliseconds: 180),
                                        child: const Icon(
                                          Icons.expand_more,
                                          size: 20,
                                        ),
                                      ),
                                      onPressed: () {
                                        setState(() {
                                          if (isExp) {
                                            _expanded.remove(d.address);
                                          } else {
                                            _expanded.add(d.address);
                                          }
                                        });
                                      },
                                    ),
                                  ],
                                ),
                              ),
                              AnimatedSize(
                                duration: const Duration(milliseconds: 220),
                                curve: Curves.easeOutCubic,
                                child: isExp
                                    ? _buildAdvDrawer(context, d, cs)
                                    : const SizedBox.shrink(),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildAdvDrawer(
      BuildContext context, BleDeviceItem d, ColorScheme cs) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.4)),
      ),
      child: !d.hasAdvPayload
          ? Text(
              '该设备未携带额外广播特征或厂商数据（仅基础广播包）。',
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (d.localName.isNotEmpty || d.txPower != null)
                  Wrap(
                    spacing: 12,
                    children: [
                      if (d.localName.isNotEmpty)
                        Text('广播名: ${d.localName}',
                            style: const TextStyle(fontSize: 11)),
                      if (d.txPower != null)
                        Text('TX Power: ${d.txPower} dBm',
                            style: kMonoStyle.copyWith(fontSize: 11)),
                    ],
                  ),
                if (d.serviceUuids.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    '广播服务 UUID (${d.serviceUuids.length})',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4),
                  for (var i = 0; i < d.serviceUuids.length; i++)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '[${d.shortUuids[i]}] ${d.serviceUuids[i]}',
                            style: kMonoStyle.copyWith(fontSize: 10),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          iconSize: 14,
                          icon: const Icon(Icons.copy),
                          onPressed: () => _copy(d.serviceUuids[i], 'UUID'),
                        ),
                      ],
                    ),
                ],
                if (d.manufacturerData.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    '厂商广播数据 (${d.manufacturerData.length})',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4),
                  for (final m in d.manufacturerData)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${m.companyId} (${m.len}B): ${m.hex}',
                            style: kMonoStyle.copyWith(fontSize: 10),
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          iconSize: 14,
                          icon: const Icon(Icons.copy),
                          onPressed: () => _copy(m.hex, '厂商 HEX'),
                        ),
                      ],
                    ),
                ],
                if (d.serviceData.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    '服务广播数据 (${d.serviceData.length})',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4),
                  for (final s in d.serviceData)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${s.shortUuid} (${s.len}B): ${s.hex}',
                            style: kMonoStyle.copyWith(fontSize: 10),
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          iconSize: 14,
                          icon: const Icon(Icons.copy),
                          onPressed: () => _copy(s.hex, '服务 HEX'),
                        ),
                      ],
                    ),
                ],
              ],
            ),
    );
  }
}

class _MiniBadge extends StatelessWidget {
  final String text;
  final Color color;

  const _MiniBadge({required this.text, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: kMonoStyle.copyWith(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _SignalBadge extends StatelessWidget {
  final int rssi;

  const _SignalBadge({super.key, required this.rssi});

  @override
  Widget build(BuildContext context) {
    final Color color;
    final int bars;
    if (rssi >= -60) {
      color = Colors.green;
      bars = 4;
    } else if (rssi >= -72) {
      color = Colors.blue;
      bars = 3;
    } else if (rssi >= -84) {
      color = Colors.orange;
      bars = 2;
    } else {
      color = Colors.red;
      bars = 1;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: List.generate(4, (i) {
            return Container(
              width: 3,
              height: 5.0 + i * 3.0,
              margin: const EdgeInsets.symmetric(horizontal: 1),
              decoration: BoxDecoration(
                color: i < bars ? color : color.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(2),
              ),
            );
          }),
        ),
        const SizedBox(height: 2),
        Text(
          '${rssi}dBm',
          style: kMonoStyle.copyWith(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }
}
