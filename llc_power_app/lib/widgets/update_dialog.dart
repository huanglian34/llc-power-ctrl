import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../providers/app_providers.dart';
import '../theme/app_theme.dart';

Future<void> showUpdateDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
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
    final isCyber = ref.watch(
      settingsProvider.select((s) => s.seedTheme == SeedTheme.cyber),
    );
    final shadCs = ShadTheme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final release = update.latestRelease;
    final asset = release?.matchedAsset;
    final isDownloading = update.status == UpdateStatus.downloading;
    final isReady = update.status == UpdateStatus.readyToInstall;
    final dialogRadius = isCyber ? 8.0 : 20.0;
    final innerRadius = isCyber ? 6.0 : 12.0;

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
        constraints: const BoxConstraints(maxWidth: 380),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header: icon badge + left-aligned title/versions + close button
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: shadCs.primary.withValues(alpha: dark ? 0.18 : 0.12),
                      borderRadius: BorderRadius.circular(isCyber ? 6 : 11),
                    ),
                    child: Icon(
                      LucideIcons.sparkles,
                      size: 19,
                      color: shadCs.primary,
                    ),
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
                            color: shadCs.foreground,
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
                                color: shadCs.mutedForeground,
                              ),
                            ),
                            if (release != null) ...[
                              Icon(
                                LucideIcons.arrowRight,
                                size: 12,
                                color: shadCs.mutedForeground,
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: shadCs.primary
                                      .withValues(alpha: dark ? 0.2 : 0.12),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  'v${release.version}',
                                  style: kMonoStyle.copyWith(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: shadCs.primary,
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: shadCs.muted,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  release.sourceLabel,
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: shadCs.mutedForeground,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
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

              if (release != null) ...[
                const SizedBox(height: 14),
                Text(
                  '更新内容',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: shadCs.mutedForeground,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  constraints: const BoxConstraints(maxHeight: 164),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: shadCs.muted.withValues(alpha: dark ? 0.65 : 0.55),
                    borderRadius: BorderRadius.circular(innerRadius),
                    border: Border.all(
                      color: shadCs.border.withValues(alpha: 0.8),
                    ),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      release.changelog,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.5,
                        color: shadCs.foreground,
                      ),
                    ),
                  ),
                ),
              ],

              if (asset != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: shadCs.muted.withValues(alpha: dark ? 0.45 : 0.4),
                    borderRadius: BorderRadius.circular(isCyber ? 6 : 10),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        LucideIcons.fileArchive,
                        size: 15,
                        color: shadCs.mutedForeground,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          asset.name,
                          style: kMonoStyle.copyWith(
                            fontSize: 11,
                            color: shadCs.mutedForeground,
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
                          color: shadCs.foreground,
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              if (isDownloading) ...[
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: update.totalBytes > 0 ? update.progress : null,
                    minHeight: 7,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '${_formatBytes(update.receivedBytes)} / ${_formatBytes(update.totalBytes)}',
                      style: kMonoStyle.copyWith(
                        fontSize: 11,
                        color: shadCs.mutedForeground,
                      ),
                    ),
                    Text(
                      '${(update.progress * 100).toStringAsFixed(0)}% · ${_formatSpeed(update.speedBytesPerSec)}',
                      style: kMonoStyle.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: shadCs.primary,
                      ),
                    ),
                  ],
                ),
              ],

              if (isReady) ...[
                const SizedBox(height: 12),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: (isRunningOutput ? Colors.amber : Colors.green)
                        .withValues(alpha: dark ? 0.18 : 0.12),
                    borderRadius: BorderRadius.circular(isCyber ? 6 : 10),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        isRunningOutput
                            ? LucideIcons.triangleAlert
                            : LucideIcons.circleCheck,
                        size: 15,
                        color: isRunningOutput
                            ? Colors.amber.shade700
                            : Colors.green.shade700,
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
                                ? (dark
                                    ? Colors.amber.shade300
                                    : Colors.amber.shade900)
                                : (dark
                                    ? Colors.green.shade300
                                    : Colors.green.shade700),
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
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: dark ? 0.18 : 0.12),
                    borderRadius: BorderRadius.circular(isCyber ? 6 : 10),
                  ),
                  child: Text(
                    update.errorMessage!,
                    style: TextStyle(
                      fontSize: 12,
                      color: dark ? Colors.red.shade300 : Colors.red.shade700,
                    ),
                  ),
                ),
              ],

              const SizedBox(height: 16),

              // Compact action hierarchy: primary full-width + secondary side-by-side + subtle link
              if (isDownloading)
                SizedBox(
                  height: 40,
                  child: ShadButton.destructive(
                    width: double.infinity,
                    onPressed: notifier.cancelDownload,
                    child: const Text('取消下载', style: TextStyle(fontSize: 13)),
                  ),
                )
              else ...[
                SizedBox(
                  height: 42,
                  child: isReady
                      ? ShadButton(
                          width: double.infinity,
                          backgroundColor: const Color(0xFF059669),
                          foregroundColor: Colors.white,
                          leading: const Icon(
                            LucideIcons.packageCheck,
                            size: 15,
                          ),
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
                          child: Text(
                            Platform.isAndroid ? '立即安装' : '打开安装包',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        )
                      : asset != null
                          ? ShadButton(
                              width: double.infinity,
                              leading: const Icon(
                                LucideIcons.download,
                                size: 15,
                              ),
                              onPressed: notifier.startDownload,
                              child: const Text(
                                '立即下载',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            )
                          : ShadButton(
                              width: double.infinity,
                              leading: const Icon(
                                LucideIcons.externalLink,
                                size: 15,
                              ),
                              onPressed: notifier.openReleasePage,
                              child: const Text(
                                '前往下载',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 36,
                        child: ShadButton.outline(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text(
                            '稍后',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      ),
                    ),
                    if (!isReady && release != null) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: SizedBox(
                          height: 36,
                          child: ShadButton.outline(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            onPressed: () async {
                              await notifier.ignoreLatestVersion();
                              if (context.mounted) Navigator.of(context).pop();
                            },
                            child: const Text(
                              '跳过此版本',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                Center(
                  child: ShadButton.ghost(
                    size: ShadButtonSize.sm,
                    height: 28,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    foregroundColor: shadCs.mutedForeground,
                    onPressed: () async {
                      await notifier.openReleasePage();
                    },
                    leading: const Icon(LucideIcons.externalLink, size: 12),
                    child: const Text(
                      '查看发行页面',
                      style: TextStyle(fontSize: 11.5),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
