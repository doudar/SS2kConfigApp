import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ss2kconfigapp/utils/app_release_service.dart';

void main() {
  group('app version comparison', () {
    test('detects newer semantic and build versions', () {
      expect(isAppVersionNewer('1.4.0+1', '1.3.9+99'), isTrue);
      expect(isAppVersionNewer('1.3.2+67', '1.3.2+66'), isTrue);
    });

    test('does not treat a release retry suffix as a new app build', () {
      expect(isAppVersionNewer('1.3.2+66-1', '1.3.2+66'), isFalse);
    });

    test('rejects equal, older, and malformed versions', () {
      expect(isAppVersionNewer('1.3.2+66', '1.3.2+66'), isFalse);
      expect(isAppVersionNewer('1.3.1+99', '1.3.2+1'), isFalse);
      expect(isAppVersionNewer('latest', '1.3.2+66'), isFalse);
    });
  });

  group('app release parsing', () {
    test('skips prereleases and locates the exact Android APK', () {
      final parsed = parseLatestAppRelease('''
        [
          {
            "tag_name": "1.4.0+68-beta",
            "html_url": "https://example.com/beta",
            "draft": false,
            "prerelease": true,
            "assets": []
          },
          {
            "tag_name": "1.3.3+67",
            "html_url": "https://example.com/release",
            "draft": false,
            "prerelease": false,
            "assets": [
              {
                "name": "ss2kconfigapp-1.3.3+67.apk",
                "browser_download_url": "https://example.com/app.apk"
              }
            ]
          }
        ]
      ''');

      expect(parsed?.version, '1.3.3+67');
      expect(parsed?.androidApkUrl, 'https://example.com/app.apk');
    });
  });

  group('APK update eligibility', () {
    test('Play bundles stay disabled even with no installer name', () {
      for (final installer in ['com.android.vending', null, '']) {
        expect(
          supportsApkUpdates(
            platform: TargetPlatform.android,
            installerStore: installer,
            standaloneApk: false,
          ),
          isFalse,
        );
      }
    });

    test('Play installer wins even for an APK-enabled build', () {
      expect(
        supportsApkUpdates(
          platform: TargetPlatform.android,
          installerStore: 'com.android.vending',
          standaloneApk: true,
        ),
        isFalse,
      );
    });

    test('standalone APK works with a system installer or no installer', () {
      for (final installer in ['com.google.android.packageinstaller', null]) {
        expect(
          supportsApkUpdates(
            platform: TargetPlatform.android,
            installerStore: installer,
            standaloneApk: true,
          ),
          isTrue,
        );
      }
    });

    test('other platforms never offer APK updates', () {
      for (final platform in TargetPlatform.values) {
        if (platform == TargetPlatform.android) continue;
        expect(
          supportsApkUpdates(
            platform: platform,
            installerStore: null,
            standaloneApk: true,
          ),
          isFalse,
        );
      }
    });
  });
}
