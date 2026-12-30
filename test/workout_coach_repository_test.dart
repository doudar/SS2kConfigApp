import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:fit_tool/fit_tool.dart' show RecordMessage;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/services/intervals_service.dart';
import 'package:ss2kconfigapp/services/rider_profiles.dart';
import 'package:ss2kconfigapp/utils/workout/coach_power_profile.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach_repository.dart';

import 'support/intervals_login.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    IntervalsService.resetLibraryMemory();
    temp = await Directory.systemTemp.createTemp('ss2k_coach_test_');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      pathChannel,
      (_) async => temp.path,
    );
    WorkoutCoachRepository.invalidateLocal();
  });
  tearDown(() async {
    WorkoutCoachRepository.createClient = http.Client.new;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(pathChannel, null);
    await temp.delete(recursive: true);
  });

  test(
    'an empty profile opens Balanced and an existing legacy goal survives',
    () async {
      final fresh = await WorkoutCoachRepository.load(200);
      expect(fresh.configuration.preset, CoachPreset.balanced);
      expect(fresh.configuration.editorMode, CoachEditorMode.basic);
      await WorkoutCoachRepository.saveGoal(CoachGoal.consistent);
      final migrated = await WorkoutCoachRepository.load(200);
      expect(migrated.configuration.preset, CoachPreset.maintain);
    },
  );

  test(
    'page data loads offline, remote calls are cached and scoped to the account',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('intervals_access_token', 'test-token');
      await prefs.setString('intervals_athlete_id', 'athlete-one');
      await prefs.setString(
        'intervals_scope',
        'ACTIVITY:WRITE,WELLNESS:READ,LIBRARY:READ',
      );
      var requests = 0;
      var folderRequests = 0;
      WorkoutCoachRepository.createClient = () => MockClient((request) async {
        requests++;
        if (request.url.path.endsWith('power-curves.json')) {
          expect(request.method, 'GET');
          expect(request.url.queryParameters['type'], 'Ride');
          expect(request.url.queryParameters['curves'], '90d');
          return http.Response(
            jsonEncode({
              'list': [
                {
                  'secs': [5, 10, 60, 300, 1200],
                  'watts': [790, 680, 420, 310, 250],
                  'powerModels': [
                    {'type': 'MS_2P', 'criticalPower': 242, 'wPrime': 18500},
                  ],
                },
              ],
            }),
            200,
          );
        }
        if (request.url.path.endsWith('wellness')) {
          return http.Response(
            jsonEncode([
              {
                'id': DateTime.now().toIso8601String().substring(0, 10),
                'ctl': 46,
                'atl': 56,
                'sleepSecs': 28800,
              },
            ]),
            200,
          );
        }
        if (request.url.path.endsWith('activities')) {
          expect(
            request.url.queryParameters.keys,
            containsAll(['oldest', 'newest']),
          );
          return http.Response(
            jsonEncode([
              {
                'id': 'ride',
                'type': 'Ride',
                'start_date_local': DateTime.now()
                    .subtract(const Duration(days: 2))
                    .toIso8601String(),
                'moving_time': 3600,
                'icu_training_load': 50,
              },
            ]),
            200,
          );
        }
        folderRequests++;
        expect(request.url.path, endsWith('/folders'));
        return http.Response(
          jsonEncode([
            {
              'children': [
                {
                  'name': 'Remote endurance',
                  'type': 'Ride',
                  'workout_doc': {
                    'steps': [
                      {
                        'duration': 1800,
                        'power': {'value': 70, 'units': '%ftp'},
                      },
                    ],
                  },
                },
              ],
            },
          ]),
          200,
        );
      });
      final local = await WorkoutCoachRepository.load(200);
      expect(requests, 0);
      expect(
        local.candidates.any((c) => c.choice.source == 'BUILT-IN'),
        isTrue,
      );
      final remote = await http.runWithClient(
        () => WorkoutCoachRepository.load(200, refreshRemote: true),
        WorkoutCoachRepository.createClient,
      );
      expect(requests, 3);
      expect(folderRequests, 0);
      expect(remote.powerProfile!.criticalPower, 242);
      expect(remote.powerProfile!.wPrimeJoules, 18500);
      expect(remote.powerProfile!.bestWatts, {
        5: 790,
        60: 420,
        300: 310,
        1200: 250,
      });
      expect(
        (await WorkoutCoachRepository.load(200)).powerProfile!.criticalPower,
        242,
      );
      expect(remote.wellness!.single.form, -10);
      expect(remote.history.single.tss, 50);
      expect(
        remote.candidates.any((c) => c.choice.source == 'INTERVALS.ICU'),
        isFalse,
      );
      await http.runWithClient(
        () => IntervalsService.getWorkoutFolders(),
        WorkoutCoachRepository.createClient,
      );
      expect(folderRequests, 1);
      final afterBrowsing = await WorkoutCoachRepository.load(
        200,
        refreshRemote: true,
      );
      expect(
        afterBrowsing.candidates.any((c) => c.choice.source == 'INTERVALS.ICU'),
        isTrue,
      );
      expect(requests, 4);
      // Even with an expired library, activity and wellness sync independently.
      final library = temp.listSync().whereType<File>().singleWhere(
        (f) => f.path.contains('intervals-library-'),
      );
      await library.setLastModified(
        DateTime.now().subtract(const Duration(hours: 2)),
      );
      IntervalsService.resetLibraryMemory();
      await WorkoutCoachRepository.invalidateRemoteAttempt();
      final synced = await http.runWithClient(
        () => WorkoutCoachRepository.load(200, refreshRemote: true),
        WorkoutCoachRepository.createClient,
      );
      expect(
        synced.candidates.any((c) => c.choice.source == 'INTERVALS.ICU'),
        isTrue,
      );
      expect(folderRequests, 1);
      expect(requests, 6);
      await WorkoutCoachRepository.saveGoal(CoachGoal.performance);
      expect(
        (await WorkoutCoachRepository.load(200)).goal,
        CoachGoal.performance,
      );
      await connectIntervals(
        accessToken: 'second-token',
        athleteId: 'athlete-two',
      );
      expect((await WorkoutCoachRepository.load(200)).powerProfile, isNull);
      expect((await WorkoutCoachRepository.load(200)).history, isEmpty);
      expect((await WorkoutCoachRepository.load(200)).wellness, isEmpty);
      await IntervalsService.clearTokens();
      final disconnected = await WorkoutCoachRepository.load(
        200,
        refreshRemote: true,
      );
      expect(disconnected.history, isEmpty);
      expect(disconnected.wellness, isNull);
      expect(
        disconnected.candidates.any((c) => c.choice.source == 'INTERVALS.ICU'),
        isFalse,
      );
      expect(requests, 6);
    },
  );

  test(
    'old account permissions fall back to local rides without repeated requests',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('intervals_access_token', 'test-token');
      await prefs.setString('intervals_athlete_id', 'legacy-athlete');
      await prefs.setString('intervals_scope', 'WELLNESS:READ');
      var requests = 0;
      WorkoutCoachRepository.createClient = () => MockClient((request) async {
        requests++;
        expect(request.url.path, isNot(endsWith('power-curves.json')));
        return http.Response(
          request.url.path.endsWith('activities') ? '{}' : '[]',
          request.url.path.endsWith('activities') ? 403 : 200,
        );
      });
      final data = await WorkoutCoachRepository.load(200, refreshRemote: true);
      expect(data.needsReconnect, isTrue);
      expect(await IntervalsService.isAuthenticated(), isTrue);
      expect(await IntervalsService.needsReconnect(), isFalse);
      expect(data.incomplete, isTrue);
      expect(data.candidates, isNotEmpty);
      await WorkoutCoachRepository.load(200, refreshRemote: true);
      expect(requests, 2);
    },
  );

  test(
    'power snapshots keep only observed durations and the requested model',
    () {
      final now = DateTime.now();
      final profile = CoachPowerProfile.fromResponse({
        'list': [
          {
            'secs': [3, 5, 59, 300],
            'values': [700, 650, 390, 0],
            'powerModels': [
              {'type': 'FFT_CURVES', 'criticalPower': 299},
            ],
          },
        ],
      }, now)!;
      expect(profile.bestWatts, {5: 650});
      expect(profile.criticalPower, isNull);
      expect(CoachPowerProfile.fromResponse({'list': []}, now), isNull);
      expect(
        () => CoachPowerProfile.fromResponse({
          'list': [
            {
              'secs': [60, 300],
              'watts': [490],
            },
          ],
        }, now),
        throwsFormatException,
      );
    },
  );

  test(
    'offline profile keeps its sync date, expires, and clears on denied access',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('intervals_access_token', 'test-token');
      await prefs.setString('intervals_athlete_id', 'profile-athlete');
      await prefs.setString('intervals_scope', 'ACTIVITY:READ');
      const key = 'workout_coach_remote_profile-athlete';
      final saved = DateTime.now().subtract(const Duration(days: 3));
      Future<void> seed(DateTime date) => prefs.setString(
        key,
        jsonEncode({
          'powerProfile': {
            'cp': 251,
            'bestWatts': {'60': 411},
          },
          'powerProfileAt': date.toIso8601String(),
        }),
      );
      await seed(saved);
      var responseCode = 503;
      WorkoutCoachRepository.createClient = () => MockClient(
        (request) async => request.url.path.endsWith('power-curves.json')
            ? http.Response('{}', responseCode)
            : http.Response('[]', 200),
      );
      final offline = await WorkoutCoachRepository.load(
        200,
        refreshRemote: true,
      );
      expect(offline.powerProfile!.syncedAt, saved);
      expect(offline.powerProfile!.bestWatts, {60: 411});
      await seed(DateTime.now().subtract(const Duration(days: 31)));
      expect((await WorkoutCoachRepository.load(200)).powerProfile, isNull);
      await seed(saved);
      responseCode = 403;
      expect(
        (await WorkoutCoachRepository.load(
          200,
          refreshRemote: true,
        )).powerProfile,
        isNull,
      );
      expect(
        jsonDecode(prefs.getString(key)!),
        isNot(contains('powerProfile')),
      );
    },
  );

  test(
    'a fallback GPX retains the partial result and leaves sparse ride load unknown',
    () async {
      final now = DateTime(2026, 11, 30, 10);
      final folder = Directory('${temp.path}/workouts')..createSync();
      final gpx = File('${folder.path}/ride.gpx')..writeAsStringSync('<gpx/>');
      final start = now
          .subtract(const Duration(days: 1))
          .millisecondsSinceEpoch;
      final records = List.generate(
        61,
        (i) => RecordMessage()
          ..timestamp = start + i * 1000
          ..power = i < 10 ? 200 : null,
      );
      await cacheFallbackGpxRide(gpx, records, 200);
      File('${gpx.path}.execution.json').writeAsStringSync(
        jsonEncode(
          const CoachExecutionResult(
            status: CoachExecutionStatus.partial,
            completedIntervals: 1,
            plannedIntervals: 2,
          ).toJson(),
        ),
      );
      final ride = readCoachHistory({
        'directory': temp.path,
        'ftp': 200.0,
        'now': now.millisecondsSinceEpoch,
      }).single;
      expect(ride.seconds, 60);
      expect(ride.tss, isNull);
      expect(ride.execution?.completedIntervals, 1);
    },
  );

  test(
    'real FIT history is decoded once, excludes in-progress rides, and uses sidecars',
    () async {
      final folder = Directory('${temp.path}/workouts')..createSync();
      final file = await File(
        'test/workout_2026-09-04T16-50-06.455642.fit',
      ).copy('${folder.path}/workout_2026-09-04T16-50-06.455642.fit');
      await File(
        '${folder.path}/workout_in_progress_pending.jsonl',
      ).writeAsString('{}');
      final args = {
        'directory': temp.path,
        'ftp': 200.0,
        'now': DateTime(2026, 9, 5).millisecondsSinceEpoch,
      };
      final watch = Stopwatch()..start();
      final first = readCoachHistory(args);
      watch.stop();
      expect(first, hasLength(1));
      expect(first.single.tss, greaterThan(0));
      expect(File('${file.path}.coach.json').existsSync(), isTrue);
      final cached = readCoachHistory(args);
      expect(cached.single.tss, first.single.tss);
      expect(cached.single.hasQualityEfforts, first.single.hasQualityEfforts);
      final executionFile = File('${file.path}.execution.json');
      expect(cached.single.execution, isNull);
      executionFile.writeAsStringSync('{');
      expect(readCoachHistory(args).single.execution, isNull);
      executionFile.writeAsStringSync(
        jsonEncode(
          const CoachExecutionResult(
            status: CoachExecutionStatus.partial,
            plannedIntervals: 4,
            completedIntervals: 3,
          ).toJson(),
        ),
      );
      final sidecar = File('${file.path}.coach.json');
      final summary = jsonDecode(sidecar.readAsStringSync()) as Map;
      expect(summary['power180'], greaterThan(0));
      // Reassess an export without a recorded FTP against the current FTP.
      summary['ftp'] = null;
      summary['power180'] = 225;
      summary['power600'] = 160;
      sidecar.writeAsStringSync(jsonEncode(summary));
      final intervals = readCoachHistory(args).single;
      expect(intervals.hasQualityEfforts, isTrue);
      expect(
        readCoachHistory({...args, 'ftp': 250.0}).single.hasQualityEfforts,
        isFalse,
      );
      // The cloud summary supplies load while the local FIT supplies intensity.
      final cloud = CoachRide(
        id: 'remote',
        start: intervals.start,
        seconds: intervals.seconds,
        tss: 42,
        remote: true,
      );
      final merged = WorkoutCoach.mergeRides([intervals, cloud]).single;
      expect(merged.tss, 42);
      expect(merged.execution?.completedIntervals, 3);
      expect(merged.hasQualityEfforts, isTrue);
      expect(
        readCoachHistory({
          ...args,
          'now': DateTime(2027).millisecondsSinceEpoch,
        }),
        isEmpty,
      );
      // ignore: avoid_print
      print('Cold single-FIT history decode: ${watch.elapsedMilliseconds} ms');
    },
  );

  test(
    'wellness permission failure preserves rides, and stale recovery is ignored',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('intervals_access_token', 'test-token');
      await prefs.setString('intervals_athlete_id', 'recovery-athlete');
      final old = DateTime.now().subtract(const Duration(hours: 1));
      await prefs.setString(
        'workout_coach_remote_recovery-athlete',
        jsonEncode({
          'wellnessAt': old.toIso8601String(),
          'wellness': [
            {
              'id': DateTime.now().toIso8601String().substring(0, 10),
              'ctl': 46,
              'atl': 100,
              'fatigue': 4,
            },
          ],
        }),
      );
      expect((await WorkoutCoachRepository.load(200)).wellness, isEmpty);
      WorkoutCoachRepository.createClient = () => MockClient(
        (request) async => http.Response(
          '[]',
          request.url.path.endsWith('wellness') ? 403 : 200,
        ),
      );
      final result = await WorkoutCoachRepository.load(
        200,
        refreshRemote: true,
      );
      expect(result.needsReconnect, isTrue);
      expect(result.incomplete, isFalse);
      expect(result.wellness, isEmpty);
      expect(result.candidates, isNotEmpty);
      final cache = jsonDecode(
        prefs.getString('workout_coach_remote_recovery-athlete')!,
      );
      expect(cache.containsKey('wellness'), isFalse);
    },
  );

  group('Disconnecting Intervals.icu', () {
    const other = 'other-rider';
    final copied = jsonEncode({
      'historyAt': DateTime.now().toIso8601String(),
      'history': [
        {'id': 'intervals:1', 'start': '2026-01-01T10:00:00', 'seconds': 3600},
      ],
      'wellnessAt': DateTime.now().toIso8601String(),
      'wellness': [
        {'id': '2026-01-01', 'ctl': 46, 'atl': 50, 'fatigue': 4},
      ],
    });
    String keyFor(String rider, String name) =>
        RiderProfiles.keyFor(rider, name);
    Map<String, Object> connection(String rider) => {
      keyFor(rider, 'intervals_access_token'): 'token-$rider',
      keyFor(rider, 'intervals_athlete_id'): 'athlete',
      keyFor(rider, 'workout_coach_remote_athlete'): copied,
      keyFor(rider, 'workout_coach_remote_earlier-athlete'): copied,
      keyFor(rider, 'coach_calendar_week_athlete'): '{}',
      keyFor(rider, 'workout_coach_goal'): 'ftp',
      keyFor(rider, 'saved_workouts'): '[]',
    };

    for (final (rider, kept) in [
      (RiderProfiles.primary, other),
      (other, RiderProfiles.primary),
    ]) {
      test('clears only the copied data of $rider', () async {
        SharedPreferences.setMockInitialValues({
          ...connection(rider),
          ...connection(kept),
        });
        final ride = File('${temp.path}/workouts/recorded.fit');
        await ride.create(recursive: true);
        await IntervalsService.clearTokens(riderId: rider);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getKeys(), {
          keyFor(rider, 'workout_coach_goal'),
          keyFor(rider, 'saved_workouts'),
          ...connection(kept).keys,
        });
        expect(ride.existsSync(), isTrue);
      });
    }

    test(
      'revoked coach access keeps local rides and the other rider connected',
      () async {
        SharedPreferences.setMockInitialValues({
          ...connection(RiderProfiles.primary),
          ...connection(other),
        });
        final ride = File('${temp.path}/workouts/recorded.gpx');
        await ride.create(recursive: true);
        await ride.writeAsString('<gpx/>');
        final start = DateTime.now().subtract(const Duration(days: 1));
        await cacheFallbackGpxRide(ride, [
          RecordMessage()..timestamp = start.millisecondsSinceEpoch,
          RecordMessage()..timestamp = start.millisecondsSinceEpoch + 60000,
        ], 200);
        final requests = <String>[];
        WorkoutCoachRepository.createClient = () => MockClient((request) async {
          requests.add(request.headers['Authorization']!);
          return http.Response('', 401);
        });
        final before = IntervalsService.connectionChanges.value;
        final revoked = await WorkoutCoachRepository.load(
          200,
          refreshRemote: true,
        );
        expect(IntervalsService.connectionChanges.value, before + 1);
        expect(revoked.account, 'local');
        expect(revoked.needsReconnect, isTrue);
        expect(revoked.history.single.remote, isFalse);
        expect(await ride.readAsString(), '<gpx/>');
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.containsKey('workout_coach_remote_athlete'), isFalse);
        expect(prefs.containsKey('coach_calendar_week_athlete'), isFalse);
        expect(
          prefs.getString(keyFor(other, 'workout_coach_remote_athlete')),
          copied,
        );
        expect(await IntervalsService.isAuthenticated(riderId: other), isTrue);
        expect(await IntervalsService.needsReconnect(riderId: other), isFalse);
        expect(requests, isNotEmpty);
        expect(requests, everyElement('Bearer token-primary'));
        requests.clear();
        final next = await WorkoutCoachRepository.load(
          200,
          refreshRemote: true,
        );
        expect(next.needsReconnect, isTrue);
        expect(requests, isEmpty);
      },
    );

    test('a sync in flight cannot restore the copied data', () async {
      SharedPreferences.setMockInitialValues(connection(RiderProfiles.primary));
      final requested = Completer<void>();
      final respond = Completer<void>();
      WorkoutCoachRepository.createClient = () => MockClient((_) async {
        if (!requested.isCompleted) requested.complete();
        await respond.future;
        return http.Response('[]', 200);
      });
      final sync = WorkoutCoachRepository.load(200, refreshRemote: true);
      await requested.future;
      await IntervalsService.clearTokens();
      respond.complete();
      await sync;
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), {'workout_coach_goal', 'saved_workouts'});
    });

    test('data left by an earlier disconnect is removed on load', () async {
      SharedPreferences.setMockInitialValues({
        'workout_coach_remote_athlete': copied,
        'coach_calendar_week_athlete': '{}',
        'workout_coach_goal': 'ftp',
      });
      await WorkoutCoachRepository.load(200);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), {'workout_coach_goal'});
    });
  });
}
