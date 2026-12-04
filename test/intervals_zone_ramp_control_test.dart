import 'dart:io';
import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/services/intervals_workout_converter.dart';
import 'package:ss2kconfigapp/utils/device_data.dart';
import 'package:ss2kconfigapp/utils/workout/workout_controller.dart';
import 'support/intervals_zone_ramp_fixture.dart';

// All control calls terminate in this fake. No transport, discovery or bike.
class _RequestedTargets extends DeviceData {
  final watts = <int>[];
  @override
  void setWorkoutTargetPower(
    int value, {
    bool force = false,
    bool resetSimulationFirst = false,
  }) {
    watts.add(value);
  }

  @override
  void resetWorkoutSimulation() {}
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'imported cooldown requests descending fake trainer targets and preserves neighboring steady',
    () async {
      SharedPreferences.setMockInitialValues({
        'workout_sound_effects_enabled': false,
      });
      final directory = await Directory.systemTemp.createTemp(
        'intervals_zone_control',
      );
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (_) async => directory.path,
      );
      final data = _RequestedTargets();
      final ride = WorkoutController(
        data,
        BluetoothDevice.fromId('synthetic-zone-ramp'),
      );
      addTearDown(() async {
        ride.cleanup();
        data.dispose();
        binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
        await directory.delete(recursive: true);
      });
      await Future<void>.delayed(Duration.zero);
      await ride.updateFTP(174);
      ride.loadWorkout(
        IntervalsWorkoutConverter.convertEventToZwo(cooldownEvent())!,
      );
      expect(data.watts, isEmpty, reason: 'import and preview are passive');
      final original = ride.segments;
      final invalid = IntervalsWorkoutConverter.convertEventToZwo(
        cooldownEvent(resolved: {'start': 157}),
      );
      expect(invalid, isNull);
      expect(ride.segments, same(original));
      expect(
        data.watts,
        isEmpty,
        reason: 'invalid import never starts control',
      );

      final start = DateTime.utc(2026, 1, 1);
      await withClock(Clock.fixed(start), ride.togglePlayPause);
      expect(data.watts.last, 144);
      fakeAsync((async) {
        ride.skipToNextSegment();
        expect(data.watts.last, 157);
        ride.startProgress();
        async.elapse(const Duration(seconds: 120));
        expect(data.watts.last, closeTo(116.5, 1));
        async.elapse(const Duration(seconds: 118));
        expect(data.watts.last, closeTo(76, 2));
        async.elapse(const Duration(seconds: 2));
        expect(
          data.watts.last,
          144,
          reason: 'neighboring steady state retains its resolved target',
        );
        expect(data.watts.every((w) => w <= 157), isTrue);
        ride.progressTimer?.cancel();
      }, initialTime: start);
      await ride.stopWorkout();
    },
  );
}
