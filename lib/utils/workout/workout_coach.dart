import 'dart:math' as math;
import 'workout_lobby_choice.dart';
import 'workout_parser.dart';
import 'workout_coach_recovery.dart';
import 'workout_training_load.dart';
export 'workout_training_load.dart' show normalizedPower;
part 'workout_coach_generator.dart';

enum CoachGoal {
  consistent('Stay consistent'),
  endurance('Build endurance'),
  performance('Improve performance'),
  returning('Ease back in');

  const CoachGoal(this.label);
  final String label;
}

class CoachRide {
  const CoachRide({
    required this.id,
    required this.start,
    required this.seconds,
    required this.tss,
    this.estimated = false,
    this.remote = false,
    this.hasQualityEfforts = false,
  });
  final String id;
  final DateTime start;
  final int seconds;
  final double? tss;
  final bool estimated, remote;

  /// Recorded work near or above threshold, including low-average interval rides.
  final bool hasQualityEfforts;
  Map<String, dynamic> toJson() => {
    'id': id,
    'start': start.toIso8601String(),
    'seconds': seconds,
    'tss': tss,
    'estimated': estimated,
    'remote': remote,
    if (hasQualityEfforts) 'hasQualityEfforts': true,
  };
  factory CoachRide.fromJson(Map<String, dynamic> value) => CoachRide(
    id: value['id'] as String,
    start: DateTime.parse(value['start'] as String),
    seconds: (value['seconds'] as num).toInt(),
    tss: (value['tss'] as num?)?.toDouble(),
    estimated: value['estimated'] == true,
    remote: value['remote'] == true,
    hasQualityEfforts: value['hasQualityEfforts'] == true,
  );
}

class CoachRange {
  const CoachRange(this.low, this.high);
  final double low, high;
  bool get valid =>
      low.isFinite && high.isFinite && low >= 0 && high > low && high <= 10000;
}

class CoachCandidate {
  CoachCandidate(this.choice, this.seconds, this.tss, this.intensity);
  final WorkoutLobbyChoice choice;
  final int seconds;
  final double tss, intensity;
  late final bool hasVariedMainSet = _hasVariedMainSet();

  /// Look for a meaningful power change during the work itself. Cadence cues,
  /// a single spike, and bookending a constant effort do not change its shape.
  bool _hasVariedMainSet() {
    final segments = choice.workout.segments.where(
      (s) => s.type != SegmentType.warmup && s.type != SegmentType.cooldown,
    );
    final duration = segments.fold<int>(0, (total, s) => total + s.duration);
    if (duration == 0) return false;
    // A single plateau between easier bookends is still a flat main set,
    // even when each part is encoded as several adjacent steady steps.
    final plateaus = <double>[];
    for (final segment in segments) {
      if (segment.isRamp) break;
      if (plateaus.isEmpty || (segment.powerLow - plateaus.last).abs() >= .02) {
        plateaus.add(segment.powerLow);
      }
    }
    if (plateaus.length == 3 &&
        !segments.any((s) => s.isRamp) &&
        plateaus[1] > plateaus.first &&
        plateaus[1] > plateaus.last) {
      return false;
    }
    // Some files encode warmup and cooldown as ordinary steady-state steps.
    // Check the central 80% and weight each power level by time spent there.
    final levels = <(double, double)>[];
    var elapsed = 0;
    for (final segment in segments) {
      final start = math.max(0.0, duration * .1 - elapsed);
      final end = math.min(
        segment.duration.toDouble(),
        duration * .9 - elapsed,
      );
      elapsed += segment.duration;
      if (end <= start) continue;
      // Midpoints approximate a linear ramp, while preserving the exact
      // duration of short on/off repetitions that a fixed sample rate can miss.
      final slices = segment.isRamp ? 10 : 1;
      final slice = (end - start) / slices;
      for (var i = 0; i < slices; i++) {
        final time = (start + (i + .5) * slice).floor();
        levels.add((segment.getPowerAtTime(time), slice));
      }
    }
    levels.sort((a, b) => a.$1.compareTo(b.$1));
    final middleSeconds = duration * .8;
    double? low;
    var secondsAtOrBelow = 0.0;
    for (final (power, seconds) in levels) {
      secondsAtOrBelow += seconds;
      if (secondsAtOrBelow >= middleSeconds * .1) low ??= power;
      if (secondsAtOrBelow >= middleSeconds * .9) {
        return power - low! >= .06 - 1e-9;
      }
    }
    return false;
  }

