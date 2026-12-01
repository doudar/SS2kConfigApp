import 'dart:math' as math;
import 'workout_coach.dart';
import 'workout_coach_recovery.dart';
import 'workout_coach_repository.dart';
import 'workout_lobby_choice.dart';
import 'workout_training_load.dart';

class CoachWeekSession {
  CoachWeekSession(this.choice, {CoachCandidate? candidate}) {
    final metrics = candidate ?? CoachCandidate.fromChoice(choice);
    seconds =
        metrics?.seconds ??
        choice.workout.segments.fold<int>(0, (a, s) => a + s.duration);
    final load = metrics == null
        ? WorkoutTrainingLoad.estimate(choice.workout.segments)
        : null;
    tss = metrics?.tss ?? load?.tss;
    intensity = metrics?.intensity ?? load?.intensity;
    session = metrics?.session;
  }

  final WorkoutLobbyChoice choice;
  late final int seconds;
  late final double? tss, intensity;
  late final CoachSession? session;

  String get effort => switch (session) {
    CoachSession.shortHiit => 'High-intensity intervals',
    CoachSession.longIntervals => 'Sustained intervals',
    _ when intensity == null => 'Self-paced',
    _ when intensity! <= .65 => 'Easy',
    _ when intensity! <= .8 => 'Endurance',
    _ => 'Tempo',
  };
}

class CoachWeekDay {
  const CoachWeekDay(
    this.date,
    this.sessions,
    this.reason,
    this.phase, {
    this.scheduled = false,
    this.timeNote,
  });
  final DateTime date;
  final List<CoachWeekSession> sessions;
  final String reason;
  final CoachPhase phase;
  final bool scheduled;
  final String? timeNote;
  bool get eventOnly => phase == CoachPhase.event && sessions.isEmpty;
  String get emptyDayTitle => eventOnly ? 'Target event' : 'Rest day';
}

DateTime coachCalendarDate(DateTime time, [int days = 0]) =>
    DateTime(time.year, time.month, time.day + days);

/// Preview the draft with the same seven-day prescription shown in the lobby.
/// A daily time preference is available time, so summing it across seven days
/// would count days on which the coach actually schedules rest.
String coachWeeklyTimeEstimate(
  CoachConfiguration config, {
  CoachData? data,
  int? ftp,
  DateTime? now,
  List<WorkoutLobbyChoice> todayCalendar = const [],
  Map<DateTime, List<WorkoutLobbyChoice>> calendar = const {},
}) {
  final date = now ?? DateTime.now();
  final training = data ?? const CoachData(history: [], candidates: []);
  final advice = WorkoutCoach.recommend(
    now: date,
    configuration: config,
    history: training.history,
    candidates: training.candidates,
    wellness: training.wellness,
    powerProfile: training.powerProfile,
    incomplete: training.incomplete,
    ftp: ftp,
    includeAlternatives: false,
  );
  final week = forecastCoachWeek(
    now: date,
    data: training,
    config: config,
    todayAdvice: advice,
    ftp: ftp,
    calendar: {
      if (todayCalendar.isNotEmpty) coachCalendarDate(date): todayCalendar,
      ...calendar,
    },
  );
  final sessions = week.expand((day) => day.sessions);
  final seconds = sessions.fold<int>(0, (sum, s) => sum + s.seconds);
  final extraTime =
      week.any((day) => day.eventOnly) || sessions.any((s) => s.seconds == 0);
  if (seconds == 0 && extraTime) {
    return 'Weekly hours depend on the duration of your event or open-ended ride.';
  }
  final tenths = (seconds / 360).round();
  final hours = tenths % 10 == 0
      ? (tenths ~/ 10).toString()
      : (tenths / 10).toStringAsFixed(1);
  final estimate =
      'About $hours ${tenths == 10 ? 'hour' : 'hours'} of planned riding over the next 7 days.';
  return extraTime
      ? '$estimate Add time for your event or open-ended ride.'
      : estimate;
}

