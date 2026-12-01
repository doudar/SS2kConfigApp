import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/services/rider_profiles.dart';
import 'package:ss2kconfigapp/utils/device_data.dart';
import 'package:ss2kconfigapp/utils/workout/coach_execution_result.dart';
import 'package:ss2kconfigapp/utils/workout/ride_map.dart';
import 'package:ss2kconfigapp/utils/workout/workout_controller.dart';
import 'package:ss2kconfigapp/utils/workout/workout_fit_export.dart';

String ride(String name, double intensity) =>
    '<workout_file><name>$name</name><workout>'
    '<SteadyState Duration="30" Power="$intensity"/>'
    '<SteadyState Duration="20" Power="0.45"/>'
    '<SteadyState Duration="30" Power="$intensity"/></workout></workout_file>';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  final device = BluetoothDevice.fromId('00:00:00:00:ac:11');
  final prescribed = ride('Threshold', 1);
  final alternate = ride('Easy rollers', .66);
  final today = DateTime(2026, 11, 30, 9);
  var now = today;
  late DeviceData data;
  late WorkoutController controller;
  late Directory directory;

  Future<void> open() async {
    data = DeviceData();
    controller = WorkoutController(data, device);
    await controller.switchRider();
  }

  void close() {
    controller.cleanup();
    data.dispose();
  }

  final recorded = [
    TrackPoint(
      timestamp: today,
      lat: 0,
      lon: 0,
      elevation: 0,
      heartRate: 0,
      cadence: 0,
      power: 200,
      speed: 0,
      workoutSecond: 0,
      measuredWatts: 200,
    ),
  ];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    directory = await Directory.systemTemp.createTemp('ss2k_prescription');
    messenger.setMockMethodCallHandler(
      pathChannel,
      (_) async => directory.path,
    );
    now = today;
    await withClock(Clock(() => now), open);
  });

  tearDown(() async {
    close();
    messenger.setMockMethodCallHandler(pathChannel, null);
    await directory.delete(recursive: true);
  });

  test(
    'records sensor watts at the ridden seconds and keeps skips out of elapsed FIT time',
    () async {
      await withClock(Clock(() => now), () async {
        controller.setCoachPrescription(prescribed);
        controller.applySuggestedWorkout(prescribed);
        await controller.togglePlayPause();
        now = now.add(const Duration(seconds: 1));
        data.ftmsData.watts = 200;
        data.lastMeasuredPower = (time: now, watts: 200);
        await Future<void>.delayed(const Duration(milliseconds: 150));
        controller.skipToNextSegment();
        now = now.add(const Duration(seconds: 5));
        await Future<void>.delayed(const Duration(milliseconds: 150));
        await controller.togglePlayPause();
        close();
        await open();
        final points = await controller.getExportTrackPoints();
        expect(points.map((p) => p.workoutSecond), [0, 30, 31, 32, 33, 34]);
        final records = WorkoutFitExport.records(
          points,
          const RideMapSettings(),
        );
        expect(records.map((record) => record.power), [
          200,
          null,
          null,
          null,
          null,
          null,
        ]);
        expect(
          points.last.timestamp.difference(points.first.timestamp).inSeconds,
          5,
        );
        expect(
          controller.coachExecutionFor(points)?.status,
          CoachExecutionStatus.partial,
        );
      });
    },
  );

  test(
    'resume preserves the original plan across midnight and rider switches',
    () async {
      await withClock(Clock(() => now), () async {
        final firstRider = controller.riderId!;
        controller.setCoachPrescription(prescribed);
        controller.loadWorkout(alternate);
        await controller.togglePlayPause();
        controller.skipToNextSegment();
        await controller.stopWorkout();
        await Future<void>.delayed(Duration.zero);
        now = now.add(const Duration(days: 1));
        close();
        await open();
        controller.setCoachPrescription(alternate);
        expect(
          controller.coachExecutionFor(recorded)?.status,
          CoachExecutionStatus.substituted,
        );
        expect(
          controller.coachExecutionFor(recorded)?.prescribedName,
          'Threshold',
        );
        await RiderProfiles.create('Other rider', 1);
        await controller.switchRider();
        expect(controller.coachExecutionFor(recorded), isNull);
        await RiderProfiles.select(firstRider);
        await controller.switchRider();
        expect(
          controller.coachExecutionFor(recorded)?.riddenName,
          'Easy rollers',
        );
      });
    },
  );

  test(
    'yesterday’s unstarted plan and an unprescribed pick receive no execution grade',
    () async {
      await withClock(Clock(() => now), () async {
        controller.setCoachPrescription(prescribed);
        controller.loadWorkout(alternate);
        now = now.add(const Duration(days: 1));
        await controller.togglePlayPause();
        expect(controller.coachExecutionFor(recorded), isNull);
        await controller.stopWorkout();
        await controller.clearInProgressFile();
        controller.resetWorkout();
        controller.setCoachPrescription(null);
        await controller.togglePlayPause();
        expect(controller.coachExecutionFor(recorded), isNull);
        await controller.stopWorkout();
      });
    },
  );
}
