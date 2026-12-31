import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
import '../ui/app_glyphs.dart';
import 'prism_components.dart';

Future<void> showUpdateDialog(BuildContext context) {
  return showPrismModal<void>(
    context: context,
    dismissible: false,
    builder: (_) => const _UpdateDialogBody(),
  );
}

class _UpdateDialogBody extends ConsumerWidget {
  const _UpdateDialogBody();

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  String _formatSpeed(double bps) {
    if (bps <= 0) return '--';
    if (bps < 1024 * 1024) {
      return '${(bps / 1024).toStringAsFixed(0)} KB/s';
    }
    return '${(bps / (1024 * 1024)).toStringAsFixed(2)} MB/s';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final update = ref.watch(updateProvider);
    final notifier = ref.read(updateProvider.notifier);
    final isRunningOutput = ref.watch(
      telemetryProvider.select((t) => t.raw.isRunning),
    );
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final release = update.latestRelease;
    final asset = release?.matchedAsset;
    final isDownloading = update.status == UpdateStatus.downloading;
    final isReady = update.status == UpdateStatus.readyToInstall;

    return SizedBox(
      width: 360,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                PrismIconPlate(
                  glyph: AppGlyphs.sparkles,
                  color: cs.primary,
                  size: 38,
                  iconSize: 19,
                  radius: 11,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        release != null
                            ? '发现新版本 ${release.tagName}'
                            : '检查应用更新',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: cs.onSurface,
                          height: 1.25,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'v${update.currentVersion}',
                            style: kMonoStyle.copyWith(
                              fontSize: 11.5,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          if (release != null) ...[
                            Text(
                              '→',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            PrismBadge(
                              label: 'v${release.version}',
                              color: cs.primary,
                              mono: true,
                              fontSize: 10.5,
                            ),
                            PrismBadge(
                              label: release.sourceLabel,
                              fontSize: 9.5,
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                PrismIconBtn(
                  glyph: Glyphs.close,
                  size: 30,
                  iconSize: 15,
                  tooltip: '关闭',
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            if (release != null) ...[
              const SizedBox(height: 14),
              Text(
                '更新内容',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              PrismInsetBox(
                padding: const EdgeInsets.all(12),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 164),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      release.changelog,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.5,
                        color: cs.onSurface,
                      ),
                    ),
                  ),
                ),
              ),
            ],
            if (asset != null) ...[
              const SizedBox(height: 10),
              PrismInsetBox(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    GlyphIcon(
                      AppGlyphs.fileArchive,
                      size: 15,
                      color: cs.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        asset.name,
                        style: kMonoStyle.copyWith(
                          fontSize: 11,
                          color: cs.onSurfaceVariant,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _formatBytes(asset.sizeBytes),
                      style: kMonoStyle.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: cs.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (isDownloading) ...[
              const SizedBox(height: 12),
              PrismProgressBar(
                value: update.totalBytes > 0 ? update.progress : null,
                height: 7,
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '${_formatBytes(update.receivedBytes)} / ${_formatBytes(update.totalBytes)}',
                    style: kMonoStyle.copyWith(
                      fontSize: 11,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    '${(update.progress * 100).toStringAsFixed(0)}% · ${_formatSpeed(update.speedBytesPerSec)}',
                    style: kMonoStyle.copyWith(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: cs.primary,
                    ),
                  ),
                ],
              ),
            ],
            if (isReady) ...[
              const SizedBox(height: 12),
              PrismInsetBox(
                color: (isRunningOutput
                        ? AppAccents.warning(dark)
                        : AppAccents.success(dark))
                    .withValues(alpha: dark ? 0.18 : 0.12),
                borderColor: (isRunningOutput
                        ? AppAccents.warning(dark)
                        : AppAccents.success(dark))
                    .withValues(alpha: 0.35),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    GlyphIcon(
                      isRunningOutput
                          ? AppGlyphs.warning
                          : AppGlyphs.checkCircle,
                      size: 15,
                      color: isRunningOutput
                          ? AppAccents.warning(dark)
                          : AppAccents.success(dark),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isRunningOutput
                            ? '下载完成，请先关闭高压输出 (OFF) 后再点击安装'
                            : '新版本安装包已下载完成，点击下方按钮即可安装',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isRunningOutput
                              ? AppAccents.warning(dark)
                              : AppAccents.success(dark),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (update.status == UpdateStatus.error &&
                update.errorMessage != null) ...[
              const SizedBox(height: 12),
              prismClearErrorNotice(context, update.errorMessage!),
            ],
            const SizedBox(height: 16),
            if (isDownloading)
              PrismButton.destructive(
                label: '取消下载',
                height: 40,
                fontSize: 13,
                expand: true,
                onPressed: notifier.cancelDownload,
              )
            else ...[
              if (isReady)
                PrismButton.success(
                  label: Platform.isAndroid ? '立即安装' : '打开安装包',
                  glyph: AppGlyphs.packageCheck,
                  height: 42,
                  fontSize: 13,
                  expand: true,
                  onPressed: () async {
                    if (isRunningOutput) {
                      showAppToast(
                        context,
                        '检测到电源正在高压输出中，请先关闭主输出 OFF 后再安装更新',
                        isError: true,
                      );
                      return;
                    }
                    try {
                      await notifier.installUpdate();
                      if (context.mounted) {
                        if (Platform.isWindows) {
                          showAppToast(
                            context,
                            '已打开新版本安装包，请按提示完成更新',
                          );
                        }
                        Navigator.of(context).pop();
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
                )
              else if (asset != null)
                PrismButton(
                  label: '立即下载',
                  glyph: AppGlyphs.download,
                  height: 42,
                  fontSize: 13,
                  expand: true,
                  onPressed: notifier.startDownload,
                )
              else
                PrismButton(
                  label: '前往下载',
                  glyph: AppGlyphs.externalLink,
                  height: 42,
                  fontSize: 13,
                  expand: true,
                  onPressed: notifier.openReleasePage,
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: PrismButton.outline(
                      label: '稍后',
                      height: 36,
                      expand: true,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ),
                  if (!isReady && release != null) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: PrismButton.outline(
                        label: '跳过此版本',
                        height: 36,
                        expand: true,
                        onPressed: () async {
                          await notifier.ignoreLatestVersion();
                          if (context.mounted) Navigator.of(context).pop();
                        },
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              Center(
                child: PrismButton.ghost(
                  label: '查看发行页面',
                  glyph: AppGlyphs.externalLink,
                  height: 28,
                  fontSize: 11.5,
                  onPressed: () async {
                    await notifier.openReleasePage();
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
