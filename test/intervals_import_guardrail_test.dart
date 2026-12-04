import 'package:flutter/material.dart';
import 'package:ss2kconfigapp/utils/workout/intervals_today_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ss2kconfigapp/services/intervals_workout_converter.dart';
import 'package:ss2kconfigapp/utils/workout/workout_parser.dart';

Map<String, dynamic> eventWith(Object? step, {String? target}) => {
  'name': 'Synthetic import guardrails',
  'workout_doc': {
    if (target != null) 'target': target,
    'steps': [
      {
        'duration': 60,
        'power': {'value': 80, 'units': '%ftp'},
      },
      step,
    ],
  },
};

final unsupportedSteps = <String, Object?>{
  'heart rate only': {
    'duration': 60,
    'hr': {'value': 80, 'units': '%lthr'},
  },
  'pace only': {
    'duration': 60,
    'pace': {'value': 90, 'units': '%pace'},
  },
  'max effort': {'duration': 60, 'maxeffort': true},
  'max effort with watts': {'duration': 60, 'maxeffort': true, 'power': 150},
  'distance only': {'distance': 1000, 'power': 80},
  'distance with duration and watts': {
    'distance': 1000,
    'duration': 60,
    'power': 80,
  },
  'until lap with duration and watts': {
    'until_lap_press': true,
    'duration': 60,
    'power': 80,
  },
  'until lap free ride': {
    'until_lap_press': true,
    'duration': 60,
    'freeride': true,
  },
  'missing duration': {'power': 80},
  'zero duration': {'duration': 0, 'power': 80},
  'negative duration': {'duration': -1, 'power': 80},
  'fractional duration': {'duration': 1.5, 'power': 80},
  'invalid duration': {'duration': 'bad', 'power': 80},
  'nonfinite duration': {'duration': double.infinity, 'power': 80},
  'missing target': {'duration': 60},
  'invalid target': {
    'duration': 60,
    'power': {'value': 'bad', 'units': '%ftp'},
  },
  'incomplete range': {
    'duration': 60,
    'power': {'start': 40, 'units': '%ftp'},
  },
  'malformed endpoint with steady value': {
    'duration': 60,
    'power': {'start': 'bad', 'end': 60, 'value': 50},
  },
  'leaf repeat count': {'duration': 60, 'power': 80, 'reps': 2},
  'empty target map': {'duration': 60, 'power': {}},
  'unknown power shape': {
    'duration': 60,
    'power': [80],
  },
  'unknown step shape': 'not a step',
  'null step': null,
  'empty repeat group': {'reps': 2, 'steps': []},
  'invalid repeat count': {
    'reps': 'bad',
    'steps': [
      {'duration': 60, 'power': 80},
    ],
  },
};

void main() {
  testWidgets(
    'today card explains unsupported HR step without offering to load',
    (tester) async {
      var selected = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: IntervalsTodayCard(
                ftp: 174,
                isConnected: () async => true,
                loadToday: () async => eventWith({
                  'duration': 60,
                  'hr': {'value': 80},
                }),
                onSelect: (_) => selected = true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Step 2:'), findsOneWidget);
      expect(find.textContaining('HR/pace-only'), findsOneWidget);
      expect(find.textContaining('then re-import'), findsOneWidget);
      expect(find.textContaining('unresolved'), findsNothing);
      expect(find.textContaining('Load today'), findsNothing);
      expect(selected, isFalse);
    },
  );
  test(
    'empty documents preserve deliberate free ride and scheduled duration',
    () {
      for (final doc in [
        <String, dynamic>{},
        {'steps': []},
      ]) {
        final xml = IntervalsWorkoutConverter.importEventToZwo({
          'workout_doc': doc,
          'moving_time': 600,
        });
        final free = WorkoutParser.parseZwoFile(xml).segments.single;
        expect(free.type, SegmentType.freeRide);
        expect(free.duration, 600);
      }
      final open = IntervalsWorkoutConverter.importEventToZwo({
        'workout_doc': {},
      });
      expect(WorkoutParser.parseZwoFile(open).segments.single.duration, 0);
    },
  );

  for (final doc in [
    {'steps': 'invalid'},
    {
      'steps': [42],
    },
    {'steps': [], 'distance': 1000},
    {'steps': [], 'until_lap_press': true},
    {'steps': [], 'maxeffort': true},
    {'steps': [], 'target': 'HR'},
    {'steps': [], 'duration': 'invalid'},
    {
      'steps': [],
      'hr': {'value': 80},
    },
  ]) {
    test(
      'malformed or unsupported empty/list document never becomes free ride: $doc',
      () {
        expect(
          IntervalsWorkoutConverter.convertEventToZwo({'workout_doc': doc}),
          isNull,
        );
      },
    );
  }

  test('direct ZWO remains unchanged without expanding parser scope', () {
    const xml =
        '<workout_file><workout><MaxEffort Duration="60"/></workout></workout_file>';
    expect(
      IntervalsWorkoutConverter.importEventToZwo({'workout_file': xml}),
      xml,
    );
    expect(IntervalsWorkoutConverter.convertToZwo({'workout_file': xml}), xml);
  });

  test('nested invalid step identifies its group and actionable reason', () {
    final event = eventWith({
      'reps': 2,
      'steps': [
        {
          'duration': 60,
          'pace': {'value': 90},
        },
      ],
    });
    expect(
      () => IntervalsWorkoutConverter.importEventToZwo(event),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          allOf(
            contains('Step 2.1'),
            contains('HR/pace-only'),
            contains('re-import'),
          ),
        ),
      ),
    );
  });
  for (final entry in unsupportedSteps.entries) {
    test('rejects whole import for ${entry.key}', () {
      expect(
        IntervalsWorkoutConverter.convertEventToZwo(eventWith(entry.value)),
        isNull,
      );
      expect(
        () =>
            IntervalsWorkoutConverter.importEventToZwo(eventWith(entry.value)),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            allOf(contains('Step 2'), contains('re-import')),
          ),
        ),
      );
    });
  }
  for (final target in ['HR', 'H', 'PACE', 'P', 'unknown']) {
    test(
      'respects document primary target $target even with numeric power',
      () {
        expect(
          IntervalsWorkoutConverter.convertEventToZwo(
            eventWith({'duration': 60, 'power': 80}, target: target),
          ),
          isNull,
        );
      },
    );
  }
  test(
    'keeps timed power, genuine free ride, repeat groups, and zero watts',
    () {
      final xml = IntervalsWorkoutConverter.convertEventToZwo({
        'workout_doc': {
          'target': 'POWER',
          'steps': [
            {
              'duration': 60,
              'power': {'value': 0, 'units': '%ftp'},
            },
            {
              'duration': 60,
              'power': {'value': 200, 'units': '%ftp'},
              'hr': {'value': 150},
              'cadence': {'value': 90},
            },
            {'duration': 60, 'freeride': true},
            {
              'duration': 60,
              'freeride': true,
              'power': {'value': 3, 'units': 'power_zone'},
            },
            {
              'reps': 2,
              'steps': [
                {'duration': 60, 'power': 80},
              ],
            },
          ],
        },
      });
      expect(xml, isNotNull);
      final segments = WorkoutParser.parseZwoFile(xml!).segments;
      expect(segments, hasLength(6));
      expect(segments.first.powerLow, 0);
      expect(segments[1].powerLow, 2);
      expect(segments[2].type, SegmentType.freeRide);
      expect(segments[3].type, SegmentType.freeRide);
    },
  );
}
