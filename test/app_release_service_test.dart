import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/utils/app_release_service.dart';
import 'package:ss2kconfigapp/widgets/app_update_banner.dart';

const tag = '2.1.5+114-2';
const previous = '2.1.5+114-1';
const apk = 'ss2kconfigapp-$tag.apk';
const download =
    'https://github.com/doudar/SS2kConfigApp/releases/download/2.1.5%2B114-2/ss2kconfigapp-2.1.5%2B114-2.apk';
final digest = sha256.convert([1, 2, 3]).toString();

Map<String, Object> releaseJson() => {
  'tag_name': tag,
  'assets': [
    {'name': apk, 'browser_download_url': download, 'digest': 'sha256:$digest'},
  ],
};

Future<T> withRelease<T>(Map release, Future<T> Function() action) =>
    http.runWithClient(
      action,
      () => MockClient((request) async {
        expect(request.url, AppReleaseService.releasesUri);
        return http.Response(jsonEncode(release), 200);
      }),
    );

void main() {
  test('compares GitHub versions, builds, and rebuild numbers numerically', () {
    expect(isAppVersionNewer('1.4.0+1', '1.3.9+99'), isTrue);
    expect(isAppVersionNewer('1.3.2+67', '1.3.2+66'), isTrue);
    expect(isAppVersionNewer('2.1.5+114-10', tag), isTrue);
    expect(isAppVersionNewer(tag, tag), isFalse);
    expect(isAppVersionNewer(previous, tag), isFalse);
    expect(isAppVersionNewer('latest', tag), isFalse);
  });

  test('store and local builds skip the release request', () async {
    await http.runWithClient(() async {
      expect(await AppReleaseService.check('', ''), isNull);
    }, () => throw StateError('Unexpected HTTP client'));
  });

  test(
    'requires a newer stable release and the matching verified APK',
    () async {
      final parsed = await withRelease(
        releaseJson(),
        () => AppReleaseService.check(previous, '.apk'),
      );
      expect(parsed?.downloadUrl.toString(), download);
      expect(parsed?.sha256Digest, digest);
      for (final release in [
        {...releaseJson(), 'draft': true},
        {...releaseJson(), 'prerelease': true},
        {...releaseJson(), 'tag_name': previous},
        {...releaseJson(), 'assets': []},
        {
          ...releaseJson(),
          'assets': [
            {'name': apk, 'browser_download_url': download},
          ],
        },
      ]) {
        expect(
          await withRelease(
            release,
            () => AppReleaseService.check(previous, '.apk'),
          ),
          isNull,
        );
      }
    },
  );

  test('only a verified download replaces the cached installer', () async {
    final cache = await Directory.systemTemp.createTemp('ss2k-update-');
    addTearDown(() => cache.delete(recursive: true));
    final release = AppRelease(tag, Uri.parse(download), digest);
    Future<void> downloadBytes(List<int> bytes) => http.runWithClient(
      () => AppReleaseService.downloadApk(release, cacheDirectory: cache),
      () => MockClient((_) async => http.Response.bytes(bytes, 200)),
    );
    await expectLater(downloadBytes([0]), throwsFormatException);
    final file = File('${cache.path}/app-updates/update.apk');
    expect(await file.exists(), isFalse);
    await downloadBytes([1, 2, 3]);
    expect(await file.readAsBytes(), [1, 2, 3]);
    await http.runWithClient(
      () => AppReleaseService.downloadApk(release, cacheDirectory: cache),
      () => throw StateError('Verified APK should be reused'),
    );
  });

  test('desktop builds select the matching installer or archive', () async {
    const suffixes = ['-amd64.deb', '-arm64.deb', '-windows.exe', '.zip'];
    final assets = [
      for (final suffix in suffixes)
        {
          'name': 'ss2kconfigapp-$tag$suffix',
          'browser_download_url': download.replaceFirst('.apk', suffix),
        },
    ];
    for (final suffix in suffixes) {
      final update = await withRelease({
        'tag_name': tag,
        'assets': assets,
      }, () => AppReleaseService.check(previous, suffix));
      expect(
        update?.downloadUrl.toString(),
        download.replaceFirst('.apk', suffix),
      );
    }
  });

  testWidgets(
    'scan banner offers installation and remembers a skipped release',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await withRelease(releaseJson(), () async {
        const screen = MaterialApp(
          home: Scaffold(
            body: AppUpdateBanner(installedTag: previous, assetSuffix: '.apk'),
          ),
        );
        await tester.pumpWidget(screen);
        await tester.pumpAndSettle();
        expect(find.text('Install update'), findsOneWidget);
        await tester.tap(find.text('Skip this version'));
        await tester.pumpAndSettle();
        expect(find.text('Install update'), findsNothing);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(screen);
        await tester.pumpAndSettle();
        expect(find.text('Install update'), findsNothing);
      });
    },
  );
}
