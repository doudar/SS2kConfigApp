import 'dart:io';
import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/services/rider_profiles.dart';
import 'package:ss2kconfigapp/utils/device_data.dart';
import 'package:ss2kconfigapp/utils/workout/adaptive_erg_store.dart';
import 'package:ss2kconfigapp/utils/workout/workout_controller.dart';

class _FakeTrainer extends DeviceData {
  final commands = <String>[];
  @override
  void setWorkoutTargetPower(
    int watts, {
    bool force = false,
    bool resetSimulationFirst = false,
  }) {
    commands.add('target:$watts:$force:$resetSimulationFirst');
    super.setWorkoutTargetPower(
      watts,
      force: force,
      resetSimulationFirst: resetSimulationFirst,
    );
  }

  @override
  void resetWorkoutSimulation() {
    commands.add('reset');
    super.resetWorkoutSimulation();
  }

  @override
  void endWorkoutControl() {
    commands.add('release');
    super.endWorkoutControl();
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const path = MethodChannel('plugins.flutter.io/path_provider');
  test(
    'live opt-out and opt-in command traces match the original workout exactly',
    () async {
      final temp = await Directory.systemTemp.createTemp('adaptive_trace');
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        path,
        (call) async => temp.path,
      );
      addTearDown(() async {
        binding.defaultBinaryMessenger.setMockMethodCallHandler(path, null);
        await temp.delete(recursive: true);
      });
      Future<List<String>> trace(bool? enabled, int id) async {
        SharedPreferences.setMockInitialValues({
          'workout_sound_effects_enabled': false,
        });
        if (enabled != null) {
          await AdaptiveErgStore(
            await RiderPreferences.open(),
          ).setEnabled(enabled);
        }
        final trainer = _FakeTrainer();
        final controller = WorkoutController(
          trainer,
          BluetoothDevice.fromId('fixture-$id'),
        );
        await Future<void>.delayed(Duration.zero);
        await controller.updateFTP(174);
        controller.loadWorkout('''<workout_file><workout>
        <SteadyState Duration="2" Power="1.0"/>
        <SteadyState Duration="2" Power="0.5"/>
        <Cooldown Duration="240" PowerLow="1" PowerHigh="3"/>
      </workout></workout_file>''');
        final original = List.of(controller.segments);
        trainer.commands.clear();
        await withClock(
          Clock.fixed(DateTime.utc(2026, 12, 4)),
          controller.togglePlayPause,
        );
        fakeAsync((async) {
          controller.startProgress();
          async.elapse(const Duration(seconds: 2));
          controller.skipToNextSegment();
          controller.progressTimer?.cancel();
        }, initialTime: DateTime.utc(2026, 12, 4));
        await controller.togglePlayPause();
        await controller.togglePlayPause();
        await controller.stopWorkout();
        expect(controller.ftpValue, 174);
        expect(controller.segments, orderedEquals(original));
        final result = List<String>.of(trainer.commands);
        controller.cleanup();
        trainer.dispose();
        return result;
      }

      final original = await trace(null, 1);
      expect(original, contains('target:174:true:true'));
      expect(original, contains('target:87:false:false'));
      // The existing importer/controller issue is intentionally unchanged; the
      // prototype never treats this unverified descending target as strain.
      expect(original, contains('target:522:false:false'));
      expect(await trace(false, 2), original);
      expect(await trace(true, 3), original);
    },
  );
}
