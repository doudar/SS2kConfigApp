// ignore_for_file: invalid_use_of_visible_for_testing_member, invalid_use_of_protected_member
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_blue_plus_platform_interface/flutter_blue_plus_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/screens/workout_screen.dart';
import 'package:ss2kconfigapp/utils/device_data.dart';
import 'package:ss2kconfigapp/utils/workout/workout_controller.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

final class _BlePlatform extends FlutterBluePlusPlatform {}

class _WorkoutOnlyData extends DeviceData {
  @override
  bool get workoutOnly => true;
}

final class _IosWakelock extends WakelockPlusPlatformInterface {
  bool idleTimerDisabled = false;
  bool locked = false;
  int checks = 0;
  int toggles = 0;
  Completer<bool>? pending;

  @override
  Future<void> toggle({required bool enable}) async {
    toggles++;
    // The iOS plugin guards writes to UIApplication until explicitly unlocked.
    if (!enable) locked = false;
    if (!locked) idleTimerDisabled = enable;
    locked = enable;
  }

  @override
  Future<bool> get enabled async {
    checks++;
    return pending?.future ?? idleTimerDisabled;
  }
}

void main() {
  testWidgets(
    'iOS restores a lost workout-only wake lock during a ride',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      FlutterBluePlusPlatform.instance = _BlePlatform();
      final wake = _IosWakelock();
      final previous = wakelockPlusPlatformInstance;
      wakelockPlusPlatformInstance = wake;
      SharedPreferences.setMockInitialValues({
        'workout_tts_enabled': false,
        'workout_sound_effects_enabled': false,
      });
      const tts = MethodChannel('flutter_tts');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        tts,
        (call) async =>
            call.method == 'getVoices' || call.method == 'getEngines'
            ? <Object>[]
            : 1,
      );
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1;
      final device = BluetoothDevice.fromId('workout-only');
      final data = _WorkoutOnlyData()..setupDemoData();
      DeviceDataManager.updateDataForDevice(device, data);
      final controller = WorkoutController(data, device);
      addTearDown(() {
        controller.cleanup();
        DeviceDataManager.clearDataForDevice(device);
        data.dispose();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        messenger.setMockMethodCallHandler(tts, null);
        wakelockPlusPlatformInstance = previous;
      });
      await controller.switchRider();
      controller.loadWorkout(
        '<workout_file><name>Coach</name><workout><SteadyState Duration="600" Power="0.7"/></workout></workout_file>',
      );
      await tester.pumpWidget(MaterialApp(home: WorkoutScreen(device: device)));
      await tester.pump();
      expect(wake.idleTimerDisabled, isTrue);

      Future<void> setPlaying(bool playing) async {
        controller.isPlaying = playing;
        controller.notifyListeners();
        await tester.pump();
      }

      wake.idleTimerDisabled = false;
      await setPlaying(true);
      expect(wake.idleTimerDisabled, isTrue, reason: 'ride started');
      final toggles = wake.toggles;
      await tester.pump(const Duration(seconds: 15));
      expect(wake.toggles, toggles, reason: 'healthy lock stays in place');
      wake.idleTimerDisabled = false;
      await tester.pump(const Duration(seconds: 15));
      expect(wake.idleTimerDisabled, isTrue, reason: 'mid-ride');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      wake.idleTimerDisabled = false;
      final checks = wake.checks;
      await tester.pump(const Duration(seconds: 30));
      expect(wake.checks, checks);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(wake.idleTimerDisabled, isTrue, reason: 'app resumed');

      await setPlaying(false);
      wake.idleTimerDisabled = false;
      await tester.pump(const Duration(seconds: 30));
      expect(wake.idleTimerDisabled, isFalse);
      await setPlaying(true);
      expect(wake.idleTimerDisabled, isTrue, reason: 'ride resumed');

      wake.pending = Completer<bool>();
      final beforeExit = wake.checks;
      await tester.pump(const Duration(seconds: 15));
      expect(wake.checks, beforeExit + 1);
      await tester.pumpWidget(const SizedBox.shrink());
      wake.pending!.complete(false);
      await tester.pump(const Duration(seconds: 30));
      expect(wake.idleTimerDisabled, isFalse, reason: 'left workout screen');
      expect(wake.checks, beforeExit + 1);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
