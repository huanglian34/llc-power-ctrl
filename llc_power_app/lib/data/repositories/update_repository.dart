import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/power_models.dart';

class ReleaseAsset {
  final String name;
  final String downloadUrl;
  final int sizeBytes;
  final String? sha256;
  final List<String> fallbackUrls;

  const ReleaseAsset({
    required this.name,
    required this.downloadUrl,
    required this.sizeBytes,
    this.sha256,
    this.fallbackUrls = const [],
  });

  List<String> get candidateUrls {
    final seen = <String>{};
    final out = <String>[];
    for (final u in [downloadUrl, ...fallbackUrls]) {
      final trimmed = u.trim();
      if (trimmed.isNotEmpty && seen.add(trimmed)) {
        out.add(trimmed);
      }
    }
    return out;
  }
}

class ReleaseInfo {
  final String tagName;
  final String version;
  final String title;
  final String changelog;
  final DateTime? publishedAt;
  final String htmlUrl;
  final ReleaseAsset? matchedAsset;
  final String sourceLabel;

  const ReleaseInfo({
    required this.tagName,
    required this.version,
    required this.title,
    required this.changelog,
    required this.publishedAt,
    required this.htmlUrl,
    required this.matchedAsset,
    this.sourceLabel = 'GitCode 国内源',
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

  static const String kGitcodeOwner = 'lian56';
  static const String kGitcodeRepo = 'llc-power-app-releases';
  static const String kGitcodeLatestReleaseApi =
      'https://api.gitcode.com/api/v5/repos/$kGitcodeOwner/$kGitcodeRepo/releases/latest';
  static const String kGitcodeReleasesPageUrl =
      'https://gitcode.com/$kGitcodeOwner/$kGitcodeRepo/releases';

  /// Verified public GitHub release proxy prefixes used as automatic fallbacks
  /// when GitCode is unavailable (e.g. WAF 418) and direct GitHub is unreachable.
  static const List<String> kDefaultGithubMirrors = [
    'https://edgeone.gh-proxy.com/',
    'https://gh.catmak.name/',
    'https://hk.gh-proxy.com/',
    'https://gh-proxy.com/',
  ];

  static const String _prefIgnoredVersionKey = 'llc_ignored_update_version';
  static const String _prefLastAutoCheckMsKey = 'llc_last_auto_update_check_ms';
  static const Duration kAutoCheckCooldown = Duration(hours: 12);

  static const MethodChannel _deviceChannel =
      MethodChannel('com.llcpower.llc_power_app/device');

  final Dio _dio;
  String _cachedProxyDirective = 'DIRECT';
  List<String>? _cachedAndroidAbis;

  UpdateRepository({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 6),
                receiveTimeout: const Duration(seconds: 12),
                headers: const {
                  'User-Agent': 'llc-power-app/1.0',
                },
              ),
            ) {
    if (dio == null) {
      _dio.httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () {
          final client = HttpClient();
          client.findProxy = (uri) {
            final host = uri.host.toLowerCase();
            // Always connect directly to domestic GitCode endpoints so a local
            // overseas proxy never slows down or times out China CDN downloads.
            if (host == 'gitcode.com' || host.endsWith('.gitcode.com')) {
              return 'DIRECT';
            }
            return _cachedProxyDirective;
          };
          return client;
        },
      );
    }
  }

