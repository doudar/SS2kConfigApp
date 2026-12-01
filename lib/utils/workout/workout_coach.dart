import 'dart:math' as math;
import 'workout_lobby_choice.dart';
import 'workout_parser.dart';
import 'workout_coach_recovery.dart';
import 'workout_training_load.dart';
import 'coach_power_profile.dart';
import 'coach_session.dart';
export 'coach_session.dart';
import 'coach_execution_result.dart';
import 'coach_prescription_profile.dart';
export 'coach_execution_result.dart'
    show CoachExecutionResult, CoachExecutionStatus;
export 'coach_prescription_profile.dart';
export 'workout_training_load.dart' show normalizedPower;
part 'workout_coach_generator.dart';
part 'coach_configuration.dart';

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
    this.hasHighIntensityEfforts = false,
    this.rpe,
    this.execution,
  });
  final String id;
  final DateTime start;
  final int seconds;
  final double? tss;
  final bool estimated, remote;

  /// Rider-reported session exertion on the 1–10 scale.
  final double? rpe;
  final CoachExecutionResult? execution;

  /// Recorded work near or above threshold, including low-average interval rides.
  final bool hasQualityEfforts;

  /// At least three minutes above threshold in the recorded power samples.
  final bool hasHighIntensityEfforts;
  Map<String, dynamic> toJson() => {
    'id': id,
    'start': start.toIso8601String(),
    'seconds': seconds,
    'tss': tss,
    'estimated': estimated,
    'remote': remote,
    if (hasQualityEfforts) 'hasQualityEfforts': true,
    if (hasHighIntensityEfforts) 'hasHighIntensityEfforts': true,
    if (rpe != null) 'rpe': rpe,
    if (execution != null) 'execution': execution!.toJson(),
  };
  factory CoachRide.fromJson(Map<String, dynamic> value) => CoachRide(
    id: value['id'] as String,
    start: DateTime.parse(value['start'] as String),
    seconds: (value['seconds'] as num).toInt(),
    tss: (value['tss'] as num?)?.toDouble(),
    estimated: value['estimated'] == true,
    remote: value['remote'] == true,
    hasQualityEfforts: value['hasQualityEfforts'] == true,
    hasHighIntensityEfforts: value['hasHighIntensityEfforts'] == true,
    rpe: (value['rpe'] as num?)?.toDouble(),
    execution: CoachExecutionResult.fromJson(value['execution']),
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
  late final bool hasSweetSpotSet =
      choice.workout.segments
          .where(
            (step) =>
                step.type != SegmentType.warmup &&
                step.type != SegmentType.cooldown &&
                step.minPower >= .88 &&
                step.maxPower <= .94,
          )
          .fold<int>(0, (seconds, step) => seconds + step.duration) >=
      600;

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

  late final int intervalWorkSeconds = CoachExecutionResult.intervalWorkSeconds(
    choice.workout.segments,
  );

  late final CoachSession session = CoachSession.fromSegments(
    choice.workout.segments,
  );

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
        if ((ride.hasQualityEfforts && !kept.hasQualityEfforts) ||
            (ride.hasHighIntensityEfforts && !kept.hasHighIntensityEfforts) ||
            (kept.execution == null && ride.execution != null) ||
            (kept.rpe == null && ride.rpe != null)) {
          result[duplicate] = CoachRide(
            id: kept.id,
            start: kept.start,
            seconds: kept.seconds,
            tss: kept.tss,
            estimated: kept.estimated,
            remote: kept.remote,
            hasQualityEfforts: kept.hasQualityEfforts || ride.hasQualityEfforts,
            hasHighIntensityEfforts:
                kept.hasHighIntensityEfforts || ride.hasHighIntensityEfforts,
            rpe: kept.rpe ?? ride.rpe,
            execution: kept.execution ?? ride.execution,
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
      ride.hasHighIntensityEfforts ||
      (ride.seconds >= 1200 &&
          ride.tss != null &&
          ride.tss! * 36 / ride.seconds >= .83 * .83);

  // A sustained threshold ride is demanding, but does not demonstrate that
  // the rider has trained above threshold. Keep that distinction in rotation.
  static bool _isHighIntensityRide(CoachRide ride) =>
      ride.hasHighIntensityEfforts ||
      (ride.seconds >= 1200 &&
          ride.tss != null &&
          ride.tss! * 36 / ride.seconds >= 1.05 * 1.05);

  /// Use one recent interval attempt. An intervening demanding ride consumes
  /// that opportunity, including a hypothetical quality day in a forecast.
  static CoachExecutionResult? _lastIntervalResult(
    List<CoachRide> rides,
    List<CoachRide> projected,
    CoachSession session,
    DateTime now,
  ) {
    if (session == CoachSession.steady) return null;
    final relevant =
        rides
            .where(
              (r) =>
                  r.start.isAfter(now.subtract(const Duration(days: 10))) &&
                  (_isQualityRide(r) ||
                      (r.execution?.prescribedSession ?? CoachSession.steady) !=
                          CoachSession.steady),
            )
            .toList()
          ..sort((a, b) => b.start.compareTo(a.start));
    final last = relevant.firstOrNull;
    final result = last?.execution;
    if (last == null ||
        result == null ||
        result.plannedWorkSeconds <= 0 ||
        result.unknownIntervals > 0 ||
        result.prescribedSession != session ||
        (result.status != CoachExecutionStatus.completed &&
            result.status != CoachExecutionStatus.partial) ||
        projected.any(
          (r) =>
              r.start.isAfter(last.start) &&
              !r.start.isAfter(now) &&
              _isQualityRide(r),
        ))
      return null;
    return result;
  }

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
    DateTime? historyAsOf,
    CoachGoal goal = CoachGoal.consistent,
    CoachConfiguration? configuration,
    List<CoachRide> projectedRides = const [],
    Set<String> recentWorkoutNames = const {},
    bool includeAlternatives = true,
    CoachPowerProfile? powerProfile,
    int? ftp,
    CoachRange? target,
    bool incomplete = false,
    List<CoachWellness>? wellness,
  }) {
    goal = configuration?.goal ?? goal;
    // Future slots share the rider's observed baseline. Simulated rides affect
    // the rolling load and spacing without becoming evidence of new capacity.
    final asOf = historyAsOf == null || historyAsOf.isAfter(now)
        ? now
        : historyAsOf;
    final phase = configuration?.phaseOn(now) ?? CoachPhase.normal;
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
              !r.start.isAfter(asOf) &&
              r.start.isAfter(asOf.subtract(const Duration(days: 35))),
        )
        .toList();
    // Forecasts consume load and recovery time. Only completed rides establish
    // what the rider has demonstrated they can tolerate.
    final training = projectedRides.isEmpty
        ? rides
        : [
            ...rides,
            ...projectedRides.where((ride) => !ride.start.isAfter(now)),
          ];
    final week = training
        .where((r) => r.start.isAfter(now.subtract(const Duration(days: 7))))
        .toList();
    final total = week.fold<double>(0, (sum, r) => sum + (r.tss ?? 0));
    final unknown = week.where((r) => r.tss == null).length;
    final manual = target?.valid ?? false;
    // Current CTL/ATL already model accumulated load. A simple weekly average
    // is a fallback, not another ceiling that can veto that model.
    final useFitnessModel = !manual && (recovery?.fitness ?? 0) > 0;
    if (!manual) target = incomplete ? null : _weeklyRange(rides, asOf, goal);
    if (!manual && configuration != null && target != null) {
      final factor = switch (configuration.ambition) {
        CoachAmbition.maintain => .95,
        CoachAmbition.build => 1.0,
        CoachAmbition.stretch => 1.04,
      };
      target = CoachRange(target.low * factor, target.high * factor);
    }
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
    final qualityBlock =
        phase == CoachPhase.qualityBlock &&
        loads.length >= 8 &&
        configuration?.principle != CoachPrinciple.recoveryFirst &&
        configuration?.ambition != CoachAmbition.maintain;
    final spacingHours =
        configuration?.principle == CoachPrinciple.recoveryFirst
        ? 72
        : qualityBlock
        ? 36
        : 48;
    final hardRecently =
        quality.isNotEmpty &&
        quality.first.start
            .add(Duration(seconds: quality.first.seconds))
            .isAfter(now.subtract(Duration(hours: spacingHours)));
    final paceBudget = configuration?.execution == CoachExecution.tssDriven;
    final remaining = (useFitnessModel && !paceBudget) || target == null
        ? double.infinity
        : math.max(0.0, target.high - total);
    // A user-selected range is a budget. An inferred ceiling calls for light
    // riding while earlier sessions move out of the rolling window.
    final manualBudgetSpent = manual && remaining < 5;
    final atCeiling = remaining == 0;
    final nearCeiling =
        target != null &&
        (!useFitnessModel || paceBudget) &&
        ((total >= target.low && total > 0) || remaining < 25);
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    bool rodeSince(DateTime start) => training.any(
      (r) =>
          r.start.isBefore(today) &&
          (!r.start.isBefore(start) ||
              r.start.add(Duration(seconds: r.seconds)).isAfter(start)),
    );
    // A blank calendar alone cannot establish readiness. Use actual recent
    // riding and the same recovery, phase and load guards as the prescription.
    final movedMondayRest =
        configuration?.prefersFlexibleRestOn(now) == true &&
        configuration!.ambition == CoachAmbition.stretch &&
        configuration.principle != CoachPrinciple.recoveryFirst &&
        established &&
        !incomplete &&
        unknown == 0 &&
        !rodeSince(yesterday) &&
        training.any(
          (r) =>
              r.tss != null &&
              r.start.isBefore(yesterday) &&
              !r.start.isBefore(DateTime(now.year, now.month, now.day - 14)),
        ) &&
        !(recovery?.easeOff ?? false) &&
        !recentHard &&
        !nearCeiling &&
        !manualBudgetSpent &&
        (phase == CoachPhase.normal ||
            phase == CoachPhase.qualityBlock ||
            phase == CoachPhase.earlyIntensity ||
            phase == CoachPhase.enduranceBuild);
    final dailySeconds = configuration?.remainingPreferredSeconds(
      now,
      training,
      useDailyPreference: movedMondayRest,
    );
    // Five minutes is the shortest complete structured workout the coach can load.
    final timeUsed =
        dailySeconds != null && dailySeconds < 300 && phase != CoachPhase.event;
    final rest =
        recentHard || recovery?.rest == true || manualBudgetSpent || timeUsed;
    final eventDay = phase == CoachPhase.event && !rest;
    final uncertain = !useFitnessModel && (incomplete || unknown > 0);
    final returningFromBreak =
        !useFitnessModel &&
        training.any((ride) => now.difference(ride.start).inDays >= 14) &&
        training
                .where((ride) => now.difference(ride.start).inDays < 14)
                .length <
            2;
    final reportedHard =
        configuration?.execution == CoachExecution.autoregulated &&
        week.any(
          (ride) =>
              (ride.rpe ?? 0) >= 8 &&
              ride.start
                  .add(Duration(seconds: ride.seconds))
                  .isAfter(now.subtract(const Duration(hours: 48))),
        );
    double? budgetPerRide;
    if (paceBudget && target != null) {
      final priorDays = rides
          .where(
            (ride) =>
                asOf.difference(ride.start).inDays >= 7 && ride.tss != null,
          )
          .map((r) => CoachConfiguration._day(r.start.toLocal()))
          .toSet()
          .length;
      final done = week
          .map((r) => CoachConfiguration._day(r.start.toLocal()))
          .toSet()
          .length;
      budgetPerRide = math.max(
        5.0,
        remaining / math.max(1, (priorDays / 4).round() - done),
      );
    }
    final easy =
        rest ||
        usualLoad < 10 ||
        recovery?.easeOff == true ||
        recentLoad ||
        hardRecently ||
        reportedHard ||
        (budgetPerRide != null && budgetPerRide < 25) ||
        uncertain ||
        atCeiling ||
        nearCeiling ||
        (goal == CoachGoal.returning && configuration == null) ||
        phase == CoachPhase.recoveryBlock ||
        phase == CoachPhase.transition ||
        returningFromBreak ||
        (!useFitnessModel && (target == null || loads.length < 3));

    final day =
        DateTime.utc(now.year, now.month, now.day).millisecondsSinceEpoch ~/
        Duration.millisecondsPerDay;
    // Allow an aggressive plan a second quality day after an intervening easy
    // ride or two full days off. Missing summaries cannot certify either.
    final aerobicSinceQuality = week.any(
      (ride) =>
          (quality.isEmpty || ride.start.isAfter(quality.first.start)) &&
          ride.seconds >=
              (configuration?.ambition == CoachAmbition.stretch ? 900 : 1800) &&
          ride.tss != null &&
          !_isQualityRide(ride),
    );
    final restedSinceQuality =
        configuration?.ambition == CoachAmbition.stretch &&
        quality.isNotEmpty &&
        !rodeSince(DateTime(now.year, now.month, now.day - 2));
    final canDoQuality =
        !easy &&
        unknown == 0 &&
        !incomplete &&
        loads.isNotEmpty &&
        usualLoad >= 28 &&
        (quality.isEmpty ||
            (qualityBlock && quality.length < 2) ||
            ((goal == CoachGoal.performance ||
                    (configuration != null &&
                        configuration.ambition != CoachAmbition.maintain &&
                        configuration.principle !=
                            CoachPrinciple.recoveryFirst)) &&
                quality.length == 1 &&
                (aerobicSinceQuality || restedSinceQuality) &&
                week.length >= 3));
    final recent = training.where(
      (r) =>
          r.tss != null &&
          r.seconds >= 600 &&
          r.start.isAfter(now.subtract(const Duration(days: 28))),
    );
    final preferredSession =
        configuration?.sessionFor(
          phase: phase,
          ready: canDoQuality,
          recentSessions: recent.length,
          recentQuality: recent.where(_isQualityRide).length,
          recentHighIntensity: recent.where(_isHighIntensityRide).length,
          highIntensityThisWeek: week.any(_isHighIntensityRide),
          aerobicSinceQuality: aerobicSinceQuality,
          dueAfterAerobicWeek:
              configuration.ambition == CoachAmbition.stretch &&
              quality.isEmpty &&
              week
                      .where((r) => r.seconds >= 900 && r.tss != null)
                      .map((r) => CoachConfiguration._day(r.start.toLocal()))
                      .toSet()
                      .length >=
                  3,
        ) ??
        switch (goal) {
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

    final sweetSpot =
        configuration?.methodology == CoachMethodology.sweetSpot &&
        preferredSession == CoachSession.longIntervals;
    final (
      preferredIntensity,
      maxIntensity,
      maxPeak,
    ) = switch (preferredSession) {
      _ when easy => (.56, .65, .70),
      CoachSession.longIntervals when sweetSpot => (.8, .89, .94),
      CoachSession.steady => (.70, .80, .80),
      CoachSession.longIntervals when goal == CoachGoal.performance => (
        .86,
        .96,
        1.08,
      ),
      CoachSession.longIntervals => (.79, .89, .95),
      CoachSession.shortHiit => (.84, .96, 1.25),
    };
    final trainingMaxSeconds = easy
        ? 2700
        : phase == CoachPhase.earlyIntensity
        ? 3600
        : phase == CoachPhase.enduranceBuild || goal == CoachGoal.endurance
        ? 9000
        : 7200;
    final maxSeconds = math.min(
      trainingMaxSeconds,
      (configuration?.maxSessionMinutes ?? 240) * 60,
    );
    final preferredSeconds = math.min(maxSeconds, dailySeconds ?? maxSeconds);
    // A close library match may run slightly over the preference. The single-session
    // maximum and the training-phase duration limit always apply.
    final libraryMaxSeconds = dailySeconds == null
        ? maxSeconds
        : math.min(
            maxSeconds,
            dailySeconds + math.min(300, dailySeconds ~/ 10),
          );
    // Size the session from a typical completed ride. Goal changes the dose.
    // Fatigue and the remaining budget can only reduce it.
    final legacyProgression = switch (goal) {
      CoachGoal.performance when canDoQuality => 1.38,
      CoachGoal.endurance => 1.30,
      _ => 1.15,
    };
    final ambitionFactor = switch (configuration?.ambition) {
      CoachAmbition.maintain => 1.0,
      CoachAmbition.build => 1.14,
      CoachAmbition.stretch => 1.30,
      null => legacyProgression,
    };
    final principleFactor = switch (configuration?.principle) {
      CoachPrinciple.recoveryFirst => .85,
      CoachPrinciple.aerobicBase when preferredSession == CoachSession.steady =>
        1.08,
      CoachPrinciple.progressiveOverload => 1.04,
      _ => 1.0,
    };
    final phaseFactor = switch (phase) {
      CoachPhase.earlyIntensity => .8,
      CoachPhase.enduranceBuild => 1.10,
      CoachPhase.qualityBlock => .9,
      CoachPhase.taper => .62,
      CoachPhase.deload => .65,
      _ => 1.0,
    };
    var dose = usualLoad * ambitionFactor * principleFactor * phaseFactor;
    final intervalResult =
        !easy &&
            phase != CoachPhase.taper &&
            phase != CoachPhase.deload &&
            !eventDay
        ? _lastIntervalResult(rides, projectedRides, preferredSession, now)
        : null;
    int? intervalLimit;
    if (intervalResult != null) {
      if (intervalResult.status == CoachExecutionStatus.partial) {
        final fraction =
            (intervalResult.completedWorkSeconds /
                    intervalResult.plannedWorkSeconds)
                .clamp(.50, .90);
        intervalLimit = (intervalResult.plannedWorkSeconds * fraction).floor();
        // Preserve interval intensity. Lower both the work volume and the
        // stress budget rather than filling the missing work with a longer ride.
        dose *= (.5 + fraction / 2);
      } else {
        final growth = switch (configuration?.ambition) {
          CoachAmbition.maintain => 1.0,
          CoachAmbition.stretch => 1.10,
          _ => 1.05,
        };
        intervalLimit = (intervalResult.plannedWorkSeconds * growth).floor();
      }
    }
    // Pace a load-driven plan against the week's budget and established ride
    // frequency. Daily readiness can still reduce the dose or substitute rest.
    if (budgetPerRide != null) {
      dose = math.min(dose, budgetPerRide);
    } else if (configuration?.execution == CoachExecution.autoregulated &&
        wellness != null) {
      final today = DateTime(now.year, now.month, now.day);
      final observed = wellness.where((row) => row.day == today).lastOrNull;
      if ((observed?.fitness ?? 0) > 0 && observed?.form != null) {
        dose *= (1 + math.min(0.0, observed!.form! / observed.fitness!) * .5)
            .clamp(.85, 1.0);
      }
    }
    // Grow beyond a frequently tolerated larger ride by at most one fifth.
    // Rounding down the percentile excludes a single exceptional ride.
    final upperLoad = loads.length < 2
        ? usualLoad
        : loads[((loads.length - 1) * .8).floor()];
    final progressionLimit = easy
        ? double.infinity
        : upperLoad *
              switch (configuration?.ambition) {
                CoachAmbition.maintain => 1.04,
                CoachAmbition.build => 1.15,
                _ => 1.20,
              };
    final sessionLoad = easy
        ? (loads.isEmpty && !useFitnessModel
              ? 20.0
              : (usualLoad * .45).clamp(3.0, 23.0))
        : dose.clamp(5.0, 140.0);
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
      paceBudget && budgetPerRide != null && remaining > 0
          ? math.min(remaining, budgetPerRide)
          : manual || !easy
          ? remaining
          : double.infinity,
    );
    final timeLimited = preferredSeconds < trainingMaxSeconds;
    // Reduce stress at the intended intensity when time is short. Trying to fit
    // the original TSS into fewer minutes could turn an easy day into a hard day.
    final timeDose =
        preferredSeconds / 36 * preferredIntensity * preferredIntensity;
    final desired = math.min(
      math.min(sessionLoad, maxTss),
      timeLimited ? timeDose : double.infinity,
    );
    double score(CoachCandidate candidate) =>
        (candidate.tss - desired).abs() / desired +
        (candidate.intensity - preferredIntensity).abs() +
        (dailySeconds == null || preferredSeconds == 0
            ? 0
            : .2 *
                  (candidate.seconds - preferredSeconds).abs() /
                  preferredSeconds);
    // A similar TSS can come from very different sessions. Match the planned
    // stimulus and its safety bounds before comparing estimated load.
    final matching =
        rest || eventDay
              ? <CoachCandidate>[]
              : candidates
                    .where(
                      (c) =>
                          c.tss <= maxTss &&
                          (c.tss - desired).abs() <= desired * .10 &&
                          c.seconds <= libraryMaxSeconds &&
                          c.intensity <= maxIntensity &&
                          c.peakIntensity <= maxPeak &&
                          c.session == preferredSession &&
                          (intervalLimit == null ||
                              c.intervalWorkSeconds <= intervalLimit) &&
                          (!sweetSpot || c.hasSweetSpotSet) &&
                          c.hasVariedMainSet,
                    )
                    .toList()
          ..sort((a, b) => score(a).compareTo(score(b)));
    CoachCandidate? selected;
    var shorterAerobic = false;
    final freshMatches = matching
        .where((c) => !recentWorkoutNames.contains(c.choice.name))
        .toList();
    // Forecast rides can use up recovery time, but only a completed hard ride
    // establishes experience for longer above-threshold repetitions.
    final readyForLongHiit =
        phase != CoachPhase.taper &&
        rides.any(
          (r) =>
              r.start.isAfter(now.subtract(const Duration(days: 28))) &&
              _isHighIntensityRide(r),
        );
    Iterable<int> variants(CoachSession session, {int start = 0}) sync* {
      final count = _coachVariantCount(session);
      // Seven aerobic patterns would otherwise give every Monday the same ride.
      final rotation = count % 7 == 0 ? day + day ~/ 7 : day;
      for (var offset = 0; offset < count; offset++) {
        final variant = (rotation + start + offset) % count;
        if (session == CoachSession.shortHiit &&
            variant == _threeMinuteHiitVariant &&
            !readyForLongHiit)
          continue;
        yield variant;
      }
    }

    CoachCandidate? generate(CoachSession session, int variation) =>
        generateCoachWorkout(
          session: session,
          goal: goal,
          sweetSpot: sweetSpot && session == CoachSession.longIntervals,
          easy: easy,
          targetTss: desired,
          maxTss: maxTss,
          maxSeconds: preferredSeconds,
          maxIntensity: math.min(
            maxIntensity,
            session == CoachSession.steady ? .80 : maxIntensity,
          ),
          maxPeak: math.min(
            maxPeak,
            session == CoachSession.steady ? .80 : maxPeak,
          ),
          variation: variation,
          maxIntervalSeconds: session == preferredSession
              ? intervalLimit
              : null,
        );
    if (freshMatches.isNotEmpty) {
      final best = score(freshMatches.first);
      final close = freshMatches.where((c) => score(c) <= best + .05).toList()
        ..sort((a, b) => a.choice.name.compareTo(b.choice.name));
      final rotation =
          goal == CoachGoal.performance &&
              preferredSession != CoachSession.steady
          ? day ~/ 2
          : day;
      selected = close[rotation % close.length];
    } else if (!rest && !eventDay) {
      // Try the other interval structures before downgrading a short quality
      // day. An equally suitable new shape also breaks ties across the week.
      CoachCandidate? chooseGenerated(CoachSession session) {
        CoachCandidate? closest = session == preferredSession
            ? matching.firstOrNull
            : null;
        for (final variant in variants(session)) {
          final option = generate(session, variant);
          if (option == null) continue;
          final difference = (option.tss - desired).abs();
          if (difference <= desired * .10 &&
              !recentWorkoutNames.contains(option.choice.name)) {
            return option;
          }
          if (closest == null || difference < (closest.tss - desired).abs())
            closest = option;
        }
        return closest;
      }

      selected = chooseGenerated(preferredSession);
      if (selected == null &&
          preferredSession != CoachSession.steady &&
          (configuration != null || intervalLimit != null)) {
        // A full interval set may exceed a small taper or weekly load budget.
        // Keep the duration and TSS limits when substituting an aerobic session.
        selected = chooseGenerated(CoachSession.steady);
        shorterAerobic = selected != null;
      }
    }
    final noMatch = !rest && selected == null;
    final prescribedTss =
        (timeLimited || intervalLimit != null) &&
            selected != null &&
            (selected.tss - desired).abs() > desired * .1
        ? selected.tss
        : desired;
    final seen = <String>{if (selected != null) selected.choice.content};
    final alternatives = <CoachCandidate>[
      if (includeAlternatives && selected != null)
        for (final candidate in matching)
          if ((candidate.tss - selected.tss).abs() <= selected.tss * .1 &&
              seen.add(candidate.choice.content))
            candidate,
    ];
    if (includeAlternatives &&
        configuration != null &&
        selected != null &&
        alternatives.isEmpty) {
      for (final variant in variants(selected.session, start: 1)) {
        final option = generate(selected.session, variant);
        if (option != null &&
            option.choice.name != selected.choice.name &&
            (option.tss - selected.tss).abs() <= selected.tss * .1) {
          alternatives.add(option);
          break;
        }
      }
    }
    String mondayRestReason() {
      if (recovery?.easeOff == true) {
        return 'Your recovery data favors keeping it this week.';
      }
      if (incomplete || unknown > 0 || !established) {
        return 'There is not enough recent ride data to move it this week.';
      }
      if (rodeSince(yesterday))
        return 'Your Sunday ride is in the training log.';
      if (nearCeiling) return 'Your rolling weekly load is near its target.';
      return 'Resume riding on your next available training day.';
    }

    final reason = recovery?.rest == true
        ? recovery!.reason!
        : recentHard
        ? 'You have accumulated substantial training load in the last 24 hours. Favor recovery today.'
        : manualBudgetSpent
        ? 'You have less than 5 TSS left in your chosen weekly range. Take today to recover.'
        : timeUsed
        ? configuration!.prefersFlexibleRestOn(now) && !movedMondayRest
              ? 'Monday is your usual rest day. ${mondayRestReason()}'
              : configuration.preferredMinutesOn(now) == 0 && !movedMondayRest
              ? 'You set this weekday as a rest day.'
              : 'Your completed riding leaves less than five minutes in today’s preferred riding time.'
        : eventDay
        ? 'Your event is today. Follow your planned event pacing and use the next week to recover.'
        : noMatch
        ? 'No available workout fits today’s suggested effort. Browse for a shorter or gentler ride.'
        : movedMondayRest
        ? 'Sunday has no recorded ride, so it fills your usual Monday rest slot. '
              '${switch (selected?.session) {
                CoachSession.shortHiit => 'Use today for short, hard intervals with easy recoveries.',
                CoachSession.longIntervals => 'Use today for sustained intervals at controlled power.',
                _ => 'Return to training with a controlled aerobic ride today.',
              }}'
        : shorterAerobic
        ? timeLimited
              ? 'A shorter aerobic ride fits the time you have today.'
              : 'Today’s load target is too small for a complete interval set. A shorter aerobic ride keeps your training within the available load.'
        : recovery?.easeOff == true
        ? recovery!.reason!
        : atCeiling || nearCeiling
        ? 'You are near your weekly training load target. Ride easily today and let that work settle.'
        : recentLoad
        ? 'You have already put in a solid ride in the last 24 hours. Keep the next session easy.'
        : hardRecently
        ? configuration == null
              ? 'You completed a harder ride within the last two days. Spin easily between quality sessions.'
              : 'Allow $spacingHours hours after your last demanding ride. Gentle spinning gives your legs time to recover.'
        : reportedHard
        ? 'You rated a recent ride at least 8 out of 10 for effort. Keep today light while you recover.'
        : budgetPerRide != null && budgetPerRide < 25
        ? 'A light ride leaves room for the remaining sessions in your weekly TSS budget.'
        : uncertain
        ? 'Some recent ride data is unavailable. An easy session is a better starting point for now.'
        : (configuration == null && goal == CoachGoal.returning) ||
              returningFromBreak
        ? 'Rebuild your routine with gentle changes of pace before adding harder efforts.'
        : phase == CoachPhase.recoveryBlock || phase == CoachPhase.transition
        ? '${phase.label} · Gentle riding lowers training load and gives fatigue time to settle.'
        : usualLoad < 10
        ? 'Start with a short spin. Gentle changes of pace keep the load close to your recent training.'
        : easy
        ? 'We are still learning your routine. Start comfortably while you build up a few weeks of ride history.'
        : phase == CoachPhase.deload
        ? 'This is the fourth week of your training block. A shorter aerobic ride gives you time to absorb the previous weeks.'
        : phase == CoachPhase.taper
        ? 'Your event is within a week. A shorter session limits fatigue while preserving a familiar training stimulus.'
        : phase == CoachPhase.earlyIntensity
        ? 'Your reverse-periodization plan starts with shorter sessions. ${preferredSession == CoachSession.shortHiit ? 'Short intervals target high-end power today.' : 'Aerobic work today leaves room for the next interval day.'}'
        : phase == CoachPhase.enduranceBuild
        ? 'You are in the endurance phase. Longer aerobic work builds durability after the initial interval phase.'
        : phase == CoachPhase.qualityBlock
        ? 'This block emphasizes high-end power. ${preferredSession == CoachSession.shortHiit ? 'You have room for short intervals today.' : 'Today’s aerobic dose balances the demanding sessions.'}'
        : sweetSpot
        ? 'Sustained work around 90% of FTP builds the power you can hold. Today’s target is about ${prescribedTss.round()} TSS.'
        : '${useFitnessModel ? 'Your current fitness and fatigue leave' : 'Your recent training load leaves'} room for about ${prescribedTss.round()} TSS. '
              '${switch (preferredSession) {
                CoachSession.shortHiit => 'Short, hard repetitions develop high-end power, with easy riding between efforts.',
                CoachSession.longIntervals => 'Sustained intervals build the power you can hold for longer efforts.',
                CoachSession.steady when quality.length >= 2 => 'Your last seven days already include ${quality.length} demanding rides. Build endurance between interval days.',
                CoachSession.steady when quality.isNotEmpty => 'Ride at aerobic power between demanding sessions to stay fresh for the next interval day.',
                CoachSession.steady => 'Accumulate aerobic riding time with controlled changes of pace.',
              }}';
    var executionNote = '';
    if (intervalResult != null && selected != null) {
      if (intervalResult.status == CoachExecutionStatus.partial) {
        executionNote = shorterAerobic
            ? 'Your last interval set was partly completed. Today’s shorter work budget fits an aerobic ride.'
            : 'You completed ${intervalResult.completedIntervals} of ${intervalResult.plannedIntervals} intervals last time. This set limits the work to ${(selected.intervalWorkSeconds / 60).toStringAsFixed(1)} minutes.';
      } else {
        executionNote = shorterAerobic
            ? 'You completed your last interval set. Today’s available load fits an aerobic ride.'
            : 'You completed your last interval set. Today’s ${(selected.intervalWorkSeconds / 60).toStringAsFixed(1)} minutes of interval work build on that effort.';
      }
    } else {
      final latest =
          training
              .where(
                (r) => r.start.isAfter(now.subtract(const Duration(hours: 48))),
              )
              .toList()
            ..sort((a, b) => b.start.compareTo(a.start));
      final last = latest.firstOrNull;
      if (last?.execution?.status == CoachExecutionStatus.substituted &&
          rides.contains(last)) {
        executionNote = last!.tss == null
            ? 'Your replacement ride is recorded. Its training load is unknown.'
            : 'The ${last.tss!.round()} TSS you rode in your replacement workout counts toward this plan.';
      }
    }
    final advice = CoachAdvice(
      title: rest
          ? 'Take a rest day'
          : eventDay
          ? 'Target event today'
          : noMatch
          ? 'Explore a different ride'
          : easy
          ? 'Keep it comfortable'
          : switch (selected?.session ?? preferredSession) {
              CoachSession.shortHiit => 'Build high-end power',
              CoachSession.longIntervals => 'Build sustained power',
              CoachSession.steady => 'Build aerobic endurance',
            },
      reason: executionNote.isEmpty ? reason : '$reason $executionNote',
      weekTss: total,
      recommendedTss: rest || eventDay ? 0 : prescribedTss,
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
    return configuration == null
        ? advice
        : CoachPrescriptionProfile.adjust(
            advice,
            configuration.profile,
            ftp: ftp,
            powerProfile: powerProfile,
            maxTss: maxTss,
            maxIntensity: maxIntensity,
            maxPeak: maxPeak,
            maxIntervalSeconds: shorterAerobic ? null : intervalLimit,
          );
  }
}
