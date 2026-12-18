import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/protocol.dart';
import '../models/power_models.dart';
import '../services/power_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/ble_device_sheet.dart';
import 'calib_tab.dart';
import 'dashboard_tab.dart';
import 'debug_tab.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tabIndex = 0;

  void _showThemeSheet(BuildContext context) {
    final ctrl = context.read<PowerController>();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return Consumer<PowerController>(
          builder: (_, c, _) => Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('外观、主题与安全设置',
                    style:
                        TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                const SizedBox(height: 14),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('深色模式'),
                  secondary:
                      Icon(c.darkMode ? Icons.dark_mode : Icons.light_mode),
                  value: c.darkMode,
                  onChanged: (_) => ctrl.toggleDarkMode(),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('高压输出防误触保护'),
                  subtitle: const Text(
                    '开启 ON 时需二次确认；关闭 OFF 始终一键急停',
                    style: TextStyle(fontSize: 11),
                  ),
                  secondary: Icon(
                    c.safeOutputGuard
                        ? Icons.verified_user
                        : Icons.shield_outlined,
                  ),
                  value: c.safeOutputGuard,
                  onChanged: (_) => ctrl.toggleSafeOutputGuard(),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Text('读数显示滤波', style: TextStyle(fontSize: 13)),
                    const Spacer(),
                    SegmentedButton<DisplayFilterMode>(
                      showSelectedIcon: false,
                      style: const ButtonStyle(
                        visualDensity: VisualDensity.compact,
                      ),
                      segments: const [
                        ButtonSegment(
                          value: DisplayFilterMode.off,
                          label: Text('原始', style: TextStyle(fontSize: 11)),
                        ),
                        ButtonSegment(
                          value: DisplayFilterMode.balanced,
                          label: Text('标准', style: TextStyle(fontSize: 11)),
                        ),
                        ButtonSegment(
                          value: DisplayFilterMode.steady,
                          label: Text('强稳', style: TextStyle(fontSize: 11)),
                        ),
                      ],
                      selected: {c.displayFilterMode},
                      onSelectionChanged: (s) =>
                          ctrl.setDisplayFilterMode(s.first),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Text('界面风格与主题色', style: TextStyle(fontSize: 13)),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: kSeedOptions.map((opt) {
                    final selected = c.seedTheme == opt.seed;
                    return ChoiceChip(
                      selected: selected,
                      avatar: CircleAvatar(
                        backgroundColor: opt.color,
                        radius: 8,
                      ),
                      label: Text(opt.title),
                      onSelected: (_) => ctrl.setSeedTheme(opt.seed),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _toggleConnect(BuildContext context, PowerController ctrl) async {
    if (ctrl.status.connected) {
      await ctrl.disconnect();
      if (context.mounted) showAppToast(context, '连接已断开');
      return;
    }
    if (ctrl.transportMode == 'serial') {
      if (ctrl.selectedSerialPort.isEmpty) {
        showAppToast(context, '请先刷新并选择串口', isError: true);
        return;
      }
      try {
        await ctrl.connectSerial(ctrl.selectedSerialPort);
        if (context.mounted) {
          showAppToast(context, '已打开串口 ${ctrl.selectedSerialPort}');
        }
      } catch (e) {
        if (context.mounted) {
          showAppToast(context, e.toString().replaceFirst('Exception: ', ''),
              isError: true);
        }
      }
    } else {
      if (ctrl.selectedBleAddress.isEmpty) {
        await showBleDeviceSheet(context);
        return;
      }
      try {
        await ctrl.connectBle(ctrl.selectedBleAddress);
        if (context.mounted) {
          showAppToast(context, '已连接 ${ctrl.selectedBleAddress}');
        }
      } catch (e) {
        if (context.mounted) {
          showAppToast(context, e.toString().replaceFirst('Exception: ', ''),
              isError: true);
        }
      }
    }
  }

  Widget _buildPages() {
    // Keep all 3 tabs mounted in IndexedStack to preserve user inputs/drafts,
    // while passing isActive so hidden tabs do not subscribe to 4Hz rebuilds.
    return IndexedStack(
      index: _tabIndex,
      children: [
        DashboardTab(
          isActive: _tabIndex == 0,
          onOpenCalib: () => setState(() => _tabIndex = 1),
        ),
        CalibTab(isActive: _tabIndex == 1),
        DebugTab(isActive: _tabIndex == 2),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= 860;
    return isDesktop ? _buildDesktopScaffold(context) : _buildMobileScaffold(context);
  }

  // ======================== Desktop Layout (Windows / Tablet) ========================
  Widget _buildDesktopScaffold(BuildContext context) {
    final ctrl = context.watch<PowerController>();
    final cs = Theme.of(context).colorScheme;
    final status = ctrl.status;

    return Scaffold(
      body: Row(
        children: [
          // Left M3 Navigation Rail (72px)
          NavigationRail(
            selectedIndex: _tabIndex,
            onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
            labelType: NavigationRailLabelType.all,
            leading: Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 12),
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(Icons.bolt, color: cs.onPrimaryContainer),
              ),
            ),
            trailing: Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Column(
                      children: kSeedOptions.map((opt) {
                        final active = ctrl.seedTheme == opt.seed;
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: InkWell(
                            onTap: () => ctrl.setSeedTheme(opt.seed),
                            borderRadius: BorderRadius.circular(999),
                            child: Tooltip(
                              message: '动态配色：${opt.title}',
                              child: Container(
                                width: 16,
                                height: 16,
                                decoration: BoxDecoration(
                                  color: opt.color,
                                  shape: BoxShape.circle,
                                  border: active
                                      ? Border.all(
                                          color: cs.onSurface, width: 2)
                                      : null,
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  IconButton.filledTonal(
                    tooltip: '读数滤波：${switch (ctrl.displayFilterMode) {
                      DisplayFilterMode.off => '原始（关）',
                      DisplayFilterMode.balanced => '标准平滑',
                      DisplayFilterMode.steady => '强稳（推荐）',
                    }}（点击切换）',
                    onPressed: () {
                      final next = switch (ctrl.displayFilterMode) {
                        DisplayFilterMode.steady => DisplayFilterMode.balanced,
                        DisplayFilterMode.balanced => DisplayFilterMode.off,
                        DisplayFilterMode.off => DisplayFilterMode.steady,
                      };
                      ctrl.setDisplayFilterMode(next);
                      final label = switch (next) {
                        DisplayFilterMode.off => '原始（关闭滤波）',
                        DisplayFilterMode.balanced => '标准平滑',
                        DisplayFilterMode.steady => '强稳滤波',
                      };
                      showAppToast(context, '读数显示滤波已切换：$label');
                    },
                    icon: Icon(
                      ctrl.displayFilterMode == DisplayFilterMode.off
                          ? Icons.blur_off
                          : Icons.tune,
                      size: 18,
                      color: ctrl.displayFilterMode != DisplayFilterMode.off
                          ? cs.primary
                          : null,
                    ),
                  ),
                  const SizedBox(height: 8),
                  IconButton.filledTonal(
                    tooltip: ctrl.safeOutputGuard
                        ? '高压输出防误触：已开启（点击关闭）'
                        : '高压输出防误触：已关闭（点击开启）',
                    onPressed: ctrl.toggleSafeOutputGuard,
                    icon: Icon(
                      ctrl.safeOutputGuard
                          ? Icons.verified_user
                          : Icons.shield_outlined,
                      size: 18,
                      color: ctrl.safeOutputGuard ? cs.primary : null,
                    ),
                  ),
                  const SizedBox(height: 8),
                  IconButton.filledTonal(
                    tooltip: ctrl.darkMode ? '切换到浅色模式' : '切换到深色模式',
                    onPressed: ctrl.toggleDarkMode,
                    icon: Icon(
                        ctrl.darkMode ? Icons.light_mode : Icons.dark_mode,
                        size: 18),
                  ),
                  const SizedBox(height: 12),
                ],
              ),
            ),
            destinations: const [
              NavigationRailDestination(
                icon: Icon(Icons.dashboard_outlined),
                selectedIcon: Icon(Icons.dashboard),
                label: Text('监控台'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.build_outlined),
                selectedIcon: Icon(Icons.build),
                label: Text('校准'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.terminal_outlined),
                selectedIcon: Icon(Icons.terminal),
                label: Text('调试'),
              ),
            ],
          ),
          VerticalDivider(
              width: 1, color: cs.outlineVariant.withValues(alpha: 0.4)),

          // Right Main Workspace
          Expanded(
            child: Column(
              children: [
                // Top Bar
                Container(
                  height: 58,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: 'LLC ',
                              style: kDisplayNumStyle.copyWith(
                                  fontSize: 16, fontWeight: FontWeight.bold),
                            ),
                            const TextSpan(
                              text: '数控电源控制台',
                              style: TextStyle(
                                  fontSize: 15, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: status.connected
                              ? Colors.green.withValues(alpha: 0.14)
                              : cs.surfaceContainerHighest,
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
                                color: status.connected
                                    ? Colors.green
                                    : cs.outline,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              status.connected ? status.target : '未连接',
                              style: kMonoStyle.copyWith(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: status.connected
                                    ? Colors.green.shade700
                                    : cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (status.connected &&
                          status.mode == 'ble' &&
                          status.bleMtu != null) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: cs.primaryContainer,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            'MTU ${status.bleMtu} (${status.bleTxChunk}B)',
                            style: kMonoStyle.copyWith(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: cs.onPrimaryContainer,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(width: 16),

                      // Unified Pill Connection Bar
                      Expanded(
                        child: Container(
                          height: 40,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          decoration: BoxDecoration(
                            color: cs.surface,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                                color:
                                    cs.outlineVariant.withValues(alpha: 0.4)),
                          ),
                          child: Row(
                            children: [
                              if (ctrl.isSerialSupported) ...[
                                SegmentedButton<String>(
                                  showSelectedIcon: false,
                                  style: const ButtonStyle(
                                    visualDensity: VisualDensity.compact,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  segments: const [
                                    ButtonSegment(
                                      value: 'serial',
                                      label: Text('串口',
                                          style: TextStyle(fontSize: 11)),
                                      icon: Icon(Icons.usb, size: 14),
                                    ),
                                    ButtonSegment(
                                      value: 'ble',
                                      label: Text('BLE',
                                          style: TextStyle(fontSize: 11)),
                                      icon: Icon(Icons.bluetooth, size: 14),
                                    ),
                                  ],
                                  selected: {ctrl.transportMode},
                                  onSelectionChanged: (s) =>
                                      ctrl.setTransportMode(s.first),
                                ),
                                const SizedBox(width: 8),
                              ],
                              Expanded(
                                child: ctrl.transportMode == 'serial' &&
                                        ctrl.isSerialSupported
                                    ? DropdownButtonHideUnderline(
                                        child: DropdownButton<String>(
                                          isExpanded: true,
                                          isDense: true,
                                          value: ctrl.serialPorts.any((p) =>
                                                  p.device ==
                                                  ctrl.selectedSerialPort)
                                              ? ctrl.selectedSerialPort
                                              : null,
                                          hint: const Text('未检测到串口',
                                              style: TextStyle(fontSize: 12)),
                                          items: ctrl.serialPorts
                                              .map((p) => DropdownMenuItem(
                                                    value: p.device,
                                                    child: Text(p.label,
                                                        style: const TextStyle(
                                                            fontSize: 12),
                                                        overflow: TextOverflow
                                                            .ellipsis),
                                                  ))
                                              .toList(),
                                          onChanged: status.connected
                                              ? null
                                              : (v) {
                                                  if (v != null) {
                                                    ctrl.selectSerialPort(v);
                                                  }
                                                },
                                        ),
                                      )
                                    : InkWell(
                                        onTap: () =>
                                            showBleDeviceSheet(context),
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 8, vertical: 6),
                                          child: Row(
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  status.connected &&
                                                          status.mode == 'ble'
                                                      ? '${status.targetName} [${status.target}]'
                                                      : (ctrl.selectedBleAddress
                                                              .isNotEmpty
                                                          ? ctrl
                                                              .selectedBleAddress
                                                          : '点击展开 BLE 设备列表与广播数据'),
                                                  style: const TextStyle(
                                                      fontSize: 12),
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                              const Icon(
                                                  Icons.keyboard_arrow_down,
                                                  size: 16),
                                            ],
                                          ),
                                        ),
                                      ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: ctrl.transportMode == 'serial'
                                    ? '刷新串口'
                                    : '扫描 BLE 设备',
                                onPressed: (status.connected || ctrl.scanning)
                                    ? null
                                    : () async {
                                        if (ctrl.transportMode == 'serial') {
                                          final list =
                                              await ctrl.refreshSerialPorts();
                                          if (context.mounted) {
                                            showAppToast(
                                                context, '发现 ${list.length} 个串口');
                                          }
                                        } else {
                                          await showBleDeviceSheet(context);
                                        }
                                      },
                                icon: const Icon(Icons.refresh, size: 16),
                              ),
                              FilledButton.icon(
                                onPressed: ctrl.connecting
                                    ? null
                                    : () => _toggleConnect(context, ctrl),
                                style: FilledButton.styleFrom(
                                  backgroundColor: status.connected
                                      ? const Color(0xFFE11D48)
                                      : null,
                                  foregroundColor:
                                      status.connected ? Colors.white : null,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 14),
                                  minimumSize: const Size(0, 32),
                                ),
                                icon: Icon(
                                    status.connected
                                        ? Icons.link_off
                                        : Icons.link,
                                    size: 15),
                                label: Text(
                                  status.connected
                                      ? '断开'
                                      : (ctrl.connecting ? '连接中' : '连接'),
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                      const SizedBox(width: 10),
                      FilledButton.tonal(
                        onPressed: status.connected
                            ? () => ctrl.queryTelemetry().catchError((e) {
                                  if (context.mounted) {
                                    showAppToast(context, '$e', isError: true);
                                  }
                                })
                            : null,
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          minimumSize: const Size(0, 34),
                        ),
                        child: const Text('查遥测', style: TextStyle(fontSize: 12)),
                      ),
                      const SizedBox(width: 6),
                      IconButton.filledTonal(
                        tooltip: '设备诊断 (INFO)',
                        onPressed: status.connected
                            ? () async {
                                try {
                                  await ctrl.sysAction(kSysActGetInfo);
                                  if (context.mounted) {
                                    final info = ctrl.deviceInfo;
                                    showAppToast(context,
                                        'Proto=${info.protoVer} FW=${info.fwVer} I0=${info.izero}');
                                  }
                                } catch (e) {
                                  if (context.mounted) {
                                    showAppToast(context, '$e', isError: true);
                                  }
                                }
                              }
                            : null,
                        icon: const Icon(Icons.info_outline, size: 18),
                      ),
                    ],
                  ),
                ),
                Expanded(child: _buildPages()),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ======================== Mobile Layout (Android Phone) ========================
  Widget _buildMobileScaffold(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 50,
        titleSpacing: 12,
        title: Row(
          children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: cs.primaryContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(Icons.bolt, size: 16, color: cs.onPrimaryContainer),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Selector<PowerController, (ConnectionStatus, bool)>(
                selector: (_, c) => (c.status, c.connecting),
                builder: (context, data, _) {
                  final (status, connecting) = data;
                  final dark = Theme.of(context).brightness == Brightness.dark;
                  final okColor =
                      dark ? const Color(0xFF4ADE80) : Colors.green.shade700;
                  final devLabel = status.targetName.isNotEmpty
                      ? status.targetName
                      : status.target;
                  return InkWell(
                    onTap: () => showBleDeviceSheet(context),
                    borderRadius: BorderRadius.circular(999),
                    child: Container(
                      height: 32,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: status.connected
                            ? Colors.green.withValues(alpha: dark ? 0.18 : 0.13)
                            : cs.surfaceContainerHighest.withValues(alpha: 0.8),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: status.connected
                              ? okColor.withValues(alpha: 0.4)
                              : cs.outlineVariant.withValues(alpha: 0.45),
                          width: 0.8,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            status.connected
                                ? Icons.bluetooth_connected
                                : Icons.bluetooth_searching,
                            size: 14,
                            color: status.connected ? okColor : cs.primary,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              connecting
                                  ? '连接中...'
                                  : status.connected
                                      ? devLabel
                                      : '连接 BLE 设备',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color:
                                    status.connected ? okColor : cs.onSurface,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (status.connected && status.bleMtu != null) ...[
                            const SizedBox(width: 4),
                            Text(
                              '${status.bleMtu}',
                              style: kMonoStyle.copyWith(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: okColor,
                              ),
                            ),
                          ],
                          const SizedBox(width: 2),
                          Icon(Icons.keyboard_arrow_down,
                              size: 16, color: cs.onSurfaceVariant),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
        actions: [
          Selector<PowerController, bool>(
            selector: (_, c) => c.status.connected,
            builder: (context, connected, _) {
              final ctrl = context.read<PowerController>();
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: '查遥测',
                    icon: const Icon(Icons.refresh, size: 19),
                    onPressed: connected
                        ? () async {
                            try {
                              await ctrl.queryTelemetry();
                            } catch (e) {
                              if (context.mounted) {
                                showAppToast(context, '$e', isError: true);
                              }
                            }
                          }
                        : null,
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: '设备诊断 (INFO)',
                    icon: const Icon(Icons.info_outline, size: 19),
                    onPressed: connected
                        ? () async {
                            try {
                              await ctrl.sysAction(kSysActGetInfo);
                              if (context.mounted) {
                                final info = ctrl.deviceInfo;
                                showAppToast(context,
                                    'Proto=${info.protoVer} FW=${info.fwVer} I0=${info.izero}');
                              }
                            } catch (e) {
                              if (context.mounted) {
                                showAppToast(context, '$e', isError: true);
                              }
                            }
                          }
                        : null,
                  ),
                ],
              );
            },
          ),
          Selector<PowerController, bool>(
            selector: (_, c) => c.darkMode,
            builder: (context, darkMode, _) => IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: '外观与安全设置',
              icon: Icon(
                  darkMode
                      ? Icons.light_mode_outlined
                      : Icons.palette_outlined,
                  size: 19),
              onPressed: () => _showThemeSheet(context),
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: _buildPages(),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard),
            label: '监控台',
          ),
          NavigationDestination(
            icon: Icon(Icons.build_outlined),
            selectedIcon: Icon(Icons.build),
            label: '校准',
          ),
          NavigationDestination(
            icon: Icon(Icons.terminal_outlined),
            selectedIcon: Icon(Icons.terminal),
            label: '调试',
          ),
        ],
      ),
    );
  }
}
