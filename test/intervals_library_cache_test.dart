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
import 'package:ss2kconfigapp/utils/workout/gpx_to_fit.dart';
import 'support/intervals_login.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;
  late int requests;
  late http.Response response;

  http.Response library(String name) => http.Response.bytes(
    utf8.encode(
      jsonEncode([
        {
          'name': name,
          'children': [
            {
              'workout_doc': {'steps': []},
            },
          ],
        },
      ]),
    ),
    200,
  );

  Future<List<Map<String, dynamic>>> browse({
    bool force = false,
    String? rider,
  }) => http.runWithClient(
    () =>
        IntervalsService.getWorkoutFolders(riderId: rider, forceRefresh: force),
    () => MockClient((request) async {
      requests++;
      return response;
    }),
  );

  File snapshot() => directory.listSync().whereType<File>().single;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      'intervals_access_token': 'token',
      'intervals_athlete_id': 'athlete',
      'rider_second_intervals_access_token': 'token',
      'rider_second_intervals_athlete_id': 'athlete',
    });
    directory = await Directory.systemTemp.createTemp('intervals_library_');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => directory.path,
    );
    IntervalsService.resetLibraryMemory();
    requests = 0;
    response = library('Vélo');
  });

  tearDown(() async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    await directory.delete(recursive: true);
  });

  test(
    'one download survives reopening and restarting until the next browse after an hour',
    () async {
      final original = await browse();
      expect(original.single['name'], 'Vélo');
      expect(await browse(), original);
      final file = snapshot();
      await file.setLastModified(
        DateTime.now().subtract(const Duration(minutes: 59)),
      );
      IntervalsService.resetLibraryMemory();
      response = library('Updated');
      expect(await browse(), original);
      expect(requests, 1);
      await file.setLastModified(
        DateTime.now().subtract(const Duration(minutes: 61)),
      );
      IntervalsService.resetLibraryMemory();
      expect((await browse()).single['name'], 'Updated');
      expect(requests, 2);
    },
  );

  test('simultaneous opens share one large library response', () async {
    final children = List.generate(
      1000,
      (i) => {
        'name': 'Ride $i',
        'workout_doc': {
          'steps': [
            {'duration': 1200},
          ],
        },
      },
    );
    response = http.Response(
      jsonEncode([
        {'children': children},
      ]),
      200,
    );
    final results = await Future.wait([browse(), browse()]);
    expect(requests, 1);
    for (final folders in results) {
      expect(folders.single['children'], children);
    }
  });

  test(
    'identical response renews only the check time across restarts',
    () async {
      await browse();
      final file = snapshot();
      await file.setLastModified(
        DateTime.now().subtract(const Duration(days: 1)),
      );
      IntervalsService.resetLibraryMemory();
      final restored = await IntervalsService.cachedWorkoutFolders(
        riderId: 'primary',
      );
      expect(await browse(), same(restored));
      expect(requests, 2);
      IntervalsService.resetLibraryMemory();
      expect(await browse(), restored);
      expect(requests, 2);
    },
  );

  test(
    'offline previews survive restart and only changed graphs are replaced',
    () async {
      Map<String, dynamic> workout(int power) => {
        'name': 'Same name',
        'workout_doc': {
          'steps': [
            for (final value in [60, power])
              {
                'duration': 60,
                'power': {'value': value, 'units': '%ftp'},
              },
          ],
        },
      };
      http.Response tree(int power) => http.Response(
        jsonEncode([
          {
            'name': 'Parent',
            'children': [
              {
                'name': 'Child',
                'children': [workout(80), workout(power)],
              },
            ],
          },
        ]),
        200,
      );
      Future<Uint8List?> preview(Map<String, dynamic> workout) =>
          IntervalsService.workoutPreview(workout, riderId: 'primary');
      List<File> previews() => directory
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.png'))
          .toList();

      response = tree(120);
      await browse();
      expect(previews(), isEmpty);
      IntervalsService.resetLibraryMemory();
      final saved = await IntervalsService.cachedWorkoutFolders(
        riderId: 'primary',
      );
      final children = saved.single['children'].single['children'] as List;
      final first = await preview(children.first);
      final second = await preview(children.last);
      expect(first, isNotNull);
      expect(second, isNotNull);
      expect(first, isNot(equals(second)));
      expect(previews(), hasLength(2));
      expect(requests, 1);
      final files = previews();
      for (final file in files) {
        await file.setLastModified(DateTime(2020));
      }
      IntervalsService.resetLibraryMemory();
      await browse(force: true);
      expect(await preview({...workout(80), 'name': 'Renamed'}), first);
      expect(await preview(workout(120)), second);
      for (final file in files) {
        expect((await file.lastModified()).year, 2020);
      }
      response = tree(95);
      await browse(force: true);
      expect(previews(), hasLength(1));
      expect(await preview(workout(80)), first);
      expect((await previews().single.lastModified()).year, 2020);
      final damaged = previews().single;
      await damaged.writeAsBytes(first!.take(24).toList());
      IntervalsService.resetLibraryMemory();
      expect(await preview(workout(80)), first);
      expect(await damaged.readAsBytes(), first);
      expect(await preview(workout(95)), isNot(equals(second)));
      expect(previews(), hasLength(2));
      await IntervalsService.clearTokens();
      expect(directory.listSync(), isEmpty);
    },
  );

  test(
    'manual refresh replaces the tree even when the new library is empty',
    () async {
      await browse();
      response = http.Response('[]', 200);
      expect(await browse(force: true), isEmpty);
      IntervalsService.resetLibraryMemory();
      expect(await browse(), isEmpty);
      expect(requests, 2);
    },
  );

  test(
    'a failed refresh preserves the expired snapshot without renewing it',
    () async {
      final original = await browse();
      await snapshot().setLastModified(
        DateTime.now().subtract(const Duration(hours: 2)),
      );
      IntervalsService.resetLibraryMemory();
      response = http.Response('', 503);
      expect(await browse(), original);
      response = http.Response('invalid', 200);
      expect(await browse(), original);
      IntervalsService.resetLibraryMemory();
      response = library('New');
      expect((await browse()).single['name'], 'New');
      expect(requests, 4);
    },
  );

  test(
    'denied access clears the snapshot and a broken file is replaced',
    () async {
      await browse();
      await snapshot().writeAsString('invalid');
      IntervalsService.resetLibraryMemory();
      response = library('Restored');
      expect((await browse()).single['name'], 'Restored');
      response = http.Response('', 403);
      expect(await browse(force: true), isEmpty);
      expect(directory.listSync(), isEmpty);
      expect(requests, 3);
    },
  );

  test('folders stay isolated by rider and athlete across restarts', () async {
    final first = await browse();
    response = library('Second rider');
    expect((await browse(rider: 'second')).single['name'], 'Second rider');
    IntervalsService.resetLibraryMemory();
    expect(await browse(), first);
    await connectIntervals(accessToken: 'new-token', athleteId: 'new-athlete');
    response = library('Other account');
    expect((await browse()).single['name'], 'Other account');
    expect(requests, 3);
  });

  test(
    'revocation removes only the rejected rider’s offline library',
    () async {
      final first = await browse();
      response = library('Second rider');
      await browse(rider: 'second');
      expect(directory.listSync(), hasLength(2));
      IntervalsService.resetLibraryMemory();
      response = http.Response('', 401);
      expect(await browse(rider: 'second', force: true), isEmpty);
      expect(await IntervalsService.needsReconnect(riderId: 'second'), isTrue);
      expect(directory.listSync(), hasLength(1));
      IntervalsService.resetLibraryMemory();
      expect(await browse(rider: 'second'), isEmpty);
      expect(await browse(), first);
      expect(await IntervalsService.needsReconnect(), isFalse);
      expect(requests, 3);
    },
  );

  test(
    'a saved FIT can be retried after an offline upload without changing the ride',
    () async {
      final ride = File('${directory.path}/offline.fit');
      final bytes = GpxToFitConverter.buildActivity([
        for (var second = 0; second < 60; second++)
          RecordMessage()
            ..timestamp =
                DateTime.utc(2026).millisecondsSinceEpoch + second * 1000
            ..distance = second * 5.0
            ..power = 175
            ..cadence = 80,
      ]).toBytes();
      await ride.writeAsBytes(bytes);
      final uploads = <http.Request>[];
      Future<bool> upload() => http.runWithClient(
        () => IntervalsService.uploadWorkout(
          ride.path,
          'Saved ride',
          'Indoor ride',
          riderId: 'primary',
        ),
        () => MockClient((request) async {
          uploads.add(request);
          if (uploads.length == 1) throw const SocketException('Offline');
          return http.Response('{}', 201);
        }),
      );
      expect(await upload(), isFalse);
      expect(await ride.readAsBytes(), bytes);
      expect(await upload(), isTrue);
      expect(uploads, hasLength(2));
      expect(uploads.last.url.path, '/api/v1/athlete/athlete/activities');
      expect(uploads.last.headers['Authorization'], 'Bearer token');
      expect(
        latin1.decode(uploads.last.bodyBytes),
        contains(latin1.decode(bytes)),
      );
      expect(await ride.readAsBytes(), bytes);
      await connectIntervals(
        accessToken: 'new-token',
        athleteId: 'athlete',
        scope: 'LIBRARY:READ',
      );
      expect(await IntervalsService.canUpload(riderId: 'primary'), isFalse);
      expect(await upload(), isFalse);
      expect(uploads, hasLength(2));
    },
  );

  test(
    'concurrent requests share a download and logout discards a late response',
    () async {
      await browse();
      final started = Completer<void>();
      final reply = Completer<http.Response>();
      final pending = http.runWithClient(
        () => Future.wait([
          IntervalsService.getWorkoutFolders(forceRefresh: true),
          IntervalsService.getWorkoutFolders(forceRefresh: true),
        ]),
        () => MockClient((request) async {
          requests++;
          if (!started.isCompleted) started.complete();
          return reply.future;
        }),
      );
      await started.future;
      await IntervalsService.clearTokens();
      reply.complete(library('Late'));
      expect(await pending, everyElement(isEmpty));
      expect(requests, 2);
      expect(directory.listSync(), isEmpty);
      expect(await browse(), isEmpty);
      expect(requests, 2);
    },
  );
}
