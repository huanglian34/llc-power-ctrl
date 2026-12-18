import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/repositories/update_repository.dart';
import 'settings_provider.dart';

enum UpdateStatus {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  readyToInstall,
  error,
}

class UpdateState {
  final UpdateStatus status;
  final String currentVersion;
  final ReleaseInfo? latestRelease;
  final int receivedBytes;
  final int totalBytes;
  final double speedBytesPerSec;
  final String? downloadedFilePath;
  final String? errorMessage;
  final String? ignoredVersion;

  const UpdateState({
    this.status = UpdateStatus.idle,
    this.currentVersion = '1.0.0',
    this.latestRelease,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.speedBytesPerSec = 0,
    this.downloadedFilePath,
    this.errorMessage,
    this.ignoredVersion,
  });

  double get progress {
    if (totalBytes <= 0) return 0;
    return (receivedBytes / totalBytes).clamp(0.0, 1.0);
  }

  bool get hasUpdate =>
      status == UpdateStatus.available ||
      status == UpdateStatus.downloading ||
      status == UpdateStatus.readyToInstall;

  UpdateState copyWith({
    UpdateStatus? status,
    String? currentVersion,
    ReleaseInfo? latestRelease,
    bool clearLatestRelease = false,
    int? receivedBytes,
    int? totalBytes,
    double? speedBytesPerSec,
    String? downloadedFilePath,
    bool clearDownloadedFilePath = false,
    String? errorMessage,
    bool clearError = false,
    String? ignoredVersion,
    bool clearIgnoredVersion = false,
  }) {
    return UpdateState(
      status: status ?? this.status,
      currentVersion: currentVersion ?? this.currentVersion,
      latestRelease:
          clearLatestRelease ? null : (latestRelease ?? this.latestRelease),
      receivedBytes: receivedBytes ?? this.receivedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      speedBytesPerSec: speedBytesPerSec ?? this.speedBytesPerSec,
      downloadedFilePath: clearDownloadedFilePath
          ? null
          : (downloadedFilePath ?? this.downloadedFilePath),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      ignoredVersion: clearIgnoredVersion
          ? null
          : (ignoredVersion ?? this.ignoredVersion),
    );
  }
}

final updateRepositoryProvider = Provider<UpdateRepository>(
  (ref) => UpdateRepository(),
);

class UpdateNotifier extends Notifier<UpdateState> {
  CancelToken? _cancelToken;

  @override
  UpdateState build() {
    ref.onDispose(() {
      _cancelToken?.cancel('disposed');
      _cancelToken = null;
    });
    if (ref.read(autoInitProvider)) {
      unawaited(_initVersionInfo());
    }
    return const UpdateState();
  }

  Future<void> _initVersionInfo() async {
    final repo = ref.read(updateRepositoryProvider);
    final ver = await repo.getCurrentVersion();
    final ignored = await repo.getIgnoredVersion();
    if (!ref.mounted) return;
    state = state.copyWith(
      currentVersion: ver,
      ignoredVersion: ignored,
    );
  }

