import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/services/strava_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const primary = 'https://www.strava.com/api/v3/uploads';
  const backup = 'https://v3.api.strava.com/uploads';
  final requests = <http.Request>[];
  late File file;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'strava_access_token': 'access',
      'strava_scope': 'activity:write',
    });
    requests.clear();
    final temp = await Directory.systemTemp.createTemp('ss2k_strava_');
    addTearDown(() => temp.delete(recursive: true));
    file = await File('${temp.path}/ride.fit').writeAsBytes([1, 2, 3]);
  });

  Future<bool> upload() =>
      StravaService.uploadActivity(file.path, 'Ride', 'Indoor');

  Future<bool> uploadWith(MockClientHandler respond) => http.runWithClient(
    upload,
    () => MockClient((request) {
      requests.add(request);
      return respond(request);
    }),
  );

  Iterable<String> urls() => requests.map((request) => request.url.toString());

  test(
    'refreshes on the OAuth host and stops after the first accepted upload',
    () async {
      SharedPreferences.setMockInitialValues({
        'strava_access_token': 'expired',
        'strava_refresh_token': 'refresh',
        'strava_expires_at': '0',
        'strava_scope': 'activity:write',
      });
      final uploaded = await uploadWith((request) async {
        if (request.url.path == '/oauth/token') {
          return http.Response(
            '{"access_token":"renewed","refresh_token":"next","expires_at":4000000000}',
            200,
          );
        }
        return http.Response('{}', 201);
      });

      expect(uploaded, isTrue);
      expect(urls(), ['https://www.strava.com/oauth/token', primary]);
      expect(requests.last.headers['Authorization'], 'Bearer renewed');
      expect(requests.last.body, isNot(contains('renewed')));
    },
  );

  test(
    'an interrupted response body after HTTP 201 still counts as accepted',
    () async {
      final attempts = <String>[];
      final uploaded = await http.runWithClient(
        upload,
        () => MockClient.streaming((request, body) async {
          attempts.add(request.url.toString());
          await body.drain<void>();
          return http.StreamedResponse(
            Stream.error(const SocketException('Connection reset')),
            201,
          );
        }),
      );
      expect(uploaded, isTrue);
      expect(attempts, [primary]);
    },
  );

  for (final status in [
    301,
    302,
    307,
    308,
    404,
    405,
    408,
    410,
    421,
    501,
    503,
  ]) {
    test(
      'HTTP $status sends the same FIT and metadata to the backup',
      () async {
        final uploaded = await uploadWith((request) async {
          if (requests.length == 1) {
            return http.Response(
              '',
              status,
              headers: {if (status < 400) 'location': backup},
            );
          }
          return http.Response('{}', 201);
        });

        expect(uploaded, isTrue);
        expect(urls(), [primary, backup]);
        for (final request in requests) {
          expect(request.method, 'POST');
          expect(request.followRedirects, isFalse);
          expect(request.headers['Authorization'], 'Bearer access');
          expect(request.body, contains('name="data_type"\r\n\r\nfit'));
          expect(request.body, contains('name="name"\r\n\r\nRide'));
          expect(request.body, contains('name="description"\r\n\r\nIndoor'));
          expect(request.body, contains('filename="ride.fit"'));
          expect(request.body, contains(String.fromCharCodes([1, 2, 3])));
        }
      },
    );
  }

  test(
    'a connection failure before reading the FIT tries the backup',
    () async {
      final attempts = <String>[];
      final uploaded = await http.runWithClient(
        upload,
        () => MockClient.streaming((request, body) async {
          attempts.add(request.url.toString());
          if (attempts.length == 1) throw const SocketException('DNS failure');
          await body.drain<void>();
          return http.StreamedResponse(const Stream.empty(), 201);
        }),
      );

      expect(uploaded, isTrue);
      expect(attempts, [primary, backup]);
    },
  );

  test('stops when both endpoints fail', () async {
    expect(await uploadWith((_) async => http.Response('', 410)), isFalse);
    expect(urls(), [primary, backup]);
  });

  test('disconnecting before a retry prevents the second upload', () async {
    final uploaded = await uploadWith((_) async {
      await StravaService.clearTokens();
      return http.Response('', 410);
    });
    expect(uploaded, isFalse);
    expect(urls(), [primary]);
  });

  for (final status in [400, 401, 403, 409, 422, 429, 500, 502, 504]) {
    test('HTTP $status does not replay the upload', () async {
      expect(await uploadWith((_) async => http.Response('', status)), isFalse);
      expect(urls(), [primary]);
    });
  }

  test('respects Retry-After and ignores redirects to other hosts', () async {
    for (final response in [
      http.Response('', 503, headers: {'retry-after': '60'}),
      http.Response('', 307, headers: {'location': 'https://example.org/'}),
    ]) {
      requests.clear();
      expect(await uploadWith((_) async => response), isFalse);
      expect(urls(), [primary]);
    }
  });

  for (final error in [
    const SocketException('Connection reset'),
    TimeoutException('Lost response'),
    http.ClientException('Connection closed'),
  ]) {
    test(
      'no second POST after ${error.runtimeType} with the FIT sent',
      () async {
        expect(await uploadWith((_) async => throw error), isFalse);
        expect(urls(), [primary]);
      },
    );
  }
}
