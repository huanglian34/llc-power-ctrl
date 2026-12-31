import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core/protocol.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
import '../ui/app_glyphs.dart';
import 'motion_widgets.dart';
import 'prism_components.dart';

Future<void> showBleDeviceSheet(BuildContext context) {
  return showSheet<void>(
    context: context,
    props: const SheetProps(sideMaxWidth: 440),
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
  final _barNotifier = ValueNotifier<int>(0);
  final _loadingNotifier = ValueNotifier<bool>(false);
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
    _barNotifier.dispose();
    _loadingNotifier.dispose();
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
        showAppToast(
          context,
          e.toString().replaceFirst('Exception: ', ''),
          isError: true,
        );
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
        showAppToast(
          context,
          e.toString().replaceFirst('Exception: ', ''),
          isError: true,
        );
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
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final status = conn.status;
    final filtered = _filter(conn.bleDevices);
    final isMobile = ViewScope.isMobileOf(context);
    final okColor = AppAccents.success(dark);
    final warnColor = AppAccents.warning(dark);

    _loadingNotifier.value = conn.scanning || conn.connecting;

    final body = Column(
      mainAxisSize: isMobile ? MainAxisSize.min : MainAxisSize.max,
      children: [
        ConnectingProgressBar(
          active: conn.connecting || conn.scanning,
          color: conn.connecting ? warnColor : cs.primary,
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: conn.connecting
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                  child: PrismInsetBox(
                    color: warnColor.withValues(alpha: dark ? 0.18 : 0.12),
                    borderColor: warnColor.withValues(alpha: 0.35),
                    child: Row(
                      children: [
                        const ActivityIndicator(size: 14),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '正在连接 ${conn.selectedBleAddress} 并发现透传服务...',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: warnColor,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        if (status.connected)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
            child: PrismInsetBox(
              color: okColor.withValues(alpha: dark ? 0.16 : 0.1),
              borderColor: okColor.withValues(alpha: 0.35),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7.5,
                        height: 7.5,
                        decoration: BoxDecoration(
                          color: okColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '已连接 ${status.targetName.isNotEmpty ? status.targetName : status.target}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: okColor,
                        ),
                      ),
                    ],
                  ),
                  PrismBadge(
                    label: 'RX:${shortUuid(status.bleNotifyUuid)}',
                    color: okColor,
                    mono: true,
                    fontSize: 10,
                  ),
                  PrismBadge(
                    label: 'TX:${shortUuid(status.bleWriteUuid)}',
                    color: AppAccents.current(dark),
                    mono: true,
                    fontSize: 10,
                  ),
                  if (status.bleMtu != null)
                    PrismBadge(
                      label: 'MTU ${status.bleMtu}',
                      color: cs.primary,
                      mono: true,
                      fontSize: 10,
                    ),
                ],
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Column(
            children: [
              SearchField(
                controller: _queryCtrl,
                height: 38,
                fill: cs.surfaceContainerHighest.withValues(
                  alpha: dark ? 0.65 : 0.72,
                ),
                hintText: '搜索名称 / MAC / UUID / 厂商ID...',
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  PrismFilterChip(
                    label: '隐藏无名',
                    selected: _hideUnknown,
                    onTap: () => setState(() => _hideUnknown = !_hideUnknown),
                  ),
                  const SizedBox(width: 8),
                  PrismFilterChip(
                    label: '仅看透传/推荐',
                    selected: _onlyRecommended,
                    onTap: () =>
                        setState(() => _onlyRecommended = !_onlyRecommended),
                  ),
                  const Spacer(),
                  PrismBadge(
                    label: '${filtered.length}/${conn.bleDevices.length}',
                    mono: true,
                  ),
                ],
              ),
            ],
          ),
        ),
        const PrismDivider(),
        Flexible(
          child: SizedBox(
            height: isMobile ? 380 : null,
            child: filtered.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          GlyphIcon(
                            AppGlyphs.bluetooth,
                            size: 38,
                            color: cs.outline,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            conn.scanning
                                ? '正在扫描周围蓝牙设备...'
                                : conn.bleDevices.isEmpty
                                    ? '暂无扫描结果，请点击右上角「扫描」'
                                    : '当前筛选条件下无匹配设备',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: cs.onSurfaceVariant,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: EdgeInsets.only(bottom: context.bottomInset + 16),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) =>
                        const PrismDivider(indent: 16),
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
                            ? warnColor.withValues(alpha: 0.1)
                            : isCurrConn
                                ? okColor.withValues(alpha: 0.08)
                                : Colors.transparent,
                        child: Column(
                          children: [
                            PressRegion(
                              onTap: () {
                                setState(() {
                                  if (isExp) {
                                    _expanded.remove(d.address);
                                  } else {
                                    _expanded.add(d.address);
                                  }
                                });
                              },
                              overlay: PressRegion.pressOverlay,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 10,
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  d.name,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.w600,
                                                    fontSize: 13.5,
                                                    color: cs.onSurface,
                                                  ),
                                                ),
                                              ),
                                              if (d.recommended &&
                                                  !isConnectingThis) ...[
                                                const SizedBox(width: 6),
                                                PrismBadge(
                                                  label: '推荐',
                                                  color: okColor,
                                                  fontSize: 9.5,
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 6,
                                                    vertical: 2,
                                                  ),
                                                ),
                                              ],
                                              if (isCurrConn) ...[
                                                const SizedBox(width: 6),
                                                PrismBadge(
                                                  label: '已连接',
                                                  color: okColor,
                                                  fontSize: 9.5,
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 6,
                                                    vertical: 2,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            d.address,
                                            style: kMonoStyle.copyWith(
                                              fontSize: 11,
                                              color: cs.onSurfaceVariant,
                                            ),
                                          ),
                                          if (d.shortUuids.isNotEmpty ||
                                              d.manufacturerData
                                                  .isNotEmpty) ...[
                                            const SizedBox(height: 4),
                                            Wrap(
                                              spacing: 4,
                                              runSpacing: 4,
                                              children: [
                                                for (final su
                                                    in d.shortUuids.take(3))
                                                  PrismBadge(
                                                    label: 'UUID:$su',
                                                    color: AppAccents.info(dark),
                                                    mono: true,
                                                    fontSize: 9.5,
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 6,
                                                      vertical: 1.5,
                                                    ),
                                                  ),
                                                for (final m
                                                    in d.manufacturerData)
                                                  PrismBadge(
                                                    label:
                                                        'Mfg:${m.companyId}(${m.len}B)',
                                                    color: AppAccents.power(dark),
                                                    mono: true,
                                                    fontSize: 9.5,
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 6,
                                                      vertical: 1.5,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    if (isConnectingThis)
                                      const ActivityIndicator(size: 16)
                                    else
                                      _SignalBadge(rssi: d.rssi),
                                    const SizedBox(width: 8),
                                    if (isCurrConn)
                                      PrismButton.destructive(
                                        label: '断开',
                                        height: 28,
                                        fontSize: 11,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                        ),
                                        onPressed: () async {
                                          await ref
                                              .read(connectionProvider.notifier)
                                              .disconnect();
                                          if (context.mounted) {
                                            showAppToast(context, '已断开连接');
                                          }
                                        },
                                      )
                                    else
                                      PrismButton(
                                        label: isConnectingThis ? '连接中' : '连接',
                                        height: 28,
                                        fontSize: 11,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                        ),
                                        onPressed: (conn.connecting ||
                                                isConnectingThis)
                                            ? null
                                            : () => _connect(
                                                  d.address,
                                                  name: d.name,
                                                ),
                                      ),
                                    const SizedBox(width: 2),
                                    AnimatedRotation(
                                      turns: isExp ? 0.5 : 0.0,
                                      duration:
                                          const Duration(milliseconds: 180),
                                      child: GlyphIcon(
                                        Glyphs.chevronDown,
                                        size: 14,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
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
        ),
      ],
    );

    return PrismScaffold(
      bar: ScaffoldBar(
        isCompact: isMobile,
        listenable: _barNotifier,
        loading: _loadingNotifier,
        builder: (barCtx) => AppBar(
          toolbarHeight: isMobile ? sheetToolbarHeight : pageToolbarHeight,
          centerTitle: false,
          leading: Center(
            child: PrismIconBtn(
              glyph: Glyphs.close,
              tonal: true,
              size: 32,
              iconSize: 16,
              tooltip: '关闭',
              onPressed: () => Navigator.of(barCtx).pop(),
            ),
          ),
          title: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              GlyphIcon(AppGlyphs.bluetooth, size: 17, color: cs.primary),
              const SizedBox(width: 6),
              const Flexible(
                child: Text(
                  'BLE 蓝牙设备',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          actions: [
            if (status.connected)
              PrismButton.destructive(
                label: '断开',
                glyph: AppGlyphs.unlink,
                height: 30,
                fontSize: 11.5,
                onPressed: () async {
                  await ref.read(connectionProvider.notifier).disconnect();
                  if (context.mounted) {
                    showAppToast(context, '已断开连接');
                  }
                },
              )
            else
              PrismButton(
                label: conn.scanning ? '扫描中' : '扫描',
                glyph: AppGlyphs.refresh,
                loading: conn.scanning,
                height: 30,
                fontSize: 11.5,
                onPressed: conn.scanning ? null : _runScan,
              ),
            const SizedBox(width: 14),
          ],
        ),
      ),
      body: isMobile ? body : AppBarClearance(child: body),
    );
  }

  Widget _buildAdvDrawer(
    BuildContext context,
    BleDeviceItem d,
    ColorScheme cs,
  ) {
    return PrismInsetBox(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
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
                        Text(
                          '广播名: ${d.localName}',
                          style: TextStyle(fontSize: 11, color: cs.onSurface),
                        ),
                      if (d.txPower != null)
                        Text(
                          'TX Power: ${d.txPower} dBm',
                          style: kMonoStyle.copyWith(
                            fontSize: 11,
                            color: cs.onSurface,
                          ),
                        ),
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
                            style: kMonoStyle.copyWith(
                              fontSize: 10,
                              color: cs.onSurface,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        PrismIconBtn(
                          glyph: Glyphs.copy,
                          size: 24,
                          iconSize: 13,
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
                            style: kMonoStyle.copyWith(
                              fontSize: 10,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                        PrismIconBtn(
                          glyph: Glyphs.copy,
                          size: 24,
                          iconSize: 13,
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
                            style: kMonoStyle.copyWith(
                              fontSize: 10,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                        PrismIconBtn(
                          glyph: Glyphs.copy,
                          size: 24,
                          iconSize: 13,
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

class _SignalBadge extends StatelessWidget {
  final int rssi;

  const _SignalBadge({required this.rssi});

  @override
  Widget build(BuildContext context) {
    final dark = context.colorScheme.brightness == Brightness.dark;
    final Color color;
    final int bars;
    if (rssi >= -60) {
      color = AppAccents.success(dark);
      bars = 4;
    } else if (rssi >= -72) {
      color = AppAccents.current(dark);
      bars = 3;
    } else if (rssi >= -84) {
      color = AppAccents.warning(dark);
      bars = 2;
    } else {
      color = AppAccents.danger(dark);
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
            fontSize: 9.5,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }
}
