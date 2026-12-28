import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/services/strava_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Strava refreshes on the OAuth host before uploading a FIT file',
    () async {
      SharedPreferences.setMockInitialValues({
        'strava_access_token': 'expired',
        'strava_refresh_token': 'refresh',
        'strava_expires_at': '0',
        'strava_scope': 'activity:write',
      });
      final temp = await Directory.systemTemp.createTemp('ss2k_strava_');
      addTearDown(() => temp.delete(recursive: true));
      final file = await File('${temp.path}/ride.fit').writeAsBytes([1, 2, 3]);
      final requests = <http.Request>[];
      final uploaded = await http.runWithClient(
        () => StravaService.uploadActivity(file.path, 'Ride', 'Indoor'),
        () => MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/oauth/token') {
            return http.Response(
              '{"access_token":"renewed","refresh_token":"next","expires_at":4000000000}',
              200,
            );
          }
          return http.Response('{}', 201);
        }),
      );

      expect(uploaded, isTrue);
      expect(requests.map((request) => request.url.toString()), [
        'https://www.strava.com/oauth/token',
        if (const bool.fromEnvironment('STRAVA_USE_DEDICATED_API_HOST'))
          'https://v3.api.strava.com/uploads'
        else
          'https://www.strava.com/api/v3/uploads',
      ]);
      final upload = requests.last;
      expect(upload.method, 'POST');
      expect(upload.headers['Authorization'], 'Bearer renewed');
      expect(upload.body, isNot(contains('renewed')));
      expect(upload.body, contains('filename="ride.fit"'));
    },
  );
}