  double get peakIntensity => choice.workout.segments.fold<double>(
    0,
    (peak, segment) => math.max(peak, segment.maxPower),
  );

  /// Classify the prescribed work, not its average intensity: recovery between
  /// hard repetitions can make a HIIT session look like an endurance ride.
  CoachSession get session {
    var shortHard = 0;
    var longHard = 0;
    var sustained = 0;
    var workSeconds = 0;
    var aboveThreshold = 0;
    void finishEffort() {
      if (workSeconds <= 120) {
        shortHard += aboveThreshold;
      } else {
        longHard += aboveThreshold;
        if (workSeconds >= 180) sustained += workSeconds;
      }
      workSeconds = 0;
      aboveThreshold = 0;
    }

    for (final segment in choice.workout.segments) {
      final power = segment.minPower;
      if (power >= .85 &&
          segment.type != SegmentType.warmup &&
          segment.type != SegmentType.cooldown) {
        // Adjacent threshold steps form one sustained effort, even when an
        // over-under workout encodes each power change as a short interval.
        workSeconds += segment.duration;
        if (power >= 1.05) aboveThreshold += segment.duration;
      } else {
        finishEffort();
      }
    }
    finishEffort();
    if (shortHard >= 180) return CoachSession.shortHiit;
    if (longHard >= 480 || sustained >= 600) {
      return CoachSession.longIntervals;
    }
    return CoachSession.steady;
  }

  static CoachCandidate? fromChoice(WorkoutLobbyChoice choice) {
    final segments = choice.workout.segments;
    final seconds = segments.fold<int>(0, (sum, s) => sum + s.duration);
    // Open-ended or self-paced efforts have no reliable planned TSS.
    if (seconds < 300 ||
        seconds > 4 * 3600 ||
        segments.any(
          (s) =>
              s.duration <= 0 ||
              s.type == SegmentType.freeRide ||
              s.type == SegmentType.maxEffort,
        ))
      return null;
    final load = WorkoutTrainingLoad.estimate(segments);
    if (load == null || load.intensity <= 0 || load.intensity > 2) return null;
    return CoachCandidate(choice, seconds, load.tss, load.intensity);
  }
}

enum CoachSession { steady, longIntervals, shortHiit }

class CoachAdvice {
  const CoachAdvice({
    required this.title,
    required this.reason,
    required this.weekTss,
    required this.recommendedTss,
    required this.rides,
    required this.unknownRides,
    this.range,
    this.candidate,
    this.alternatives = const [],
    this.rest = false,
    this.estimated = false,
    this.manualRange = false,
    this.recoveryNote,
  });
  final String title, reason;
  final String? recoveryNote;
  final double weekTss;

  /// Target load for the next session today, independent of the chosen workout.
  /// Zero means rest; this does not include training already completed today.
  final double recommendedTss;
  final int rides, unknownRides;
  final CoachRange? range;
  final CoachCandidate? candidate;

  /// Eligible substitutes within 10% of the original suggestion's TSS.
  final List<CoachCandidate> alternatives;
  final bool rest, estimated, manualRange;
}

class WorkoutCoach {
  /// Prefer Intervals' measured load when a saved local ride was also uploaded.
  static List<CoachRide> mergeRides(List<CoachRide> rides) {
    final ordered = [...rides]
      ..sort((a, b) {
        if ((a.tss == null) != (b.tss == null)) return a.tss == null ? 1 : -1;
        return (b.remote ? 1 : 0).compareTo(a.remote ? 1 : 0);
      });
    final result = <CoachRide>[];
    for (final ride in ordered) {
      final duplicate = result.indexWhere(
        (other) =>
            other.id == ride.id ||
            (!(other.remote && ride.remote) &&
                other.start.difference(ride.start).inSeconds.abs() <= 60 &&
                (other.seconds - ride.seconds).abs() <=
                    math.max(30, ride.seconds * .03)),
      );
      if (duplicate >= 0) {
        final kept = result[duplicate];
        if (ride.hasQualityEfforts && !kept.hasQualityEfforts) {
          result[duplicate] = CoachRide(
            id: kept.id,
            start: kept.start,
            seconds: kept.seconds,
            tss: kept.tss,
            estimated: kept.estimated,
            remote: kept.remote,
            hasQualityEfforts: true,
          );
        }
        continue;
      }
      result.add(ride);
    }
    return result;
  }