  /// Checks GitHub Releases for a newer version.
  /// Returns `true` if a new version is available and should prompt the user.
  Future<bool> checkForUpdate({bool silent = true}) async {
    if (state.status == UpdateStatus.checking ||
        state.status == UpdateStatus.downloading) {
      return false;
    }

    final repo = ref.read(updateRepositoryProvider);
    final currentVer = await repo.getCurrentVersion();
    final ignoredVer = await repo.getIgnoredVersion();
    if (!ref.mounted) return false;

    state = state.copyWith(
      status: UpdateStatus.checking,
      currentVersion: currentVer,
      ignoredVersion: ignoredVer,
      clearError: true,
    );

    try {
      final latest = await repo.fetchLatestRelease();
      if (!ref.mounted) return false;

      if (latest == null) {
        state = state.copyWith(
          status: silent ? UpdateStatus.idle : UpdateStatus.upToDate,
          clearLatestRelease: true,
        );
        return false;
      }

      final isNewer =
          UpdateRepository.compareSemVer(latest.version, currentVer) > 0;
      if (!isNewer) {
        state = state.copyWith(
          status: silent ? UpdateStatus.idle : UpdateStatus.upToDate,
          latestRelease: latest,
        );
        return false;
      }

      if (silent && ignoredVer == latest.version) {
        state = state.copyWith(
          status: UpdateStatus.idle,
          latestRelease: latest,
        );
        return false;
      }

      state = state.copyWith(
        status: UpdateStatus.available,
        latestRelease: latest,
        receivedBytes: 0,
        totalBytes: latest.matchedAsset?.sizeBytes ?? 0,
        speedBytesPerSec: 0,
        clearDownloadedFilePath: true,
        clearError: true,
      );
      return true;
    } catch (e) {
      if (!ref.mounted) return false;
      final msg = e.toString().replaceFirst('Exception: ', '');
      state = state.copyWith(
        status: silent ? UpdateStatus.idle : UpdateStatus.error,
        errorMessage: msg,
      );
      return false;
    }
  }

  Future<void> startDownload() async {
    final release = state.latestRelease;
    final asset = release?.matchedAsset;
    if (release == null || asset == null) {
      state = state.copyWith(
        status: UpdateStatus.error,
        errorMessage: '该版本未找到适配当前平台的安装包，请前往 GitHub 页面手动下载',
      );
      return;
    }

    _cancelToken?.cancel();
    final token = CancelToken();
    _cancelToken = token;

    state = state.copyWith(
      status: UpdateStatus.downloading,
      receivedBytes: 0,
      totalBytes: asset.sizeBytes,
      speedBytesPerSec: 0,
      clearError: true,
    );

    try {
      final path = await ref.read(updateRepositoryProvider).downloadAsset(
        asset,
        cancelToken: token,
        onProgress: (received, total, speed) {
          if (!ref.mounted || token.isCancelled) return;
          state = state.copyWith(
            receivedBytes: received,
            totalBytes: total,
            speedBytesPerSec: speed,
          );
        },
      );
      if (!ref.mounted) return;
      state = state.copyWith(
        status: UpdateStatus.readyToInstall,
        downloadedFilePath: path,
        receivedBytes: state.totalBytes > 0 ? state.totalBytes : state.receivedBytes,
      );
    } on DioException catch (e) {
      if (!ref.mounted) return;
      if (CancelToken.isCancel(e)) {
        state = state.copyWith(
          status: UpdateStatus.available,
          receivedBytes: 0,
          speedBytesPerSec: 0,
          clearError: true,
        );
        return;
      }
      state = state.copyWith(
        status: UpdateStatus.error,
        errorMessage: '下载失败，请检查网络连接或点击前往浏览器下载',
      );
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(
        status: UpdateStatus.error,
        errorMessage: e.toString().replaceFirst('Exception: ', ''),
      );
    }
  }

  void cancelDownload() {
    _cancelToken?.cancel('user_cancelled');
    _cancelToken = null;
  }

  Future<void> installUpdate() async {
    final path = state.downloadedFilePath;
    if (path == null || path.isEmpty) return;
    await ref.read(updateRepositoryProvider).installDownloadedFile(path);
  }

  Future<void> ignoreLatestVersion() async {
    final ver = state.latestRelease?.version;
    if (ver != null) {
      await ref.read(updateRepositoryProvider).setIgnoredVersion(ver);
    }
    if (!ref.mounted) return;
    state = state.copyWith(
      status: UpdateStatus.idle,
      ignoredVersion: ver,
    );
  }

  Future<void> openReleasePage() async {
    final url =
        state.latestRelease?.htmlUrl ?? UpdateRepository.kReleasesPageUrl;
    await ref.read(updateRepositoryProvider).openReleasePage(url);
  }
}

final updateProvider = NotifierProvider<UpdateNotifier, UpdateState>(
  UpdateNotifier.new,
);
