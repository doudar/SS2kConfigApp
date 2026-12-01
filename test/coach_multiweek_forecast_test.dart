import 'package:flutter_test/flutter_test.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach_repository.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach_week_forecast.dart';

import 'workout_coach_test.dart' as fixtures;

void main() {
  final now = DateTime(2026, 12, 28, 9);
  final history = [
    for (var i = 1; i <= 28; i += 2)
      CoachRide(
        id: 'ride-$i',
        start: now.subtract(Duration(days: i)),
        seconds: 3600,
        tss: 48,
      ),
  ];
  final data = CoachData(history: history, candidates: const []);
  final config = CoachConfiguration(
    targetDate: coachCalendarDate(now, 14),
    preferredDailyMinutes: null,
    weekdayMinutes: const {},
  );
  final today = WorkoutCoach.recommend(
    history: history,
    candidates: [],
    now: now,
    configuration: config,
  );
  final hard = fixtures
      .candidate('Scheduled threshold repeats', .95, 2400)
      .choice;
  List<CoachWeekDay> forecast(int weeks) => forecastCoachWeek(
    now: now,
    data: data,
    config: config,
    todayAdvice: today,
    weeks: weeks,
    calendar: {
      coachCalendarDate(now, 7): [hard],
      coachCalendarDate(now, 33): [hard, hard],
    },
  );
  test('paging a five-week forecast preserves every earlier page', () {
    final month = forecast(5);
    expect(month, hasLength(35));
    expect(month.last.date, DateTime(2027, 1, 31));
    for (var week = 1; week < 5; week++) {
      final shorter = forecast(week);
      for (var i = 0; i < shorter.length; i++) {
        expect(shorter[i].date, month[i].date);
        expect(shorter[i].reason, month[i].reason);
        expect(
          shorter[i].sessions.map((s) => s.choice.content),
          month[i].sessions.map((s) => s.choice.content),
        );
      }
    }
    expect(month[6].sessions, isEmpty);
    expect(month[6].reason, contains('tomorrow'));
    expect(month[7].scheduled, isTrue);
    expect(month[13].sessions, isEmpty);
    expect(month[14].eventOnly, isTrue);
    expect(month[33].sessions, hasLength(2));
    for (int i = 0; i < 35; i += 7) {
      expect(
        month.getRange(i, i + 7).where((day) => day.sessions.isNotEmpty),
        isNotEmpty,
      );
    }
  });

  test('calendar stress on day seven carries into the next weekly budget', () {
    const manual = CoachAdvice(
      title: 'Rest',
      reason: 'Rest',
      weekTss: 0,
      recommendedTss: 0,
      rides: 0,
      unknownRides: 0,
      rest: true,
      range: CoachRange(15, 25),
      manualRange: true,
    );
    final days = forecastCoachWeek(
      now: now,
      data: data,
      config: const CoachConfiguration(
        preferredDailyMinutes: null,
        weekdayMinutes: {},
      ),
      todayAdvice: manual,
      weeks: 3,
      calendar: {
        coachCalendarDate(now, 6): [hard, hard],
      },
    );
    expect(days[6].sessions, hasLength(2));
    expect(days.getRange(7, 13).expand((d) => d.sessions), isEmpty);
    expect(days.skip(14).expand((d) => d.sessions), isNotEmpty);
  });
}