  // Use measured efforts when available. With summary-only rides, infer
  // sustained intensity from load and duration (TSS = hours × IF² × 100).
  static bool _isQualityRide(CoachRide ride) =>
      ride.hasQualityEfforts ||
      (ride.seconds >= 1200 &&
          ride.tss != null &&
          ride.tss! * 36 / ride.seconds >= .83 * .83);

  static CoachRange? _weeklyRange(
    List<CoachRide> rides,
    DateTime now,
    CoachGoal goal,
  ) {
    final weeks = List<double>.filled(4, 0);
    var sessions = 0;
    for (final ride in rides) {
      final bucket = now.difference(ride.start).inDays ~/ 7 - 1;
      if (bucket < 0 || bucket >= weeks.length) continue;
      if (ride.tss == null) return null;
      weeks[bucket] += ride.tss!;
      sessions++;
    }
    if (sessions < 6 || weeks.where((load) => load > 0).length < 3) {
      return null;
    }
    // The median keeps a single race week from setting next week's budget.
    weeks.sort();
    final typicalWeek = (weeks[1] + weeks[2]) / 2;
    final factors = switch (goal) {
      CoachGoal.returning => (.65, .85),
      CoachGoal.consistent => (.90, 1.05),
      CoachGoal.endurance => (1.0, 1.10),
      CoachGoal.performance => (1.0, 1.12),
    };
    return CoachRange(typicalWeek * factors.$1, typicalWeek * factors.$2);
  }

