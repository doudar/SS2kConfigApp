import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ss2kconfigapp/services/intervals_workout_converter.dart';
import 'package:ss2kconfigapp/services/intervals_service.dart';
import 'package:ss2kconfigapp/utils/workout/intervals_today_card.dart';
import 'package:ss2kconfigapp/utils/workout/workout_lobby_choice.dart';
import 'package:ss2kconfigapp/utils/workout/workout_parser.dart';
import 'package:ss2kconfigapp/utils/workout/workout_profile.dart';
import 'package:ss2kconfigapp/utils/workout/classic_workout_preview.dart';

import 'support/intervals_zone_ramp_fixture.dart';

void main() {
  test(
    'resolved zone ramp survives event import, serialized ZWO and preview parsing',
    () {
      final xml = IntervalsWorkoutConverter.convertEventToZwo(cooldownEvent());
      expect(xml, isNotNull);
      final choice = WorkoutLobbyChoice(content: xml!, source: 'INTERVALS.ICU');
      expect(choice.workout.segments, hasLength(5));
      for (final segment in choice.workout.segments) {
        if (segment.isRamp) {
          expect(segment.type, SegmentType.ramp);
          for (final sample in [(0, 157.0), (120, 116.5), (240, 76.0)]) {
            expect(
              segment.getPowerAtTime(sample.$1) * 174,
              closeTo(sample.$2, .01),
            );
            expect(
              workoutSegmentPower(segment, sample.$1 / 240) * 174,
              closeTo(sample.$2, .01),
            );
          }
        } else {
          expect(segment.powerLow * 174, closeTo(144, .01));
        }
      }
    },
  );

  for (final resolved in [
    null,
    'invalid',
    {},
    {'start': 157},
    {'end': 76},
    {'value': 116.5},
    {'start': 'bad', 'end': 76},
    {'start': double.nan, 'end': 76},
    {'start': 157, 'end': double.infinity},
    {'start': -157, 'end': 76},
  ]) {
    test('rejects incomplete or malformed zone resolution: $resolved', () {
      expect(
        IntervalsWorkoutConverter.convertEventToZwo(
          cooldownEvent(resolved: resolved),
        ),
        isNull,
      );
    });
  }
  for (final ftp in [null, 0, -1, 'invalid', double.nan, double.infinity]) {
    test('rejects zone watts without usable FTP: $ftp', () {
      expect(
        IntervalsWorkoutConverter.convertEventToZwo(cooldownEvent(ftp: ftp)),
        isNull,
      );
    });
  }
  test(
    'does not invent athlete zone boundaries for unresolved steady states',
    () {
      expect(
        IntervalsWorkoutConverter.convertEventToZwo({
          'workout_doc': {
            'steps': [
              {
                'duration': 60,
                'power': {'value': 3, 'units': 'power_zone'},
              },
            ],
          },
        }),
        isNull,
      );
    },
  );

  for (final units in ['%ftp', '%FTP', null, 'w']) {
    test(
      'generic $units descending ramps retain units and sprint targets above FTP',
      () {
        final watts = units == 'w';
        final xml = IntervalsWorkoutConverter.convertEventToZwo({
          'workout_doc': {
            'ftp': 174,
            'steps': [
              {
                'duration': 240,
                'ramp': true,
                'power': {
                  'start': watts ? 348 : 200,
                  'end': watts ? 87 : 50,
                  if (units != null) 'units': units,
                },
                '_power': {'start': 999, 'end': 999},
              },
            ],
          },
        });
        final ramp = WorkoutParser.parseZwoFile(xml!).segments.single;
        expect(ramp.getPowerAtTime(0) * 174, closeTo(348, .01));
        expect(ramp.getPowerAtTime(120) * 174, closeTo(217.5, .01));
        expect(ramp.getPowerAtTime(240) * 174, closeTo(87, .01));
      },
    );
  }

  test('custom zone identifiers use resolved watts and sport settings FTP', () {
    final event = cooldownEvent();
    final doc = event['workout_doc'] as Map<String, dynamic>;
    doc.remove('ftp');
    doc['sportSettings'] = {'ftp': '174'};
    final steps = doc['steps'] as List;
    steps[0]['power'] = {'value': 'ctempo', 'units': 'POWER_ZONE'};
    final parsed = WorkoutParser.parseZwoFile(
      IntervalsWorkoutConverter.convertEventToZwo(event)!,
    );
    expect(parsed.segments.first.powerLow * 174, closeTo(144, .01));
  });

  test(
    'nullable optional resolved fields do not discard complete endpoints',
    () {
      final event = cooldownEvent(
        resolved: {'start': '157', 'end': '76', 'value': null},
      );
      expect(IntervalsWorkoutConverter.convertEventToZwo(event), isNotNull);
    },
  );

  test('direct converter reports unresolved zones as a format error', () {
    expect(
      () => IntervalsWorkoutConverter.convertToZwo(
        cooldownEvent(resolved: null)['workout_doc'] as Map<String, dynamic>,
      ),
      throwsA(isA<FormatException>()),
    );
  });

  for (final power in [
    {'value': 174, 'units': 'w'},
    {'start': 348, 'end': 87, 'units': 'w'},
  ]) {
    test(
      'absolute targets require FTP instead of becoming fractions: $power',
      () {
        expect(
          IntervalsWorkoutConverter.convertEventToZwo({
            'workout_doc': {
              'steps': [
                {
                  'duration': 60,
                  'ramp': power.containsKey('start'),
                  'power': power,
                },
              ],
            },
          }),
          isNull,
        );
      },
    );
  }

  test('resolved zone ranges and absolute steady watts retain their means', () {
    final xml = IntervalsWorkoutConverter.convertEventToZwo({
      'workout_doc': {
        'ftp': 174,
        'steps': [
          {
            'duration': 60,
            'power': {'value': 3, 'units': 'power_zone'},
            '_power': {'start': 132, 'end': 156},
          },
          {
            'duration': 60,
            'power': {'value': 144, 'units': 'w'},
          },
          {
            'duration': 60,
            'power': {'start': 132, 'end': 156, 'units': 'w'},
          },
        ],
      },
    });
    for (final steady in WorkoutParser.parseZwoFile(xml!).segments) {
      expect(steady.powerLow * 174, closeTo(144, .01));
    }
  });
  testWidgets('upcoming preview displays the imported descending watts', (
    tester,
  ) async {
    final xml = IntervalsWorkoutConverter.convertEventToZwo(cooldownEvent())!;
    final segments = WorkoutParser.parseZwoFile(xml).segments;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ClassicWorkoutPreview(
            segments: segments,
            index: 0,
            seconds: 0,
            ftp: 174,
            endless: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('157'), findsWidgets);
    expect(find.textContaining('76 W'), findsWidgets);
    expect(find.textContaining('522'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('today entry point only selects validated imported targets', (
    tester,
  ) async {
    WorkoutLobbyChoice? selected;
    var event = cooldownEvent();
    final key = GlobalKey();
    Future<void> show() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: IntervalsTodayCard(
                key: key,
                ftp: 174,
                isConnected: () async => true,
                loadToday: () async => event,
                onSelect: (choice) => selected = choice,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show();
    expect(selected, isNull);
    await tester.tap(find.textContaining('Load today'));
    expect(
      selected!.workout.segments[1].getPowerAtTime(0) * 174,
      closeTo(157, .01),
    );
    final previous = selected;
    event = cooldownEvent(resolved: {'start': 157});
    IntervalsService.connectionChanges.value++;
    await tester.pumpAndSettle();
    expect(find.textContaining('ride couldn'), findsOneWidget);
    expect(find.textContaining('Load today'), findsNothing);
    expect(
      selected,
      same(previous),
      reason: 'invalid import preserves the loaded routine',
    );
  });
}
