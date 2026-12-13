import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/services/intervals_service.dart';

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
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('intervals_athlete_id', 'new-athlete');
    response = library('Other account');
    expect((await browse()).single['name'], 'Other account');
    expect(requests, 3);
  });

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
