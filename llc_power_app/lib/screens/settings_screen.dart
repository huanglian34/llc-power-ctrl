import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
import '../ui/app_glyphs.dart';
import '../widgets/prism_components.dart';
import '../widgets/voltage_presets_dialog.dart';

class SettingsScreen extends ConsumerStatefulWidget {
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
      CardPageRoute(
        builder: (_) => SettingsScreen(
          onCheckUpdate: onCheckUpdate,
          onShowSystemInfo: onShowSystemInfo,
        ),
      ),
    );
  }

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _barNotifier = ValueNotifier<int>(0);
  final _loadingNotifier = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _barNotifier.dispose();
    _loadingNotifier.dispose();
    super.dispose();
  }

  String _filterDescription(DisplayFilterMode mode) => switch (mode) {
        DisplayFilterMode.off => '直显原始采样读数，响应最快但可能存在末位跳动',
        DisplayFilterMode.balanced => '轻度滑动平滑，兼顾实时响应与稳定性',
        DisplayFilterMode.steady => '稳态抗跳动滤波，推荐用于常规监控读数',
      };

  String _colorStyleDescription(AppColorStyle style) => switch (style) {
        AppColorStyle.vivid => '鲜明 · 主色居中突出，层次利落',
        AppColorStyle.tinted => '沉浸 · 背景融入淡淡主色调',
        AppColorStyle.soft => '柔和 · 低饱和耐看，久看不累',
        AppColorStyle.monochrome => '单色 · 去除色相，极简灰阶',
      };

  String _glassDescription(AppGlassMode mode) => switch (mode) {
        AppGlassMode.none => '关闭液态玻璃着色器，极致流畅省电',
        AppGlassMode.standard => '标准液态玻璃折射质感（推荐）',
        AppGlassMode.ultra => '增强折射与高光层次效果',
      };

  String _updateSourceLabel(UpdateSourceMode mode, String customMirror) =>
      switch (mode) {
        UpdateSourceMode.auto => '自动回退（GitCode 优先 → 镜像 → GitHub）',
        UpdateSourceMode.gitcode => '仅 GitCode 国内源',
        UpdateSourceMode.github => '仅 GitHub 直连',
        UpdateSourceMode.customMirror => customMirror.trim().isNotEmpty
            ? '自定义镜像（${customMirror.trim()}）'
            : '自定义镜像（未填写，将自动回退）',
      };

  Future<void> _showUpdateSourceDialog(BuildContext context) {
    return showPrismModal<void>(
      context: context,
      builder: (_) => const _UpdateSourceDialogBody(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final settingsNotifier = ref.read(settingsProvider.notifier);
    final upd = ref.watch(updateProvider);
    final conn = ref.watch(connectionProvider.select((c) => c.status));
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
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

    return PrismScaffold(
      bar: ScaffoldBar(
        isCompact: false,
        listenable: _barNotifier,
        loading: _loadingNotifier,
        builder: (barCtx) => AppBar(
          centerTitle: false,
          leading: Center(
            child: PrismIconBtn(
              glyph: Glyphs.chevronBack,
              tonal: true,
              size: 38,
              iconSize: 20,
              tooltip: '返回',
              onPressed: () => Navigator.of(barCtx).pop(),
            ),
          ),
          title: const Text(
            '设置',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 660),
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              context.contentTopPadding,
              16,
              context.bottomInset + 28,
            ),
            children: [
              // 1. 外观与主题 (FlClash Prism Theme Section)
              const PrismSectionHeader(
                title: '外观与主题',
                glyph: AppGlyphs.palette,
              ),
              PrismGroupCard(
                children: [
                  _SettingsTile(
                    glyph: settings.darkMode ? AppGlyphs.moon : AppGlyphs.sun,
                    iconColor: settings.seedTheme == SeedTheme.cyber
                        ? cs.primary
                        : AppAccents.info(dark),
                    title: '深色模式',
                    subtitle: settings.seedTheme == SeedTheme.cyber
                        ? '机能黑主题已默认启用深色显示'
                        : (settings.darkMode ? '当前为深色界面' : '当前为浅色界面'),
                    trailing: Switch(
                      value: settings.darkMode,
                      onChanged: (_) => settingsNotifier.toggleDarkMode(),
                    ),
                    onTap: settingsNotifier.toggleDarkMode,
                  ),
                  _SettingsTile(
                    glyph: AppGlyphs.contrast,
                    iconColor: cs.onSurfaceVariant,
                    title: '纯黑模式 (AMOLED)',
                    subtitle: settings.pureBlack
                        ? '深色背景切换为纯黑 #000000'
                        : '深色模式使用标准分层灰黑底色',
                    trailing: Switch(
                      value: settings.pureBlack,
                      onChanged: (v) => settingsNotifier.setPureBlack(v),
                    ),
                    onTap: () =>
                        settingsNotifier.setPureBlack(!settings.pureBlack),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            PrismIconPlate(
                              glyph: AppGlyphs.layers,
                              color: cs.primary,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '液态玻璃效果',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      color: cs.onSurface,
                                    ),
                                  ),
                                  const SizedBox(height: 1),
                                  Text(
                                    _glassDescription(settings.glassMode),
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        PrismSegmentBar<AppGlassMode>(
                          height: 36,
                          segments: const [
                            (AppGlassMode.none, '关闭'),
                            (AppGlassMode.standard, '标准'),
                            (AppGlassMode.ultra, '增强'),
                          ],
                          value: settings.glassMode,
                          onChanged: (m) => settingsNotifier.setGlassMode(m),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            PrismIconPlate(
                              glyph: AppGlyphs.sparkles,
                              color: cs.primary,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '配色风格 (ColorStyle)',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      color: cs.onSurface,
                                    ),
                                  ),
                                  const SizedBox(height: 1),
                                  Text(
                                    _colorStyleDescription(settings.colorStyle),
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        PrismSegmentBar<AppColorStyle>(
                          height: 36,
                          segments: const [
                            (AppColorStyle.vivid, '鲜明'),
                            (AppColorStyle.tinted, '沉浸'),
                            (AppColorStyle.soft, '柔和'),
                            (AppColorStyle.monochrome, '单色'),
                          ],
                          value: settings.colorStyle,
                          onChanged: (s) => settingsNotifier.setColorStyle(s),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            PrismIconPlate(
                              glyph: AppGlyphs.palette,
                              color: cs.primary,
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
                                      color: cs.onSurface,
                                    ),
                                  ),
                                  const SizedBox(height: 1),
                                  Text(
                                    '点击卡片即可实时切换全局配色',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: cs.onSurfaceVariant,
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

              const SizedBox(height: 18),

              // 2. 显示与采集
              const PrismSectionHeader(
                title: '显示与采集',
                glyph: AppGlyphs.activity,
              ),
              PrismGroupCard(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            PrismIconPlate(
                              glyph: AppGlyphs.activity,
                              color: AppAccents.voltage(dark),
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
                                      color: cs.onSurface,
                                    ),
                                  ),
                                  const SizedBox(height: 1),
                                  Text(
                                    _filterDescription(
                                      settings.displayFilterMode,
                                    ),
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        PrismSegmentBar<DisplayFilterMode>(
                          height: 36,
                          fontSize: 12,
                          segments: const [
                            (DisplayFilterMode.off, '原始'),
                            (DisplayFilterMode.balanced, '标准平滑'),
                            (DisplayFilterMode.steady, '强稳滤波'),
                          ],
                          value: settings.displayFilterMode,
                          onChanged: (m) =>
                              settingsNotifier.setDisplayFilterMode(m),
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 18),

              // 3. 快速设定管理
              const PrismSectionHeader(
                title: '快速设定管理',
                glyph: AppGlyphs.sliders,
              ),
              PrismGroupCard(
                children: [
                  _SettingsTile(
                    glyph: AppGlyphs.bolt,
                    iconColor: AppAccents.voltage(dark),
                    title: '电压快速设定（5 组）',
                    subtitle: vSummary,
                    subtitleMono: true,
                    trailing: GlyphIcon(
                      Glyphs.chevronForward,
                      size: 16,
                      color: cs.onSurfaceVariant,
                    ),
                    onTap: () => showVoltagePresetsDialog(context),
                  ),
                  _SettingsTile(
                    glyph: AppGlyphs.gauge,
                    iconColor: AppAccents.current(dark),
                    title: '电流快速设定（5 组）',
                    subtitle: iSummary,
                    subtitleMono: true,
                    trailing: GlyphIcon(
                      Glyphs.chevronForward,
                      size: 16,
                      color: cs.onSurfaceVariant,
                    ),
                    onTap: () => showCurrentPresetsDialog(context),
                  ),
                ],
              ),

              const SizedBox(height: 18),

              // 4. 安全与防护
              const PrismSectionHeader(
                title: '安全与防护',
                glyph: AppGlyphs.shieldCheck,
              ),
              PrismGroupCard(
                children: [
                  _SettingsTile(
                    glyph: AppGlyphs.shieldCheck,
                    iconColor: AppAccents.success(dark),
                    title: '操作二次确认保护',
                    subtitle: '开启/关闭主输出及下发电压/电流前强制弹窗确认',
                    trailing: PrismBadge(
                      label: '已开启',
                      color: AppAccents.success(dark),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 18),

              // 5. 软件与关于
              const PrismSectionHeader(
                title: '软件与关于',
                glyph: AppGlyphs.info,
              ),
              PrismGroupCard(
                children: [
                  _SettingsTile(
                    glyph: AppGlyphs.globe,
                    iconColor: AppAccents.info(dark),
                    title: '更新源',
                    subtitle: _updateSourceLabel(
                      settings.updateSourceMode,
                      settings.customUpdateMirror,
                    ),
                    trailing: GlyphIcon(
                      Glyphs.chevronForward,
                      size: 16,
                      color: cs.onSurfaceVariant,
                    ),
                    onTap: () => _showUpdateSourceDialog(context),
                  ),
                  _SettingsTile(
                    glyph: AppGlyphs.refresh,
                    iconColor:
                        upd.hasUpdate ? AppAccents.success(dark) : cs.primary,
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
                          PrismButton.ghost(
                            label: '恢复提醒',
                            height: 28,
                            fontSize: 11,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            onPressed: () async {
                              await ref
                                  .read(updateProvider.notifier)
                                  .clearIgnoredVersion();
                              if (context.mounted) {
                                showAppToast(context, '已恢复新版本提醒');
                              }
                            },
                          ),
                          const SizedBox(width: 4),
                        ],
                        PrismButton.outline(
                          label: checking
                              ? '检查中'
                              : upd.hasUpdate
                                  ? '查看更新'
                                  : '检查',
                          loading: checking,
                          height: 30,
                          fontSize: 11.5,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          onPressed: checking
                              ? null
                              : () => widget.onCheckUpdate(context),
                        ),
                      ],
                    ),
                    onTap:
                        checking ? null : () => widget.onCheckUpdate(context),
                  ),
                  _SettingsTile(
                    glyph: AppGlyphs.info,
                    iconColor: cs.onSurfaceVariant,
                    title: '软件与设备信息',
                    subtitle: conn.connected
                        ? '$platformLabel · 已连接 ${conn.targetName.isNotEmpty ? conn.targetName : conn.target}'
                        : '$platformLabel · 当前未连接下位机',
                    trailing: GlyphIcon(
                      Glyphs.chevronForward,
                      size: 16,
                      color: cs.onSurfaceVariant,
                    ),
                    onTap: () => widget.onShowSystemInfo(context),
                  ),
                ],
              ),

              const SizedBox(height: 20),
              Text(
                '所有设置均自动保存于本地 · LLC 数控电源控制台 v${upd.currentVersion}',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  color: cs.onSurfaceVariant.withValues(alpha: 0.85),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsTile extends StatelessWidget {
  final Glyph glyph;
  final Color iconColor;
  final String title;
  final String subtitle;
  final bool subtitleMono;
  final Widget? trailing;
  final VoidCallback? onTap;

  const _SettingsTile({
    required this.glyph,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    this.subtitleMono = false,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          PrismIconPlate(glyph: glyph, color: iconColor),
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
                    color: cs.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: (subtitleMono ? kMonoStyle : const TextStyle())
                      .copyWith(
                    fontSize: 11.5,
                    color: cs.onSurfaceVariant,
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
    return PressRegion(
      onTap: onTap,
      overlay: PressRegion.pressOverlay,
      child: content,
    );
  }
}

class _ThemeOptionTile extends StatelessWidget {
  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  const _ThemeOptionTile({
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    return PressRegion(
      onTap: onTap,
      shape: AppShape.all(12),
      overlay: PressRegion.pressOverlay,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: ShapeDecoration(
          color: selected
              ? cs.primary.withValues(alpha: dark ? 0.2 : 0.1)
              : cs.surfaceContainerHighest.withValues(alpha: dark ? 0.5 : 0.55),
          shape: AppShape.all(12).copyWith(
            side: BorderSide(
              color: selected
                  ? cs.primary
                  : cs.onSurface.withValues(alpha: dark ? 0.08 : 0.06),
              width: selected ? 1.5 : 0.8,
            ),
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
                    color: selected ? cs.primary : cs.onSurface,
                  ),
                ),
              ),
            ),
            if (selected) ...[
              const SizedBox(width: 3),
              GlyphIcon(Glyphs.check, size: 12, color: cs.primary),
            ],
          ],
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
        setState(
          () => _errorText = '请输入合法的镜像前缀（例如 https://edgeone.gh-proxy.com/）',
        );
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
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;

    const options = [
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

    return SizedBox(
      width: 380,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                PrismIconPlate(
                  glyph: AppGlyphs.globe,
                  color: cs.primary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '更新源设置',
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
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < options.length; i++) ...[
              if (i > 0) const SizedBox(height: 6),
              PressRegion(
                onTap: () => setState(() {
                  _mode = options[i].$1;
                  _errorText = null;
                }),
                shape: AppShape.all(12),
                overlay: PressRegion.pressOverlay,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: ShapeDecoration(
                    color: _mode == options[i].$1
                        ? cs.primary.withValues(alpha: dark ? 0.18 : 0.09)
                        : cs.surfaceContainerHighest.withValues(
                            alpha: dark ? 0.5 : 0.55,
                          ),
                    shape: AppShape.all(12).copyWith(
                      side: BorderSide(
                        color: _mode == options[i].$1
                            ? cs.primary
                            : cs.onSurface.withValues(alpha: 0.08),
                        width: _mode == options[i].$1 ? 1.4 : 0.8,
                      ),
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
                                    ? cs.primary
                                    : cs.onSurface,
                              ),
                            ),
                            const SizedBox(height: 1.5),
                            Text(
                              options[i].$3,
                              style: TextStyle(
                                fontSize: 11,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_mode == options[i].$1) ...[
                        const SizedBox(width: 8),
                        GlyphIcon(Glyphs.check, size: 16, color: cs.primary),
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
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            PrismTextField(
              controller: _mirrorCtrl,
              height: 38,
              radius: 11,
              hintText: 'https://edgeone.gh-proxy.com/',
              style: kMonoStyle.copyWith(fontSize: 12),
              onChanged: (_) {
                if (_errorText != null) setState(() => _errorText = null);
              },
            ),
            const SizedBox(height: 8),
            if (_errorText != null)
              prismClearErrorNotice(context, _errorText!)
            else
              Text(
                '下载安装包后会自动校验 SHA-256，防止镜像返回损坏或异常文件。',
                style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
              ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: PrismButton.outline(
                    label: '取消',
                    height: 36,
                    expand: true,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: PrismButton(
                    label: '保存',
                    height: 36,
                    expand: true,
                    onPressed: _save,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
