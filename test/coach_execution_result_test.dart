import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ss2kconfigapp/utils/workout/coach_execution_result.dart';

String workout(String steps, {String name = 'Repeats'}) =>
    '<workout_file><name>$name</name><workout>$steps</workout></workout_file>';

final repeats = workout(
  '<Warmup Duration="30" PowerLow=".5" PowerHigh=".85"/>'
  '<IntervalsT Repeat="3" OnDuration="30" OffDuration="30" OnPower="1.2" OffPower=".55"/>'
  '<Cooldown Duration="30" PowerLow=".5" PowerHigh=".85"/>',
);

Map<int, double> watts(int start, int end, double value) => {
  for (int s = start; s < end; s++) s: value,
};

CoachExecutionResult evaluate(
  Map<int, double> power, {
  String? planned,
  String? selected,
  int end = 240,
  List<({int start, int end})> skips = const [],
}) => CoachExecutionResult.evaluate(
  prescribedContent: planned ?? repeats,
  selectedContent: selected ?? planned ?? repeats,
  ftp: 200,
  powerBySecond: power,
  progressSeconds: end,
  skippedRanges: skips,
);

void main() {
  test('grades every work rep on the workout clock, excluding recoveries', () {
    final result = evaluate({
      ...watts(30, 60, 230),
      ...watts(90, 120, 250),
      ...watts(150, 180, 240),
    }, end: 180); // No cooldown or last recovery.
    expect(result.status, CoachExecutionStatus.completed);
    expect(result.completedIntervals, 3);
    expect(result.plannedIntervals, 3);
    expect(result.completedWorkSeconds, 90);
    expect(result.plannedWorkSeconds, 90);
    expect(result.peakTargetFraction, 1.2);
    expect(result.summary, contains('3 of 3'));
    expect(
      CoachExecutionResult.fromJson(
        jsonDecode(jsonEncode(result.toJson())),
      )?.toJson(),
      result.toJson(),
    );
    expect(CoachExecutionResult.fromJson({'status': 'future'}), isNull);
    expect(CoachExecutionResult.fromJson(null), isNull);
  });

  test('stopping early and skipping a rep are known missed work', () {
    final partial = evaluate(watts(30, 60, 240), end: 95);
    expect(partial.status, CoachExecutionStatus.partial);
    expect(partial.completedIntervals, 1);
    expect(partial.unknownIntervals, 0);
    expect(partial.completedWorkSeconds, 30);
    final skipped = evaluate(
      watts(0, 240, 240),
      skips: [(start: 90, end: 120)],
    );
    expect(skipped.status, CoachExecutionStatus.partial);
    expect(skipped.completedIntervals, 2);
    expect(skipped.unknownIntervals, 0);
  });

  test('coasting and late power spikes cannot earn a completed rep', () {
    final result = evaluate({
      ...watts(30, 60, 240),
      ...watts(90, 120, 0),
      ...watts(150, 176, 180),
      ...watts(176, 180, 800),
    });
    expect(result.status, CoachExecutionStatus.partial);
    expect(result.completedIntervals, 1);
    expect(result.unknownIntervals, 0);
  });

  test(
    'missing evidence stays unknown, while measured seconds still count',
    () {
      final result = evaluate({
        ...watts(30, 60, 240),
        ...watts(90, 102, 240),
        ...watts(149, 161, double.nan),
      });
      expect(result.status, CoachExecutionStatus.unknown);
      expect(result.completedIntervals, 1);
      expect(result.unknownIntervals, 2);
      expect(result.completedWorkSeconds, 42);
      expect(evaluate({}).status, CoachExecutionStatus.unknown);
      expect(evaluate({}, end: 0).status, CoachExecutionStatus.unknown);
    },
  );

  test(
    'identifies a substitution even with the same name, keeps original dose',
    () {
      final free = workout('<FreeRide Duration="3600"/>');
      final result = evaluate({}, selected: free);
      expect(result.status, CoachExecutionStatus.substituted);
      expect(result.plannedWorkSeconds, 90);
      expect(result.completedWorkSeconds, 0);
      expect(result.summary, contains('in place of'));
      final reformatted = repeats.replaceFirst(
        '<workout>',
        '<description>Updated cue</description>\n<workout>',
      );
      expect(
        evaluate({}, selected: reformatted).status,
        CoachExecutionStatus.unknown,
      );
      expect(
        evaluate({}, selected: '<invalid').status,
        CoachExecutionStatus.unknown,
      );
    },
  );

  test(
    'groups continuous crisscross steps and follows ramp targets each second',
    () {
      final plan = workout(
        '<SteadyState Duration="15" Power=".9"/>'
        '<Ramp Duration="15" PowerLow=".9" PowerHigh="1.0"/>'
        '<SteadyState Duration="10" Power=".55"/>'
        '<SteadyState Duration="30" Power=".95"/>',
      );
      final result = evaluate(
        {
          ...watts(0, 15, 180),
          for (int s = 15; s < 30; s++) s: 180 + (s - 15) * 20 / 15,
          ...watts(40, 70, 190),
        },
        planned: plan,
        end: 70,
      );
      expect(result.status, CoachExecutionStatus.completed);
      expect(result.completedIntervals, 2);
      expect(result.plannedWorkSeconds, 60);
    },
  );

  test('assesses uninterrupted endurance steps as a single aerobic set', () {
    final plan = workout(
      '<SteadyState Duration="30" Power=".64"/>'
      '<SteadyState Duration="30" Power=".72"/>',
    );
    final result = evaluate(
      {...watts(0, 30, 128), ...watts(30, 60, 144)},
      planned: plan,
      end: 60,
    );
    expect(result.status, CoachExecutionStatus.completed);
    expect(result.completedIntervals, 1);
    expect(result.plannedWorkSeconds, 60);
  });
}
