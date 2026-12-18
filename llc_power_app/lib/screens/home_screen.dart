import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../core/protocol.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
import '../widgets/ble_device_sheet.dart';
import '../widgets/motion_widgets.dart';
import '../widgets/update_dialog.dart';
import 'calib_tab.dart';
import 'dashboard_tab.dart';
import 'debug_tab.dart';

const String kAppVersion = 'v1.0.0 (Build 1)';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  int _tabIndex = 0;

  @override
  void initState() {
    super.initState();
    if (ref.read(autoInitProvider)) {
      unawaited(_autoCheckUpdateOnLaunch());
    }
  }

  Future<void> _autoCheckUpdateOnLaunch() async {
    await Future<void>.delayed(const Duration(seconds: 2));
    if (!mounted) return;
    final hasNew =
        await ref.read(updateProvider.notifier).checkForUpdate(silent: true);
    if (hasNew && mounted) {
      await showUpdateDialog(context);
    }
  }

  Future<void> _manualCheckUpdate(BuildContext context) async {
    final current = ref.read(updateProvider);
    if (current.hasUpdate) {
      await showUpdateDialog(context);
      return;
    }
    final hasNew =
        await ref.read(updateProvider.notifier).checkForUpdate(silent: false);
    if (!context.mounted) return;
    final next = ref.read(updateProvider);
    if (hasNew) {
      await showUpdateDialog(context);
    } else if (next.status == UpdateStatus.error) {
      showAppToast(context, next.errorMessage ?? '检查更新失败', isError: true);
    } else {
      showAppToast(context, '当前已是最新版本 v${next.currentVersion}');
    }
  }

  String _formatHexVer(String raw) {
    final s = raw.trim();
    if (!s.startsWith('0x') && !s.startsWith('0X')) return s;
    final val = int.tryParse(s.substring(2), radix: 16);
    if (val == null) return s;
    final major = (val >> 4) & 0x0F;
    final minor = val & 0x0F;
    return 'v$major.$minor ($s)';
  }

  Future<void> _showSystemInfoDialog(BuildContext context) async {
    final conn = ref.read(connectionProvider);
    if (conn.status.connected) {
      ref
          .read(powerSessionProvider)
          .sysAction(kSysActGetInfo)
          .catchError((_) {});
    }
    if (ref.read(autoInitProvider) &&
        ref.read(updateProvider).status == UpdateStatus.idle) {
      unawaited(ref.read(updateProvider.notifier).checkForUpdate(silent: true));
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return Consumer(
          builder: (context, ref, _) {
            final c = ref.watch(connectionProvider);
            final info = ref.watch(deviceInfoProvider);
            final upd = ref.watch(updateProvider);
            final checkingUpd = upd.status == UpdateStatus.checking;
            final st = c.status;
            final cs = Theme.of(context).colorScheme;
            final platformLabel = Platform.isWindows
                ? 'Windows Desktop'
                : Platform.isAndroid
                    ? 'Android'
                    : Platform.operatingSystem;
            final connTarget = (st.targetName.isNotEmpty &&
                    st.targetName.toLowerCase() != 'unknown')
                ? st.targetName
                : st.target;

            Widget infoRow(String label, String value, {bool mono = true}) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 96,
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        value,
                        textAlign: TextAlign.right,
                        style: (mono ? kMonoStyle : const TextStyle()).copyWith(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }

            return AlertDialog(
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18)),
              titlePadding: const EdgeInsets.fromLTRB(20, 18, 16, 8),
              contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              title: Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(Icons.info_outline,
                        size: 17, color: cs.onPrimaryContainer),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      '软件与设备信息',
                      style:
                          TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 360,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '上位机软件',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: cs.primary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      infoRow('软件名称', 'LLC 数控电源控制台', mono: false),
                      infoRow('软件版本', 'v${upd.currentVersion}'),
                      infoRow('运行平台', platformLabel),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: upd.hasUpdate
                              ? Colors.green.withValues(alpha: 0.1)
                              : cs.surfaceContainerHighest
                                  .withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: upd.hasUpdate
                                ? Colors.green.withValues(alpha: 0.35)
                                : cs.outlineVariant.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  upd.hasUpdate
                                      ? Icons.new_releases_outlined
                                      : Icons.system_update_alt,
                                  size: 16,
                                  color: upd.hasUpdate
                                      ? Colors.green.shade700
                                      : cs.primary,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    checkingUpd
                                        ? '正在检查 GitHub 最新版本...'
                                        : upd.hasUpdate &&
                                                upd.latestRelease != null
                                            ? '发现新版本 ${upd.latestRelease!.tagName}'
                                            : upd.status == UpdateStatus.error
                                                ? (upd.errorMessage ?? '检查失败')
                                                : '已是最新版本 (GitHub)',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: upd.hasUpdate
                                          ? Colors.green.shade700
                                          : upd.status == UpdateStatus.error
                                              ? Colors.red.shade600
                                              : cs.onSurface,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                if (upd.hasUpdate)
                                  FilledButton(
                                    onPressed: () {
                                      Navigator.of(ctx).pop();
                                      showUpdateDialog(this.context);
                                    },
                                    style: FilledButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10),
                                      minimumSize: const Size(0, 28),
                                    ),
                                    child: const Text('立即更新',
                                        style: TextStyle(fontSize: 11)),
                                  )
                                else
                                  FilledButton.tonal(
                                    onPressed: checkingUpd
                                        ? null
                                        : () => _manualCheckUpdate(ctx),
                                    style: FilledButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10),
                                      minimumSize: const Size(0, 28),
                                    ),
                                    child: Text(
                                      checkingUpd ? '检查中' : '检查更新',
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                  ),
                              ],
                            ),
                            if (upd.hasUpdate && upd.latestRelease != null) ...[
                              const SizedBox(height: 6),
                              Text(
                                upd.latestRelease!.changelog,
                                maxLines: 4,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  height: 1.4,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 10),
                        child: Divider(height: 1),
                      ),
                      Row(
                        children: [
                          Text(
                            '下位机固件与硬件',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: cs.primary,
                            ),
                          ),
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: st.connected
                                  ? Colors.green.withValues(alpha: 0.14)
                                  : cs.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              st.connected ? '已连接' : '未连接',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: st.connected
                                    ? Colors.green.shade700
                                    : cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      if (!st.connected)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            '当前未连接下位机，连接串口或 BLE 后可读取固件版本、协议版本与硬件诊断信息。',
                            style: TextStyle(
                              fontSize: 12,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        )
                      else ...[
                        infoRow(
                          '连接通道',
                          '${st.mode == 'ble' ? 'BLE' : '串口'} · $connTarget',
                        ),
                        if (st.mode == 'ble' && st.bleMtu != null)
                          infoRow(
                            'BLE MTU / 分片',
                            '${st.bleMtu} B / ${st.bleTxChunk} B',
                          ),
                        infoRow('固件版本', _formatHexVer(info.fwVer)),
                        infoRow('协议版本', _formatHexVer(info.protoVer)),
                        infoRow(
                          '输出量程',
                          '${info.voutMinV.toStringAsFixed(2)} ~ ${info.voutMaxV.toStringAsFixed(2)} V / ${info.ioutMaxA.toStringAsFixed(2)} A',
                        ),
                        infoRow(
                          'DAC 回采',
                          'CV ${info.dcvMv} mV · CC ${info.dccMv} mV',
                        ),
                        infoRow('电流零偏 (I0)', '${info.izero} LSB'),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                if (st.connected)
                  TextButton.icon(
                    onPressed: () async {
                      try {
                        await ref
                            .read(powerSessionProvider)
                            .sysAction(kSysActGetInfo);
                        if (ctx.mounted) {
                          showAppToast(ctx, '已刷新下位机信息');
                        }
                      } catch (e) {
                        if (ctx.mounted) {
                          showAppToast(ctx, '$e', isError: true);
                        }
                      }
                    },
                    icon: const Icon(Icons.refresh, size: 15),
                    label: const Text('刷新设备信息'),
                  ),
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('关闭'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showThemeSheet(BuildContext context) {
    showShadSheet<void>(
      context: context,
      side: ShadSheetSide.bottom,
      builder: (ctx) {
        return Consumer(
          builder: (_, sheetRef, _) {
            final settings = sheetRef.watch(settingsProvider);
            final settingsNotifier = sheetRef.read(settingsProvider.notifier);
            final shadCs = ShadTheme.of(ctx).colorScheme;
            return ShadSheet(
              title: const Text('外观、主题与安全设置'),
              description: const Text('所有偏好设置将自动保存在本地'),
              child: Padding(
                padding: const EdgeInsets.only(top: 12, bottom: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          settings.darkMode
                              ? LucideIcons.moon
                              : LucideIcons.sun,
                          size: 16,
                          color: shadCs.mutedForeground,
                        ),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Text('深色模式',
                              style: TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w600)),
                        ),
                        ShadSwitch(
                          value: settings.darkMode,
                          onChanged: (_) => settingsNotifier.toggleDarkMode(),
                        ),
                      ],
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 10),
                      child: ShadSeparator.horizontal(),
                    ),
                    Row(
                      children: [
                        Icon(
                          settings.safeOutputGuard
                              ? LucideIcons.shieldCheck
                              : LucideIcons.shieldOff,
                          size: 16,
                          color: shadCs.mutedForeground,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('高压输出防误触保护',
                                  style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600)),
                              Text(
                                '开启 ON 时需二次确认；关闭 OFF 始终一键急停',
                                style: TextStyle(
                                    fontSize: 11,
                                    color: shadCs.mutedForeground),
                              ),
                            ],
                          ),
                        ),
                        ShadSwitch(
                          value: settings.safeOutputGuard,
                          onChanged: (_) =>
                              settingsNotifier.toggleSafeOutputGuard(),
                        ),
                      ],
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 10),
                      child: ShadSeparator.horizontal(),
                    ),
                    Row(
                      children: [
                        const Text('读数显示滤波',
                            style: TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w600)),
                        const Spacer(),
                        for (final entry in [
                          (DisplayFilterMode.off, '原始'),
                          (DisplayFilterMode.balanced, '标准'),
                          (DisplayFilterMode.steady, '强稳'),
                        ]) ...[
                          const SizedBox(width: 4),
                          if (settings.displayFilterMode == entry.$1)
                            ShadButton(
                              size: ShadButtonSize.sm,
                              height: 28,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                              onPressed: () => settingsNotifier
                                  .setDisplayFilterMode(entry.$1),
                              child: Text(entry.$2,
                                  style: const TextStyle(fontSize: 11)),
                            )
                          else
                            ShadButton.outline(
                              size: ShadButtonSize.sm,
                              height: 28,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                              onPressed: () => settingsNotifier
                                  .setDisplayFilterMode(entry.$1),
                              child: Text(entry.$2,
                                  style: const TextStyle(fontSize: 11)),
                            ),
                        ],
                      ],
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 10),
                      child: ShadSeparator.horizontal(),
                    ),
                    const Text('界面风格与主题色',
                        style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: kSeedOptions.map((opt) {
                        final selected = settings.seedTheme == opt.seed;
                        final dot = Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: opt.color,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: shadCs.border,
                              width: 1,
                            ),
                          ),
                        );
                        return selected
                            ? ShadButton(
                                size: ShadButtonSize.sm,
                                height: 32,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 10),
                                leading: dot,
                                onPressed: () =>
                                    settingsNotifier.setSeedTheme(opt.seed),
                                child: Text(opt.title,
                                    style: const TextStyle(fontSize: 12)),
                              )
                            : ShadButton.outline(
                                size: ShadButtonSize.sm,
                                height: 32,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 10),
                                leading: dot,
                                onPressed: () =>
                                    settingsNotifier.setSeedTheme(opt.seed),
                                child: Text(opt.title,
                                    style: const TextStyle(fontSize: 12)),
                              );
                      }).toList(),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 10),
                      child: ShadSeparator.horizontal(),
                    ),
                    Consumer(
                      builder: (ctx, updateRef, _) {
                        final upd = updateRef.watch(updateProvider);
                        final checking = upd.status == UpdateStatus.checking;
                        return Row(
                          children: [
                            Icon(
                              LucideIcons.refreshCw,
                              size: 16,
                              color: shadCs.mutedForeground,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('软件更新 (GitHub)',
                                      style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600)),
                                  Text(
                                    upd.hasUpdate && upd.latestRelease != null
                                        ? '发现新版本 ${upd.latestRelease!.tagName}（当前 v${upd.currentVersion}）'
                                        : '当前版本 v${upd.currentVersion}',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: upd.hasUpdate
                                          ? shadCs.primary
                                          : shadCs.mutedForeground,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            ShadButton.outline(
                              size: ShadButtonSize.sm,
                              height: 30,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                              enabled: !checking,
                              onPressed: () {
                                Navigator.of(ctx).pop();
                                _manualCheckUpdate(context);
                              },
                              child: Text(
                                checking
                                    ? '检查中...'
                                    : upd.hasUpdate
                                        ? '查看更新'
                                        : '检查更新',
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _toggleConnect(BuildContext context) async {
    final conn = ref.read(connectionProvider);
    final connNotifier = ref.read(connectionProvider.notifier);
    if (conn.status.connected) {
      await connNotifier.disconnect();
      if (context.mounted) showAppToast(context, '连接已断开');
      return;
    }
    if (conn.transportMode == 'serial') {
      if (conn.selectedSerialPort.isEmpty) {
        showAppToast(context, '请先刷新并选择串口', isError: true);
        return;
      }
      try {
        await connNotifier.connectSerial(conn.selectedSerialPort);
        if (context.mounted) {
          showAppToast(context, '已打开串口 ${conn.selectedSerialPort}');
        }
      } catch (e) {
        if (context.mounted) {
          showAppToast(context, e.toString().replaceFirst('Exception: ', ''),
              isError: true);
        }
      }
    } else {
      if (conn.selectedBleAddress.isEmpty) {
        await showBleDeviceSheet(context);
        return;
      }
      try {
        await connNotifier.connectBle(conn.selectedBleAddress);
        if (context.mounted) {
          showAppToast(context, '已连接 ${conn.selectedBleAddress}');
        }
      } catch (e) {
        if (context.mounted) {
          showAppToast(context, e.toString().replaceFirst('Exception: ', ''),
              isError: true);
        }
      }
    }
  }

  Widget _buildPages({required bool isDesktop}) {
    // Keep all 3 tabs mounted to preserve user inputs/drafts,
    // animate switches with smooth fade + directional slide,
    // and pass isActive so hidden tabs do not subscribe to 4Hz rebuilds.
    return AnimatedTabStack(
      index: _tabIndex,
      slideAxis: isDesktop ? Axis.vertical : Axis.horizontal,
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
    final conn = ref.watch(connectionProvider);
    final settings = ref.watch(settingsProvider);
    final settingsNotifier = ref.read(settingsProvider.notifier);
    final connNotifier = ref.read(connectionProvider.notifier);
    final session = ref.read(powerSessionProvider);
    final cs = Theme.of(context).colorScheme;
    final status = conn.status;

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
              child: Tooltip(
                message: 'LLC 数控电源控制台',
                child: _AppLogoBadge(size: 44, radius: 12),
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
                        final active = settings.seedTheme == opt.seed;
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: InkWell(
                            onTap: () => settingsNotifier.setSeedTheme(opt.seed),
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
                    tooltip: '读数滤波：${switch (settings.displayFilterMode) {
                      DisplayFilterMode.off => '原始（关）',
                      DisplayFilterMode.balanced => '标准平滑',
                      DisplayFilterMode.steady => '强稳（推荐）',
                    }}（点击切换）',
                    onPressed: () {
                      final next = switch (settings.displayFilterMode) {
                        DisplayFilterMode.steady => DisplayFilterMode.balanced,
                        DisplayFilterMode.balanced => DisplayFilterMode.off,
                        DisplayFilterMode.off => DisplayFilterMode.steady,
                      };
                      settingsNotifier.setDisplayFilterMode(next);
                      final label = switch (next) {
                        DisplayFilterMode.off => '原始（关闭滤波）',
                        DisplayFilterMode.balanced => '标准平滑',
                        DisplayFilterMode.steady => '强稳滤波',
                      };
                      showAppToast(context, '读数显示滤波已切换：$label');
                    },
                    icon: Icon(
                      settings.displayFilterMode == DisplayFilterMode.off
                          ? Icons.blur_off
                          : Icons.tune,
                      size: 18,
                      color: settings.displayFilterMode != DisplayFilterMode.off
                          ? cs.primary
                          : null,
                    ),
                  ),
                  const SizedBox(height: 8),
                  IconButton.filledTonal(
                    tooltip: settings.safeOutputGuard
                        ? '高压输出防误触：已开启（点击关闭）'
                        : '高压输出防误触：已关闭（点击开启）',
                    onPressed: settingsNotifier.toggleSafeOutputGuard,
                    icon: Icon(
                      settings.safeOutputGuard
                          ? Icons.verified_user
                          : Icons.shield_outlined,
                      size: 18,
                      color: settings.safeOutputGuard ? cs.primary : null,
                    ),
                  ),
                  const SizedBox(height: 8),
                  IconButton.filledTonal(
                    tooltip: settings.darkMode ? '切换到浅色模式' : '切换到深色模式',
                    onPressed: settingsNotifier.toggleDarkMode,
                    icon: Icon(
                        settings.darkMode ? Icons.light_mode : Icons.dark_mode,
                        size: 18),
                  ),
                  const SizedBox(height: 8),
                  Consumer(
                    builder: (_, updateRef, _) {
                      final upd = updateRef.watch(updateProvider);
                      final checking = upd.status == UpdateStatus.checking;
                      return IconButton.filledTonal(
                        tooltip: upd.hasUpdate && upd.latestRelease != null
                            ? '发现新版本 ${upd.latestRelease!.tagName}（点击更新）'
                            : '检查更新（当前 v${upd.currentVersion}）',
                        onPressed:
                            checking ? null : () => _manualCheckUpdate(context),
                        icon: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            checking
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.system_update_alt, size: 18),
                            if (upd.hasUpdate)
                              Positioned(
                                right: -2,
                                top: -2,
                                child: Container(
                                  width: 8,
                                  height: 8,
                                  decoration: const BoxDecoration(
                                    color: Color(0xFF10B981),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );
                    },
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
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: conn.connecting
                              ? Colors.amber.withValues(alpha: 0.18)
                              : status.connected
                                  ? Colors.green.withValues(alpha: 0.14)
                                  : cs.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PulseStatusDot(
                              size: 7,
                              pulse: conn.connecting || status.connected,
                              color: conn.connecting
                                  ? Colors.amber.shade700
                                  : status.connected
                                      ? Colors.green
                                      : cs.outline,
                            ),
                            const SizedBox(width: 4),
                            AnimatedSwitcher(
                              duration: const Duration(milliseconds: 180),
                              child: Text(
                                conn.connecting
                                    ? '连接中...'
                                    : status.connected
                                        ? status.target
                                        : '未连接',
                                key: ValueKey(conn.connecting
                                    ? 'connecting'
                                    : status.connected
                                        ? status.target
                                        : 'idle'),
                                style: kMonoStyle.copyWith(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: conn.connecting
                                      ? Colors.amber.shade800
                                      : status.connected
                                          ? Colors.green.shade700
                                          : cs.onSurfaceVariant,
                                ),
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
                              if (conn.isSerialSupported) ...[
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
                                  selected: {conn.transportMode},
                                  onSelectionChanged: (s) =>
                                      connNotifier.setTransportMode(s.first),
                                ),
                                const SizedBox(width: 8),
                              ],
                              Expanded(
                                child: conn.transportMode == 'serial' &&
                                        conn.isSerialSupported
                                    ? DropdownButtonHideUnderline(
                                        child: DropdownButton<String>(
                                          isExpanded: true,
                                          isDense: true,
                                          value: conn.serialPorts.any((p) =>
                                                  p.device ==
                                                  conn.selectedSerialPort)
                                              ? conn.selectedSerialPort
                                              : null,
                                          hint: const Text('未检测到串口',
                                              style: TextStyle(fontSize: 12)),
                                          items: conn.serialPorts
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
                                                    connNotifier
                                                        .selectSerialPort(v);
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
                                                      : (conn.selectedBleAddress
                                                              .isNotEmpty
                                                          ? conn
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
                                tooltip: conn.transportMode == 'serial'
                                    ? '刷新串口'
                                    : '扫描 BLE 设备',
                                onPressed: (status.connected || conn.scanning)
                                    ? null
                                    : () async {
                                        if (conn.transportMode == 'serial') {
                                          final list = await connNotifier
                                              .refreshSerialPorts();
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
                              if (status.connected)
                                ShadButton.destructive(
                                  size: ShadButtonSize.sm,
                                  height: 32,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12),
                                  enabled: !conn.connecting,
                                  onPressed: () => _toggleConnect(context),
                                  leading:
                                      const Icon(LucideIcons.unlink, size: 14),
                                  child: const Text('断开',
                                      style: TextStyle(fontSize: 12)),
                                )
                              else
                                ShadButton(
                                  size: ShadButtonSize.sm,
                                  height: 32,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12),
                                  enabled: !conn.connecting,
                                  onPressed: () => _toggleConnect(context),
                                  leading: conn.connecting
                                      ? const SizedBox(
                                          width: 13,
                                          height: 13,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(LucideIcons.link, size: 14),
                                  child: Text(
                                    conn.connecting ? '连接中...' : '连接',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),

                      const SizedBox(width: 8),
                      ShadButton.outline(
                        size: ShadButtonSize.sm,
                        height: 34,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        enabled: status.connected,
                        onPressed: () =>
                            session.queryTelemetry().catchError((e) {
                              if (context.mounted) {
                                showAppToast(context, '$e', isError: true);
                              }
                            }),
                        leading: const Icon(LucideIcons.refreshCw, size: 13),
                        child:
                            const Text('查遥测', style: TextStyle(fontSize: 12)),
                      ),
                      const SizedBox(width: 6),
                      Tooltip(
                        message: '软件与固件版本信息',
                        child: ShadIconButton.outline(
                          width: 34,
                          height: 34,
                          onPressed: () => _showSystemInfoDialog(context),
                          icon: const Icon(LucideIcons.info, size: 15),
                        ),
                      ),
                    ],
                  ),
                ),
                ConnectingProgressBar(
                  active: conn.connecting || conn.scanning,
                  color: conn.connecting ? Colors.amber.shade700 : cs.primary,
                ),
                Expanded(child: _buildPages(isDesktop: true)),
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
            const _AppLogoBadge(size: 30, radius: 8),
            const SizedBox(width: 8),
            Expanded(
              child: Consumer(
                builder: (context, ref, _) {
                  final (status, connecting, selectedAddr) = ref.watch(
                    connectionProvider.select(
                        (c) => (c.status, c.connecting, c.selectedBleAddress)),
                  );
                  final dark = Theme.of(context).brightness == Brightness.dark;
                  final okColor =
                      dark ? const Color(0xFF4ADE80) : Colors.green.shade700;
                  final hasRealName = status.targetName.isNotEmpty &&
                      status.targetName.toLowerCase() != 'unknown';
                  final devLabel =
                      hasRealName ? status.targetName : status.target;
                  return Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: () => showBleDeviceSheet(context),
                          borderRadius: BorderRadius.circular(999),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 220),
                            height: 32,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            decoration: BoxDecoration(
                              color: connecting
                                  ? Colors.amber
                                      .withValues(alpha: dark ? 0.2 : 0.14)
                                  : status.connected
                                      ? Colors.green
                                          .withValues(alpha: dark ? 0.18 : 0.13)
                                      : cs.surfaceContainerHighest
                                          .withValues(alpha: 0.8),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: connecting
                                    ? Colors.amber.shade700
                                        .withValues(alpha: 0.5)
                                    : status.connected
                                        ? okColor.withValues(alpha: 0.4)
                                        : cs.outlineVariant
                                            .withValues(alpha: 0.45),
                                width: 0.8,
                              ),
                            ),
                            child: Row(
                              children: [
                                AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 180),
                                  child: connecting
                                      ? SizedBox(
                                          key: const ValueKey('spinner'),
                                          width: 13,
                                          height: 13,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.amber.shade700,
                                          ),
                                        )
                                      : Icon(
                                          status.connected
                                              ? Icons.bluetooth_connected
                                              : Icons.bluetooth_searching,
                                          key: ValueKey(status.connected),
                                          size: 14,
                                          color: status.connected
                                              ? okColor
                                              : cs.primary,
                                        ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    connecting
                                        ? '正在连接设备...'
                                        : status.connected
                                            ? devLabel
                                            : '选择 BLE 设备',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: connecting
                                          ? Colors.amber.shade800
                                          : status.connected
                                              ? okColor
                                              : cs.onSurface,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (status.connected &&
                                    status.bleMtu != null) ...[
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
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (status.connected)
                        ShadButton.destructive(
                          size: ShadButtonSize.sm,
                          height: 30,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          onPressed: connecting
                              ? null
                              : () async {
                                  await ref
                                      .read(connectionProvider.notifier)
                                      .disconnect();
                                  if (context.mounted) {
                                    showAppToast(context, '连接已断开');
                                  }
                                },
                          child:
                              const Text('断开', style: TextStyle(fontSize: 11)),
                        )
                      else
                        ShadButton(
                          size: ShadButtonSize.sm,
                          height: 30,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          enabled: !connecting,
                          onPressed: () async {
                            if (selectedAddr.isEmpty) {
                              await showBleDeviceSheet(context);
                              return;
                            }
                            try {
                              await ref
                                  .read(connectionProvider.notifier)
                                  .connectBle(selectedAddr);
                              if (context.mounted) {
                                final st =
                                    ref.read(connectionProvider).status;
                                final lbl = (st.targetName.isNotEmpty &&
                                        st.targetName.toLowerCase() !=
                                            'unknown')
                                    ? st.targetName
                                    : selectedAddr;
                                showAppToast(context, '已连接 $lbl');
                              }
                            } catch (e) {
                              if (context.mounted) {
                                showAppToast(
                                  context,
                                  e.toString().replaceFirst('Exception: ', ''),
                                  isError: true,
                                );
                              }
                            }
                          },
                          child: Text(connecting ? '连接中' : '连接',
                              style: const TextStyle(fontSize: 11)),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
        actions: [
          Consumer(
            builder: (context, ref, _) {
              final connected = ref.watch(
                connectionProvider.select((c) => c.status.connected),
              );
              final session = ref.read(powerSessionProvider);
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
                              await session.queryTelemetry();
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
                    tooltip: '软件与固件版本信息',
                    icon: const Icon(Icons.info_outline, size: 19),
                    onPressed: () => _showSystemInfoDialog(context),
                  ),
                ],
              );
            },
          ),
          Consumer(
            builder: (context, ref, _) {
              final darkMode = ref.watch(
                settingsProvider.select((s) => s.darkMode),
              );
              return IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: '外观与安全设置',
                icon: Icon(
                    darkMode
                        ? Icons.light_mode_outlined
                        : Icons.palette_outlined,
                    size: 19),
                onPressed: () => _showThemeSheet(context),
              );
            },
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          Consumer(
            builder: (_, ref, _) {
              final (connecting, scanning) = ref.watch(
                connectionProvider.select((c) => (c.connecting, c.scanning)),
              );
              return ConnectingProgressBar(
                active: connecting || scanning,
                color: connecting ? Colors.amber.shade700 : cs.primary,
              );
            },
          ),
          Expanded(child: _buildPages(isDesktop: false)),
        ],
      ),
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

class _AppLogoBadge extends StatelessWidget {
  final double size;
  final double radius;

  const _AppLogoBadge({required this.size, required this.radius});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: dark
              ? const Color(0xFF34D399).withValues(alpha: 0.35)
              : Colors.black.withValues(alpha: 0.12),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: (dark ? const Color(0xFF34D399) : Colors.black)
                .withValues(alpha: dark ? 0.18 : 0.12),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius - 0.8),
        child: Image.asset(
          'assets/icons/app_logo.png',
          width: size,
          height: size,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
        ),
      ),
    );
  }
}
