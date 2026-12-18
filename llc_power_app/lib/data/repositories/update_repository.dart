import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

class ReleaseAsset {
  final String name;
  final String downloadUrl;
  final int sizeBytes;

  const ReleaseAsset({
    required this.name,
    required this.downloadUrl,
    required this.sizeBytes,
  });
}

class ReleaseInfo {
  final String tagName;
  final String version;
  final String title;
  final String changelog;
  final DateTime? publishedAt;
  final String htmlUrl;
  final ReleaseAsset? matchedAsset;

  const ReleaseInfo({
    required this.tagName,
    required this.version,
    required this.title,
    required this.changelog,
    required this.publishedAt,
    required this.htmlUrl,
    required this.matchedAsset,
  });
}

class UpdateRepository {
  static const String kGithubOwner = 'huanglian34';
  static const String kGithubRepo = 'llc-power-ctrl';
  static const String kLatestReleaseApi =
      'https://api.github.com/repos/$kGithubOwner/$kGithubRepo/releases/latest';
  static const String kLatestReleasePage =
      'https://github.com/$kGithubOwner/$kGithubRepo/releases/latest';
  static const String kLatestManifestUrl =
      'https://github.com/$kGithubOwner/$kGithubRepo/releases/latest/download/latest.json';
  static const String kReleasesPageUrl =
      'https://github.com/$kGithubOwner/$kGithubRepo/releases';
  static const String _prefIgnoredVersionKey = 'llc_ignored_update_version';

  final Dio _dio;
  String _cachedProxyDirective = 'DIRECT';

