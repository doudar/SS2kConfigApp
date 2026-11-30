import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ss2kconfigapp/utils/workout/coach_configuration_dialog.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach_recovery.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach_repository.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach_week_forecast.dart';
import 'package:ss2kconfigapp/utils/workout/workout_visuals.dart';

void main() {
  final today = DateTime(2026, 10, 16, 12);
  final history = [
    for (final ago in [3, 6, 8, 10, 12, 15, 17, 19, 22, 24, 26, 29, 31, 33])
      CoachRide(
        id: 'ride-$ago',
        start: today.subtract(Duration(days: ago)),
        seconds: 4000,
        tss: 50,
      ),
  ];
  CoachAdvice ride(
    CoachConfiguration config, {
    List<CoachRide>? completed,
    List<CoachRide> projected = const [],
    bool tired = false,
  }) => WorkoutCoach.recommend(
    history: completed ?? history,
    candidates: const [],
    now: today,
    configuration: config,
    projectedRides: projected,
    wellness: [
      CoachWellness(
        day: DateUtils.dateOnly(today),
        fitness: 50,
        fatigueLoad: 50,
        fatigue: tired ? 4 : null,
      ),
    ],
  );

  test('each methodology selects its stimulus or recovery phase', () {
    final blockStart = today.subtract(const Duration(days: 8));
    final reverseStart = today.subtract(const Duration(days: 26));
    final polarized = ride(
      const CoachConfiguration(methodology: CoachMethodology.polarized),
    );
    expect(polarized.candidate!.session, CoachSession.shortHiit);
    final sweet = ride(
      const CoachConfiguration(methodology: CoachMethodology.sweetSpot),
    );
    expect(sweet.candidate!.session, CoachSession.longIntervals);
    expect(sweet.candidate!.peakIntensity, lessThanOrEqualTo(.94));
    expect(sweet.candidate!.choice.name, contains('Sweet spot'));
    final pyramid = ride(const CoachConfiguration());
    expect(pyramid.candidate!.session, CoachSession.longIntervals);
    final qualityHistory = [
      ...history,
      for (final ago in [9, 16])
        CoachRide(
          id: 'quality-$ago',
          start: today.subtract(Duration(days: ago)),
          seconds: 3600,
          tss: 75,
          hasQualityEfforts: true,
        ),
    ];
    expect(
      ride(
        const CoachConfiguration(),
        completed: qualityHistory,
      ).candidate!.session,
      CoachSession.shortHiit,
    );
    expect(
      ride(
        CoachConfiguration(startDate: today.subtract(const Duration(days: 21))),
      ).recommendedTss,
      lessThan(pyramid.recommendedTss * .8),
    );
    for (final (method, start, expected) in [
      (CoachMethodology.blockPeriodization, today, CoachSession.shortHiit),
      (CoachMethodology.blockPeriodization, blockStart, CoachSession.steady),
      (CoachMethodology.reversePeriodization, today, CoachSession.shortHiit),
      (
        CoachMethodology.reversePeriodization,
        reverseStart,
        CoachSession.steady,
      ),
    ]) {
      final c = CoachConfiguration(methodology: method, startDate: start);
      expect(ride(c).candidate!.session, expected, reason: method.name);
    }
    for (final method in CoachMethodology.values) {
      expect(
        ride(CoachConfiguration(methodology: method), tired: true).rest,
        isTrue,
      );
    }
  });

  test(
    'ambition, principle, RPE and projected workouts affect the prescription',
    () {
      // Leave enough time for ambition to change the dose before hitting a duration limit.
      final moderate = ride(
        const CoachConfiguration(
          ambition: CoachAmbition.build,
          preferredDailyMinutes: 120,
        ),
      );
      final maintain = ride(
        const CoachConfiguration(
          ambition: CoachAmbition.maintain,
          preferredDailyMinutes: 120,
        ),
      );
      final stretch = ride(
        const CoachConfiguration(
          ambition: CoachAmbition.stretch,
          preferredDailyMinutes: 120,
        ),
      );
      expect(moderate.recommendedTss, greaterThan(maintain.recommendedTss));
      expect(stretch.recommendedTss, greaterThan(moderate.recommendedTss));
      final cautious = ride(
        const CoachConfiguration(
          principle: CoachPrinciple.recoveryFirst,
          preferredDailyMinutes: 120,
        ),
      );
      expect(cautious.recommendedTss, lessThan(moderate.recommendedTss));
      final rpe = parseIntervalsCoachRides([
        {
          'id': 'intervals',
          'type': 'Ride',
          'start_date': today
              .subtract(const Duration(hours: 30))
              .toIso8601String(),
          'moving_time': 3600,
          'icu_training_load': 25,
          'icu_rpe': 9,
        },
      ]).single;
      expect(CoachRide.fromJson(rpe.toJson()).rpe, 9);
      final historyWithRpe = [...history, rpe];
      expect(
        ride(const CoachConfiguration(), completed: historyWithRpe).reason,
        contains('rated'),
      );
      expect(
        ride(
          const CoachConfiguration(execution: CoachExecution.tssDriven),
          completed: historyWithRpe,
        ).reason,
        isNot(contains('rated')),
      );
      final next = ride(
        const CoachConfiguration(),
        projected: [
          CoachRide(
            id: 'forecast',
            start: today.subtract(const Duration(hours: 30)),
            seconds: 3600,
            tss: 85,
            hasQualityEfforts: true,
          ),
        ],
      );
      expect(next.candidate!.session, CoachSession.steady);
      expect(next.recommendedTss, lessThan(moderate.recommendedTss));
    },
  );

  test('dates, methodology and legacy goals round-trip', () {
    final plan = CoachConfiguration(
      methodology: CoachMethodology.reversePeriodization,
      startDate: DateTime(2026, 9, 1),
      targetDate: DateTime(2026, 10, 20),
    );
    final restored = CoachConfiguration.fromJson(plan.toJson());
    expect(restored.phaseOn(today), CoachPhase.taper);
    expect(restored.phaseOn(DateTime(2026, 10, 22)), CoachPhase.transition);
    for (final goal in CoachGoal.values) {
      expect(
        CoachConfiguration.fromJson({
          'methodology': 'unknown',
        }, fallback: goal).goal,
        goal,
      );
    }
  });

  for (final size in [
    const Size(360, 740),
    const Size(844, 390),
    const Size(1024, 640),
  ]) {
    testWidgets('plan editor at ${size.width} × ${size.height}', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final key = GlobalKey();
      const capture = bool.fromEnvironment('CAPTURE_COACH_PLAN');
      if (capture && Platform.isWindows) {
        await tester.runAsync(() async {
          await (FontLoader('Plan review')..addFont(
                File(
                  'C:/Windows/Fonts/segoeui.ttf',
                ).readAsBytes().then(ByteData.sublistView),
              ))
              .load();
          await (FontLoader('MaterialIcons')
                ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
              .load();
        });
      }
      Future<void> snapshot(String page) async {
        if (!capture) return;
        await tester.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await boundary.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(
            'build/coach-${size.width.round()}-$page.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      CoachConfiguration? saved;
      var estimates = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: Brightness.dark,
            colorScheme: ColorScheme.fromSeed(
              seedColor: WorkoutVisuals.mint,
              brightness: Brightness.dark,
            ),
            fontFamily: capture && Platform.isWindows ? 'Plan review' : null,
          ),
          builder: (_, child) => RepaintBoundary(key: key, child: child!),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async =>
                    saved = await showCoachConfigurationDialog(
                      context,
                      saved == null
                          ? const CoachConfiguration()
                          : CoachConfiguration.fromJson(saved!.toJson()),
                      estimateWeeklyTime: (draft) {
                        estimates++;
                        return coachWeeklyTimeEstimate(draft, now: today);
                      },
                    ),
                child: const Text('Configure'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Configure'));
      await tester.pumpAndSettle();
      expect(find.byType(DropdownButtonFormField<CoachPreset>), findsOneWidget);
      expect(find.text('Options'), findsNothing);
      final estimate = coachWeeklyTimeEstimate(
        const CoachConfiguration(),
        now: today,
      );
      expect(find.text(estimate), findsOneWidget);
      await snapshot('basic');
      await tester.tap(find.text('Time Commitment'));
      await tester.pumpAndSettle();
      expect(find.text(estimate), findsOneWidget);
      await tester.tap(find.text('Training'));
      await tester.pumpAndSettle();
      expect(estimates, 1);
      await tester.tap(find.byType(DropdownButtonFormField<CoachPreset>));
      await tester.pumpAndSettle();
      await tester.tap(find.text(CoachPreset.endurance.label).last);
      await tester.pumpAndSettle();
      expect(estimates, 2);
      expect(
        find.textContaining(CoachPreset.endurance.principle.description),
        findsOneWidget,
      );
      await tester.tap(find.text('Advanced'));
      await tester.pumpAndSettle();
      expect(estimates, 2);
      await tester.tap(find.byType(DropdownButtonFormField<CoachMethodology>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sweet spot').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('90% of FTP'), findsOneWidget);
      await tester.tap(find.text('Basic'));
      await tester.pumpAndSettle();
      expect(find.text('Custom plan'), findsOneWidget);
      expect(find.textContaining('90% of FTP'), findsOneWidget);
      await tester.tap(find.text('Advanced'));
      await tester.pumpAndSettle();
      await snapshot('training');
      await tester.tap(find.text('Options'));
      await tester.pumpAndSettle();
      expect(find.text('Power prescription'), findsOneWidget);
      expect(find.text('Target event'), findsOneWidget);
      await snapshot('options');
      await tester.tap(find.byType(DropdownButtonFormField<CoachExecution>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('TSS-driven').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('weekly load budget'), findsOneWidget);
      await tester.tap(find.text('Power prescription'));
      await tester.pumpAndSettle();
      expect(find.text('Power model'), findsOneWidget);
      await tester.tap(find.text('Use power model'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Target event'));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Clear event date'), findsOneWidget);
      await tester.tap(find.text('Time Commitment'));
      await tester.pumpAndSettle();

      void expectWeekday(String day, String value) {
        final button = find.widgetWithText(OutlinedButton, day);
        expect(
          find.descendant(of: button, matching: find.text(value)),
          findsOneWidget,
        );
      }

      expectWeekday('Mon', 'Flex rest');
      for (final day in ['Tue', 'Wed', 'Thu', 'Fri']) {
        expectWeekday(day, '45 min');
      }
      for (final day in ['Sat', 'Sun']) {
        expectWeekday(day, '90 min');
      }
      await snapshot('default-week');
      await tester.tap(find.text('Preferred time per day'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ActionChip, '60 min'));
      await tester.pumpAndSettle();
      expectWeekday('Tue', '60 min');
      expectWeekday('Sat', '90 min');
      await tester.tap(find.text('Maximum per session'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '3');
      await tester.tap(find.byTooltip('Apply minutes'));
      await tester.pumpAndSettle();
      expect(find.text('Enter 5 to 240 minutes.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '73');
      await tester.tap(find.byTooltip('Apply minutes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mon'));
      await tester.pumpAndSettle();
      await snapshot('weekday');
      await tester.tap(find.widgetWithText(ActionChip, 'Rest day'));
      await tester.pumpAndSettle();
      expectWeekday('Mon', 'Rest');
      await tester.tap(find.text('Mon'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ActionChip, 'Flexible rest'));
      await tester.pumpAndSettle();
      expectWeekday('Mon', 'Flex rest');
      await tester.tap(find.text('Mon'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ActionChip, '20 min'));
      await tester.pumpAndSettle();
      expectWeekday('Mon', '20 min');
      await tester.tap(find.text('Thu'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ActionChip, '30 min'));
      await tester.pumpAndSettle();
      await snapshot('time');
      await tester.tap(find.text('Thu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use daily plan'));
      await tester.pumpAndSettle();
      expectWeekday('Thu', '60 min');
      await tester.tap(find.text('Sat'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use daily plan'));
      await tester.pumpAndSettle();
      expectWeekday('Sat', '60 min');
      await tester.tap(find.text('Fri'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ActionChip, 'Rest day'));
      await tester.pumpAndSettle();
      expectWeekday('Fri', 'Rest');
      await tester.tap(find.text('Tue'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ActionChip, 'Coach decides'));
      await tester.pumpAndSettle();
      expectWeekday('Tue', 'Auto');
      expectWeekday('Wed', '60 min');
      await tester.tap(find.text('Save plan'));
      await tester.pumpAndSettle();
      expect(saved!.methodology, CoachMethodology.sweetSpot);
      expect(saved!.editorMode, CoachEditorMode.advanced);
      expect(saved!.startDate, isNotNull);
      expect(saved!.targetDate, isNotNull);
      expect(saved!.execution, CoachExecution.tssDriven);
      expect(saved!.preferredDailyMinutes, 60);
      expect(saved!.maxSessionMinutes, 73);
      expect(saved!.flexibleMondayRest, isFalse);
      expect(saved!.weekdayMinutes, {
        DateTime.monday: 20,
        DateTime.tuesday: null,
        DateTime.friday: 0,
        DateTime.sunday: 90,
      });
      await tester.tap(find.text('Configure'));
      await tester.pumpAndSettle();
      expect(find.text('Options'), findsOneWidget);
      await tester.tap(find.text('Basic'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Time Commitment'));
      await tester.pumpAndSettle();
      expectWeekday('Tue', 'Auto');
      final autoLabel = tester.widget<Text>(find.text('Auto'));
      expect(autoLabel.semanticsLabel, 'Coach decides');
      await tester.tap(find.text('Tue'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ActionChip>(
              find.widgetWithText(ActionChip, 'Coach decides'),
            )
            .avatar,
        isNotNull,
      );
      await tester.tap(find.widgetWithText(ActionChip, 'Use daily plan'));
      await tester.pumpAndSettle();
      expectWeekday('Tue', '60 min');
      await tester.tap(find.text('Save plan'));
      await tester.pumpAndSettle();
      expect(saved!.weekdayMinutes.containsKey(DateTime.tuesday), isFalse);
      expect(saved!.editorMode, CoachEditorMode.basic);
      expect(saved!.methodology, CoachMethodology.sweetSpot);
      expect(saved!.execution, CoachExecution.tssDriven);
      final custom = saved!;
      await tester.tap(find.text('Configure'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<CoachPreset>));
      await tester.pumpAndSettle();
      await tester.tap(find.text(CoachPreset.raceFitness.label).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save plan'));
      await tester.pumpAndSettle();
      expect(saved!.preset, CoachPreset.raceFitness);
      expect(saved!.weekdayMinutes, custom.weekdayMinutes);
      expect(saved!.targetDate, custom.targetDate);
      expect(saved!.maxSessionMinutes, custom.maxSessionMinutes);
      expect(saved!.profile.toJson(), custom.profile.toJson());
      expect(saved!.execution, custom.execution);
      expect(tester.takeException(), isNull);
    });
  }
}