/// Produces an in-memory forecast. Only completed rides establish the rider's
/// capacity; hypothetical rides consume weekly load and recovery room.
List<CoachWeekDay> forecastCoachWeek({
  required DateTime now,
  required CoachData data,
  required CoachConfiguration config,
  required CoachAdvice todayAdvice,
  int weeks = 1,
  int? ftp,
  WorkoutLobbyChoice? todayChoice,
  Map<DateTime, List<WorkoutLobbyChoice>> calendar = const {},
}) {
  final today = coachCalendarDate(now);
  final history = WorkoutCoach.mergeRides(
    data.history.where((r) => !r.start.isAfter(now)).toList(),
  );
  final importedToday =
      todayChoice?.source.contains('INTERVALS.ICU') == true &&
      todayChoice?.source.contains('TODAY') == true;
  final todayRides =
      calendar[today] ??
      [
        if ((todayChoice ?? todayAdvice.candidate?.choice) case final choice?)
          choice,
      ];
  RangeError.checkNotNegative(weeks, 'weeks');
  final days = List.generate(weeks * 7, (i) => coachCalendarDate(today, i));
  if (days.isEmpty) return [];
  final phases = [for (final day in days) config.phaseOn(day)];
  final afterForecast = coachCalendarDate(today, days.length);
  final planned = {
    for (final day in [...days, afterForecast])
      if (calendar[day]?.isNotEmpty == true)
        day: [for (final choice in calendar[day]!) CoachWeekSession(choice)],
  };
  bool flexibleMonday(DateTime day) =>
      config.prefersFlexibleRestOn(day) &&
      config.ambition == CoachAmbition.stretch;
  bool available(DateTime day) =>
      config.preferredMinutesOn(day) != 0 || flexibleMonday(day);
  final selected = <int>{
    if (todayRides.isNotEmpty && (importedToday || available(today))) 0,
    for (var i = 0; i < days.length; i++)
      if (planned.containsKey(days[i]) || phases[i] == CoachPhase.event) i,
  };
  bool preparationDay(int i) {
    final tomorrow = coachCalendarDate(today, i + 1);
    return config.phaseOn(tomorrow) == CoachPhase.event ||
        (planned[tomorrow] ?? const <CoachWeekSession>[]).any(
          (s) =>
              s.session == CoachSession.shortHiit ||
              s.session == CoachSession.longIntervals,
        );
  }

  // Use actual riding days, including multiple rides on one day only once.
  final recentDays = <DateTime>{
    for (final ride in history)
      if (!ride.start.isAfter(now) &&
          !ride.start.isBefore(coachCalendarDate(today, -27)))
        coachCalendarDate(ride.start.toLocal()),
  };
  DateTime utcDate(DateTime d) => DateTime.utc(d.year, d.month, d.day);
  var typical = 3;
  if (recentDays.isNotEmpty) {
    final first = recentDays.reduce((a, b) => a.isBefore(b) ? a : b);
    final span = utcDate(today).difference(utcDate(first)).inDays + 1;
    final weeksObserved = (span / 7).ceil().clamp(1, 4);
    typical = (recentDays.length / weeksObserved).round().clamp(1, 6);
  }
  // Push further can add one riding day to an established routine. Recovery
  // phases and incomplete history keep their usual frequency; each selected
  // day still passes the same load and readiness checks as today's suggestion.
  final establishedWeeks = recentDays
      .map((d) => utcDate(today).difference(utcDate(d)).inDays ~/ 7)
      .toSet()
      .length;
  void selectWeek(int start) {
    final end = start + 7;
    final progressiveWeek =
        config.ambition == CoachAmbition.stretch &&
        !data.incomplete &&
        typical >= 3 &&
        establishedWeeks >= 3 &&
        phases
            .getRange(start, end)
            .every(
              (p) => const {
                CoachPhase.normal,
                CoachPhase.qualityBlock,
                CoachPhase.earlyIntensity,
                CoachPhase.enduranceBuild,
              }.contains(p),
            );
    final frequency = config.principle == CoachPrinciple.recoveryFirst
        ? math.min(typical, 3)
        : math.min(6, typical + (progressiveWeek ? 1 : 0));

    // Spread unscheduled rides around calendar commitments; use established
    // weekday habits to break equally spaced choices. Reserve a weekly rest day.
    bool inWeek(int i) => i >= start && i < end;
    bool reservedOrSelected(int i) {
      if (i < end) return selected.contains(i);
      final day = coachCalendarDate(today, i);
      return planned.containsKey(day) ||
          config.phaseOn(day) == CoachPhase.event;
    }

    while (selected.where(inWeek).length < frequency) {
      final open = [
        for (var i = math.max(1, start); i < end; i++)
          if (!selected.contains(i) &&
              !preparationDay(i) &&
              available(days[i]) &&
              !(flexibleMonday(days[i]) && selected.contains(i - 1)) &&
              !(flexibleMonday(coachCalendarDate(today, i + 1)) &&
                  reservedOrSelected(i + 1)))
            i,
      ];
      if (open.isEmpty) break;
      int score(int i) {
        final nearby = selected.where((j) => j >= start - 7 && j < end);
        final distance = nearby.isEmpty
            ? 1
            : nearby
                  .map(
                    (j) => start == 0
                        ? math.min((i - j).abs(), 7 - (i - j).abs())
                        : (i - j).abs(),
                  )
                  .reduce(math.min);
        final habitual = recentDays
            .where((d) => d.weekday == days[i].weekday)
            .length;
        // Among equally spaced days, avoid inserting a third consecutive ride
        // between two sessions when another day is available.
        final adjacent = [
          start == 0 ? (i + 6) % 7 : i - 1,
          start == 0 ? (i + 1) % 7 : i + 1,
        ].where(reservedOrSelected).length;
        return 100 * distance - 10 * adjacent + habitual;
      }

      selected.add(open.reduce((a, b) => score(b) > score(a) ? b : a));
    }
  }

  final result = <CoachWeekDay>[];
  final projected = <CoachRide>[];
  final wellness = data.wellness
      ?.where((row) => row.day == today && row.hasFitness)
      .lastOrNull;
  double? fitness = wellness?.fitness, fatigue = wellness?.fatigueLoad;
  for (var i = 0; i < days.length; i++) {
    if (i % 7 == 0) selectWeek(i);
    final date = days[i];
    final moment = DateTime(
      date.year,
      date.month,
      date.day,
      now.hour,
      now.minute,
      now.second,
    );
    final scheduled = planned[date];
    final todayCalendar = i == 0 && importedToday;
    final sessions = <CoachWeekSession>[];
    late String reason;
    if (scheduled != null && scheduled.isNotEmpty) {
      sessions.addAll(scheduled);
      reason = 'Scheduled on your Intervals.icu calendar.';
    } else if (phases[i] == CoachPhase.event && !todayCalendar) {
      reason =
          'Ride your target event. Its duration and training load will be included once your ride is recorded.';
    } else if (!available(date) && !todayCalendar) {
      reason = config.prefersFlexibleRestOn(date)
          ? (i == 0 ? todayAdvice.reason : 'Monday is your usual rest day.')
          : 'You set this weekday as a rest day.';
    } else if (i == 0) {
      for (final choice in todayRides) {
        sessions.add(
          CoachWeekSession(
            choice,
            candidate: choice.content == todayAdvice.candidate?.choice.content
                ? todayAdvice.candidate
                : null,
          ),
        );
      }
      reason = todayCalendar
          ? 'Scheduled on your Intervals.icu calendar.'
          : todayAdvice.reason;
    } else if (selected.contains(i)) {
      final advice = WorkoutCoach.recommend(
        now: moment,
        configuration: config,
        history: history,
        projectedRides: projected,
        historyAsOf: now,
        recentWorkoutNames: {
          for (final day in result.skip(math.max(0, result.length - 7)))
            for (final session in day.sessions) session.choice.name,
          for (final day in days.getRange(i, i - i % 7 + 7))
            for (final session in planned[day] ?? const <CoachWeekSession>[])
              session.choice.name,
        },
        includeAlternatives: false,
        powerProfile: data.powerProfile,
        ftp: ftp,
        target: todayAdvice.manualRange ? todayAdvice.range : null,
        candidates: data.candidates,
        wellness: fitness == null || fatigue == null
            ? null
            : [
                CoachWellness(
                  day: date,
                  fitness: fitness,
                  fatigueLoad: fatigue,
                ),
              ],
        incomplete: data.incomplete,
      );
      if (advice.candidate case final candidate?) {
        sessions.add(CoachWeekSession(candidate.choice, candidate: candidate));
      }
      reason = advice.reason.replaceFirst(
        'Intervals.icu shows',
        'The projected training load suggests',
      );
    } else if (preparationDay(i)) {
      reason = 'Take the day off the bike ahead of tomorrow’s planned effort.';
    } else {
      reason = 'Recovery between this week’s rides.';
    }
    final isScheduled = scheduled?.isNotEmpty == true || todayCalendar;
    result.add(
      CoachWeekDay(
        date,
        sessions,
        reason,
        phases[i],
        scheduled: isScheduled,
        timeNote: isScheduled
            ? config.calendarTimeNote(
                date,
                history,
                sessions.map((s) => s.seconds),
              )
            : null,
      ),
    );

    var dailyTss = 0.0;
    if (result.last.eventOnly) {
      projected.add(
        CoachRide(
          id: 'event-$date',
          start: moment,
          seconds: 0,
          tss: null,
          estimated: true,
        ),
      );
      fitness = null;
      fatigue = null;
    }
    if (sessions.isEmpty && !result.last.eventOnly) selected.remove(i);
    for (final session in sessions) {
      projected.add(
        CoachRide(
          id: 'forecast-${date.toIso8601String()}-${projected.length}',
          start: moment,
          seconds: session.seconds,
          tss: session.tss,
          estimated: true,
          hasQualityEfforts:
              session.session == CoachSession.longIntervals ||
              session.session == CoachSession.shortHiit,
          hasHighIntensityEfforts: session.session == CoachSession.shortHiit,
        ),
      );
      if (session.tss == null) {
        fitness = null;
        fatigue = null;
      } else {
        dailyTss += session.tss!;
      }
    }
    // Today's imported load model already includes completed activities. Add
    // the proposed training, then decay to tomorrow before the next workout.
    if (fitness != null && fatigue != null) {
      fitness = (fitness + dailyTss / 42) * (41 / 42);
      fatigue = (fatigue + dailyTss / 7) * (6 / 7);
    }
  }
  return result;
}
