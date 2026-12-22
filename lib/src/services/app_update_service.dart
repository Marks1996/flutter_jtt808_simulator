import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// Represents a downloadable binary asset attached to a GitHub Release.
class AppUpdateAsset {
  const AppUpdateAsset({
    required this.name,
    required this.downloadUrl,
    required this.sizeBytes,
  });

  final String name;
  final String downloadUrl;
  final int sizeBytes;

  String get formattedSize {
    if (sizeBytes < 1024) return '$sizeBytes B';
    if (sizeBytes < 1024 * 1024) {
      return '${(sizeBytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

/// Snapshot returned after querying the latest GitHub Release.
class AppUpdateInfo {
  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.tagName,
    required this.releaseUrl,
    required this.releaseNotes,
    this.publishedAt,
    this.assets = const [],
  });

  final String currentVersion;
  final String latestVersion;
  final String tagName;
  final String releaseUrl;
  final String releaseNotes;
  final DateTime? publishedAt;
  final List<AppUpdateAsset> assets;

  bool get hasUpdate =>
      AppUpdateService.compareVersions(latestVersion, currentVersion) > 0;

  /// Picks the best installer/archive asset for [platform].
  AppUpdateAsset? recommendedAsset([TargetPlatform? platform]) {
    final target = platform ?? defaultTargetPlatform;
    AppUpdateAsset? match(bool Function(String lower) test) {
      for (final asset in assets) {
        if (test(asset.name.toLowerCase())) return asset;
      }
      return null;
    }

    return switch (target) {
      TargetPlatform.windows =>
        match((n) => n.endsWith('-setup.exe')) ??
            match((n) => n.endsWith('.exe')) ??
            match((n) => n.contains('windows') && n.endsWith('.zip')),
      TargetPlatform.macOS => match((n) => n.endsWith('.dmg')),
      TargetPlatform.android => match((n) => n.endsWith('.apk')),
      _ => null,
    };
  }
}

/// Machine-readable error keys raised by [AppUpdateService.checkForUpdate].
class AppUpdateException implements Exception {
  const AppUpdateException(this.key, [this.detail]);
  final String key;
  final String? detail;

  @override
  String toString() => detail == null ? key : '$key: $detail';
}

/// Checks GitHub Releases for newer builds of `flutter_jtt808_simulator` and
/// opens validated HTTPS release/download URLs in the system browser.
class AppUpdateService {
  AppUpdateService({
    Dio? dio,
    this.owner = defaultOwner,
    this.repo = defaultRepo,
    Future<String> Function()? currentVersionLoader,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 10),
               receiveTimeout: const Duration(seconds: 10),
               sendTimeout: const Duration(seconds: 10),
               headers: const {
                 'Accept': 'application/vnd.github+json',
                 'User-Agent': 'flutter_jtt808_simulator',
               },
             ),
           ),
       _versionLoader = currentVersionLoader;

  static const defaultOwner = 'Marks1996';
  static const defaultRepo = 'flutter_jtt808_simulator';
  static const fallbackVersion = '1.1.1';

  final Dio _dio;
  final String owner;
  final String repo;
  final Future<String> Function()? _versionLoader;

  String get releasesPageUrl => 'https://github.com/$owner/$repo/releases';
  String get _latestApiUrl =>
      'https://api.github.com/repos/$owner/$repo/releases/latest';

  Future<String> loadCurrentVersion() async {
    if (_versionLoader != null) {
      return _normalizeVersion(await _versionLoader());
    }
    try {
      final info = await PackageInfo.fromPlatform();
      if (info.version.trim().isNotEmpty) {
        return _normalizeVersion(info.version);
      }
    } catch (_) {
      // Fallback when platform channel is unavailable (e.g., widget tests).
    }
    return fallbackVersion;
  }

  /// Queries GitHub Releases `/latest` and compares it against current version.
  Future<AppUpdateInfo> checkForUpdate({String? currentVersionOverride}) async {
    final currentVersion = currentVersionOverride == null
        ? await loadCurrentVersion()
        : _normalizeVersion(currentVersionOverride);
    try {
      final response = await _dio.get<Map<String, dynamic>>(_latestApiUrl);
      final data = response.data;
      if (data == null) {
        throw const AppUpdateException('invalid_response');
      }
      return parseRelease(data, currentVersion: currentVersion);
    } on AppUpdateException {
      rethrow;
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (status == 404) {
        throw const AppUpdateException('no_release');
      }
      if (status == 403 || status == 429) {
        throw const AppUpdateException('rate_limited');
      }
      throw AppUpdateException('network', error.message);
    } catch (error) {
      throw AppUpdateException('invalid_response', '$error');
    }
  }

