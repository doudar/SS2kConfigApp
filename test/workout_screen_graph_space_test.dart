// ignore_for_file: invalid_use_of_visible_for_testing_member, invalid_use_of_protected_member
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_blue_plus_platform_interface/flutter_blue_plus_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/screens/workout_screen.dart';
import 'package:ss2kconfigapp/utils/device_data.dart';
import 'package:ss2kconfigapp/utils/workout/workout_controller.dart';

final class _BlePlatform extends FlutterBluePlusPlatform {}

class _WorkoutOnlyData extends DeviceData {
  @override
  bool get workoutOnly => true;
}

void main() {
  testWidgets('the graph stays readable during a ride on phones', (
    tester,
  ) async {
    FlutterBluePlusPlatform.instance = _BlePlatform();
    SharedPreferences.setMockInitialValues({
      'workout_tts_enabled': false,
      'workout_sound_effects_enabled': false,
    });
    const tts = MethodChannel('flutter_tts');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      tts,
      (call) async => call.method == 'getVoices' || call.method == 'getEngines'
          ? <Object>[]
          : 1,
    );
    tester.view.devicePixelRatio = 1;
    final device = BluetoothDevice.fromId('graph-space');
    final data = _WorkoutOnlyData()..setupDemoData();
    DeviceDataManager.updateDataForDevice(device, data);
    final controller = WorkoutController(data, device);
    addTearDown(() {
      controller.cleanup();
      DeviceDataManager.clearDataForDevice(device);
      data.dispose();
      tester.view.reset();
      messenger.setMockMethodCallHandler(tts, null);
    });
    await controller.switchRider();
    controller.loadWorkout(
      '<workout_file><name>Ride</name><workout><SteadyState Duration="600" Power="0.7"/></workout></workout_file>',
    );

    for (final (size, safeArea) in [
      (const Size(375, 667), const FakeViewPadding(top: 20)),
      (const Size(360, 780), const FakeViewPadding(top: 24, bottom: 24)),
      (const Size(375, 812), const FakeViewPadding(top: 50, bottom: 34)),
      (const Size(390, 844), const FakeViewPadding(top: 47, bottom: 34)),
      (const Size(402, 874), const FakeViewPadding(top: 62, bottom: 34)),
    ]) {
      tester.view.physicalSize = size;
      tester.view.padding = safeArea;
      tester.view.viewPadding = safeArea;
      await tester.pumpWidget(MaterialApp(home: WorkoutScreen(device: device)));
      controller.isPlaying = true;
      controller.notifyListeners();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(tester.takeException(), isNull, reason: '$size');
      final graph = tester.getSize(
        find.byKey(const PageStorageKey('classic-workout-graph')),
      );
      // The graph drops its watt labels below 80 pt.
      expect(graph.height, greaterThanOrEqualTo(80), reason: '$size');
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