  static CoachAdvice recommend({
    required List<CoachRide> history,
    required List<CoachCandidate> candidates,
    required DateTime now,
    CoachGoal goal = CoachGoal.consistent,
    CoachRange? target,
    bool incomplete = false,
    List<CoachWellness>? wellness,
  }) {
    final recovery = wellness == null
        ? null
        : CoachRecovery.assess(
            wellness,
            now,
            formEaseThreshold: switch (goal) {
              CoachGoal.returning => -.1,
              CoachGoal.consistent => -.2,
              CoachGoal.endurance => -.25,
              CoachGoal.performance => -.3,
            },
          );
    final rides = mergeRides(history)
        .where(
          (r) =>
              !r.start.isAfter(now) &&
              r.start.isAfter(now.subtract(const Duration(days: 35))),
        )
        .toList();
    final week = rides
        .where((r) => r.start.isAfter(now.subtract(const Duration(days: 7))))
        .toList();
    final total = week.fold<double>(0, (sum, r) => sum + (r.tss ?? 0));
    final unknown = week.where((r) => r.tss == null).length;
    final manual = target?.valid ?? false;
    // Current CTL/ATL already model accumulated load. A simple weekly average
    // is a fallback, not another ceiling that can veto that model.
    final useFitnessModel = !manual && (recovery?.fitness ?? 0) > 0;
    if (!manual) target = incomplete ? null : _weeklyRange(rides, now, goal);
    final loads =
        rides
            .map((ride) => ride.tss)
            .whereType<double>()
            .where((load) => load > 0)
            .toList()
          ..sort();
    final middle = loads.length ~/ 2;
    final usualLoad = loads.isEmpty
        ? (recovery?.fitness ?? 30.0)
        : (loads[middle] + loads[(loads.length - 1) ~/ 2]) / 2;
    final lastDay = week
        .where((r) => r.start.isAfter(now.subtract(const Duration(hours: 24))))
        .fold<double>(0, (sum, r) => sum + (r.tss ?? 0));
    final established = loads.length >= 3 || useFitnessModel;
    final recentHard =
        lastDay >= (established ? (usualLoad * 1.8).clamp(90.0, 150.0) : 100);
    final recentLoad =
        lastDay >= (established ? (usualLoad * .95).clamp(45.0, 85.0) : 50);
    final quality = week.where(_isQualityRide).toList()
      ..sort((a, b) => b.start.compareTo(a.start));
    final hardRecently =
        quality.isNotEmpty &&
        quality.first.start
            .add(Duration(seconds: quality.first.seconds))
            .isAfter(now.subtract(const Duration(hours: 48)));
    final remaining = useFitnessModel || target == null
        ? double.infinity
        : math.max(0.0, target.high - total);
    // A user-selected range is a budget. An inferred ceiling calls for light
    // riding while earlier sessions move out of the rolling window.
    final manualBudgetSpent = manual && remaining < 5;
    final rest = recentHard || recovery?.rest == true || manualBudgetSpent;
    final atCeiling = remaining == 0;
    final nearCeiling =
        target != null &&
        !useFitnessModel &&
        ((total >= target.low && total > 0) || remaining < 25);
    final uncertain = !useFitnessModel && (incomplete || unknown > 0);
    final returningFromBreak =
        !useFitnessModel &&
        rides.any((ride) => now.difference(ride.start).inDays >= 14) &&
        rides.where((ride) => now.difference(ride.start).inDays < 14).length <
            2;
    final easy =
        rest ||
        usualLoad < 10 ||
        recovery?.easeOff == true ||
        recentLoad ||
        hardRecently ||
        uncertain ||
        atCeiling ||
        nearCeiling ||
        goal == CoachGoal.returning ||
        returningFromBreak ||
        (!useFitnessModel && (target == null || loads.length < 3));

    final day =
        DateTime.utc(now.year, now.month, now.day).millisecondsSinceEpoch ~/
        Duration.millisecondsPerDay;
    // A second quality day requires aerobic work between demanding sessions.
    // Missing load summaries cannot establish that those rides were easy.
    final aerobicSinceQuality = week.any(
      (ride) =>
          (quality.isEmpty || ride.start.isAfter(quality.first.start)) &&
          ride.seconds >= 1800 &&
          ride.tss != null &&
          !_isQualityRide(ride),
    );
    final canDoQuality =
        !easy &&
        unknown == 0 &&
        !incomplete &&
        loads.isNotEmpty &&
        usualLoad >= 28 &&
        (quality.isEmpty ||
            (goal == CoachGoal.performance &&
                quality.length == 1 &&
                aerobicSinceQuality &&
                week.length >= 3));
    final preferredSession = switch (goal) {
      CoachGoal.performance when canDoQuality =>
        (day + quality.length).isEven
            ? CoachSession.shortHiit
            : CoachSession.longIntervals,
      CoachGoal.endurance when canDoQuality && aerobicSinceQuality =>
        CoachSession.longIntervals,
      CoachGoal.consistent when canDoQuality && day.isEven =>
        CoachSession.longIntervals,
      _ => CoachSession.steady,
    };

    final (
      preferredIntensity,
      maxIntensity,
      maxPeak,
    ) = switch (preferredSession) {
      _ when easy => (.56, .65, .70),
      CoachSession.steady => (.70, .80, .80),
      CoachSession.longIntervals when goal == CoachGoal.performance => (
        .86,
        .96,
        1.08,
      ),
      CoachSession.longIntervals => (.79, .89, .95),
      CoachSession.shortHiit => (.84, .96, 1.25),
    };
    final maxSeconds = easy
        ? 2700
        : goal == CoachGoal.endurance
        ? 9000
        : 7200;
    // Size the session from a typical completed ride. Goal changes the dose.
    // Fatigue and the remaining budget can only reduce it.
    final progression = switch (goal) {
      CoachGoal.performance when canDoQuality => 1.38,
      CoachGoal.endurance => 1.30,
      _ => 1.15,
    };
    // Grow beyond a frequently tolerated larger ride by at most one fifth.
    // Rounding down the percentile excludes a single exceptional ride.
    final upperLoad = loads.length < 2
        ? usualLoad
        : loads[((loads.length - 1) * .8).floor()];
    final progressionLimit = easy ? double.infinity : upperLoad * 1.20;
    final sessionLoad = easy
        ? (loads.isEmpty && !useFitnessModel
              ? 20.0
              : (usualLoad * .45).clamp(3.0, 23.0))
        : (usualLoad * progression).clamp(5.0, 140.0);
    // Include warm-up and rests when translating the duration limit into TSS.
    final tssPerMinute = switch (preferredSession) {
      _ when easy => .51,
      CoachSession.steady => .79,
      CoachSession.longIntervals when goal == CoachGoal.performance => 1.07,
      _ => 1.00,
    };
    final maxTss = math.min(
      math.min(
        progressionLimit,
        math.min(sessionLoad * 1.1, maxSeconds / 60 * tssPerMinute),
      ),
      manual || !easy ? remaining : double.infinity,
    );
    final desired = math.min(sessionLoad, maxTss);
    double score(CoachCandidate candidate) =>
        (candidate.tss - desired).abs() / desired +
        (candidate.intensity - preferredIntensity).abs();
    // A similar TSS can come from very different sessions. Match the planned
    // stimulus and its safety bounds before comparing estimated load.
    final matching =
        rest
              ? <CoachCandidate>[]
              : candidates
                    .where(
                      (c) =>
                          c.tss <= maxTss &&
                          (c.tss - desired).abs() <= desired * .10 &&
                          c.seconds <= maxSeconds &&
                          c.intensity <= maxIntensity &&
                          c.peakIntensity <= maxPeak &&
                          c.session == preferredSession &&
                          c.hasVariedMainSet,
                    )
                    .toList()
          ..sort((a, b) => score(a).compareTo(score(b)));
    CoachCandidate? selected;
    if (matching.isNotEmpty) {
      final best = score(matching.first);
      final close = matching.where((c) => score(c) <= best + .05).toList()
        ..sort((a, b) => a.choice.name.compareTo(b.choice.name));
      final rotation =
          goal == CoachGoal.performance &&
              preferredSession != CoachSession.steady
          ? day ~/ 2
          : day;
      selected = close[rotation % close.length];
    } else if (!rest) {
      selected = generateCoachWorkout(
        session: preferredSession,
        goal: goal,
        easy: easy,
        targetTss: desired,
        maxTss: maxTss,
        maxSeconds: maxSeconds,
        maxIntensity: maxIntensity,
        maxPeak: maxPeak,
        variation: day,
      );
    }
    final noMatch = !rest && selected == null;
    final seen = <String>{if (selected != null) selected.choice.content};
    final alternatives = <CoachCandidate>[
      if (selected != null)
        for (final candidate in matching)
          if ((candidate.tss - selected.tss).abs() <= selected.tss * .1 &&
              seen.add(candidate.choice.content))
            candidate,
    ];
    return CoachAdvice(
      title: rest
          ? 'Take a rest day'
          : noMatch
          ? 'Explore a different ride'
          : easy
          ? 'Keep it comfortable'
          : switch (preferredSession) {
              CoachSession.shortHiit => 'Build high-end power',
              CoachSession.longIntervals => 'Build sustained power',
              CoachSession.steady => 'Build aerobic endurance',
            },
      reason: recovery?.rest == true
          ? recovery!.reason!
          : recentHard
          ? 'You have accumulated substantial training load in the last 24 hours. Favor recovery today.'
          : manualBudgetSpent
          ? 'You have less than 5 TSS left in your chosen weekly range. Take today to recover.'
          : noMatch
          ? 'No available workout fits today’s suggested effort. Browse for a shorter or gentler ride.'
          : recovery?.easeOff == true
          ? recovery!.reason!
          : atCeiling || nearCeiling
          ? 'You are near your weekly training load target. Ride easily today and let that work settle.'
          : recentLoad
          ? 'You have already put in a solid ride in the last 24 hours. Keep the next session easy.'
          : hardRecently
          ? 'You completed a harder ride within the last two days. Spin easily between quality sessions.'
          : uncertain
          ? 'Some recent ride data is unavailable. An easy session is a better starting point for now.'
          : goal == CoachGoal.returning || returningFromBreak
          ? 'Rebuild your routine with gentle changes of pace before adding harder efforts.'
          : usualLoad < 10
          ? 'Start with a short spin. Gentle changes of pace keep the load close to your recent training.'
          : easy
          ? 'We are still learning your routine. Start comfortably while you build up a few weeks of ride history.'
          : '${useFitnessModel ? 'Your current fitness and fatigue leave' : 'Your recent training load leaves'} room for about ${desired.round()} TSS. '
                '${switch (preferredSession) {
                  CoachSession.shortHiit => 'Short, hard repetitions develop high-end power, with easy riding between efforts.',
                  CoachSession.longIntervals => 'Sustained intervals build the power you can hold for longer efforts.',
                  CoachSession.steady when quality.isNotEmpty => 'You already have quality work this week. Extend your aerobic endurance with controlled changes of pace.',
                  CoachSession.steady => 'Accumulate aerobic riding time with controlled changes of pace.',
                }}',
      weekTss: total,
      recommendedTss: rest ? 0 : desired,
      rides: week.length,
      unknownRides: unknown,
      range: target,
      candidate: selected,
      alternatives: alternatives,
      rest: rest,
      estimated: week.any((r) => r.estimated),
      manualRange: manual,
      recoveryNote: recovery?.note,
    );
  }
}
