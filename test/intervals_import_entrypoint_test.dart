import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/services/intervals_service.dart';
import 'package:ss2kconfigapp/utils/device_data.dart';
import 'package:ss2kconfigapp/utils/workout/workout_controller.dart';
import 'package:ss2kconfigapp/utils/workout/workout_storage.dart';
import 'package:ss2kconfigapp/utils/workout/workout_tts_settings.dart';
import 'package:ss2kconfigapp/widgets/workout_menu.dart';

class _PassiveTargets extends DeviceData {
  final requests = <int>[];
  @override
  void setWorkoutTargetPower(
    int watts, {
    bool force = false,
    bool resetSimulationFirst = false,
  }) => requests.add(watts);
  @override
  void resetWorkoutSimulation() {}
}

const name = 'Synthetic guardrail workout';
const stale =
    '<workout_file><name>$name</name><workout><Ramp Duration="240" PowerLow="3" PowerHigh="1"/></workout></workout_file>';
Map<String, dynamic> imported(bool valid) => {
  'name': name,
  'type': 'Ride',
  'workout_doc': {
    'target': 'POWER',
    'steps': [
      {
        'duration': 60,
        'power': {'value': 80, 'units': '%ftp'},
      },
      valid
          ? {
              'duration': 60,
              'power': {'value': 70, 'units': '%ftp'},
            }
          : {
              'duration': 60,
              'until_lap_press': true,
              'power': {'value': 80, 'units': '%ftp'},
            },
    ],
  },
};

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  for (final route in ['calendar', 'library']) {
    testWidgets(
      '$route rejects before save/control, fresh re-import replaces stale same-name copy',
      (tester) async {
        final pixel = base64Encode(
          (await tester.runAsync(
            () => File('assets/intervals.png').readAsBytes(),
          ))!,
        );
        SharedPreferences.setMockInitialValues({
          'intervals_access_token': 'synthetic-token',
          'intervals_athlete_id': 'synthetic-athlete',
          'intervals_scope': 'CALENDAR:READ,LIBRARY:READ',
          'workout_sound_effects_enabled': false,
          'workout_tts_enabled': false,
          'saved_workouts': jsonEncode([
            {
              'name': WorkoutStorage.defaultWorkoutName,
              'content':
                  '<workout_file><workout><FreeRide Duration="60"/></workout></workout_file>',
            },
            {'name': name, 'content': stale, 'timestamp': 1},
          ]),
          'workout_thumbnail_profile_v3_$name': pixel,
          'workout_thumbnail_profile_v3_${WorkoutStorage.defaultWorkoutName}':
              pixel,
        });
        IntervalsService.connectionChanges.value++;
        IntervalsService.resetLibraryMemory();
        final directory = await tester.runAsync(
          () => Directory.systemTemp.createTemp('intervals_guardrail_ui'),
        );
        const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
        binding.defaultBinaryMessenger.setMockMethodCallHandler(
          pathChannel,
          // Exercise the in-memory fallback under the widget test's fake clock.
          (call) async =>
              call.method == 'getApplicationCacheDirectory' ||
                  call.method == 'getApplicationSupportDirectory'
              ? null
              : directory!.path,
        );
        binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('flutter_tts'),
          (_) async => 1,
        );
        final data = _PassiveTargets();
        final device = BluetoothDevice.fromId('synthetic-guardrail-$route');
        final ride = WorkoutController(data, device);
        late WorkoutTTSSettings tts;
        await tester.runAsync(() async {
          await ride.updateFTP(174);
          tts = await WorkoutTTSSettings.create();
        });
        ride.loadWorkout(stale);
        var selected = 0;
        var valid = false;
        var requests = 0;
        var folderRequests = 0;
        Completer<http.Response>? offline;
        await http.runWithClient(
          () async {
            await tester.pumpWidget(
              MaterialApp(
                home: Builder(
                  builder: (context) => Scaffold(
                    body: TextButton(
                      onPressed: () => WorkoutMenu(
                        workoutController: ride,
                        deviceData: data,
                        device: device,
                        ttsSettings: tts,
                        onWorkoutLoaded: (_, {name}) => selected++,
                      ).showWorkoutLibrary(context),
                      child: const Text('OPEN IMPORTER'),
                    ),
                  ),
                ),
              ),
            );
            Future<void> tap(String text) async {
              await tester.ensureVisible(find.text(text));
              await tester.tap(find.text(text));
              await tester.pumpAndSettle();
            }

            Future<void> importFromRoute() async {
              await tap('OPEN IMPORTER');
              await tap('Intervals.icu Library');
              expect(folderRequests, 1);
              if (route == 'calendar') {
                await tap("Today's Intervals.icu Workout");
              } else {
                if (valid) {
                  await tester.tap(find.byTooltip('Refresh'));
                  await tester.pumpAndSettle();
                  expect(folderRequests, 2);
                }
                await tap('Synthetic folder');
                await tap(name);
              }
              await tester.pumpAndSettle();
            }

            await importFromRoute();
            await tester.pump(const Duration(seconds: 3));
            await tester.pumpAndSettle();
            expect(requests, greaterThan(0));
            expect(find.textContaining('Until-lap steps'), findsOneWidget);
            expect(find.textContaining('then re-import'), findsOneWidget);
            expect(find.textContaining('unresolved'), findsNothing);
            expect(ride.segments.single.powerLow, 3);
            expect(ride.isPlaying, isFalse);
            expect(selected, 0);
            expect(data.requests, isEmpty);
            final before = await WorkoutStorage.getSavedWorkouts();
            expect(
              before.singleWhere((w) => w['name'] == name)['content'],
              stale,
            );

            await tap('Back to ride');
            valid = true;
            // Real PNG rendering runs outside the widget test's fake clock.
            final preview = await tester.runAsync(
              () => IntervalsService.workoutPreview(
                imported(true),
                riderId: ride.riderId!,
              ),
            );
            expect(preview, isNotNull);
            await importFromRoute();
            expect(selected, 1);
            expect(ride.segments, hasLength(2));
            expect(ride.segments.first.powerLow, .8);
            expect(
              data.requests,
              isEmpty,
              reason: 'successful imports also stay passive',
            );
            final after = await WorkoutStorage.getSavedWorkouts();
            final replacement = after.singleWhere((w) => w['name'] == name);
            expect(replacement['content'], isNot(stale));
            expect(
              await WorkoutStorage.getWorkoutThumbnail(name),
              base64Encode(preview!),
            );
            expect(after.length, before.length);
            if (route == 'library') {
              // Simulate a restart with an expired snapshot and no network
              // response. Selecting the ride must not wait for the timeout.
              binding.defaultBinaryMessenger.setMockMethodCallHandler(
                pathChannel,
                (_) async => directory!.path,
              );
              await tester.runAsync(() async {
                IntervalsService.resetLibraryMemory();
                await http.runWithClient(
                  () => IntervalsService.getWorkoutFolders(),
                  () => MockClient(
                    (_) async => http.Response(
                      jsonEncode([
                        {
                          'name': 'Saved folder',
                          'children': [imported(true)],
                        },
                      ]),
                      200,
                    ),
                  ),
                );
                final file = directory!
                    .listSync()
                    .whereType<File>()
                    .singleWhere(
                      (entry) =>
                          entry.path.endsWith('.json') &&
                          entry.path.contains('intervals-library-'),
                    );
                await file.setLastModified(
                  DateTime.now().subtract(const Duration(days: 3)),
                );
                IntervalsService.resetLibraryMemory();
                await IntervalsService.cachedWorkoutFolders(
                  riderId: ride.riderId!,
                );
                await IntervalsService.workoutPreview(
                  imported(true),
                  riderId: ride.riderId!,
                );
              });
              offline = Completer<http.Response>();
              await tap('Choose a workout');
              await tap('Intervals.icu Library');
              expect(folderRequests, 3);
              await tap('Saved folder');
              await tap(name);
              expect(selected, 2);
              expect(ride.segments, hasLength(2));
              offline!.completeError(const SocketException('Offline'));
              await tester.pumpAndSettle();
            }
            expect(tester.takeException(), isNull);
          },
          () => MockClient((request) async {
            requests++;
            if (request.url.path.endsWith('/folders')) {
              folderRequests++;
              if (offline != null) return offline!.future;
              return http.Response(
                jsonEncode([
                  {
                    'name': 'Synthetic folder',
                    'children': [imported(valid)],
                  },
                ]),
                200,
              );
            }
            return http.Response(jsonEncode([imported(valid)]), 200);
          }),
        );
        await tester.pumpWidget(const SizedBox());
        ride.cleanup();
        data.dispose();
        tts.dispose();
        binding.defaultBinaryMessenger.setMockMethodCallHandler(
          pathChannel,
          null,
        );
        binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('flutter_tts'),
          null,
        );
        await tester.runAsync(() => directory!.delete(recursive: true));
      },
    );
  }
}
