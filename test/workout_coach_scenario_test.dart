import 'package:flutter_test/flutter_test.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach_recovery.dart';

void main() {
  test('small manual budgets still yield a rideable dose or a rest day', () {
    for (final remaining in [2.0, 4.9, 5.0, 12.0, 24.9, 25.0, 32.0]) {
      for (var day = 1; day <= 6; day++) {
        final now = DateTime(2026, 9, day, 12);
        final advice = WorkoutCoach.recommend(
          history: [
            for (final ago in [3, 8, 12, 16, 19, 23, 27])
              CoachRide(
                id: 'ride-$ago',
                start: now.subtract(Duration(days: ago)),
                seconds: 3600,
                tss: 50,
              ),
          ],
          candidates: [],
          now: now,
          goal: CoachGoal.performance,
          target: CoachRange(50 + remaining * .8, 50 + remaining),
        );
        if (remaining < 5) {
          expect(advice.rest, isTrue);
          expect(advice.recommendedTss, 0);
          expect(advice.candidate, isNull);
        } else {
          final context = '$remaining TSS remaining, day $day';
          expect(advice.rest, isFalse, reason: context);
          expect(advice.candidate, isNotNull, reason: context);
          expect(
            advice.candidate!.tss,
            lessThanOrEqualTo(remaining),
            reason: context,
          );
          expect(
            advice.candidate!.tss,
            closeTo(advice.recommendedTss, advice.recommendedTss * .1),
            reason: context,
          );
        }
      }
    }
  });

  test('every ride prescription can be loaded from an empty library', () {
    for (final goal in CoachGoal.values) {
      for (final usualTss in [2.0, 12.0, 30.0, 55.0, 90.0, 150.0]) {
        // Cover each generated profile even when calendar rotation and the
        // weekly quality-session count select different interval types.
        for (var day = 1; day <= 6; day++) {
          final now = DateTime(2026, 9, day, 12);
          final history = [
            for (var ago = 3; ago < 35; ago += 3)
              CoachRide(
                id: 'ride-$ago',
                start: now.subtract(Duration(days: ago)),
                seconds: (usualTss * 36 / (.72 * .72)).round(),
                tss: usualTss,
              ),
          ];
          final advice = WorkoutCoach.recommend(
            history: history,
            candidates: [],
            now: now,
            goal: goal,
            wellness: [
              CoachWellness(
                day: DateTime(now.year, now.month, now.day),
                fitness: usualTss / 3,
                fatigueLoad: usualTss / 3,
              ),
            ],
          );
          final context =
              '${goal.name}, usual load $usualTss, day $day, '
              'target ${advice.recommendedTss}';
          expect(advice.rest, isFalse, reason: context);
          final candidate = advice.candidate;
          expect(candidate, isNotNull, reason: context);
          expect(candidate!.hasVariedMainSet, isTrue, reason: context);
          expect(
            candidate.choice.estimatedTss,
            closeTo(advice.recommendedTss, advice.recommendedTss * .1),
            reason: context,
          );
        }
      }
    }
  });
}
