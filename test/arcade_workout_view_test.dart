import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/services/rider_profiles.dart';
import 'package:ss2kconfigapp/widgets/workout_dialog.dart';
import 'package:ss2kconfigapp/utils/device_data.dart';
import 'package:ss2kconfigapp/utils/workout/arcade/arcade_session.dart';
import 'package:ss2kconfigapp/utils/workout/arcade/arcade_drones.dart';
import 'package:ss2kconfigapp/utils/workout/arcade/arcade_workout_view.dart';
import 'package:ss2kconfigapp/utils/workout/arcade/arcade_world_painter.dart';
import 'package:ss2kconfigapp/utils/workout/arcade/arcade_preferences.dart';
import 'package:ss2kconfigapp/utils/workout/arcade/arcade_intro.dart';
import 'package:ss2kconfigapp/utils/workout/arcade/arcade_lobby_workout.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach_card.dart';
import 'package:ss2kconfigapp/utils/workout/workout_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'arcade scales across phones and desktop; controls remain accessible',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final temp = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('arcade_widget_'),
      ))!;
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async => temp.path,
      );
      if (const bool.fromEnvironment('ARCADE_SCREENSHOTS')) {
        await tester.runAsync(() async {
          final icons = FontLoader('MaterialIcons')
            ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
          await icons.load();
          if (Platform.isWindows) {
            final font = File(
              '${Platform.environment['WINDIR']}/Fonts/segoeui.ttf',
            );
            final loader = FontLoader('Roboto')
              ..addFont(
                font.readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
              );
            await loader.load();
          }
        });
      }
      final data = DeviceData();
      final controller = WorkoutController(
        data,
        BluetoothDevice.fromId('00:00:00:00:A0:01'),
      );
      const quest = '''<workout_file><name>Crank Quest</name><workout>
        <SteadyState Duration="90" Power="1.2"/>
        <SteadyState Duration="60" Power="0.5"/>
        <SteadyState Duration="120" Power="0.7"/>
        <SteadyState Duration="90" Power="0.95"/>
      </workout></workout_file>''';
      await tester.runAsync(() async {
        await controller.switchRider();
        controller.loadWorkout(quest, automatic: true);
      });
      final game = ArcadeSession();
      void syncRoad() => game.road.update(
        segments: controller.segments,
        seconds: controller.workoutProgressSeconds,
        watts: data.ftmsData.watts.toDouble(),
        ftp: controller.ftpValue,
        playing: controller.isPlaying,
      );
      controller.addListener(syncRoad);
      syncRoad();
      data.ftmsData.watts = 240;
      data.setWorkoutTargetPower(240);
      var exits = 0;
      var browses = 0;
      var riderSetups = 0;
      addTearDown(() async {
        controller.removeListener(syncRoad);
        controller.cleanup();
        data.dispose();
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        );
        await temp.delete(recursive: true);
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      for (final size in [
        const Size(390, 750),
        const Size(844, 330),
        const Size(1200, 760),
        const Size(320, 568),
      ]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        final key = GlobalKey();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: RepaintBoundary(
                key: key,
                child: ArcadeWorkoutView(
                  controller: controller,
                  deviceData: data,
                  session: game,
                  onStop: () {},
                  onExit: () => exits++,
                  onBrowseWorkouts: () => browses++,
                  householdRider: const RiderProfile('primary', 'Duke', 0),
                  onSetupRider: size.width == 844 ? () => riderSetups++ : null,
                  onOpenMenu: () => showDialog<void>(
                    context: key.currentContext!,
                    builder: (context) => AlertDialog(
                      title: const Text('Menu opened'),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Back to ride'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('CRANK QUEST'), findsOneWidget);
        expect(find.text('START QUEST'), findsOneWidget);
        expect(find.byKey(const ValueKey('arcade-lobby')), findsOneWidget);
        final coach = tester.widget<WorkoutCoachCard>(
          find.byType(WorkoutCoachCard),
        );
        final scheduled = ArcadeLobbyWorkout(
          content:
              '<workout_file><name>Calendar ride</name><workout><SteadyState Duration="180" Power="0.8"/></workout></workout_file>',
          source: 'TODAY · INTERVALS.ICU',
        );
        if (size.width == 390) {
          coach.onDefaultChanged!(scheduled);
          expect(controller.workoutName, 'Calendar ride');
          expect(controller.isPlaying, isFalse);
          controller.loadWorkout(quest);
        }
        // A late calendar refresh must preserve the rider's explicit choice.
        coach.onDefaultChanged!(scheduled);
        expect(controller.workoutName, 'Crank Quest');
        if (size.width == 844) {
          expect(coach.riderName, 'Duke');
          await tester.tap(find.byTooltip('Coaching plan and training calendar'));
          await tester.pump(const Duration(milliseconds: 350));
          coach.onSetupRider!();
          await tester.pumpAndSettle();
          expect(riderSetups, 1);
          expect(find.text('START QUEST'), findsOneWidget);
          expect(find.byType(WorkoutDialog), findsNothing);
          expect(controller.workoutName, 'Crank Quest');
        }
        if (size.width == 390) {
          await tester.tap(find.byTooltip('Coaching plan and training calendar'));
          await tester.pump(const Duration(milliseconds: 350));
          expect(
            find.byKey(const ValueKey('workout-coach-card')),
            findsOneWidget,
          );
          expect(find.byType(WorkoutCoachCard), findsOneWidget);
          final browse = find.text('Explore workouts');
          await tester.ensureVisible(browse);
          await tester.tap(browse);
          await tester.pumpAndSettle();
          expect(browses, 1);
          expect(
            find.byKey(const ValueKey('workout-coach-card')),
            findsNothing,
          );
        }
        expect(
          find.byKey(const ValueKey('arcade-drone-playfield')),
          findsNothing,
        );
        expect(find.byTooltip('Arcade audio'), findsOneWidget);
        await tester.tap(find.byTooltip('Ride menu'));
        await tester.pumpAndSettle();
        expect(find.text('Menu opened'), findsOneWidget);
        expect(controller.isPlaying, isFalse);
        await tester.tap(find.text('Back to ride'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (const bool.fromEnvironment('ARCADE_SCREENSHOTS')) {
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final image = await boundary.toImage();
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            final file = File('build/arcade_preview_${size.width.toInt()}.png');
            await file.parent.create(recursive: true);
            await file.writeAsBytes(png!.buffer.asUint8List());
            image.dispose();
          });
        }
      }
      // Start opens the cinematic; backing out leaves the workout untouched.
      game.effectsEnabled = false;
      await tester.ensureVisible(find.text('START QUEST'));
      await tester.tap(find.text('START QUEST'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(ArcadeIntro), findsOneWidget);
      expect(controller.isPlaying, isFalse);
      expect(controller.workoutProgressSeconds, 0);
      await tester.tap(find.text('BACK'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('arcade-lobby')), findsOneWidget);
      expect(game.openingSeen, isFalse);
      expect(controller.isPlaying, isFalse);
      game.effectsEnabled = true;

      // Drive the actual view ticker from trainer cadence, without starting the
      // workout's transport/recording timer in this rendering test.
      controller.isPlaying = true;
      game.hasSignal = true;
      data.ftmsData.cadence = 60;
      // Mock preferences need no real I/O; keep notifications and their queued
      // Arcade saves in the widget test's zone.
      await controller.updateFTP(200);
      await tester.pump();
      ArcadeWorldPainter world() => tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((w) => w.painter)
          .whereType<ArcadeWorldPainter>()
          .single;
      double phase() => world().pedalPhase;
      final start = phase();
      final startPosition = world().road.position;
      await tester.pump(const Duration(milliseconds: 100));
      expect(world().road.speed, closeTo(2.4, .001));
      expect(world().road.position - startPosition, closeTo(.24, .001));
      final at60 = phase();
      expect(at60 - start, closeTo(.2 * math.pi, .001));
      data.ftmsData.cadence = 120;
      await tester.pump(const Duration(milliseconds: 100));
      final at120 = phase();
      expect(at120 - at60, closeTo(2 * (at60 - start), .001));
      // A new sector rebuilds the world while the crank clock keeps running.
      // Reward freshness can drop while the RPM display retains live cadence;
      // this must not gate the rider animation.
      game.hasSignal = false;
      controller.skipToNextSegment();
      await tester.pump(const Duration(milliseconds: 100));
      final afterSkip = phase();
      expect(afterSkip - at120, closeTo(.4 * math.pi, .001));
      expect(controller.currentSegment?.powerLow, .5);
      await tester.pump(const Duration(milliseconds: 100));
      final afterTransition = phase();
      expect(afterTransition - afterSkip, closeTo(.4 * math.pi, .001));
      data.ftmsData.cadence = 0;
      await tester.pump(const Duration(milliseconds: 100));
      expect(phase(), afterTransition);
      data.ftmsData.cadence = 90;
      game.hasSignal = false;
      await tester.pump(const Duration(milliseconds: 100));
      final beforePause = phase();
      expect(
        (beforePause - afterTransition) % (math.pi * 2),
        closeTo(.3 * math.pi, .001),
      );
      controller.isPlaying = false;
      // Mock preferences need no real I/O; keep notifications and their queued
      // Arcade saves in the widget test's zone.
      await controller.updateFTP(200);
      await tester.pump(const Duration(milliseconds: 100));
      expect(phase(), beforePause);
      expect(find.byKey(const ValueKey('arcade-lobby')), findsNothing);
      expect(find.text('RESUME'), findsOneWidget);
      final pausedPosition = world().road.position;
      await tester.pump(const Duration(milliseconds: 100));
      expect(world().road.position, pausedPosition);

      await tester.tap(find.byTooltip('Arcade audio'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SwitchListTile>(
              find.widgetWithText(SwitchListTile, 'Music'),
            )
            .value,
        isFalse,
      );
      expect(
        tester
            .widget<SwitchListTile>(
              find.widgetWithText(SwitchListTile, 'Sound effects'),
            )
            .value,
        isTrue,
      );
      await tester.tap(find.widgetWithText(SwitchListTile, 'Sound effects'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.volume_off), findsOneWidget);
      await tester.tap(find.byTooltip('Arcade audio'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(SwitchListTile, 'Music'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.volume_up), findsOneWidget);
      final savedAudio = await ArcadePreferences.load();
      expect(savedAudio.musicEnabled, isTrue);
      expect(savedAudio.effectsEnabled, isFalse);
      expect(savedAudio.lastStoryVariant, game.story.variant);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('How to play'));
      await tester.pumpAndSettle();
      expect(find.text('Welcome to Crank Quest'), findsOneWidget);
      await tester.ensureVisible(find.text('LET’S RIDE'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('LET’S RIDE'));
      await tester.pumpAndSettle();

      // Exercise the real playfield gesture, with no workout recording timer.
      game.musicEnabled = false;
      game.update(
        segments: controller.segments,
        seconds: controller.workoutProgressSeconds,
        playing: true,
        watts: 100,
        target: 100,
        freshSignal: true,
      );
      controller.isPlaying = true;
      // Mock preferences need no real I/O; keep notifications and their queued
      // Arcade saves in the widget test's zone.
      await controller.updateFTP(200);
      void readyDrone({ArcadeDroneStyle style = ArcadeDroneStyle.wheel}) {
        for (var i = 0; i < 1200 && !game.drones.snapshot().ready; i++) {
          game.drones.update(
            seconds: .05,
            playing: true,
            enabled: true,
            onTarget: true,
            sector: 1,
            style: style,
          );
        }
        expect(game.drones.snapshot().ready, true);
      }

      readyDrone();
      await tester.pump(const Duration(milliseconds: 20));
      final playfield = find.byKey(const ValueKey('arcade-drone-playfield'));
      final sceneSize = tester.getSize(playfield);
      final sceneOrigin = tester.getTopLeft(playfield);
      final dronePose = world().droneLayout(sceneSize)!;
      await tester.tapAt(sceneOrigin + dronePose.position);
      await tester.pump();
      expect(game.drones.snapshot().phase, ArcadeDronePhase.firing);
      expect(game.drones.snapshot().shotHit, true);
      readyDrone();
      await tester.pump(const Duration(milliseconds: 20));
      final miss = Offset(12, sceneSize.height * .45);
      expect(world().droneLayout(sceneSize)!.contains(miss), false);
      await tester.tapAt(sceneOrigin + miss);
      await tester.pump();
      expect(game.drones.snapshot().phase, ArcadeDronePhase.firing);
      expect(game.drones.snapshot().shotHit, false);

      readyDrone(style: ArcadeDroneStyle.golem);
      await tester.pump(const Duration(milliseconds: 20));
      final bossPose = world().droneLayout(sceneSize)!;
      expect(bossPose.frame.isBoss, true);
      final head = bossPose.position + Offset(0, -35 * bossPose.bodyScale);
      await tester.tapAt(sceneOrigin + head);
      await tester.pump();
      expect(game.drones.snapshot().phase, ArcadeDronePhase.firing);
      expect(game.drones.snapshot().shotHit, true);

      await tester.tap(find.byTooltip('Return to Classic'));
      expect(exits, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
    },
  );
}
