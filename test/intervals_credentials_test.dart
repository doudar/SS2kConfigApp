import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/services/intervals_credentials.dart';
import 'package:ss2kconfigapp/services/intervals_service.dart';
import 'package:ss2kconfigapp/services/rider_profiles.dart';

import 'support/intervals_login.dart';

class _LockedStorage extends UnmodifiableMapView<String, String> {
  _LockedStorage(super.map);

  @override
  String? operator [](Object? key) => throw StateError('Locked');
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory temp;
  late Map<String, String> secure;
  const legacy = {
    'intervals_access_token': 'first-access',
    'intervals_refresh_token': 'first-refresh',
    'intervals_athlete_id': 'alex',
    'intervals_scope': 'CALENDAR:READ,ACTIVITY:WRITE',
    'intervals_token_type': 'Bearer',
    'intervals_expires_at': '2050000000',
  };

  setUp(() async {
    secure = {};
    FlutterSecureStorage.setMockInitialValues(secure);
    SharedPreferences.setMockInitialValues(legacy);
    IntervalsService.resetLibraryMemory();
    temp = await Directory.systemTemp.createTemp('intervals_credentials_');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      pathChannel,
      (_) async => temp.path,
    );
  });

  tearDown(() async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(pathChannel, null);
    await temp.delete(recursive: true);
  });

  test('startup migrates both riders, even during a concurrent read', () async {
    final sam = (await RiderProfiles.create('Sam', 1)).active.id;
    final second = await RiderPreferences.open();
    await second.setString('intervals_access_token', 'second-access');
    await second.setString('intervals_athlete_id', 'sam');
    await second.setString('intervals_refresh_token', 'second-refresh');
    await second.setString('strava_access_token', 'strava');
    final migration = IntervalsCredentials.migrateHousehold();
    expect(await IntervalsService.isAuthenticated(), isTrue);
    await migration;
    expect(secure, hasLength(2));
    for (final key in legacy.keys) {
      expect(second.prefs.get(key), isNull);
      expect(second.get(key), isNull);
    }
    expect(second.getString('strava_access_token'), 'strava');
    expect(
      (await IntervalsService.getStoredTokens())['accessToken'],
      'second-access',
    );
    final first = await IntervalsService.getStoredTokens(
      riderId: RiderProfiles.primary,
    );
    expect(first, {
      'accessToken': 'first-access',
      'refreshToken': 'first-refresh',
      'athleteId': 'alex',
      'scope': 'CALENDAR:READ,ACTIVITY:WRITE',
      'tokenType': 'Bearer',
      'expiresAt': '2050000000',
    });
    // Simulate a restart between committing the grant and removing old keys.
    await second.setString('intervals_access_token', 'obsolete');
    await IntervalsCredentials.migrateHousehold();
    expect(second.getString('intervals_access_token'), isNull);
    expect(
      (await IntervalsService.getStoredTokens())['accessToken'],
      'second-access',
    );
    await IntervalsService.clearTokens(riderId: sam);
    expect(await IntervalsService.needsReconnect(), isFalse);
    expect(jsonDecode(secure.values.single), first);
    // A new install must not inherit the old primary rider's keychain item.
    SharedPreferences.setMockInitialValues({});
    expect(await IntervalsService.isAuthenticated(), isFalse);
  });

  test(
    'failed migration stays offline and retries without losing the grant',
    () async {
      FlutterSecureStorage.setMockInitialValues(_LockedStorage(secure));
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('workout_coach_remote_alex', '{}');
      await IntervalsCredentials.migrateHousehold();
      expect(await IntervalsService.canUpload(), isFalse);
      expect(await IntervalsService.isAuthenticated(), isFalse);
      for (final entry in legacy.entries) {
        expect(prefs.get(entry.key), entry.value);
      }
      expect(prefs.get('workout_coach_remote_alex'), '{}');
      FlutterSecureStorage.setMockInitialValues(secure);
      expect(await IntervalsService.canUpload(), isTrue);
      expect(prefs.get('intervals_access_token'), isNull);
      expect(prefs.get('intervals_refresh_token'), isNull);
    },
  );

  test(
    'a rejected upload retires only its rider and preserves the FIT',
    () async {
      await IntervalsCredentials.migrateHousehold();
      final sam = (await RiderProfiles.create('Sam', 1)).active.id;
      await connectIntervals(
        accessToken: 'sam-access',
        refreshToken: 'sam-refresh',
        athleteId: 'sam',
      );
      final owner = await RiderPreferences.open();
      final ride = File(
        '${(await RiderProfiles.documents()).path}/workouts/ride.fit',
      );
      await ride.create(recursive: true);
      await ride.writeAsBytes([1, 2, 3, 4]);
      await owner.setString('saved_workouts', 'local');
      await owner.setString('coach_calendar_week_sam', '{}');
      final prefs = owner.prefs;
      expect(
        prefs.getKeys().map(prefs.get).join(),
        isNot(contains('sam-access')),
      );
      expect(
        prefs.getKeys().map(prefs.get).join(),
        isNot(contains('sam-refresh')),
      );
      final requests = <http.Request>[];
      await http.runWithClient(
        () async {
          Future<bool> upload() => IntervalsService.uploadWorkout(
            ride.path,
            'Ride',
            '',
            riderId: sam,
          );
          expect(await upload(), isFalse);
          expect(await upload(), isFalse);
          expect(await IntervalsService.getTodaysWorkout(), isNull);
          expect(await IntervalsService.getWorkoutFolders(), isEmpty);
          await IntervalsService.checkConnection();
        },
        () => MockClient((request) async {
          requests.add(request);
          return http.Response('', 401);
        }),
      );
      expect(requests.single.headers['Authorization'], 'Bearer sam-access');
      expect(await ride.readAsBytes(), [1, 2, 3, 4]);
      expect(owner.getString('saved_workouts'), 'local');
      expect(owner.getString('coach_calendar_week_sam'), isNull);
      expect(await IntervalsService.canUpload(), isFalse);
      expect(await IntervalsService.needsReconnect(), isTrue);
      expect(
        await IntervalsService.canUpload(riderId: RiderProfiles.primary),
        isTrue,
      );
      expect(
        await IntervalsService.needsReconnect(riderId: RiderProfiles.primary),
        isFalse,
      );
      expect(jsonDecode(secure.values.single)['accessToken'], 'first-access');
      await connectIntervals(accessToken: 'new-access', athleteId: 'sam');
      expect(await IntervalsService.needsReconnect(), isFalse);
      expect(await IntervalsService.canUpload(), isTrue);
      expect(
        (await IntervalsService.getStoredTokens())['refreshToken'],
        isNull,
      );
    },
  );

  test(
    'failed secure OAuth write never saves a new grant to preferences',
    () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues(_LockedStorage(secure));
      final state = await RiderProfiles.beginAuthorization(
        'intervals',
        RiderProfiles.primary,
      );
      final success = await http.runWithClient(
        () => IntervalsService.handleAuthCallback('code', state: state),
        () => MockClient(
          (_) async => http.Response(
            '{"access_token":"test-access","refresh_token":"test-refresh","athlete_id":"alex"}',
            200,
          ),
        ),
      );
      expect(success, isFalse);
      expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
      expect(await IntervalsService.isAuthenticated(), isFalse);
    },
  );

  test('a late rejection cannot unlink a replacement grant', () async {
    final started = Completer<void>();
    final reply = Completer<http.Response>();
    final pending = http.runWithClient(
      () => IntervalsService.getTodaysWorkout(),
      () => MockClient((request) {
        started.complete();
        return reply.future;
      }),
    );
    await started.future;
    await connectIntervals(accessToken: 'replacement', athleteId: 'alex');
    final before = IntervalsService.connectionChanges.value;
    reply.complete(http.Response('', 401));
    expect(await pending, isNull);
    expect(IntervalsService.connectionChanges.value, before);
    expect(
      (await IntervalsService.getStoredTokens())['accessToken'],
      'replacement',
    );
  });

  test(
    'revocation stops a delayed calendar fallback even while locked',
    () async {
      var calls = 0;
      await http.runWithClient(
        () => IntervalsService.getTodaysWorkout(),
        () => MockClient((request) async {
          calls++;
          FlutterSecureStorage.setMockInitialValues(_LockedStorage(secure));
          await IntervalsService.handleAuthorizationResponse(
            http.Response('', 401),
            riderId: RiderProfiles.primary,
            accessToken: 'first-access',
          );
          FlutterSecureStorage.setMockInitialValues(secure);
          return http.Response('[]', 200);
        }),
      );
      expect(calls, 1);
      expect(await IntervalsService.needsReconnect(), isTrue);
      expect(await IntervalsService.isAuthenticated(), isFalse);
      await IntervalsCredentials.migrateHousehold();
      expect(secure, isEmpty);
      expect(await IntervalsService.needsReconnect(), isTrue);
    },
  );

  test(
    'scope denial and temporary failures keep credentials and do not prompt',
    () async {
      for (final code in [403, 429, 503]) {
        await http.runWithClient(
          IntervalsService.checkConnection,
          () => MockClient(
            (_) async => http.Response('{"error":"insufficient_scope"}', code),
          ),
        );
        expect(await IntervalsService.isAuthenticated(), isTrue);
        expect(await IntervalsService.needsReconnect(), isFalse);
      }
    },
  );

  for (final (endpoint, call, response) in [
    (
      'workout file',
      () => IntervalsService.downloadEventWorkout(eventId: 1),
      http.Response('', 401),
    ),
    (
      'calendar CSV',
      () => IntervalsService.getCalendarWorkoutEvents(),
      http.Response('{"error":"invalid_token"}', 403),
    ),
    (
      'library',
      () => IntervalsService.getWorkoutFolders(),
      http.Response(
        '',
        403,
        headers: {'www-authenticate': 'Bearer error="invalid_token"'},
      ),
    ),
  ]) {
    test(
      '$endpoint reports revoked credentials through the same path',
      () async {
        await http.runWithClient(call, () => MockClient((_) async => response));
        expect(await IntervalsService.needsReconnect(), isTrue);
        expect(secure, isEmpty);
      },
    );
  }
}
