import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

class AppRelease {
  const AppRelease(this.version, this.downloadUrl, this.sha256Digest);

  final String version;
  final Uri downloadUrl;
  final String? sha256Digest;
}

class AppReleaseService {
  static const _repository = 'doudar/SS2kConfigApp';
  static final releasesUri = Uri.https(
    'api.github.com',
    '/repos/$_repository/releases/latest',
  );

  static Future<AppRelease?> check(String installedTag, String suffix) async {
    if (installedTag.isEmpty || suffix.isEmpty) return null;
    final response = await http
        .get(releasesUri)
        .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) return null;
    final release = jsonDecode(response.body);
    if (release is! Map ||
        release['draft'] == true ||
        release['prerelease'] == true) {
      return null;
    }

    final tag = release['tag_name'];
    final assets = release['assets'];
    if (tag is! String ||
        !isAppVersionNewer(tag, installedTag) ||
        assets is! List) {
      return null;
    }
    final name = 'ss2kconfigapp-$tag$suffix';
    for (final asset in assets.whereType<Map>()) {
      if (asset['name'] != name) continue;
      final url = Uri.tryParse(asset['browser_download_url']?.toString() ?? '');
      final expected = '/$_repository/releases/download/$tag/$name';
      if (url == null ||
          url.scheme != 'https' ||
          url.host != 'github.com' ||
          '/${url.pathSegments.join('/')}' != expected) {
        return null;
      }
      final digest = RegExp(
        r'^sha256:([0-9a-f]{64})$',
      ).firstMatch(asset['digest']?.toString() ?? '')?.group(1);
      if (suffix == '.apk' && digest == null) return null;
      return AppRelease(tag, url, digest);
    }
    return null;
  }

  /// Stage the verified APK in the cache directory shared with Android's installer.
  static Future<void> downloadApk(
    AppRelease release, {
    Directory? cacheDirectory,
  }) async {
    final cache = cacheDirectory ?? await getTemporaryDirectory();
    final directory = await Directory('${cache.path}/app-updates').create();
    final file = File('${directory.path}/update.apk');
    if (await file.exists() &&
        (await sha256.bind(file.openRead()).first).toString() ==
            release.sha256Digest) {
      return;
    }
    final staging = await directory.createTemp('download-');
    final client = http.Client();
    try {
      final response = await client
          .send(http.Request('GET', release.downloadUrl))
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw HttpException(
          'APK download returned HTTP ${response.statusCode}',
        );
      }
      final partial = File('${staging.path}/update.apk');
      await response.stream
          .timeout(const Duration(seconds: 30))
          .pipe(partial.openWrite());
      final digest = await sha256.bind(partial.openRead()).first;
      if (digest.toString() != release.sha256Digest) {
        throw const FormatException(
          'APK checksum did not match the GitHub release.',
        );
      }
      await partial.rename(file.path);
    } finally {
      client.close();
      await staging.delete(recursive: true);
    }
  }
}

// Android versionCode comes from the CI run number. Compare GitHub tags on
// both sides, including the numeric suffix for rebuilds of the same version.
bool isAppVersionNewer(String available, String installed) {
  final pattern = RegExp(r'^(\d+)\.(\d+)\.(\d+)\+(\d+)(?:-(\d+))?$');
  final candidate = pattern.firstMatch(available);
  final current = pattern.firstMatch(installed);
  if (candidate == null || current == null) return false;
  for (var index = 1; index <= candidate.groupCount; index++) {
    final a = int.parse(candidate.group(index) ?? '0');
    final b = int.parse(current.group(index) ?? '0');
    if (a != b) return a > b;
  }
  return false;
}
