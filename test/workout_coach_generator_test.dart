import 'package:flutter_test/flutter_test.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach.dart';
import 'package:ss2kconfigapp/utils/workout/workout_lobby_choice.dart';
import 'package:ss2kconfigapp/utils/workout/workout_parser.dart';

void main() {
  for (final (goal, session, easy, tss, maxSeconds, maxIntensity, maxPeak) in [
    (CoachGoal.returning, CoachSession.steady, true, 16.0, 2700, .65, .72),
    (CoachGoal.consistent, CoachSession.steady, false, 40.0, 5400, .80, .80),
    (CoachGoal.endurance, CoachSession.steady, false, 95.0, 7800, .85, .80),
    (
      CoachGoal.endurance,
      CoachSession.longIntervals,
      false,
      60.0,
      7200,
      .90,
      1.00,
    ),
    (
      CoachGoal.consistent,
      CoachSession.longIntervals,
      false,
      45.0,
      5400,
      .80,
      .95,
    ),
    (
      CoachGoal.performance,
      CoachSession.longIntervals,
      false,
      78.0,
      5400,
      1.00,
      1.05,
    ),
    (
      CoachGoal.performance,
      CoachSession.shortHiit,
      false,
      70.0,
      5400,
      1.00,
      1.20,
    ),
  ]) {
    test('$goal builds a rideable $session session at $tss TSS', () {
      final contents = <String>{};
      final names = <String>{};
      final variantCount = switch (session) {
        CoachSession.steady => 7,
        CoachSession.longIntervals => 4,
        CoachSession.shortHiit => 5,
      };
      for (var variant = 0; variant < variantCount; variant++) {
        final candidate = generateCoachWorkout(
          goal: goal,
          session: session,
          easy: easy,
          targetTss: tss,
          maxSeconds: maxSeconds,
          maxIntensity: maxIntensity,
          maxPeak: maxPeak,
          maxTss: tss,
          variation: variant,
        )!;
        final choice = WorkoutLobbyChoice(
          content: candidate.choice.content,
          source: 'CACHED',
        );
        final segments = choice.workout.segments;
        expect(candidate.session, session);
        expect(candidate.hasVariedMainSet, isTrue);
        expect(segments.first.type, SegmentType.warmup);
        expect(segments.last.type, SegmentType.cooldown);
        expect(
          segments.last.getPowerAtTime(0),
          greaterThan(segments.last.getPowerAtTime(segments.last.duration)),
        );
        expect(segments.every((s) => s.duration > 0), isTrue);
        expect(candidate.seconds, lessThanOrEqualTo(maxSeconds));
        expect(candidate.peakIntensity, lessThanOrEqualTo(maxPeak));
        expect(candidate.intensity, lessThanOrEqualTo(maxIntensity));
        expect(choice.estimatedTss, inInclusiveRange(tss - 1, tss));
        final cueTimes = <int>[];
        var elapsed = 0;
        for (final segment in segments) {
          for (final cue in segment.textEvents) {
            expect(
              cue.timeOffset + cue.duration,
              lessThanOrEqualTo(segment.duration),
            );
            cueTimes.add(elapsed + cue.timeOffset);
          }
          elapsed += segment.duration;
        }
        expect(cueTimes, hasLength(3));
        expect(cueTimes[1] - cueTimes.first, greaterThan(60));
        expect(cueTimes.last - cueTimes[1], greaterThan(60));
        expect(
          segments.first.textEvents.single.message,
          choice.workout.description,
        );
        names.add(choice.name);
        contents.add(choice.content);
      }
      expect(contents, hasLength(variantCount));
      expect(names, hasLength(variantCount));
    });
  }

  test('steady rides have distinct pacing tasks at the same load', () {
    List<WorkoutSegment> mainSet(int variant) =>
        generateCoachWorkout(
              goal: CoachGoal.endurance,
              session: CoachSession.steady,
              easy: false,
              targetTss: 45,
              maxSeconds: 5400,
              maxIntensity: .80,
              maxPeak: .80,
              maxTss: 45,
              variation: variant,
            )!.choice.workout.segments
            .where((s) => s.type == SegmentType.steadyState)
            .toList();
    final cadence = mainSet(1);
    expect(cadence.first.duration, closeTo(3 * cadence[1].duration, 4));
    expect(cadence.first.powerLow, lessThan(cadence[1].powerLow));
    final progression = mainSet(2).map((s) => s.powerLow).toList();
    expect(progression, hasLength(5));
    expect(progression, orderedEquals(progression.toSet().toList()..sort()));
    final summits = mainSet(3);
    expect(summits, hasLength(7));
    expect(summits[2].powerLow, summits.last.powerLow);
    expect(summits[3].powerLow, lessThan(summits.first.powerLow));
    final pulls = mainSet(5);
    final pullPower = pulls
        .map((s) => s.powerLow)
        .reduce((a, b) => a > b ? a : b);
    final efforts = pulls.where((s) => s.powerLow == pullPower).toList();
    expect(efforts.length, greaterThanOrEqualTo(3));
    for (var i = 1; i < efforts.length; i++) {
      expect(efforts[i].duration, greaterThan(efforts[i - 1].duration));
    }
    final valley = mainSet(6).map((s) => s.powerLow).toList();
    final bottom = valley.indexOf(valley.reduce((a, b) => a < b ? a : b));
    expect(bottom, inInclusiveRange(1, valley.length - 2));
    for (var i = 1; i < valley.length; i++) {
      expect(
        valley[i],
        i <= bottom ? lessThan(valley[i - 1]) : greaterThan(valley[i - 1]),
      );
    }
  });

  CoachCandidate? quality(
    CoachSession session,
    int variation, {
    bool sweetSpot = false,
    int maxSeconds = 5400,
    double tss = 65,
  }) => generateCoachWorkout(
    goal: CoachGoal.performance,
    session: session,
    easy: false,
    targetTss: tss,
    maxSeconds: maxSeconds,
    maxIntensity: .96,
    maxPeak: sweetSpot ? .94 : 1.25,
    maxTss: tss,
    variation: variation,
    sweetSpot: sweetSpot,
  );

  test('descending intervals shorten each repeat, including at sweet spot', () {
    for (final sweet in [false, true]) {
      final ride = quality(CoachSession.longIntervals, 3, sweetSpot: sweet)!;
      final efforts = ride.choice.workout.segments
          .where(
            (step) =>
                step.type == SegmentType.steadyState && step.powerLow >= .85,
          )
          .toList();
      expect(efforts.length, greaterThanOrEqualTo(2));
      for (var i = 1; i < efforts.length; i++) {
        expect(efforts[i].duration, lessThan(efforts[i - 1].duration));
      }
      if (sweet) {
        expect(ride.hasSweetSpotSet, isTrue);
        expect(
          efforts.map((s) => s.powerLow),
          everyElement(inInclusiveRange(.88, .94)),
        );
      }
    }
  });

  test(
    'three-minute intervals and grouped 30/30s retain their intended stimulus',
    () {
      for (final (variant, workSeconds) in [(3, 180), (4, 30)]) {
        final ride = quality(CoachSession.shortHiit, variant)!;
        final steps = ride.choice.workout.segments;
        final on = [
          for (var i = 0; i < steps.length; i++)
            if (steps[i].minPower >= 1.05) i,
        ];
        expect(ride.session, CoachSession.shortHiit);
        expect(on.length, greaterThanOrEqualTo(2));
        expect(on.map((i) => steps[i].duration), everyElement(workSeconds));
        expect(on.length * workSeconds, lessThanOrEqualTo(18 * 60));
        final recoveries = [
          for (var i = 1; i < on.length; i++)
            steps
                .sublist(on[i - 1] + 1, on[i])
                .fold<int>(0, (sum, s) => sum + s.duration),
        ];
        if (variant == 3) {
          expect(recoveries, everyElement(180));
        } else {
          expect(recoveries, contains(30));
          expect(recoveries, contains(120));
          var setLength = 1;
          for (final recovery in recoveries) {
            if (recovery == 120) {
              expect(setLength, inInclusiveRange(3, 6));
              setLength = 1;
            } else {
              expect(recovery, 30);
              setLength++;
            }
          }
          expect(setLength, inInclusiveRange(3, 6));
        }
      }
    },
  );

  test('quality templates reject an unusable time or load budget', () {
    for (final (session, variant, seconds) in [
      (CoachSession.longIntervals, 3, 1200),
      (CoachSession.shortHiit, 3, 1019),
      (CoachSession.shortHiit, 4, 840),
    ]) {
      expect(quality(session, variant, maxSeconds: seconds), isNull);
      expect(quality(session, variant, tss: 2), isNull);
    }
    final shortest = quality(CoachSession.shortHiit, 3, maxSeconds: 1020)!;
    expect(shortest.seconds, 1020);
    expect(shortest.session, CoachSession.shortHiit);
  });

  test('a duration ceiling limits achievable load on an easy day', () {
    final candidate = generateCoachWorkout(
      goal: CoachGoal.returning,
      session: CoachSession.steady,
      easy: true,
      targetTss: 50,
      maxSeconds: 1200,
      maxIntensity: .65,
      maxPeak: .65,
      maxTss: 50,
      variation: 1,
    )!;
    expect(candidate.seconds, 1200);
    expect(candidate.tss, lessThan(15));
    expect(candidate.peakIntensity, lessThanOrEqualTo(.65));
  });

  test('an infeasible quality dose is rejected', () {
    for (final (seconds, peak, tss) in [
      (600, 1.2, 25.0),
      (3600, .7, 25.0),
      (3600, 1.2, 0.0),
    ]) {
      expect(
        generateCoachWorkout(
          goal: CoachGoal.performance,
          session: CoachSession.shortHiit,
          easy: false,
          targetTss: tss,
          maxSeconds: seconds,
          maxIntensity: .95,
          maxPeak: peak,
          maxTss: tss,
          variation: 0,
        ),
        isNull,
      );
    }
  });
}
