import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/services/rider_profiles.dart';
import 'package:ss2kconfigapp/utils/device_data.dart';
import 'package:ss2kconfigapp/utils/workout/workout_controller.dart';
import 'package:ss2kconfigapp/utils/workout/workout_storage.dart';

String _ride(String name) =>
    '<workout_file><name>$name</name><workout><SteadyState Duration="1800" Power="0.7"/></workout></workout_file>';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late WorkoutController controller;
  late DeviceData data;
  final device = BluetoothDevice.fromId('00:00:00:00:83:15');
  final today = DateTime(2026, 11, 30, 9);

  Future<void> open() async {
    data = DeviceData();
    controller = WorkoutController(data, device);
    await controller.switchRider();
  }

  void close() {
    controller.cleanup();
    data.dispose();
  }

  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => close());

  test(
    'current rider and date own explicit selections including Free Ride',
    () async {
      await withClock(Clock.fixed(today), () async {
        await open();
        final owner = controller.riderId!;
        expect(controller.applySuggestedWorkout(_ride('Coach')), isTrue);
        expect(controller.applySuggestedWorkout(_ride('Coach')), isFalse);
        expect(controller.applySuggestedWorkout(_ride('Calendar')), isTrue);
        expect(controller.applySuggestedWorkout(null), isTrue);
        expect(controller.isUnlimitedFreeRide, isTrue);
        expect(controller.applySuggestedWorkout(null), isFalse);
        controller.loadWorkout(
          '<workout_file><name>Free Ride</name><workout><FreeRide Duration="0"/></workout></workout_file>',
        );
        expect(
          controller.applySuggestedWorkout(_ride('Late calendar')),
          isFalse,
        );
        controller.loadWorkout(_ride('My intervals'));
        expect(
          controller.applySuggestedWorkout(_ride('Late calendar')),
          isFalse,
        );
        final other = (await RiderProfiles.create('Second rider', 1)).active.id;
        await controller.switchRider();
        expect(controller.hasManualWorkoutSelection, isFalse);
        expect(controller.applySuggestedWorkout(_ride('Other rider')), isTrue);
        await RiderProfiles.select(owner);
        await controller.switchRider();
        expect(controller.hasManualWorkoutSelection, isTrue);
        expect(controller.workoutName, 'My intervals');
        expect(controller.applySuggestedWorkout(null), isFalse);
        await RiderProfiles.select(other);
        await controller.switchRider();
        expect(controller.segments, isEmpty);
        await RiderProfiles.select(owner);
        await controller.switchRider();
      });
      close();
      await withClock(
        Clock.fixed(today.add(const Duration(days: 1))),
        () async {
          await open();
          expect(controller.segments, isEmpty);
          expect(controller.applySuggestedWorkout(_ride('New day')), isTrue);
        },
      );
    },
  );

  test(
    'upgrades keep today’s legacy library choice and replace the bundled starter',
    () async {
      for (final name in ['My saved ride', WorkoutStorage.defaultWorkoutName]) {
        SharedPreferences.setMockInitialValues({
          'workout_content': _ride(name),
          'workout_state': jsonEncode({
            'timestamp': today.millisecondsSinceEpoch,
            'progressPosition': 0.0,
          }),
        });
        await withClock(Clock.fixed(today), () async {
          await open();
          final manual = name != WorkoutStorage.defaultWorkoutName;
          expect(controller.hasManualWorkoutSelection, manual);
          expect(controller.applySuggestedWorkout(_ride('Today')), !manual);
          expect(controller.workoutName, manual ? name : 'Today');
          await Future<void>.delayed(Duration.zero);
        });
        if (name != WorkoutStorage.defaultWorkoutName) close();
      }
    },
  );

  test(
    'a paused session or a zero-progress ride journal protects the current ride',
    () async {
      final temp = await Directory.systemTemp.createTemp('selection_journal_');
      addTearDown(() => temp.delete(recursive: true));
      final journal = await File('${temp.path}/ride.jsonl').create();
      await WorkoutStorage.saveWorkoutState(
        workoutContent: _ride('Resumable ride'),
        progressPosition: 0,
        workoutProgressTime: 0,
        skippedTime: 0,
        isPlaying: false,
      );
      await WorkoutStorage.saveInProgressFilePath(journal.path);
      await open();
      expect(controller.workoutName, 'Resumable ride');
      expect(controller.applySuggestedWorkout(_ride('Calendar')), isFalse);
      await controller.clearInProgressFile();
      controller.progressPosition = 0.25;
      expect(controller.applySuggestedWorkout(null), isFalse);
      controller.progressPosition = 0;
      controller.isPlaying = true;
      expect(controller.applySuggestedWorkout(_ride('Coach')), isFalse);
    },
  );
}