  /// Parses a GitHub Release JSON payload into [AppUpdateInfo].
  AppUpdateInfo parseRelease(
    Map<String, dynamic> data, {
    required String currentVersion,
  }) {
    if (data['draft'] == true || data['prerelease'] == true) {
      throw const AppUpdateException('no_release');
    }
    final rawTag = (data['tag_name'] as String? ?? '').trim();
    if (rawTag.isEmpty) {
      throw const AppUpdateException('invalid_response', 'missing tag_name');
    }
    final rawHtmlUrl = (data['html_url'] as String? ?? '').trim();
    final safeReleaseUrl = isSafeGitHubUrl(rawHtmlUrl)
        ? rawHtmlUrl
        : releasesPageUrl;

    final rawAssets = data['assets'];
    final assets = <AppUpdateAsset>[];
    if (rawAssets is List) {
      for (final entry in rawAssets) {
        if (entry is! Map) continue;
        final name = (entry['name'] as String? ?? '').trim();
        final url = (entry['browser_download_url'] as String? ?? '').trim();
        final size = entry['size'] is num ? (entry['size'] as num).toInt() : 0;
        if (name.isEmpty || !isSafeGitHubUrl(url)) continue;
        assets.add(
          AppUpdateAsset(name: name, downloadUrl: url, sizeBytes: size),
        );
      }
    }

    final publishedRaw = data['published_at'] as String?;
    return AppUpdateInfo(
      currentVersion: _normalizeVersion(currentVersion),
      latestVersion: _normalizeVersion(rawTag),
      tagName: rawTag,
      releaseUrl: safeReleaseUrl,
      releaseNotes: (data['body'] as String? ?? '').trim(),
      publishedAt: publishedRaw == null
          ? null
          : DateTime.tryParse(publishedRaw),
      assets: assets,
    );
  }

  Future<void> openUrl(String url) async {
    if (!isSafeGitHubUrl(url)) {
      throw const AppUpdateException('invalid_url');
    }
    final ok = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );
    if (!ok) {
      throw const AppUpdateException('open_failed');
    }
  }

  static bool isSafeGitHubUrl(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    return host == 'github.com' ||
        host == 'www.github.com' ||
        host.endsWith('.githubusercontent.com');
  }

  static String _normalizeVersion(String raw) {
    var v = raw.trim();
    if (v.startsWith('v') || v.startsWith('V')) {
      v = v.substring(1);
    }
    final plus = v.indexOf('+');
    if (plus >= 0) {
      v = v.substring(0, plus);
    }
    return v.trim();
  }

  /// Compares two semantic version strings (e.g. `1.2.0` vs `v1.1.0+3`).
  /// Returns `> 0` if [a] is newer than [b], `< 0` if older, `0` if equal.
  static int compareVersions(String a, String b) {
    final pa = _parseSemVer(_normalizeVersion(a));
    final pb = _parseSemVer(_normalizeVersion(b));
    final maxCore = pa.core.length > pb.core.length
        ? pa.core.length
        : pb.core.length;
    for (var i = 0; i < maxCore; i++) {
      final ai = i < pa.core.length ? pa.core[i] : 0;
      final bi = i < pb.core.length ? pb.core[i] : 0;
      if (ai != bi) return ai.compareTo(bi);
    }
    if (pa.pre.isEmpty && pb.pre.isEmpty) return 0;
    if (pa.pre.isEmpty) return 1; // Stable > prerelease
    if (pb.pre.isEmpty) return -1;
    final maxPre = pa.pre.length > pb.pre.length
        ? pa.pre.length
        : pb.pre.length;
    for (var i = 0; i < maxPre; i++) {
      if (i >= pa.pre.length) return -1;
      if (i >= pb.pre.length) return 1;
      final ai = int.tryParse(pa.pre[i]);
      final bi = int.tryParse(pb.pre[i]);
      if (ai != null && bi != null) {
        if (ai != bi) return ai.compareTo(bi);
      } else if (ai != null) {
        return -1;
      } else if (bi != null) {
        return 1;
      } else {
        final cmp = pa.pre[i].compareTo(pb.pre[i]);
        if (cmp != 0) return cmp;
      }
    }
    return 0;
  }

  static ({List<int> core, List<String> pre}) _parseSemVer(String normalized) {
    final dash = normalized.indexOf('-');
    final coreStr = dash >= 0 ? normalized.substring(0, dash) : normalized;
    final preStr = dash >= 0 ? normalized.substring(dash + 1) : '';
    final core = coreStr
        .split('.')
        .map((part) => int.tryParse(part.trim()) ?? 0)
        .toList();
    final pre = preStr.isEmpty
        ? const <String>[]
        : preStr.split('.').where((p) => p.isNotEmpty).toList();
    return (core: core, pre: pre);
  }
}
