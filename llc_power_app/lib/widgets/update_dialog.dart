import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../providers/app_providers.dart';
import '../theme/app_theme.dart';

Future<void> showUpdateDialog(BuildContext context) {
  return showShadDialog<void>(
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
    final shadCs = ShadTheme.of(context).colorScheme;
    final release = update.latestRelease;
    final asset = release?.matchedAsset;
    final isDownloading = update.status == UpdateStatus.downloading;
    final isReady = update.status == UpdateStatus.readyToInstall;

    return ShadDialog(
      title: Row(
        children: [
          Icon(LucideIcons.sparkles, size: 18, color: shadCs.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              release != null ? '发现新版本 ${release.tagName}' : '检查应用更新',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      description: Text(
        '当前版本 v${update.currentVersion}'
        '${release != null ? '  →  最新版本 v${release.version}' : ''}',
        style: kMonoStyle.copyWith(
          fontSize: 12,
          color: shadCs.mutedForeground,
        ),
      ),
      actions: [
        if (!isDownloading)
          ShadButton.ghost(
            size: ShadButtonSize.sm,
            onPressed: () async {
              await notifier.openReleasePage();
            },
            leading: const Icon(LucideIcons.externalLink, size: 13),
            child: const Text('GitHub', style: TextStyle(fontSize: 12)),
          ),
        if (!isDownloading && !isReady && release != null)
          ShadButton.outline(
            size: ShadButtonSize.sm,
            onPressed: () async {
              await notifier.ignoreLatestVersion();
              if (context.mounted) Navigator.of(context).pop();
            },
            child: const Text('跳过此版本', style: TextStyle(fontSize: 12)),
          ),
        if (isDownloading)
          ShadButton.destructive(
            size: ShadButtonSize.sm,
            onPressed: notifier.cancelDownload,
            child: const Text('取消下载', style: TextStyle(fontSize: 12)),
          )
        else ...[
          ShadButton.outline(
            size: ShadButtonSize.sm,
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('稍后', style: TextStyle(fontSize: 12)),
          ),
          if (isReady)
            ShadButton(
              size: ShadButtonSize.sm,
              backgroundColor: const Color(0xFF059669),
              foregroundColor: Colors.white,
              leading: const Icon(LucideIcons.packageCheck, size: 14),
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
                      showAppToast(context, '已打开新版本安装包，请按提示完成更新');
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
                style: const TextStyle(fontSize: 12),
              ),
            )
          else if (asset != null)
            ShadButton(
              size: ShadButtonSize.sm,
              leading: const Icon(LucideIcons.download, size: 14),
              onPressed: notifier.startDownload,
              child: const Text('立即下载', style: TextStyle(fontSize: 12)),
            )
          else
            ShadButton(
              size: ShadButtonSize.sm,
              leading: const Icon(LucideIcons.externalLink, size: 14),
              onPressed: notifier.openReleasePage,
              child: const Text('前往下载', style: TextStyle(fontSize: 12)),
            ),
        ],
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (release != null) ...[
              Container(
                constraints: const BoxConstraints(maxHeight: 170),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: shadCs.muted.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: shadCs.border),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    release.changelog,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: shadCs.foreground,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ],
            if (asset != null)
              Row(
                children: [
                  Icon(LucideIcons.fileArchive,
                      size: 14, color: shadCs.mutedForeground),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      asset.name,
                      style: kMonoStyle.copyWith(
                        fontSize: 11,
                        color: shadCs.mutedForeground,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _formatBytes(asset.sizeBytes),
                    style: kMonoStyle.copyWith(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: shadCs.foreground,
                    ),
                  ),
                ],
              ),
            if (isDownloading) ...[
              const SizedBox(height: 10),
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
              const SizedBox(height: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.green.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(LucideIcons.circleCheck,
                        size: 15, color: Colors.green.shade700),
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
                              ? Colors.amber.shade900
                              : Colors.green.shade700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (update.status == UpdateStatus.error &&
                update.errorMessage != null) ...[
              const SizedBox(height: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.red.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  update.errorMessage!,
                  style: TextStyle(fontSize: 12, color: Colors.red.shade700),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
