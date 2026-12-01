import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/services/intervals_service.dart';
import 'package:ss2kconfigapp/services/rider_profiles.dart';
import 'package:ss2kconfigapp/services/strava_service.dart';
import 'package:ss2kconfigapp/utils/device_data.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach_repository.dart';
import 'package:ss2kconfigapp/utils/workout/workout_controller.dart';
import 'package:ss2kconfigapp/utils/workout/workout_storage.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'strava_access_token': 'first-strava',
      'intervals_access_token': 'first-intervals',
      'intervals_athlete_id': 'first-account',
      'workout_ftp_value': 237.0,
      'workout_coach_goal': 'performance',
      'workout_account_suggestions_dismissed': true,
    });
    temp = await Directory.systemTemp.createTemp('ss2k_riders_');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => temp.path,
    );
    WorkoutCoachRepository.invalidateLocal();
  });

  tearDown(() async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    await temp.delete(recursive: true);
  });

  test('same bike reloads the chosen rider’s FTP and workout', () async {
    final device = DeviceData();
    final controller = WorkoutController(
      device,
      BluetoothDevice.fromId('00:00:00:00:21:77'),
    );
    addTearDown(() {
      controller.cleanup();
      device.dispose();
    });
    String ride(String name) =>
        '<workout_file><name>$name</name><workout><SteadyState Duration="600" Power="0.7"/></workout></workout_file>';
    await controller.switchRider();
    final first = controller.riderId!;
    expect(controller.ftpValue, 237);
    controller.loadWorkout(ride('Morning ride'));
    controller.loadWorkout(ride('Hill intervals'));
    final second = (await RiderProfiles.create('Sam', 1)).active;
    await controller.switchRider();
    expect(controller.segments, isEmpty);
    expect(controller.workoutName, isNull);
    expect(controller.ftpValue, 200);
    await controller.updateFTP(290);
    controller.loadWorkout(ride('Tempo'));
    await RiderProfiles.select(first);
    await controller.switchRider();
    expect(controller.workoutName, 'Hill intervals');
    expect(controller.ftpValue, 237);
    await RiderProfiles.select(second.id);
    await controller.switchRider();
    expect(controller.workoutName, 'Tempo');
    expect(controller.ftpValue, 290);
  });

  test(
    'simultaneous Strava refreshes use the originating rider and grant',
    () async {
      final first = await RiderProfiles.activeId();
      final prefs = await RiderPreferences.open();
      await prefs.setString('strava_expires_at', '1');
      await prefs.setString('strava_refresh_token', 'old-refresh');
      await prefs.setString('strava_scope', 'read');
      await prefs.setString('intervals_scope', 'CALENDAR:READ');
      expect(await IntervalsService.canUpload(), isFalse);

      final requestStarted = Completer<void>();
      final response = Completer<http.Response>();
      var requests = 0;
      await http.runWithClient(
        () async {
          final requestsDone = Future.wait([
            StravaService.isAuthenticated(riderId: first),
            StravaService.canUpload(riderId: first),
          ]);
          await requestStarted.future;
          await RiderProfiles.create('Sam', 1);
          response.complete(
            http.Response(
              '{"access_token":"new-access","refresh_token":"new-refresh","expires_at":4000000000}',
              200,
            ),
          );
          expect(await requestsDone, [true, false]);
        },
        () => MockClient((_) {
          requests++;
          if (!requestStarted.isCompleted) requestStarted.complete();
          return response.future;
        }),
      );
      expect(requests, 1);
      expect((await StravaService.getStoredTokens())['accessToken'], isNull);
      expect(
        (await StravaService.getStoredTokens(riderId: first))['refreshToken'],
        'new-refresh',
      );
    },
  );

  test(
    'upgrade keeps existing files, credentials and goal on the first rider',
    () async {
      final original = await RiderProfiles.load();
      expect(original.needsSetup, isTrue);
      final first = original.active.id;
      final folder = Directory(
        '${(await RiderProfiles.documents()).path}/workouts',
      );
      await folder.create(recursive: true);
      final ride = await File('${folder.path}/workout.fit').writeAsBytes([0]);
      await File('${ride.path}.coach.json').writeAsString(
        jsonEncode({
          'version': 2,
          'modified': (await ride.stat()).modified.millisecondsSinceEpoch,
          'start': DateTime.now()
              .subtract(const Duration(days: 1))
              .toIso8601String(),
          'seconds': 3600,
          'tss': 55,
        }),
      );
      final named = await RiderProfiles.update(first, ' Mara ', 2);
      expect(named.active.name, 'Mara');
      expect(named.needsSetup, isFalse);
      final previous = await WorkoutCoachRepository.load(237);
      expect(previous.history.single.tss, 55);
      expect(
        previous.configuration.principle,
        CoachPrinciple.progressiveOverload,
      );

      final second = (await RiderProfiles.create('Sam', 1)).active;
      expect(second.id, isNot(first));
      expect((await IntervalsService.getStoredTokens())['accessToken'], isNull);
      expect((await StravaService.getStoredTokens())['accessToken'], isNull);
      expect(await WorkoutStorage.loadFTP(), 200);
      expect(
        (await RiderPreferences.open()).getBool(
          'workout_account_suggestions_dismissed',
        ),
        isNull,
      );
      final next = await WorkoutCoachRepository.load(237);
      expect(next.history, isEmpty);
      expect(next.account, 'local');
      expect(next.configuration.principle, CoachPrinciple.consistency);
      await WorkoutCoachRepository.saveConfiguration(
        const CoachConfiguration(
          methodology: CoachMethodology.polarized,
          preferredDailyMinutes: 65,
          maxSessionMinutes: 40,
          weekdayMinutes: {DateTime.sunday: 80},
        ),
      );
      await WorkoutStorage.saveFTP(285);

      await RiderProfiles.select(first);
      expect(await WorkoutStorage.loadFTP(), 237);
      expect(
        (await StravaService.getStoredTokens())['accessToken'],
        'first-strava',
      );
      expect(
        (await IntervalsService.getStoredTokens())['athleteId'],
        'first-account',
      );
      expect(
        (await WorkoutCoachRepository.load(237)).configuration.methodology,
        CoachMethodology.pyramidal,
      );
      expect(
        (await WorkoutCoachRepository.load(
          237,
        )).configuration.maxSessionMinutes,
        isNull,
      );
      expect((await WorkoutCoachRepository.load(237)).history.single.tss, 55);
      await RiderProfiles.select(second.id);
      expect(
        (await WorkoutCoachRepository.load(285)).configuration.methodology,
        CoachMethodology.polarized,
      );
      final restored = (await WorkoutCoachRepository.load(285)).configuration;
      expect(restored.maxSessionMinutes, 40);
      expect(restored.preferredDailyMinutes, 65);
      expect(restored.weekdayMinutes, {DateTime.sunday: 80});
      expect((await RiderProfiles.load()).active.id, second.id);
      expect(await WorkoutStorage.loadFTP(), 285);
    },
  );

  test(
    'delayed and replayed callbacks cannot connect the wrong rider',
    () async {
      final first = await RiderProfiles.activeId();
      final stale = await RiderProfiles.beginAuthorization('strava', first);
      final second = (await RiderProfiles.create('Sam', 1)).active.id;
      expect(
        await StravaService.handleAuthCallback('code', state: stale),
        isFalse,
      );
      expect(await IntervalsService.handleAuthCallback('code'), isFalse);

      final state = await RiderProfiles.beginAuthorization('intervals', second);
      final sent = Completer<void>();
      final response = Completer<http.Response>();
      await http.runWithClient(
        () async {
          final saving = IntervalsService.handleAuthCallback(
            'code',
            state: state,
          );
          await sent.future;
          await RiderProfiles.select(first);
          response.complete(
            http.Response(
              '{"access_token":"second-token","athlete_id":"second-account"}',
              200,
            ),
          );
          expect(await saving, isTrue);
        },
        () => MockClient((_) {
          sent.complete();
          return response.future;
        }),
      );
      expect(
        (await IntervalsService.getStoredTokens())['athleteId'],
        'first-account',
      );
      await RiderProfiles.select(second);
      expect(
        (await IntervalsService.getStoredTokens())['athleteId'],
        'second-account',
      );
      expect(
        await IntervalsService.handleAuthCallback('code', state: state),
        isFalse,
      );
    },
  );
}
