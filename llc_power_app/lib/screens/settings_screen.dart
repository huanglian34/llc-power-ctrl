import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
import '../widgets/voltage_presets_dialog.dart';

class SettingsScreen extends ConsumerWidget {
  final Future<void> Function(BuildContext context) onCheckUpdate;
  final Future<void> Function(BuildContext context) onShowSystemInfo;

  const SettingsScreen({
    super.key,
    required this.onCheckUpdate,
    required this.onShowSystemInfo,
  });

  static Future<void> open(
    BuildContext context, {
    required Future<void> Function(BuildContext context) onCheckUpdate,
    required Future<void> Function(BuildContext context) onShowSystemInfo,
  }) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => SettingsScreen(
          onCheckUpdate: onCheckUpdate,
          onShowSystemInfo: onShowSystemInfo,
        ),
      ),
    );
  }

  String _filterDescription(DisplayFilterMode mode) => switch (mode) {
        DisplayFilterMode.off => '直显原始采样读数，响应最快但可能存在末位跳动',
        DisplayFilterMode.balanced => '轻度滑动平滑，兼顾实时响应与稳定性',
        DisplayFilterMode.steady => '稳态抗跳动滤波，推荐用于常规监控读数',
      };

  String _updateSourceLabel(UpdateSourceMode mode, String customMirror) =>
      switch (mode) {
        UpdateSourceMode.auto => '自动回退（GitCode 优先 → 镜像 → GitHub）',
        UpdateSourceMode.gitcode => '仅 GitCode 国内源',
        UpdateSourceMode.github => '仅 GitHub 直连',
        UpdateSourceMode.customMirror =>
          customMirror.trim().isNotEmpty
              ? '自定义镜像（${customMirror.trim()}）'
              : '自定义镜像（未填写，将自动回退）',
      };

  Future<void> _showUpdateSourceDialog(BuildContext context, WidgetRef ref) {
    return showDialog<void>(
      context: context,
      builder: (_) => const _UpdateSourceDialogBody(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final settingsNotifier = ref.read(settingsProvider.notifier);
    final upd = ref.watch(updateProvider);
    final conn = ref.watch(connectionProvider.select((c) => c.status));
    final shadCs = ShadTheme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final isCyber = settings.seedTheme == SeedTheme.cyber;
    final cardRadius = isCyber ? 8.0 : 16.0;
    final platformLabel = Platform.isWindows
        ? 'Windows'
        : Platform.isAndroid
            ? 'Android'
            : Platform.operatingSystem;
    final checking = upd.status == UpdateStatus.checking;

    final vSummary =
        settings.voltagePresets.map(formatPresetVoltage).join(' · ');
    final iSummary =
        settings.currentPresets.map(formatPresetCurrent).join(' · ');

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          '设置',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
        ),
        leading: IconButton(
          tooltip: '返回',
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
          onPressed: () => Navigator.of(context).pop(),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(
            height: 1,
            color: shadCs.border.withValues(alpha: dark ? 0.65 : 0.8),
          ),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
              children: [
                // 1. 外观与主题
                const _SectionHeader(title: '外观与主题'),
                _SettingsGroupCard(
                  radius: cardRadius,
                  shadCs: shadCs,
                  dark: dark,
                  children: [
                    _SettingsTile(
                      icon: settings.darkMode
                          ? LucideIcons.moon
                          : LucideIcons.sun,
                      iconColor: isCyber ? shadCs.primary : Colors.indigo,
                      title: '深色模式',
                      subtitle: isCyber
                          ? '机能黑主题已默认启用深色显示'
                          : (settings.darkMode ? '当前为深色界面' : '当前为浅色界面'),
                      trailing: ShadSwitch(
                        value: settings.darkMode,
                        onChanged: (_) => settingsNotifier.toggleDarkMode(),
                      ),
                      isCyber: isCyber,
                      dark: dark,
                      onTap: settingsNotifier.toggleDarkMode,
                    ),
                    Divider(
                      height: 1,
                      indent: 58,
                      color: shadCs.border.withValues(alpha: 0.6),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              _IconBadge(
                                icon: LucideIcons.palette,
                                color: shadCs.primary,
                                isCyber: isCyber,
                                dark: dark,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '主题风格与配色',
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                        color: shadCs.foreground,
                                      ),
                                    ),
                                    const SizedBox(height: 1),
                                    Text(
                                      '点击卡片即可实时切换全局配色',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: shadCs.mutedForeground,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          GridView.count(
                            crossAxisCount: 3,
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            mainAxisSpacing: 8,
                            crossAxisSpacing: 8,
                            childAspectRatio: 2.35,
                            children: [
                              for (final opt in kSeedOptions)
                                _ThemeOptionTile(
                                  label: opt.title,
                                  color: opt.color,
                                  selected: settings.seedTheme == opt.seed,
                                  isCyber: isCyber,
                                  dark: dark,
                                  shadCs: shadCs,
                                  onTap: () =>
                                      settingsNotifier.setSeedTheme(opt.seed),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 16),

                // 2. 显示与采集
                const _SectionHeader(title: '显示与采集'),
                _SettingsGroupCard(
                  radius: cardRadius,
                  shadCs: shadCs,
                  dark: dark,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              _IconBadge(
                                icon: LucideIcons.activity,
                                color: dark
                                    ? const Color(0xFF34D399)
                                    : const Color(0xFF0F9D58),
                                isCyber: isCyber,
                                dark: dark,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '读数显示滤波',
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                        color: shadCs.foreground,
                                      ),
                                    ),
                                    const SizedBox(height: 1),
                                    Text(
                                      _filterDescription(
                                        settings.displayFilterMode,
                                      ),
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: shadCs.mutedForeground,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              color: shadCs.muted.withValues(
                                alpha: dark ? 0.85 : 0.75,
                              ),
                              borderRadius:
                                  BorderRadius.circular(isCyber ? 6 : 10),
                              border: Border.all(
                                color: shadCs.border.withValues(alpha: 0.6),
                              ),
                            ),
                            child: Row(
                              children: [
                                for (final entry in const [
                                  (DisplayFilterMode.off, '原始'),
                                  (DisplayFilterMode.balanced, '标准平滑'),
                                  (DisplayFilterMode.steady, '强稳滤波'),
                                ])
                                  Expanded(
                                    child: _SegmentChoice(
                                      label: entry.$2,
                                      selected: settings.displayFilterMode ==
                                          entry.$1,
                                      isCyber: isCyber,
                                      dark: dark,
                                      shadCs: shadCs,
                                      onTap: () => settingsNotifier
                                          .setDisplayFilterMode(entry.$1),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 16),

                // 3. 快速设定管理
                const _SectionHeader(title: '快速设定管理'),
                _SettingsGroupCard(
                  radius: cardRadius,
                  shadCs: shadCs,
                  dark: dark,
                  children: [
                    _SettingsTile(
                      icon: LucideIcons.zap,
                      iconColor: dark
                          ? const Color(0xFF34D399)
                          : const Color(0xFF0F9D58),
                      title: '电压快速设定（5 组）',
                      subtitle: vSummary,
                      subtitleMono: true,
                      trailing: Icon(
                        LucideIcons.chevronRight,
                        size: 16,
                        color: shadCs.mutedForeground,
                      ),
                      isCyber: isCyber,
                      dark: dark,
                      onTap: () => showVoltagePresetsDialog(context),
                    ),
                    Divider(
                      height: 1,
                      indent: 58,
                      color: shadCs.border.withValues(alpha: 0.6),
                    ),
                    _SettingsTile(
                      icon: LucideIcons.gauge,
                      iconColor: dark
                          ? const Color(0xFF60A5FA)
                          : const Color(0xFF1A73E8),
                      title: '电流快速设定（5 组）',
                      subtitle: iSummary,
                      subtitleMono: true,
                      trailing: Icon(
                        LucideIcons.chevronRight,
                        size: 16,
                        color: shadCs.mutedForeground,
                      ),
                      isCyber: isCyber,
                      dark: dark,
                      onTap: () => showCurrentPresetsDialog(context),
                    ),
                  ],
                ),

                const SizedBox(height: 16),

                // 4. 安全与防护
                const _SectionHeader(title: '安全与防护'),
                _SettingsGroupCard(
                  radius: cardRadius,
                  shadCs: shadCs,
                  dark: dark,
                  children: [
                    _SettingsTile(
                      icon: LucideIcons.shieldCheck,
                      iconColor: const Color(0xFF059669),
                      title: '操作二次确认保护',
                      subtitle: '开启/关闭主输出及下发电压/电流前强制弹窗确认',
                      trailing: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF059669).withValues(
                            alpha: dark ? 0.2 : 0.12,
                          ),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '已开启',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: dark
                                ? const Color(0xFF34D399)
                                : const Color(0xFF047857),
                          ),
                        ),
                      ),
                      isCyber: isCyber,
                      dark: dark,
                    ),
                  ],
                ),

                const SizedBox(height: 16),

                // 5. 软件与关于
                const _SectionHeader(title: '软件与关于'),
                _SettingsGroupCard(
                  radius: cardRadius,
                  shadCs: shadCs,
                  dark: dark,
                  children: [
                    _SettingsTile(
                      icon: LucideIcons.globe,
                      iconColor: dark
                          ? const Color(0xFF60A5FA)
                          : const Color(0xFF1A73E8),
                      title: '更新源',
                      subtitle: _updateSourceLabel(
                        settings.updateSourceMode,
                        settings.customUpdateMirror,
                      ),
                      trailing: Icon(
                        LucideIcons.chevronRight,
                        size: 16,
                        color: shadCs.mutedForeground,
                      ),
                      isCyber: isCyber,
                      dark: dark,
                      onTap: () => _showUpdateSourceDialog(context, ref),
                    ),
                    Divider(
                      height: 1,
                      indent: 58,
                      color: shadCs.border.withValues(alpha: 0.6),
                    ),
                    _SettingsTile(
                      icon: LucideIcons.refreshCw,
                      iconColor: upd.hasUpdate
                          ? const Color(0xFF059669)
                          : shadCs.primary,
                      title: '检查更新',
                      subtitle: upd.hasUpdate && upd.latestRelease != null
                          ? '发现新版本 ${upd.latestRelease!.tagName}（当前 v${upd.currentVersion}）'
                          : upd.ignoredVersion != null &&
                                  upd.ignoredVersion!.isNotEmpty
                              ? '当前版本 v${upd.currentVersion} · 已跳过 v${upd.ignoredVersion}'
                              : '当前版本 v${upd.currentVersion}',
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (upd.ignoredVersion != null &&
                              upd.ignoredVersion!.isNotEmpty &&
                              !upd.hasUpdate) ...[
                            ShadButton.ghost(
                              size: ShadButtonSize.sm,
                              height: 30,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 6),
                              foregroundColor: shadCs.mutedForeground,
                              onPressed: () async {
                                await ref
                                    .read(updateProvider.notifier)
                                    .clearIgnoredVersion();
                                if (context.mounted) {
                                  showAppToast(context, '已恢复新版本提醒');
                                }
                              },
                              child: const Text(
                                '恢复提醒',
                                style: TextStyle(fontSize: 11),
                              ),
                            ),
                            const SizedBox(width: 4),
                          ],
                          ShadButton.outline(
                            size: ShadButtonSize.sm,
                            height: 30,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            enabled: !checking,
                            onPressed: () => onCheckUpdate(context),
                            child: Text(
                              checking
                                  ? '检查中'
                                  : upd.hasUpdate
                                      ? '查看更新'
                                      : '检查',
                              style: const TextStyle(fontSize: 11.5),
                            ),
                          ),
                        ],
                      ),
                      isCyber: isCyber,
                      dark: dark,
                      onTap: checking ? null : () => onCheckUpdate(context),
                    ),
                    Divider(
                      height: 1,
                      indent: 58,
                      color: shadCs.border.withValues(alpha: 0.6),
                    ),
                    _SettingsTile(
                      icon: LucideIcons.info,
                      iconColor: shadCs.mutedForeground,
                      title: '软件与设备信息',
                      subtitle: conn.connected
                          ? '$platformLabel · 已连接 ${conn.targetName.isNotEmpty ? conn.targetName : conn.target}'
                          : '$platformLabel · 当前未连接下位机',
                      trailing: Icon(
                        LucideIcons.chevronRight,
                        size: 16,
                        color: shadCs.mutedForeground,
                      ),
                      isCyber: isCyber,
                      dark: dark,
                      onTap: () => onShowSystemInfo(context),
                    ),
                  ],
                ),

                const SizedBox(height: 20),
                Text(
                  '所有设置均自动保存于本地 · LLC 数控电源控制台 v${upd.currentVersion}',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    color: shadCs.mutedForeground.withValues(alpha: 0.85),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;

  const _SectionHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    final shadCs = ShadTheme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 7),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: shadCs.mutedForeground,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

class _SettingsGroupCard extends StatelessWidget {
  final double radius;
  final ShadColorScheme shadCs;
  final bool dark;
  final List<Widget> children;

  const _SettingsGroupCard({
    required this.radius,
    required this.shadCs,
    required this.dark,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: shadCs.card,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: shadCs.border.withValues(alpha: dark ? 0.85 : 0.75),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

class _IconBadge extends StatelessWidget {
  final IconData icon;
  final Color color;
  final bool isCyber;
  final bool dark;

  const _IconBadge({
    required this.icon,
    required this.color,
    required this.isCyber,
    required this.dark,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: color.withValues(alpha: dark ? 0.18 : 0.12),
        borderRadius: BorderRadius.circular(isCyber ? 6 : 9),
      ),
      child: Icon(icon, size: 16, color: color),
    );
  }
}

class _SettingsTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final bool subtitleMono;
  final Widget? trailing;
  final bool isCyber;
  final bool dark;
  final VoidCallback? onTap;

  const _SettingsTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    this.subtitleMono = false,
    this.trailing,
    required this.isCyber,
    required this.dark,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final shadCs = ShadTheme.of(context).colorScheme;
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          _IconBadge(
            icon: icon,
            color: iconColor,
            isCyber: isCyber,
            dark: dark,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: shadCs.foreground,
                  ),
                ),
                const SizedBox(height: 1.5),
                Text(
                  subtitle,
                  style: (subtitleMono ? kMonoStyle : const TextStyle())
                      .copyWith(
                    fontSize: 11.5,
                    color: shadCs.mutedForeground,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 10),
            trailing!,
          ],
        ],
      ),
    );

    if (onTap == null) return content;
    return InkWell(
      onTap: onTap,
      child: content,
    );
  }
}

class _ThemeOptionTile extends StatelessWidget {
  final String label;
  final Color color;
  final bool selected;
  final bool isCyber;
  final bool dark;
  final ShadColorScheme shadCs;
  final VoidCallback onTap;

  const _ThemeOptionTile({
    required this.label,
    required this.color,
    required this.selected,
    required this.isCyber,
    required this.dark,
    required this.shadCs,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final radius = isCyber ? 6.0 : 10.0;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(radius),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: selected
              ? shadCs.primary.withValues(alpha: dark ? 0.16 : 0.08)
              : shadCs.muted.withValues(alpha: dark ? 0.55 : 0.45),
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(
            color: selected
                ? shadCs.primary
                : shadCs.border.withValues(alpha: 0.7),
            width: selected ? 1.4 : 0.9,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 11,
              height: 11,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(
                  color: Colors.black.withValues(alpha: 0.18),
                  width: 0.8,
                ),
              ),
            ),
            const SizedBox(width: 5),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                    color: selected ? shadCs.primary : shadCs.foreground,
                  ),
                ),
              ),
            ),
            if (selected) ...[
              const SizedBox(width: 3),
              Icon(LucideIcons.check, size: 12, color: shadCs.primary),
            ],
          ],
        ),
      ),
    );
  }
}