  UpdateRepository({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 8),
                receiveTimeout: const Duration(seconds: 15),
                headers: const {
                  'Accept': 'application/vnd.github+json',
                  'User-Agent': 'llc-power-app',
                },
              ),
            ) {
    if (dio == null) {
      _dio.httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () {
          final client = HttpClient();
          client.findProxy = (_) => _cachedProxyDirective;
          return client;
        },
      );
    }
  }

  /// Refreshes proxy setting from environment or Windows Internet Settings registry
  /// because Dart's HttpClient does not automatically read Windows system proxy.
  Future<void> _refreshSystemProxy() async {
    final envProxy = Platform.environment['HTTPS_PROXY'] ??
        Platform.environment['https_proxy'] ??
        Platform.environment['HTTP_PROXY'] ??
        Platform.environment['http_proxy'];
    if (envProxy != null && envProxy.trim().isNotEmpty) {
      final hostPort = _extractHostPort(envProxy.trim());
      if (hostPort != null) {
        _cachedProxyDirective = 'PROXY $hostPort; DIRECT';
        return;
      }
    }

    if (!Platform.isWindows) {
      _cachedProxyDirective = 'DIRECT';
      return;
    }

    try {
      final res = await Process.run(
        'reg',
        [
          'query',
          r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings',
        ],
        runInShell: false,
      );
      if (res.exitCode != 0) {
        _cachedProxyDirective = 'DIRECT';
        return;
      }
      final out = res.stdout.toString();
      final enabledMatch =
          RegExp(r'ProxyEnable\s+REG_DWORD\s+0x([0-9a-fA-F]+)').firstMatch(out);
      final enabled = enabledMatch != null &&
          int.tryParse(enabledMatch.group(1)!, radix: 16) == 1;
      if (!enabled) {
        _cachedProxyDirective = 'DIRECT';
        return;
      }
      final serverMatch =
          RegExp(r'ProxyServer\s+REG_SZ\s+(.+)').firstMatch(out);
      final rawServer = serverMatch?.group(1)?.trim();
      if (rawServer == null || rawServer.isEmpty) {
        _cachedProxyDirective = 'DIRECT';
        return;
      }
      final hostPort = _extractHostPort(rawServer);
      _cachedProxyDirective =
          hostPort != null ? 'PROXY $hostPort; DIRECT' : 'DIRECT';
    } catch (_) {
      _cachedProxyDirective = 'DIRECT';
    }
  }

  String? _extractHostPort(String raw) {
    // Handle multi-protocol format like "http=127.0.0.1:7890;https=127.0.0.1:7890"
    var candidate = raw;
    if (raw.contains('=')) {
      final parts = raw.split(';');
      String? httpsPart;
      String? httpPart;
      for (final p in parts) {
        final kv = p.trim().split('=');
        if (kv.length == 2) {
          final k = kv[0].trim().toLowerCase();
          if (k == 'https') httpsPart = kv[1].trim();
          if (k == 'http') httpPart = kv[1].trim();
        }
      }
      candidate = httpsPart ?? httpPart ?? raw;
    }
    candidate = candidate
        .replaceFirst(RegExp(r'^https?://', caseSensitive: false), '')
        .replaceFirst(RegExp(r'/.*$'), '')
        .trim();
    return candidate.contains(':') ? candidate : null;
  }

  Future<String> getCurrentVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return info.version;
    } catch (_) {
      return '1.0.0';
    }
  }

  Future<String?> getIgnoredVersion() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_prefIgnoredVersionKey);
    } catch (_) {
      return null;
    }
  }

  Future<void> setIgnoredVersion(String? version) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (version == null || version.isEmpty) {
        await prefs.remove(_prefIgnoredVersionKey);
      } else {
        await prefs.setString(_prefIgnoredVersionKey, version);
      }
    } catch (_) {}
  }

  /// Strips leading `v`/`V` and trailing build metadata (`+1`) or pre-release tags.
  static String normalizeVersion(String raw) {
    var s = raw.trim();
    if (s.startsWith('v') || s.startsWith('V')) {
      s = s.substring(1);
    }
    final plusIdx = s.indexOf('+');
    if (plusIdx >= 0) s = s.substring(0, plusIdx);
    final dashIdx = s.indexOf('-');
    if (dashIdx >= 0) s = s.substring(0, dashIdx);
    return s;
  }

  /// Returns > 0 if [remote] is newer than [current], 0 if equal, < 0 if older.
  static int compareSemVer(String remote, String current) {
    final rParts = normalizeVersion(remote)
        .split('.')
        .map((e) => int.tryParse(e) ?? 0)
        .toList();
    final cParts = normalizeVersion(current)
        .split('.')
        .map((e) => int.tryParse(e) ?? 0)
        .toList();
    final len = rParts.length > cParts.length ? rParts.length : cParts.length;
    for (var i = 0; i < len; i++) {
      final rv = i < rParts.length ? rParts[i] : 0;
      final cv = i < cParts.length ? cParts[i] : 0;
      if (rv != cv) return rv.compareTo(cv);
    }
    return 0;
  }

  Future<ReleaseInfo?> fetchLatestRelease() async {
    await _refreshSystemProxy();

    // 1. Primary: fetch static latest.json from GitHub Releases (immune to API 60/hr rate limits)
    final manifest = await _tryFetchLatestManifest();
    if (manifest != null) return manifest;

    // 2. Fallback: probe /releases/latest redirect (also immune to API rate limits)
    final tagFromRedirect = await _probeLatestTagViaRedirect();
    if (tagFromRedirect == null) {
      // Confirmed: repository has no published releases yet
      return null;
    }

    // 3. Try GitHub API for rich release notes & exact asset sizes; if rate-limited (403),
    // degrade gracefully using the tag discovered from redirect.
    try {
      final resp = await _dio.get<Map<String, dynamic>>(kLatestReleaseApi);
      final data = resp.data;
      if (data != null) {
        final parsed = _parseGithubApiRelease(data);
        if (parsed != null) return parsed;
      }
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) {
        return null;
      }
      // On 403 rate-limit or API hiccup, fall through to redirect-based ReleaseInfo
    }

    return _buildFallbackReleaseFromTag(tagFromRedirect);
  }

  Future<ReleaseInfo?> _tryFetchLatestManifest() async {
    try {
      final resp = await _dio.get<String>(
        kLatestManifestUrl,
        options: Options(
          responseType: ResponseType.plain,
          followRedirects: true,
          validateStatus: (code) => code != null && code < 500,
        ),
      );
      if (resp.statusCode != 200 || resp.data == null || resp.data!.isEmpty) {
        return null;
      }
      final decoded = jsonDecode(resp.data!);
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      final data = decoded;
      final tagName = (data['tag_name'] ?? '').toString().trim();
      if (tagName.isEmpty) return null;

      final version = normalizeVersion(tagName);
      final title = (data['name'] ?? tagName).toString().trim();
      final body = (data['body'] ?? '').toString().trim();
      final htmlUrl =
          (data['html_url'] ?? '$kReleasesPageUrl/tag/$tagName').toString().trim();
      final publishedRaw = data['published_at']?.toString();
      final publishedAt =
          publishedRaw != null ? DateTime.tryParse(publishedRaw) : null;

      final rawAssets = (data['assets'] as List<dynamic>?) ?? const [];
      final assets = rawAssets
          .whereType<Map<String, dynamic>>()
          .map((a) => ReleaseAsset(
                name: (a['name'] ?? '').toString(),
                downloadUrl:
                    (a['download_url'] ?? a['browser_download_url'] ?? '')
                        .toString(),
                sizeBytes: (a['size'] as num?)?.toInt() ?? 0,
              ))
          .where((a) => a.name.isNotEmpty && a.downloadUrl.isNotEmpty)
          .toList();

      return ReleaseInfo(
        tagName: tagName,
        version: version,
        title: title.isEmpty ? tagName : title,
        changelog: body.isEmpty ? '本次版本包含稳定性与体验优化。' : body,
        publishedAt: publishedAt,
        htmlUrl: htmlUrl.isEmpty ? kReleasesPageUrl : htmlUrl,
        matchedAsset: _pickAssetForCurrentPlatform(assets),
      );
    } catch (_) {
      return null;
    }
  }

  Future<String?> _probeLatestTagViaRedirect() async {
    try {
      final resp = await _dio.get<dynamic>(
        kLatestReleasePage,
        options: Options(
          followRedirects: false,
          responseType: ResponseType.plain,
          validateStatus: (code) => code != null && code < 500,
        ),
      );
      if (resp.statusCode == 404) return null;
      final location = resp.headers.value('location') ?? '';
      final tagMatch = RegExp(r'/releases/tag/([^/?#]+)').firstMatch(location);
      if (tagMatch != null) {
        return Uri.decodeComponent(tagMatch.group(1)!);
      }
      // Redirected to /releases (no published release yet)
      if (resp.statusCode == 302 || resp.statusCode == 200) {
        return null;
      }
      throw Exception('无法连接 GitHub 检查更新 (HTTP ${resp.statusCode})');
    } on DioException {
      throw Exception('无法连接 GitHub 检查更新，请检查网络');
    }
  }

  ReleaseInfo? _parseGithubApiRelease(Map<String, dynamic> data) {
    final tagName = (data['tag_name'] ?? '').toString().trim();
    if (tagName.isEmpty) return null;

    final version = normalizeVersion(tagName);
    final title = (data['name'] ?? tagName).toString().trim();
    final body = (data['body'] ?? '').toString().trim();
    final htmlUrl = (data['html_url'] ?? kReleasesPageUrl).toString().trim();
    final publishedRaw = data['published_at']?.toString();
    final publishedAt =
        publishedRaw != null ? DateTime.tryParse(publishedRaw) : null;

    final rawAssets = (data['assets'] as List<dynamic>?) ?? const [];
    final assets = rawAssets
        .whereType<Map<String, dynamic>>()
        .map((a) {
          return ReleaseAsset(
            name: (a['name'] ?? '').toString(),
            downloadUrl: (a['browser_download_url'] ?? '').toString(),
            sizeBytes: (a['size'] as num?)?.toInt() ?? 0,
          );
        })
        .where((a) => a.name.isNotEmpty && a.downloadUrl.isNotEmpty)
        .toList();

    return ReleaseInfo(
      tagName: tagName,
      version: version,
      title: title.isEmpty ? tagName : title,
      changelog: body.isEmpty ? '本次版本包含稳定性与体验优化。' : body,
      publishedAt: publishedAt,
      htmlUrl: htmlUrl.isEmpty ? kReleasesPageUrl : htmlUrl,
      matchedAsset: _pickAssetForCurrentPlatform(assets),
    );
  }

  ReleaseInfo _buildFallbackReleaseFromTag(String tagName) {
    final version = normalizeVersion(tagName);
    ReleaseAsset? guessed;
    if (Platform.isAndroid) {
      final name = 'llc_power_app-$tagName-arm64.apk';
      guessed = ReleaseAsset(
        name: name,
        downloadUrl:
            'https://github.com/$kGithubOwner/$kGithubRepo/releases/download/$tagName/$name',
        sizeBytes: 0,
      );
    } else if (Platform.isWindows) {
      final name = 'llc_power_app-$tagName-windows-x64.zip';
      guessed = ReleaseAsset(
        name: name,
        downloadUrl:
            'https://github.com/$kGithubOwner/$kGithubRepo/releases/download/$tagName/$name',
        sizeBytes: 0,
      );
    }
    return ReleaseInfo(
      tagName: tagName,
      version: version,
      title: tagName,
      changelog: '检测到新版本 $tagName（详细更新日志可点击左下角 GitHub 查看）。',
      publishedAt: null,
      htmlUrl: '$kReleasesPageUrl/tag/$tagName',
      matchedAsset: guessed,
    );
  }

  ReleaseAsset? _pickAssetForCurrentPlatform(List<ReleaseAsset> assets) {
    if (assets.isEmpty) return null;
    if (Platform.isAndroid) {
      for (final a in assets) {
        final lower = a.name.toLowerCase();
        if (lower.endsWith('.apk') && lower.contains('arm64')) return a;
      }
      for (final a in assets) {
        if (a.name.toLowerCase().endsWith('.apk')) return a;
      }
      return null;
    }
    if (Platform.isWindows) {
      for (final a in assets) {
        if (a.name.toLowerCase().endsWith('.exe')) return a;
      }
      for (final a in assets) {
        final lower = a.name.toLowerCase();
        if (lower.endsWith('.zip') && lower.contains('win')) return a;
      }
      for (final a in assets) {
        if (a.name.toLowerCase().endsWith('.zip')) return a;
      }
      return null;
    }
    return null;
  }

  Future<String> downloadAsset(
    ReleaseAsset asset, {
    required CancelToken cancelToken,
    required void Function(int received, int total, double bytesPerSec)
        onProgress,
  }) async {
    await _refreshSystemProxy();
    final tmpDir = await getTemporaryDirectory();
    final updateDir =
        Directory('${tmpDir.path}${Platform.pathSeparator}llc_update');
    if (!await updateDir.exists()) {
      await updateDir.create(recursive: true);
    }

    final finalPath = '${updateDir.path}${Platform.pathSeparator}${asset.name}';
    final partPath = '$finalPath.part';
    final partFile = File(partPath);
    if (await partFile.exists()) {
      await partFile.delete();
    }

    final sw = Stopwatch()..start();
    var lastReportMs = 0;
    var lastBytes = 0;
    var speed = 0.0;

    await _dio.download(
      asset.downloadUrl,
      partPath,
      cancelToken: cancelToken,
      deleteOnError: true,
      options: Options(
        receiveTimeout: const Duration(minutes: 10),
        followRedirects: true,
      ),
      onReceiveProgress: (received, total) {
        final nowMs = sw.elapsedMilliseconds;
        final dtMs = nowMs - lastReportMs;
        if (dtMs >= 250 || (total > 0 && received >= total)) {
          if (dtMs > 0) {
            speed = (received - lastBytes) * 1000.0 / dtMs;
          }
          lastReportMs = nowMs;
          lastBytes = received;
          final effectiveTotal = total > 0 ? total : asset.sizeBytes;
          onProgress(received, effectiveTotal, speed);
        }
      },
    );

    final finalFile = File(finalPath);
    if (await finalFile.exists()) {
      await finalFile.delete();
    }
    await partFile.rename(finalPath);
    return finalPath;
  }

  Future<void> installDownloadedFile(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw Exception('安装包文件不存在，请重新下载');
    }

    if (Platform.isAndroid) {
      final result = await OpenFilex.open(
        filePath,
        type: 'application/vnd.android.package-archive',
      );
      if (result.type != ResultType.done) {
        throw Exception('无法拉起系统安装器 (${result.message})，请检查“安装未知应用”权限');
      }
      return;
    }

    if (Platform.isWindows) {
      final lower = filePath.toLowerCase();
      if (lower.endsWith('.exe')) {
        await Process.start(
          filePath,
          const [],
          mode: ProcessStartMode.detached,
        );
      } else {
        // Highlight downloaded zip in Windows Explorer for safe extraction
        await Process.start(
          'explorer.exe',
          ['/select,', filePath],
          mode: ProcessStartMode.detached,
        );
      }
      return;
    }

    await OpenFilex.open(filePath);
  }

  Future<void> openReleasePage(String url) async {
    final uri = Uri.tryParse(url) ?? Uri.parse(kReleasesPageUrl);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
