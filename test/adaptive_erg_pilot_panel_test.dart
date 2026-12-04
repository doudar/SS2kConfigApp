import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/utils/device_data.dart';
import 'package:ss2kconfigapp/utils/workout/adaptive_erg_coach.dart';
import 'package:ss2kconfigapp/utils/workout/adaptive_erg_pilot_panel.dart';
import 'package:ss2kconfigapp/utils/workout/workout_controller.dart';
import 'package:ss2kconfigapp/utils/workout/workout_tts_settings.dart';
import 'adaptive_erg_coach_test.dart' as fixture;

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_tts');
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  testWidgets(
    'pilot notice uses configured voice and keeps workout controls available',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'workout_sound_effects_enabled': false,
      });
      final calls = <MethodCall>[];
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return 1;
      });
      final temp = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('erg_panel'),
      ))!;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        paths,
        (_) async => temp.path,
      );
      final tts = await WorkoutTTSSettings.create();
      final data = DeviceData();
      final controller = WorkoutController(
        data,
        BluetoothDevice.fromId('fixture-panel'),
      );
      await tester.pump();
      final c = fixture.coach();
      final at = fixture.prime(c);
      expect(fixture.notice(c, at), isTrue);
      var seconds = 0;
      var pauses = 0;
      late StateSetter update;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return Column(
                  children: [
                    AdaptiveErgPilotPanel(
                      coach: c,
                      secondsSinceNotice: seconds,
                      controller: controller,
                      tts: tts,
                      currentAdjustedWatts:
                          c.state == ErgAdaptationState.adjusted ? 209 : null,
                      onChanged: () => setState(() {}),
                    ),
                    TextButton(
                      onPressed: () => pauses++,
                      child: const Text('Pause workout'),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Keep original targets'), findsOneWidget);
      expect(calls.where((c) => c.method == 'speak'), hasLength(1));
      await tester.tap(find.text('Pause workout'));
      await tester.pump();
      expect(pauses, 1);
      update(() => seconds = 4);
      await tester.pump();
      expect(find.text('Keep original targets'), findsOneWidget);
      expect(calls.where((c) => c.method == 'speak'), hasLength(1));
      update(() => seconds = 5);
      await tester.pump();
      expect(find.text('Keep original targets'), findsNothing);
      expect(find.text('Restore original targets'), findsOneWidget);
      expect(fixture.next(c, at.add(const Duration(seconds: 5))), 209);
      update(() {});
      await tester.pump();
      expect(find.text('Adjusted target: 209 W (5% lower)'), findsOneWidget);
      await tester.tap(find.text('Restore original targets'));
      await tester.pump();
      expect(c.state, ErgAdaptationState.original);
      expect(find.text('Restore original targets'), findsNothing);
      expect(fixture.next(c, at.add(const Duration(minutes: 3))), 220);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      tts.dispose();
      controller.cleanup();
      data.dispose();
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null);
      await tester.runAsync(() => temp.delete(recursive: true));
    },
  );
}
