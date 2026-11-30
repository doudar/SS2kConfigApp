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
      for (var variant = 0; variant < 3; variant++) {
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
        contents.add(choice.content);
      }
      expect(contents, hasLength(3));
    });
  }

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
