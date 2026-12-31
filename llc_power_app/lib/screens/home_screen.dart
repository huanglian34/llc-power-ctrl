import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core/protocol.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
import '../ui/app_glyphs.dart';
import '../widgets/ble_device_sheet.dart';
import '../widgets/motion_widgets.dart';
import '../widgets/prism_components.dart';
import '../widgets/update_dialog.dart';
import 'calib_tab.dart';
import 'dashboard_tab.dart';
import 'debug_tab.dart';
import 'settings_screen.dart';

const String kAppVersion = 'v1.0.4 (Build 5)';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen>
    with WidgetsBindingObserver {
  int _tabIndex = 0;
  final _barNotifier = ValueNotifier<int>(0);
  final _loadingNotifier = ValueNotifier<bool>(false);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (ref.read(autoInitProvider)) {
      unawaited(_autoCheckUpdateOnLaunch());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final connected = ref.read(connectionProvider).status.connected;
      if (connected) {
        unawaited(
          ref.read(powerSessionProvider).queryTelemetry().catchError((_) {}),
        );
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _barNotifier.dispose();
    _loadingNotifier.dispose();
    super.dispose();
  }

  Future<void> _autoCheckUpdateOnLaunch() async {
    await Future<void>.delayed(const Duration(seconds: 2));
    if (!mounted) return;
    final hasNew =
        await ref.read(updateProvider.notifier).checkForUpdate(silent: true);
    if (!hasNew || !mounted) return;

    if (ref.read(telemetryProvider).raw.isRunning) {
      final tag = ref.read(updateProvider).latestRelease?.tagName ?? '';
      showAppToast(context, '发现新版本 $tag，请关闭输出后在「设置」中更新');
      return;
    }
    await showUpdateDialog(context);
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

    await showPrismModal<void>(
      context: context,
      builder: (ctx) {
        return Consumer(
          builder: (context, ref, _) {
            final c = ref.watch(connectionProvider);
            final info = ref.watch(deviceInfoProvider);
            final upd = ref.watch(updateProvider);
            final checkingUpd = upd.status == UpdateStatus.checking;
            final st = c.status;
            final cs = context.colorScheme;
            final dark = cs.brightness == Brightness.dark;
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
                          color: cs.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }

            return SizedBox(
              width: 372,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        PrismIconPlate(
                          glyph: AppGlyphs.info,
                          color: cs.primary,
                          size: 34,
                          iconSize: 18,
                          radius: 10,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            '软件与设备信息',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                        PrismIconBtn(
                          glyph: Glyphs.close,
                          size: 30,
                          iconSize: 15,
                          tooltip: '关闭',
                          onPressed: () => Navigator.of(ctx).pop(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '上位机软件',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.bold,
                        color: cs.primary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    infoRow('软件名称', 'LLC 数控电源控制台', mono: false),
                    infoRow('软件版本', 'v${upd.currentVersion}'),
                    infoRow('运行平台', platformLabel),
                    const SizedBox(height: 10),
                    PrismInsetBox(
                      color: upd.hasUpdate
                          ? AppAccents.success(dark)
                              .withValues(alpha: dark ? 0.16 : 0.1)
                          : null,
                      borderColor: upd.hasUpdate
                          ? AppAccents.success(dark).withValues(alpha: 0.35)
                          : null,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              GlyphIcon(
                                upd.hasUpdate
                                    ? AppGlyphs.sparkles
                                    : AppGlyphs.download,
                                size: 16,
                                color: upd.hasUpdate
                                    ? AppAccents.success(dark)
                                    : cs.primary,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  checkingUpd
                                      ? '正在检查最新版本...'
                                      : upd.hasUpdate &&
                                              upd.latestRelease != null
                                          ? '发现新版本 ${upd.latestRelease!.tagName}'
                                          : upd.status == UpdateStatus.error
                                              ? (upd.errorMessage ?? '检查失败')
                                              : '已是最新版本',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: upd.hasUpdate
                                        ? AppAccents.success(dark)
                                        : upd.status == UpdateStatus.error
                                            ? AppAccents.danger(dark)
                                            : cs.onSurface,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 6),
                              if (upd.hasUpdate)
                                PrismButton.success(
                                  label: '立即更新',
                                  height: 28,
                                  fontSize: 11,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                  onPressed: () {
                                    Navigator.of(ctx).pop();
                                    showUpdateDialog(this.context);
                                  },
                                )
                              else
                                PrismButton.tonal(
                                  label: checkingUpd ? '检查中' : '检查更新',
                                  height: 28,
                                  fontSize: 11,
                                  loading: checkingUpd,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                  onPressed: checkingUpd
                                      ? null
                                      : () => _manualCheckUpdate(ctx),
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
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: PrismDivider(),
                    ),
                    Row(
                      children: [
                        Text(
                          '下位机固件与硬件',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.bold,
                            color: cs.primary,
                          ),
                        ),
                        const Spacer(),
                        PrismBadge(
                          label: st.connected ? '已连接' : '未连接',
                          color: st.connected
                              ? AppAccents.success(dark)
                              : cs.onSurfaceVariant,
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (!st.connected)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text(
                          '当前未连接下位机，连接串口或 BLE 后可读取固件版本、协议版本与硬件诊断信息。',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.4,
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
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (st.connected) ...[
                          PrismButton.ghost(
                            label: '刷新设备信息',
                            glyph: AppGlyphs.refresh,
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
                          ),
                          const SizedBox(width: 8),
                        ],
                        PrismButton(
                          label: '关闭',
                          height: 36,
                          onPressed: () => Navigator.of(ctx).pop(),
                        ),
                      ],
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

  void _openSettings(BuildContext context) {
    unawaited(
      SettingsScreen.open(
        context,
        onCheckUpdate: _manualCheckUpdate,
        onShowSystemInfo: _showSystemInfoDialog,
      ),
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
          showAppToast(
            context,
            e.toString().replaceFirst('Exception: ', ''),
            isError: true,
          );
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
          showAppToast(
            context,
            e.toString().replaceFirst('Exception: ', ''),
            isError: true,
          );
        }
      }
    }
  }

  Widget _buildPages({required bool isDesktop, bool keyboardOpen = false}) {
    return AnimatedTabStack(
      index: _tabIndex,
      slideAxis: isDesktop ? Axis.vertical : Axis.horizontal,
      children: [
        DashboardTab(
          isActive: _tabIndex == 0,
          keyboardOpen: keyboardOpen,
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
    final isDesktop = width >= 1024;
    return isDesktop
        ? _buildDesktopShell(context)
        : _buildMobileShell(context);
  }

  // ======================== Desktop Layout (FlClash Sidebar + Floating Bar) ========================
  Widget _buildDesktopShell(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final settingsNotifier = ref.read(settingsProvider.notifier);
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final windowWidth = MediaQuery.sizeOf(context).width;
    final autoCollapse = windowWidth < 1180;
    final expanded = settings.sidebarExpanded && !autoCollapse;

    final sidebarDestinations = const [
      SidebarDestination(glyph: AppGlyphs.dashboard, label: '监控台'),
      SidebarDestination(glyph: AppGlyphs.calibrate, label: '校准'),
      SidebarDestination(glyph: AppGlyphs.terminal, label: '调试'),
    ];

    return Surface(
      color: SurfaceLevel.page.colorOf(cs),
      child: Row(
        children: [
          // Left FlClash Chrome Sidebar (prism_ui NavigationSidebar + brand & footer actions)
          AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            curve: Easing.standard,
            width: expanded ? 220 : 48,
            child: Surface(
              color: cs.chromeSurface,
              shape: BorderDirectional(
                end: BorderSide(
                  color: cs.onSurface.withValues(alpha: dark ? 0.08 : 0.07),
                  width: 0.7,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Brand badge aligned to sidebar width
                  LayoutBuilder(
                    builder: (_, box) {
                      final wide = box.maxWidth >= 140;
                      return Padding(
                        padding: EdgeInsets.fromLTRB(
                          wide ? 14 : 9,
                          12,
                          wide ? 12 : 9,
                          4,
                        ),
                        child: Row(
                          mainAxisAlignment: wide
                              ? MainAxisAlignment.start
                              : MainAxisAlignment.center,
                          children: [
                            const AppLogoBadge(size: 30, radius: 9),
                            if (wide) ...[
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'LLC 电源台',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: cs.onSurface,
                                        height: 1.15,
                                      ),
                                    ),
                                    Text(
                                      'v1.0.4',
                                      maxLines: 1,
                                      style: kMonoStyle.copyWith(
                                        fontSize: 10,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),

                  // Native prism_ui NavigationSidebar with stretchy indicator
                  Expanded(
                    child: NavigationSidebar(
                      destinations: sidebarDestinations,
                      selectedIndex: _tabIndex,
                      expanded: expanded,
                      onSelected: (idx) => setState(() => _tabIndex = idx),
                      onToggle: () {
                        if (autoCollapse) {
                          showAppToast(context, '窗口宽度 ≥ 1180px 时可展开侧边栏');
                          return;
                        }
                        settingsNotifier.setSidebarExpanded(!expanded);
                      },
                    ),
                  ),

                  // Bottom FlClash quick utility footer
                  LayoutBuilder(
                    builder: (_, box) {
                      final wide = box.maxWidth >= 165;
                      return Padding(
                        padding: EdgeInsets.fromLTRB(
                          wide ? 12 : 6,
                          8,
                          wide ? 12 : 6,
                          12,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (wide)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: DecoratedBox(
                                  decoration: ShapeDecoration(
                                    color: cs.onSurface.withValues(
                                      alpha: dark ? 0.06 : 0.05,
                                    ),
                                    shape: AppShape.full,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 7,
                                    ),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        for (final opt in kSeedOptions)
                                          Tooltip(
                                            message: '配色：${opt.title}',
                                            child: PressRegion(
                                              onTap: () => settingsNotifier
                                                  .setSeedTheme(opt.seed),
                                              shape: AppShape.circle,
                                              child: AnimatedContainer(
                                                duration: const Duration(
                                                  milliseconds: 160,
                                                ),
                                                width: 18,
                                                height: 18,
                                                decoration: BoxDecoration(
                                                  color: opt.color,
                                                  shape: BoxShape.circle,
                                                  border: settings.seedTheme ==
                                                          opt.seed
                                                      ? Border.all(
                                                          color: cs.onSurface,
                                                          width: 2.2,
                                                        )
                                                      : null,
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            if (wide)
                              Consumer(
                                builder: (_, updateRef, _) {
                                  final upd = updateRef.watch(updateProvider);
                                  final checking =
                                      upd.status == UpdateStatus.checking;
                                  return Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      PrismIconBtn(
                                        glyph: AppGlyphs.filter,
                                        tonal: true,
                                        selected: settings.displayFilterMode !=
                                            DisplayFilterMode.off,
                                        tooltip: '切换读数滤波',
                                        onPressed: _cycleFilter,
                                      ),
                                      PrismIconBtn(
                                        glyph: settings.darkMode
                                            ? AppGlyphs.sun
                                            : AppGlyphs.moon,
                                        tonal: true,
                                        tooltip: settings.darkMode
                                            ? '切换到浅色模式'
                                            : '切换到深色模式',
                                        onPressed:
                                            settingsNotifier.toggleDarkMode,
                                      ),
                                      PrismIconBtn(
                                        glyph: AppGlyphs.download,
                                        tonal: true,
                                        showDot: upd.hasUpdate,
                                        tooltip: upd.hasUpdate &&
                                                upd.latestRelease != null
                                            ? '发现新版本 ${upd.latestRelease!.tagName}'
                                            : '检查更新（当前 v${upd.currentVersion}）',
                                        onPressed: checking
                                            ? null
                                            : () => _manualCheckUpdate(context),
                                      ),
                                      PrismIconBtn(
                                        glyph: AppGlyphs.settings,
                                        tonal: true,
                                        tooltip: '设置',
                                        onPressed: () => _openSettings(context),
                                      ),
                                    ],
                                  );
                                },
                              )
                            else
                              Consumer(
                                builder: (_, updateRef, _) {
                                  final upd = updateRef.watch(updateProvider);
                                  final checking =
                                      upd.status == UpdateStatus.checking;
                                  return Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      PrismIconBtn(
                                        glyph: settings.darkMode
                                            ? AppGlyphs.sun
                                            : AppGlyphs.moon,
                                        tonal: true,
                                        size: 34,
                                        tooltip:
                                            settings.darkMode ? '浅色模式' : '深色模式',
                                        onPressed:
                                            settingsNotifier.toggleDarkMode,
                                      ),
                                      const SizedBox(height: 6),
                                      PrismIconBtn(
                                        glyph: AppGlyphs.download,
                                        tonal: true,
                                        size: 34,
                                        showDot: upd.hasUpdate,
                                        tooltip: '检查更新',
                                        onPressed: checking
                                            ? null
                                            : () => _manualCheckUpdate(context),
                                      ),
                                      const SizedBox(height: 6),
                                      PrismIconBtn(
                                        glyph: AppGlyphs.settings,
                                        tonal: true,
                                        size: 34,
                                        tooltip: '设置',
                                        onPressed: () => _openSettings(context),
                                      ),
                                    ],
                                  );
                                },
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),

          // Right Main Workspace
          Expanded(
            child: PrismScaffold(
              bar: ScaffoldBar(
                isCompact: false,
                listenable: _barNotifier,
                loading: _loadingNotifier,
                builder: (barCtx) => _buildDesktopTopBar(barCtx),
              ),
              body: AppBarClearance(
                child: Column(
                  children: [
                    Consumer(
                      builder: (_, ref, _) {
                        final (connecting, scanning) = ref.watch(
                          connectionProvider.select(
                            (c) => (c.connecting, c.scanning),
                          ),
                        );
                        return ConnectingProgressBar(
                          active: connecting || scanning,
                          color: connecting
                              ? AppAccents.warning(dark)
                              : cs.primary,
                        );
                      },
                    ),
                    Expanded(child: _buildPages(isDesktop: true)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _cycleFilter() {
    final settings = ref.read(settingsProvider);
    final next = switch (settings.displayFilterMode) {
      DisplayFilterMode.steady => DisplayFilterMode.balanced,
      DisplayFilterMode.balanced => DisplayFilterMode.off,
      DisplayFilterMode.off => DisplayFilterMode.steady,
    };
    ref.read(settingsProvider.notifier).setDisplayFilterMode(next);
    final label = switch (next) {
      DisplayFilterMode.off => '原始（关闭滤波）',
      DisplayFilterMode.balanced => '标准平滑',
      DisplayFilterMode.steady => '强稳滤波',
    };
    showAppToast(context, '读数显示滤波已切换：$label');
  }

  Widget _buildDesktopTopBar(BuildContext context) {
    final conn = ref.watch(connectionProvider);
    final connNotifier = ref.read(connectionProvider.notifier);
    final session = ref.read(powerSessionProvider);
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final status = conn.status;

    final statusColor = conn.connecting
        ? AppAccents.warning(dark)
        : status.connected
            ? AppAccents.success(dark)
            : cs.outline;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final tightTopBar = constraints.maxWidth < 980;
          return SizedBox(
            height: 46,
            child: Row(
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: 'LLC ',
                        style: kDisplayNumStyle.copyWith(
                          fontSize: 22,
                          height: 1.0,
                          color: cs.primary,
                        ),
                      ),
                      TextSpan(
                        text: tightTopBar ? '电源台' : '数控电源控制台',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: cs.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  flex: 0,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: tightTopBar ? 110 : 180,
                    ),
                    child: PrismBadge(
                      label: conn.connecting
                          ? '连接中...'
                          : status.connected
                              ? (status.targetName.isNotEmpty &&
                                      status.targetName.toLowerCase() !=
                                          'unknown'
                                  ? status.targetName
                                  : status.target)
                              : '未连接',
                      color: statusColor,
                      mono: status.connected,
                      leading: PulseStatusDot(
                        size: 6,
                        pulse: conn.connecting,
                        color: statusColor,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                    ),
                  ),
                ),
                if (!tightTopBar &&
                    status.connected &&
                    status.mode == 'ble' &&
                    status.bleMtu != null) ...[
                  const SizedBox(width: 6),
                  PrismBadge(
                    label: 'MTU ${status.bleMtu} (${status.bleTxChunk}B)',
                    color: cs.primary,
                    mono: true,
                  ),
                ],
                SizedBox(width: tightTopBar ? 10 : 14),

            // Unified FlClash Liquid Pill Connection Bar
            Expanded(
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: SurfaceLevel.card
                      .colorOf(cs)
                      .withValues(alpha: dark ? 0.92 : 0.95),
                  shape: AppShape.full.copyWith(
                    side: BorderSide(
                      color: cs.onSurface.withValues(alpha: dark ? 0.1 : 0.08),
                      width: 0.8,
                    ),
                  ),
                ),
                child: SizedBox(
                  height: 42,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    child: Row(
                      children: [
                        if (conn.isSerialSupported) ...[
                          SizedBox(
                            width: 120,
                            child: PrismSegmentBar<String>(
                              height: 32,
                              fontSize: 11,
                              segments: const [
                                ('serial', '串口'),
                                ('ble', 'BLE'),
                              ],
                              value: conn.transportMode,
                              onChanged: (v) =>
                                  connNotifier.setTransportMode(v),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: conn.transportMode == 'serial' &&
                                  conn.isSerialSupported
                              ? PrismDropdown<String>(
                                  height: 32,
                                  radius: AppCorner.full,
                                  fillColor: Colors.transparent,
                                  placeholder: '未检测到串口',
                                  enabled: !status.connected,
                                  value: conn.serialPorts.any(
                                    (p) => p.device == conn.selectedSerialPort,
                                  )
                                      ? conn.selectedSerialPort
                                      : null,
                                  items: [
                                    for (final p in conn.serialPorts)
                                      (p.device, p.label, null),
                                  ],
                                  onChanged: (v) =>
                                      connNotifier.selectSerialPort(v),
                                )
                              : PressRegion(
                                  onTap: () => showBleDeviceSheet(context),
                                  shape: AppShape.full,
                                  overlay: PressRegion.hoverOverlay,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                    child: Row(
                                      children: [
                                        GlyphIcon(
                                          AppGlyphs.bluetooth,
                                          size: 14,
                                          color: cs.primary,
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            status.connected &&
                                                    status.mode == 'ble'
                                                ? '${status.targetName} [${status.target}]'
                                                : (conn.selectedBleAddress
                                                        .isNotEmpty
                                                    ? conn.selectedBleAddress
                                                    : '点击展开 BLE 设备列表与广播数据'),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: cs.onSurface,
                                            ),
                                          ),
                                        ),
                                        GlyphIcon(
                                          Glyphs.chevronDown,
                                          size: 14,
                                          color: cs.onSurfaceVariant,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                        ),
                        const SizedBox(width: 4),
                        PrismIconBtn(
                          glyph: AppGlyphs.refresh,
                          size: 32,
                          iconSize: 15,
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
                                        context,
                                        '发现 ${list.length} 个串口',
                                      );
                                    }
                                  } else {
                                    await showBleDeviceSheet(context);
                                  }
                                },
                        ),
                        const SizedBox(width: 4),
                        if (status.connected)
                          PrismButton.destructive(
                            label: '断开',
                            glyph: AppGlyphs.unlink,
                            height: 32,
                            onPressed: conn.connecting
                                ? null
                                : () => _toggleConnect(context),
                          )
                        else
                          PrismButton(
                            label: conn.connecting ? '连接中...' : '连接',
                            glyph: AppGlyphs.link,
                            loading: conn.connecting,
                            height: 32,
                            onPressed: conn.connecting
                                ? null
                                : () => _toggleConnect(context),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            const SizedBox(width: 8),
            PrismButton.outline(
              label: '查遥测',
              glyph: AppGlyphs.refresh,
              height: 36,
              onPressed: status.connected
                  ? () => session.queryTelemetry().catchError((e) {
                        if (context.mounted) {
                          showAppToast(context, '$e', isError: true);
                        }
                      })
                  : null,
            ),
            const SizedBox(width: 6),
            PrismIconBtn(
              glyph: AppGlyphs.info,
              outline: true,
              size: 36,
              iconSize: 16,
              tooltip: '软件与固件版本信息',
              onPressed: () => _showSystemInfoDialog(context),
            ),
          ],
        ),
          );
        },
      ),
    );
  }

  // ======================== Mobile Layout (FlClash Floating Liquid-Glass Dock) ========================
  Widget _buildMobileShell(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final dockInset = NavigationDock.insetOf(context);
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 100;

    return PopScope(
      canPop: _tabIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _tabIndex != 0) {
          setState(() => _tabIndex = 0);
        }
      },
      child: Surface(
        color: SurfaceLevel.page.colorOf(cs),
        child: Stack(
          children: [
            Positioned.fill(
              child: PrismScaffold(
                bar: _MobileScaffoldBar(
                  listenable: _barNotifier,
                  loading: _loadingNotifier,
                  builder: (barCtx) => _buildMobileTopBar(barCtx),
                ),
                body: AppBarClearance(
                  child: BottomInsetScope(
                    inset: keyboardOpen ? 0 : dockInset,
                    child: Column(
                      children: [
                        Consumer(
                          builder: (_, ref, _) {
                            final (connecting, scanning) = ref.watch(
                              connectionProvider.select(
                                (c) => (c.connecting, c.scanning),
                              ),
                            );
                            return ConnectingProgressBar(
                              active: connecting || scanning,
                              color: connecting
                                  ? AppAccents.warning(dark)
                                  : cs.primary,
                            );
                          },
                        ),
                        Expanded(
                          child: _buildPages(
                            isDesktop: false,
                            keyboardOpen: keyboardOpen,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // Hide floating NavigationDock while the soft keyboard is up so
            // text fields keep full viewport height.
            if (!keyboardOpen)
              PositionedDirectional(
                start: 0,
                end: 0,
                bottom: 0,
                child: NavigationDock(
                  destinations: const [
                    NavigationDockDestination(
                      glyph: AppGlyphs.dashboard,
                      label: '监控台',
                    ),
                    NavigationDockDestination(
                      glyph: AppGlyphs.calibrate,
                      label: '校准',
                    ),
                    NavigationDockDestination(
                      glyph: AppGlyphs.terminal,
                      label: '调试',
                    ),
                  ],
                  selectedIndex: _tabIndex,
                  onSelected: (idx) => setState(() => _tabIndex = idx),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildMobileTopBar(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 10, 6),
      child: SizedBox(
        height: 44,
        child: Row(
          children: [
            const AppLogoBadge(size: 30, radius: 9),
            const SizedBox(width: 8),
            Expanded(
              child: Consumer(
                builder: (context, ref, _) {
                  final (status, connecting, selectedAddr) = ref.watch(
                    connectionProvider.select(
                      (c) => (c.status, c.connecting, c.selectedBleAddress),
                    ),
                  );
                  final okColor = AppAccents.success(dark);
                  final warnColor = AppAccents.warning(dark);
                  final hasRealName = status.targetName.isNotEmpty &&
                      status.targetName.toLowerCase() != 'unknown';
                  final devLabel =
                      hasRealName ? status.targetName : status.target;

                  return Row(
                    children: [
                      Expanded(
                        child: PressRegion(
                          onTap: () => showBleDeviceSheet(context),
                          shape: AppShape.full,
                          fill: connecting
                              ? warnColor.withValues(alpha: dark ? 0.2 : 0.14)
                              : status.connected
                                  ? okColor.withValues(
                                      alpha: dark ? 0.18 : 0.12,
                                    )
                                  : cs.surfaceContainerHighest
                                      .withValues(alpha: dark ? 0.72 : 0.85),
                          overlay: PressRegion.pressOverlay,
                          child: DecoratedBox(
                            decoration: ShapeDecoration(
                              shape: AppShape.full.copyWith(
                                side: BorderSide(
                                  color: connecting
                                      ? warnColor.withValues(alpha: 0.45)
                                      : status.connected
                                          ? okColor.withValues(alpha: 0.4)
                                          : cs.onSurface
                                              .withValues(alpha: 0.08),
                                  width: 0.8,
                                ),
                              ),
                            ),
                            child: SizedBox(
                              height: 34,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                child: Row(
                                  children: [
                                    if (connecting)
                                      const ActivityIndicator(size: 13)
                                    else
                                      GlyphIcon(
                                        AppGlyphs.bluetooth,
                                        size: 14,
                                        color: status.connected
                                            ? okColor
                                            : cs.primary,
                                      ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        connecting
                                            ? '正在连接设备...'
                                            : status.connected
                                                ? devLabel
                                                : (selectedAddr.isNotEmpty
                                                    ? selectedAddr
                                                    : '选择 BLE 设备'),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: connecting
                                              ? warnColor
                                              : status.connected
                                                  ? okColor
                                                  : cs.onSurface,
                                        ),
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
                                    GlyphIcon(
                                      Glyphs.chevronDown,
                                      size: 14,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (status.connected)
                        PrismButton.destructive(
                          label: '断开',
                          height: 32,
                          fontSize: 11,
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
                        )
                      else
                        PrismButton(
                          label: connecting ? '连接中' : '连接',
                          height: 32,
                          fontSize: 11,
                          loading: connecting,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          onPressed: connecting
                              ? null
                              : () async {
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
                                        e
                                            .toString()
                                            .replaceFirst('Exception: ', ''),
                                        isError: true,
                                      );
                                    }
                                  }
                                },
                        ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(width: 4),
            Consumer(
              builder: (context, ref, _) {
                final connected = ref.watch(
                  connectionProvider.select((c) => c.status.connected),
                );
                final session = ref.read(powerSessionProvider);
                return PrismIconBtn(
                  glyph: AppGlyphs.refresh,
                  size: 32,
                  iconSize: 17,
                  tooltip: '查遥测',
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
                );
              },
            ),
            PrismIconBtn(
              glyph: AppGlyphs.info,
              size: 32,
              iconSize: 17,
              tooltip: '软件与固件版本信息',
              onPressed: () => _showSystemInfoDialog(context),
            ),
            Consumer(
              builder: (_, updateRef, _) {
                final hasUpdate = updateRef.watch(
                  updateProvider.select((u) => u.hasUpdate),
                );
                return PrismIconBtn(
                  glyph: AppGlyphs.settings,
                  size: 32,
                  iconSize: 17,
                  showDot: hasUpdate,
                  tooltip: hasUpdate ? '设置（有新版本可用）' : '设置',
                  onPressed: () => _openSettings(context),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Mobile-height floating bar (`56dp` below status bar) with SafeArea and
/// adaptive status bar icon contrast so content never leaves a dead gap.
class _MobileScaffoldBar extends StatelessWidget
    implements PreferredSizeWidget {
  const _MobileScaffoldBar({
    required this.listenable,
    required this.loading,
    required this.builder,
  });

  static const double barHeight = 56.0;

  final Listenable listenable;
  final ValueListenable<bool> loading;
  final WidgetBuilder builder;

  @override
  Size get preferredSize => const Size.fromHeight(barHeight);

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final overlayStyle = (dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark)
        .copyWith(statusBarColor: const Color(0x00000000));

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: Stack(
        alignment: Alignment.bottomCenter,
        clipBehavior: Clip.none,
        children: [
          FloatingHeader(
            backgroundColor: SurfaceLevel.page.colorOf(cs),
            fadeStart: top / (top + barHeight),
            overhang: 16,
            child: SafeArea(
              bottom: false,
              child: ListenableBuilder(
                listenable: listenable,
                builder: (ctx, _) => builder(ctx),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: -LoadingBar.extent,
            height: LoadingBar.extent,
            child: ValueListenableBuilder<bool>(
              valueListenable: loading,
              builder: (_, value, _) => LoadingBar(active: value),
            ),
          ),
        ],
      ),
    );
  }
}