  /// Normalizes a user-supplied mirror prefix to `https://host/` format.
  /// Returns `null` if invalid.
  static String? normalizeMirrorPrefix(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return null;
    if (s.contains('://')) {
      final lower = s.toLowerCase();
      if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
        return null;
      }
    } else {
      s = 'https://$s';
    }
    final uri = Uri.tryParse(s);
    if (uri == null || uri.host.isEmpty || uri.host.contains(':')) return null;
    if (uri.scheme != 'https' && uri.scheme != 'http') return null;
    if (!s.endsWith('/')) s = '$s/';
    return s;
  }

  /// Strips leading `sha256:` prefix and validates a 64-char hex digest.
  static String? normalizeSha256(String? raw) {
    if (raw == null) return null;
    var s = raw.trim().toLowerCase();
    if (s.startsWith('sha256:')) {
      s = s.substring(7).trim();
    }
    if (RegExp(r'^[0-9a-f]{64}$').hasMatch(s)) return s;
    return null;
  }

  static String buildGitcodeAssetUrl(String tagName, String fileName) =>
      'https://gitcode.com/$kGitcodeOwner/$kGitcodeRepo/releases/download/$tagName/$fileName';

  static String buildGithubAssetUrl(String tagName, String fileName) =>
      'https://github.com/$kGithubOwner/$kGithubRepo/releases/download/$tagName/$fileName';

  /// Builds ordered candidate download URLs for an asset based on [mode].
  static List<String> buildAssetCandidateUrls({
    required String tagName,
    required String fileName,
    required String primaryUrl,
    required UpdateSourceMode mode,
    String customMirror = '',
  }) {
    final gitcodeUrl = buildGitcodeAssetUrl(tagName, fileName);
    final githubUrl = buildGithubAssetUrl(tagName, fileName);
    final normCustom = normalizeMirrorPrefix(customMirror);

    final list = <String>[];
    switch (mode) {
      case UpdateSourceMode.auto:
        list.add(gitcodeUrl);
        if (normCustom != null) {
          list.add('$normCustom$githubUrl');
        }
        for (final prefix in kDefaultGithubMirrors) {
          list.add('$prefix$githubUrl');
        }
        list.add(githubUrl);
      case UpdateSourceMode.gitcode:
        list.add(gitcodeUrl);
        if (primaryUrl.isNotEmpty) list.add(primaryUrl);
      case UpdateSourceMode.github:
        list.add(githubUrl);
      case UpdateSourceMode.customMirror:
        if (normCustom != null) {
          list.add('$normCustom$githubUrl');
        }
        list.add(githubUrl);
        list.add(gitcodeUrl);
    }

    if (primaryUrl.isNotEmpty && mode != UpdateSourceMode.github) {
      list.add(primaryUrl);
    }

    final seen = <String>{};
    return [
      for (final u in list)
        if (u.trim().isNotEmpty && seen.add(u.trim())) u.trim(),
    ];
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

  Future<int?> getLastAutoCheckMs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getInt(_prefLastAutoCheckMsKey);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveLastAutoCheckMs(int timestampMs) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_prefLastAutoCheckMsKey, timestampMs);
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

  static Future<bool> verifyFileSha256(String filePath, String expectedHex) async {
    final normalized = normalizeSha256(expectedHex);
    if (normalized == null) return true;
    final file = File(filePath);
    if (!await file.exists()) return false;
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase() == normalized;
  }

  Future<void> _refreshAndroidAbis() async {
    if (!Platform.isAndroid || _cachedAndroidAbis != null) return;
    try {
      final abis =
          await _deviceChannel.invokeListMethod<String>('getSupportedAbis');
      if (abis != null && abis.isNotEmpty) {
        _cachedAndroidAbis = abis;
      }
    } catch (_) {}
  }

  Future<ReleaseInfo?> fetchLatestRelease({
    UpdateSourceMode sourceMode = UpdateSourceMode.auto,
    String customMirror = '',
  }) async {
    await _refreshSystemProxy();
    await _refreshAndroidAbis();
    final normCustom = normalizeMirrorPrefix(customMirror);

    switch (sourceMode) {
      case UpdateSourceMode.gitcode:
        final gc = await _tryFetchGitcodeLatest(
          sourceMode: sourceMode,
          customMirror: customMirror,
        );
        if (gc != null) return gc;
        throw Exception('无法连接 GitCode 检查更新（可能受反爬 418 或网络影响），请在设置中切换为「自动回退」');

      case UpdateSourceMode.github:
        final direct = await _tryFetchGithubManifest(
          kLatestManifestUrl,
          sourceLabel: 'GitHub 直连',
          sourceMode: sourceMode,
          customMirror: customMirror,
        );
        if (direct != null) return direct;
        return _fetchGithubFallback(
          sourceMode: sourceMode,
          customMirror: customMirror,
        );

      case UpdateSourceMode.customMirror:
        if (normCustom != null) {
          final mirrored = await _tryFetchGithubManifest(
            '$normCustom$kLatestManifestUrl',
            sourceLabel: '自定义镜像',
            sourceMode: sourceMode,
            customMirror: customMirror,
          );
          if (mirrored != null) return mirrored;
        }
        final direct = await _tryFetchGithubManifest(
          kLatestManifestUrl,
          sourceLabel: 'GitHub 直连',
          sourceMode: sourceMode,
          customMirror: customMirror,
        );
        if (direct != null) return direct;
        final gc = await _tryFetchGitcodeLatest(
          sourceMode: sourceMode,
          customMirror: customMirror,
        );
        if (gc != null) return gc;
        throw Exception('无法通过自定义镜像或备用源检查更新，请检查地址和网络');

      case UpdateSourceMode.auto:
        // 1. Primary: GitCode OpenAPI v5 (fast direct China connection, includes SHA-256 digests)
        final gc = await _tryFetchGitcodeLatest(
          sourceMode: sourceMode,
          customMirror: customMirror,
        );
        if (gc != null) return gc;

        // 2. Fallback: optional custom mirror prefix
        if (normCustom != null) {
          final custom = await _tryFetchGithubManifest(
            '$normCustom$kLatestManifestUrl',
            sourceLabel: '自定义镜像',
            sourceMode: sourceMode,
            customMirror: customMirror,
          );
          if (custom != null) return custom;
        }

        // 3. Fallback: verified GitHub release proxy mirrors
        for (final prefix in kDefaultGithubMirrors) {
          final host = Uri.tryParse(prefix)?.host ?? '镜像源';
          final mirrored = await _tryFetchGithubManifest(
            '$prefix$kLatestManifestUrl',
            sourceLabel: 'GitHub 镜像 ($host)',
            sourceMode: sourceMode,
            customMirror: customMirror,
          );
          if (mirrored != null) return mirrored;
        }

        // 4. Fallback: direct GitHub manifest -> redirect -> API
        final direct = await _tryFetchGithubManifest(
          kLatestManifestUrl,
          sourceLabel: 'GitHub 直连',
          sourceMode: sourceMode,
          customMirror: customMirror,
        );
        if (direct != null) return direct;
        return _fetchGithubFallback(
          sourceMode: sourceMode,
          customMirror: customMirror,
        );
    }
  }

  Future<ReleaseInfo?> _tryFetchGitcodeLatest({
    required UpdateSourceMode sourceMode,
    required String customMirror,
  }) async {
    try {
      final resp = await _dio.get<String>(
        kGitcodeLatestReleaseApi,
        options: Options(
          responseType: ResponseType.plain,
          followRedirects: true,
          validateStatus: (code) => code != null && code < 500,
          headers: const {
            'Accept': 'application/json',
          },
        ),
      );
      if (resp.statusCode != 200 || resp.data == null || resp.data!.isEmpty) {
        return null;
      }
      final bodyStr = resp.data!.trim();
      if (!bodyStr.startsWith('{')) return null;
      final decoded = jsonDecode(bodyStr);
      if (decoded is! Map<String, dynamic>) return null;

      final tagName = (decoded['tag_name'] ?? '').toString().trim();
      if (tagName.isEmpty) return null;

      final version = normalizeVersion(tagName);
      final title = (decoded['name'] ?? tagName).toString().trim();
      final body = (decoded['body'] ?? '').toString().trim();
      final publishedRaw =
          (decoded['published_at'] ?? decoded['created_at'])?.toString();
      final publishedAt =
          publishedRaw != null ? DateTime.tryParse(publishedRaw) : null;

      final rawAssets = (decoded['assets'] as List<dynamic>?) ?? const [];
      final assets = rawAssets
          .whereType<Map<String, dynamic>>()
          .where((a) {
            final type = (a['type'] ?? '').toString().toLowerCase();
            final name = (a['name'] ?? '').toString().toLowerCase();
            return (type == 'attach' || type.isEmpty) && name != 'latest.json';
          })
          .map((a) {
            final name = (a['name'] ?? '').toString();
            final url = (a['browser_download_url'] ??
                    buildGitcodeAssetUrl(tagName, name))
                .toString();
            final digest = normalizeSha256(a['digest']?.toString());
            final candidates = buildAssetCandidateUrls(
              tagName: tagName,
              fileName: name,
              primaryUrl: url,
              mode: sourceMode,
              customMirror: customMirror,
            );
            return ReleaseAsset(
              name: name,
              downloadUrl: candidates.first,
              sizeBytes: (a['size'] as num?)?.toInt() ?? 0,
              sha256: digest,
              fallbackUrls: candidates.skip(1).toList(),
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
        htmlUrl: '$kGitcodeReleasesPageUrl/$tagName',
        matchedAsset: _pickAssetForCurrentPlatform(assets),
        sourceLabel: 'GitCode 国内源',
      );
    } catch (_) {
      return null;
    }
  }

  Future<ReleaseInfo?> _tryFetchGithubManifest(
    String manifestUrl, {
    required String sourceLabel,
    required UpdateSourceMode sourceMode,
    required String customMirror,
  }) async {
    try {
      final resp = await _dio.get<String>(
        manifestUrl,
        options: Options(
          responseType: ResponseType.plain,
          followRedirects: true,
          validateStatus: (code) => code != null && code < 500,
        ),
      );
      if (resp.statusCode != 200 || resp.data == null || resp.data!.isEmpty) {
        return null;
      }
      final raw = resp.data!.trim();
      if (!raw.startsWith('{')) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;

      final tagName = (decoded['tag_name'] ?? '').toString().trim();
      if (tagName.isEmpty) return null;

      final version = normalizeVersion(tagName);
      final title = (decoded['name'] ?? tagName).toString().trim();
      final body = (decoded['body'] ?? '').toString().trim();
      final htmlUrl =
          (decoded['html_url'] ?? '$kReleasesPageUrl/tag/$tagName')
              .toString()
              .trim();
      final publishedRaw = decoded['published_at']?.toString();
      final publishedAt =
          publishedRaw != null ? DateTime.tryParse(publishedRaw) : null;

      final rawAssets = (decoded['assets'] as List<dynamic>?) ?? const [];
      final assets = rawAssets
          .whereType<Map<String, dynamic>>()
          .map((a) {
            final name = (a['name'] ?? '').toString();
            final url = (a['download_url'] ?? a['browser_download_url'] ?? '')
                .toString();
            final digest = normalizeSha256(a['sha256']?.toString());
            final candidates = buildAssetCandidateUrls(
              tagName: tagName,
              fileName: name,
              primaryUrl: url,
              mode: sourceMode,
              customMirror: customMirror,
            );
            return ReleaseAsset(
              name: name,
              downloadUrl: candidates.isNotEmpty ? candidates.first : url,
              sizeBytes: (a['size'] as num?)?.toInt() ?? 0,
              sha256: digest,
              fallbackUrls:
                  candidates.length > 1 ? candidates.skip(1).toList() : const [],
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
        sourceLabel: sourceLabel,
      );
    } catch (_) {
      return null;
    }
  }

  Future<ReleaseInfo?> _fetchGithubFallback({
    required UpdateSourceMode sourceMode,
    required String customMirror,
  }) async {
    final tagFromRedirect = await _probeLatestTagViaRedirect();
    if (tagFromRedirect == null) {
      return null;
    }

    try {
      final resp = await _dio.get<Map<String, dynamic>>(
        kLatestReleaseApi,
        options: Options(
          headers: const {'Accept': 'application/vnd.github+json'},
        ),
      );
      final data = resp.data;
      if (data != null) {
        final parsed = _parseGithubApiRelease(
          data,
          sourceMode: sourceMode,
          customMirror: customMirror,
        );
        if (parsed != null) return parsed;
      }
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return null;
    }

    return _buildFallbackReleaseFromTag(
      tagFromRedirect,
      sourceMode: sourceMode,
      customMirror: customMirror,
    );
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
      if (resp.statusCode == 302 || resp.statusCode == 200) {
        return null;
      }
      throw Exception('无法连接更新源 (HTTP ${resp.statusCode})');
    } on DioException {
      throw Exception('无法连接更新源（GitCode / GitHub 镜像均不可用），请检查网络');
    }
  }

  ReleaseInfo? _parseGithubApiRelease(
    Map<String, dynamic> data, {
    required UpdateSourceMode sourceMode,
    required String customMirror,
  }) {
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
          final name = (a['name'] ?? '').toString();
          final url = (a['browser_download_url'] ?? '').toString();
          final candidates = buildAssetCandidateUrls(
            tagName: tagName,
            fileName: name,
            primaryUrl: url,
            mode: sourceMode,
            customMirror: customMirror,
          );
          return ReleaseAsset(
            name: name,
            downloadUrl: candidates.isNotEmpty ? candidates.first : url,
            sizeBytes: (a['size'] as num?)?.toInt() ?? 0,
            fallbackUrls:
                candidates.length > 1 ? candidates.skip(1).toList() : const [],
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
      sourceLabel: 'GitHub 直连',
    );
  }

  ReleaseInfo _buildFallbackReleaseFromTag(
    String tagName, {
    required UpdateSourceMode sourceMode,
    required String customMirror,
  }) {
    final version = normalizeVersion(tagName);
    ReleaseAsset? guessed;
    final primaryAbi = (_cachedAndroidAbis != null && _cachedAndroidAbis!.isNotEmpty)
        ? _cachedAndroidAbis!.first.toLowerCase()
        : 'arm64-v8a';
    final androidFileToken = primaryAbi.contains('arm64')
        ? 'arm64'
        : primaryAbi.contains('armeabi')
            ? 'armeabi-v7a'
            : primaryAbi.contains('x86_64')
                ? 'x86_64'
                : 'arm64';
    final name = Platform.isAndroid
        ? 'llc_power_app-$tagName-$androidFileToken.apk'
        : Platform.isWindows
            ? 'llc_power_app-$tagName-windows-x64.zip'
            : null;
    if (name != null) {
      final githubUrl = buildGithubAssetUrl(tagName, name);
      final candidates = buildAssetCandidateUrls(
        tagName: tagName,
        fileName: name,
        primaryUrl: githubUrl,
        mode: sourceMode,
        customMirror: customMirror,
      );
      guessed = ReleaseAsset(
        name: name,
        downloadUrl: candidates.first,
        sizeBytes: 0,
        fallbackUrls:
            candidates.length > 1 ? candidates.skip(1).toList() : const [],
      );
    }
    return ReleaseInfo(
      tagName: tagName,
      version: version,
      title: tagName,
      changelog: '检测到新版本 $tagName（详细更新日志可点击下方链接查看）。',
      publishedAt: null,
      htmlUrl: '$kReleasesPageUrl/tag/$tagName',
      matchedAsset: guessed,
      sourceLabel: 'GitHub 直连',
    );
  }

  /// Selects the best release artifact for the target platform and Android ABI list.
  static ReleaseAsset? pickAssetForPlatform(
    List<ReleaseAsset> assets, {
    required bool isAndroid,
    required bool isWindows,
    List<String> androidAbis = const [],
  }) {
    if (assets.isEmpty) return null;
    if (isAndroid) {
      final apks = assets
          .where((a) => a.name.toLowerCase().endsWith('.apk'))
          .toList(growable: false);
      if (apks.isEmpty) return null;

      bool matchesToken(String name, String abi) {
        final lower = name.toLowerCase();
        final a = abi.toLowerCase();
        if (a.contains('arm64')) {
          return lower.contains('arm64-v8a') || lower.contains('arm64');
        }
        if (a.contains('armeabi')) {
          return lower.contains('armeabi-v7a') || lower.contains('armeabi');
        }
        if (a.contains('x86_64')) return lower.contains('x86_64');
        if (a == 'x86') {
          return lower.contains('x86') && !lower.contains('x86_64');
        }
        return false;
      }

      for (final abi in androidAbis) {
        for (final a in apks) {
          if (matchesToken(a.name, abi)) return a;
        }
      }
      // Prefer universal APK (one without explicit ABI suffix) over wrong-ABI APK.
      for (final a in apks) {
        final lower = a.name.toLowerCase();
        final isSplit = lower.contains('arm64') ||
            lower.contains('armeabi') ||
            lower.contains('x86_64') ||
            lower.contains('-x86.');
        if (!isSplit) return a;
      }
      // Only fall back to arm64 if no ABI list was supplied.
      if (androidAbis.isEmpty) {
        for (final a in apks) {
          if (a.name.toLowerCase().contains('arm64')) return a;
        }
        return apks.first;
      }
      return null;
    }
    if (isWindows) {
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

  ReleaseAsset? _pickAssetForCurrentPlatform(List<ReleaseAsset> assets) {
    return pickAssetForPlatform(
      assets,
      isAndroid: Platform.isAndroid,
      isWindows: Platform.isWindows,
      androidAbis: _cachedAndroidAbis ?? const [],
    );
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
    final candidates = asset.candidateUrls;
    if (candidates.isEmpty) {
      throw Exception('未找到可用的安装包下载地址');
    }

    Object? lastError;
    for (var i = 0; i < candidates.length; i++) {
      final url = candidates[i];
      if (cancelToken.isCancelled) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: url),
          reason: cancelToken.cancelError?.error,
        );
      }

      final partFile = File(partPath);
      if (await partFile.exists()) {
        await partFile.delete();
      }

      final sw = Stopwatch()..start();
      var lastReportMs = 0;
      var lastBytes = 0;
      var speed = 0.0;

      try {
        await _dio.download(
          url,
          partPath,
          cancelToken: cancelToken,
          deleteOnError: true,
          options: Options(
            receiveTimeout: const Duration(minutes: 5),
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

        final expectedSha = normalizeSha256(asset.sha256);
        if (expectedSha != null) {
          final ok = await verifyFileSha256(partPath, expectedSha);
          if (!ok) {
            if (await partFile.exists()) await partFile.delete();
            lastError = Exception('安装包 SHA-256 校验失败，已自动丢弃');
            continue;
          }
        }

        final finalFile = File(finalPath);
        if (await finalFile.exists()) {
          await finalFile.delete();
        }
        await partFile.rename(finalPath);
        return finalPath;
      } on DioException catch (e) {
        if (CancelToken.isCancel(e)) rethrow;
        lastError = e;
      } catch (e) {
        lastError = e;
      }
    }

    if (lastError is Exception) {
      throw Exception(
        lastError.toString().replaceFirst('Exception: ', '').contains('SHA-256')
            ? '安装包校验失败（所有源均未通过 SHA-256 校验），请稍后重试'
            : '所有更新源下载均失败，请检查网络或前往发行页面手动下载',
      );
    }
    throw Exception('所有更新源下载均失败，请检查网络或前往发行页面手动下载');
  }

  Future<void> installDownloadedFile(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw Exception('安装包文件不存在，请重新下载');
    }

    if (Platform.isAndroid) {
      final installStatus = await Permission.requestInstallPackages.status;
      if (!installStatus.isGranted) {
        final req = await Permission.requestInstallPackages.request();
        if (!req.isGranted) {
          throw Exception('请先在系统设置中允许“安装未知应用”权限后再试');
        }
      }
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
    final uri = Uri.tryParse(url) ?? Uri.parse(kGitcodeReleasesPageUrl);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