class _SegmentChoice extends StatelessWidget {
  final String label;
  final bool selected;
  final bool isCyber;
  final bool dark;
  final ShadColorScheme shadCs;
  final VoidCallback onTap;

  const _SegmentChoice({
    required this.label,
    required this.selected,
    required this.isCyber,
    required this.dark,
    required this.shadCs,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final radius = isCyber ? 4.0 : 8.0;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(radius),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        height: 32,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? shadCs.card : Colors.transparent,
          borderRadius: BorderRadius.circular(radius),
          boxShadow: selected && !dark
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.06),
                    blurRadius: 4,
                    offset: const Offset(0, 1),
                  ),
                ]
              : null,
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? shadCs.foreground : shadCs.mutedForeground,
            ),
          ),
        ),
      ),
    );
  }
}

class _UpdateSourceDialogBody extends ConsumerStatefulWidget {
  const _UpdateSourceDialogBody();

  @override
  ConsumerState<_UpdateSourceDialogBody> createState() =>
      _UpdateSourceDialogBodyState();
}

class _UpdateSourceDialogBodyState
    extends ConsumerState<_UpdateSourceDialogBody> {
  late UpdateSourceMode _mode;
  late final TextEditingController _mirrorCtrl;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(settingsProvider);
    _mode = settings.updateSourceMode;
    _mirrorCtrl = TextEditingController(text: settings.customUpdateMirror);
  }

  @override
  void dispose() {
    _mirrorCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final rawMirror = _mirrorCtrl.text.trim();
    var normalized = '';
    if (rawMirror.isNotEmpty) {
      final parsed = UpdateRepository.normalizeMirrorPrefix(rawMirror);
      if (parsed == null) {
        setState(() => _errorText = '请输入合法的镜像前缀（例如 https://edgeone.gh-proxy.com/）');
        return;
      }
      normalized = parsed;
    } else if (_mode == UpdateSourceMode.customMirror) {
      setState(() => _errorText = '选择自定义镜像时请先填写镜像前缀地址');
      return;
    }

    await ref
        .read(settingsProvider.notifier)
        .saveUpdateSourceConfig(_mode, normalized);
    if (!mounted) return;
    showAppToast(context, '已保存更新源设置');
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final isCyber = ref.watch(
      settingsProvider.select((s) => s.seedTheme == SeedTheme.cyber),
    );
    final shadCs = ShadTheme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final dialogRadius = isCyber ? 8.0 : 20.0;

    final options = const [
      (
        UpdateSourceMode.auto,
        '自动回退（推荐）',
        '优先 GitCode 国内源，异常自动切镜像 / GitHub',
      ),
      (
        UpdateSourceMode.gitcode,
        '仅 GitCode 国内源',
        '直连国内节点，不做境外回退',
      ),
      (
        UpdateSourceMode.github,
        '仅 GitHub 直连',
        '适合海外或已开系统代理环境',
      ),
      (
        UpdateSourceMode.customMirror,
        '自定义镜像前缀',
        '填入 GitHub 加速前缀（如 https://edgeone.gh-proxy.com/）',
      ),
    ];

    return Dialog(
      backgroundColor: shadCs.card,
      surfaceTintColor: Colors.transparent,
      elevation: dark ? 16 : 8,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(dialogRadius),
        side: BorderSide(
          color: shadCs.border.withValues(alpha: dark ? 0.9 : 0.75),
        ),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _IconBadge(
                    icon: LucideIcons.globe,
                    color: shadCs.primary,
                    isCyber: isCyber,
                    dark: dark,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '更新源设置',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: shadCs.foreground,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 30,
                    height: 30,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      tooltip: '关闭',
                      icon: Icon(
                        LucideIcons.x,
                        size: 16,
                        color: shadCs.mutedForeground,
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              for (var i = 0; i < options.length; i++) ...[
                if (i > 0) const SizedBox(height: 6),
                InkWell(
                  onTap: () => setState(() {
                    _mode = options[i].$1;
                    _errorText = null;
                  }),
                  borderRadius: BorderRadius.circular(isCyber ? 6 : 11),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: _mode == options[i].$1
                          ? shadCs.primary.withValues(alpha: dark ? 0.14 : 0.08)
                          : shadCs.muted.withValues(alpha: dark ? 0.5 : 0.45),
                      borderRadius: BorderRadius.circular(isCyber ? 6 : 11),
                      border: Border.all(
                        color: _mode == options[i].$1
                            ? shadCs.primary
                            : shadCs.border.withValues(alpha: 0.7),
                        width: _mode == options[i].$1 ? 1.3 : 0.8,
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                options[i].$2,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: _mode == options[i].$1
                                      ? shadCs.primary
                                      : shadCs.foreground,
                                ),
                              ),
                              const SizedBox(height: 1.5),
                              Text(
                                options[i].$3,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: shadCs.mutedForeground,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (_mode == options[i].$1) ...[
                          const SizedBox(width: 8),
                          Icon(
                            LucideIcons.check,
                            size: 16,
                            color: shadCs.primary,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Text(
                '自定义 GitHub 镜像前缀（可选）',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: shadCs.mutedForeground,
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _mirrorCtrl,
                style: kMonoStyle.copyWith(fontSize: 12),
                decoration: const InputDecoration(
                  hintText: 'https://edgeone.gh-proxy.com/',
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                ),
                onChanged: (_) {
                  if (_errorText != null) setState(() => _errorText = null);
                },
              ),
              if (_errorText != null) ...[
                const SizedBox(height: 8),
                Text(
                  _errorText!,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: dark ? Colors.red.shade300 : Colors.red.shade700,
                  ),
                ),
              ] else ...[
                const SizedBox(height: 6),
                Text(
                  '下载安装包后会自动校验 SHA-256，防止镜像返回损坏或异常文件。',
                  style: TextStyle(
                    fontSize: 11,
                    color: shadCs.mutedForeground,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 36,
                      child: ShadButton.outline(
                        width: double.infinity,
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('取消', style: TextStyle(fontSize: 12)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SizedBox(
                      height: 36,
                      child: ShadButton(
                        width: double.infinity,
                        onPressed: _save,
                        child: const Text(
                          '保存',
                          style: TextStyle(
                            fontSize: 12,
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
  }
}
