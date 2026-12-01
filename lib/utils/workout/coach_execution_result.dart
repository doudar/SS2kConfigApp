import 'dart:math' as math;

import 'workout_parser.dart';
import 'coach_session.dart';

enum CoachExecutionStatus { completed, partial, substituted, unknown }

class CoachExecutionResult {
  final CoachExecutionStatus status;
  final String? prescribedName;
  final String? riddenName;
  final int plannedIntervals;
  final int completedIntervals;
  final int unknownIntervals;
  final int plannedWorkSeconds;
  final int completedWorkSeconds;
  final double peakTargetFraction;
  final CoachSession? prescribedSession;

  const CoachExecutionResult({
    required this.status,
    this.prescribedName,
    this.riddenName,
    this.plannedIntervals = 0,
    this.completedIntervals = 0,
    this.unknownIntervals = 0,
    this.plannedWorkSeconds = 0,
    this.completedWorkSeconds = 0,
    this.peakTargetFraction = 0,
    this.prescribedSession,
  });

  String get summary {
    final noun = plannedIntervals == 1 ? 'interval' : 'intervals';
    return switch (status) {
      CoachExecutionStatus.completed =>
        'Completed $completedIntervals of $plannedIntervals prescribed $noun.',
      CoachExecutionStatus.partial =>
        'Completed $completedIntervals of $plannedIntervals prescribed $noun.'
            '${unknownIntervals > 0 ? ' Power data was inconclusive for $unknownIntervals.' : ''}',
      CoachExecutionStatus.substituted =>
        'Rode ${riddenName ?? 'another workout'} in place of ${prescribedName ?? 'the prescribed workout'}.',
      CoachExecutionStatus.unknown when completedIntervals > 0 =>
        'Confirmed $completedIntervals of $plannedIntervals prescribed $noun. Power data was inconclusive for the rest.',
      CoachExecutionStatus.unknown =>
        'There was too little data to confirm the prescribed intervals.',
    };
  }

  static int intervalWorkSeconds(List<WorkoutSegment> segments) =>
      _workIntervals(segments)
          .expand((interval) => interval)
          .fold(0, (sum, step) => sum + step.segment.duration);

  /// All times use the prescribed workout clock. Each measured second appears
  /// at most once. Pauses do not advance the clock; skips use [start, end).
  static CoachExecutionResult evaluate({
    required String prescribedContent,
    required String selectedContent,
    required double ftp,
    required Map<int, double> powerBySecond,
    required int progressSeconds,
    List<({int start, int end})> skippedRanges = const [],
  }) {
    final WorkoutData prescribed;
    final WorkoutData selected;
    try {
      prescribed = WorkoutParser.parseZwoFile(prescribedContent);
      selected = prescribedContent == selectedContent
          ? prescribed
          : WorkoutParser.parseZwoFile(selectedContent);
    } on Exception {
      return const CoachExecutionResult(status: CoachExecutionStatus.unknown);
    }

    final intervals = _workIntervals(prescribed.segments);
    int completed = 0, missed = 0, observedWork = 0, plannedWork = 0;
    double peak = 0;
    final substituted = !_sameWorkout(prescribed, selected);
    final canScore =
        !substituted && progressSeconds > 0 && ftp.isFinite && ftp > 0;
    for (final interval in intervals) {
      int duration = 0, onTarget = 0, offTarget = 0;
      for (final step in interval) {
        final segment = step.segment;
        final end = step.start + segment.duration;
        duration += segment.duration;
        peak = math.max(peak, segment.maxPower);
        if (!canScore) continue;
        final riddenEnd = progressSeconds.clamp(step.start, end);
        offTarget += end - riddenEnd;
        for (var second = step.start; second < riddenEnd; second++) {
          if (skippedRanges.any(
            (range) => second >= range.start && second < range.end,
          )) {
            offTarget++;
            continue;
          }
          final watts = powerBySecond[second];
          if (watts == null || !watts.isFinite || watts < 0) continue;
          final target = segment.getPowerAtTime(second - step.start) * ftp;
          if (watts >= .90 * target && watts <= 1.10 * target) {
            onTarget++;
          } else {
            offTarget++;
          }
        }
      }
      plannedWork += duration;
      observedWork += onTarget;
      // Only decide a rep when missing measurements cannot change its outcome.
      final requiredSeconds = (duration * .8).ceil();
      if (onTarget >= requiredSeconds) {
        completed++;
      } else if (duration - offTarget < requiredSeconds) {
        missed++;
      }
    }
    final status = switch (true) {
      _
          when progressSeconds <= 0 ||
              prescribed.segments.isEmpty ||
              selected.segments.isEmpty =>
        CoachExecutionStatus.unknown,
      _ when substituted => CoachExecutionStatus.substituted,
      _ when missed > 0 => CoachExecutionStatus.partial,
      _ when intervals.isNotEmpty && completed == intervals.length =>
        CoachExecutionStatus.completed,
      _ => CoachExecutionStatus.unknown,
    };
    return CoachExecutionResult(
      status: status,
      prescribedName: prescribed.name,
      riddenName: selected.name,
      plannedIntervals: intervals.length,
      completedIntervals: completed,
      unknownIntervals: intervals.length - completed - missed,
      plannedWorkSeconds: plannedWork,
      completedWorkSeconds: observedWork,
      peakTargetFraction: peak,
      prescribedSession: CoachSession.fromSegments(prescribed.segments),
    );
  }

  Map<String, dynamic> toJson() => {
    'status': status.name,
    'prescribedName': prescribedName,
    'riddenName': riddenName,
    'plannedIntervals': plannedIntervals,
    'completedIntervals': completedIntervals,
    'unknownIntervals': unknownIntervals,
    'plannedWorkSeconds': plannedWorkSeconds,
    'completedWorkSeconds': completedWorkSeconds,
    'peakTargetFraction': peakTargetFraction,
    if (prescribedSession != null) 'prescribedSession': prescribedSession!.name,
  };

  static CoachExecutionResult? fromJson(Object? value) {
    if (value is! Map) return null;
    final status = CoachExecutionStatus.values
        .where((s) => s.name == value['status'])
        .firstOrNull;
    if (status == null) return null;
    num number(String key) {
      final raw = value[key];
      return raw is num && raw.isFinite && raw >= 0 ? raw : 0;
    }

    String? name(String key) =>
        value[key] is String ? value[key] as String : null;
    final planned = number('plannedIntervals').toInt();
    final completed = number('completedIntervals').toInt().clamp(0, planned);
    final seconds = number('plannedWorkSeconds').toInt();
    return CoachExecutionResult(
      status: status,
      prescribedName: name('prescribedName'),
      riddenName: name('riddenName'),
      plannedIntervals: planned,
      completedIntervals: completed,
      unknownIntervals: number(
        'unknownIntervals',
      ).toInt().clamp(0, planned - completed),
      plannedWorkSeconds: seconds,
      completedWorkSeconds: number(
        'completedWorkSeconds',
      ).toInt().clamp(0, seconds),
      peakTargetFraction: number('peakTargetFraction').toDouble(),
      prescribedSession: CoachSession.values
          .where((s) => s.name == value['prescribedSession'])
          .firstOrNull,
    );
  }
}

bool _sameWorkout(WorkoutData a, WorkoutData b) {
  if (identical(a, b)) return true;
  if (a.name != b.name || a.segments.length != b.segments.length) return false;
  // Ignore XML formatting, descriptions and coaching cues. Titles alone are
  // insufficient because generated sessions can share a title across doses.
  for (int i = 0; i < a.segments.length; i++) {
    final x = a.segments[i], y = b.segments[i];
    if (x.type != y.type ||
        x.duration != y.duration ||
        x.powerLow != y.powerLow ||
        x.powerHigh != y.powerHigh ||
        x.cadence != y.cadence ||
        x.cadenceLow != y.cadenceLow ||
        x.cadenceHigh != y.cadenceHigh)
      return false;
  }
  return true;
}

typedef _TimedStep = ({int start, WorkoutSegment segment});

List<List<_TimedStep>> _workIntervals(List<WorkoutSegment> segments) {
  bool isTarget(WorkoutSegment s) =>
      s.duration > 0 &&
      s.minPower.isFinite &&
      s.maxPower.isFinite &&
      s.minPower > 0 &&
      (s.type == SegmentType.steadyState ||
          s.type == SegmentType.ramp ||
          s.type == SegmentType.maxEffort);
  // Generated crisscross efforts change target within a single rep, while
  // aerobic rides have one continuous main set of rolling power targets.
  final hasQualityWork = segments.any(
    (s) =>
        (isTarget(s) && (s.minPower + s.maxPower) / 2 >= .80) ||
        s.type == SegmentType.intervalT,
  );
  final intervals = <List<_TimedStep>>[];
  List<_TimedStep>? current;
  int start = 0;
  bool nextIsOn = true;
  for (final segment in segments) {
    final step = (start: start, segment: segment);
    start += math.max(0, segment.duration);
    if (segment.type == SegmentType.intervalT) {
      // The ZWO parser emits consecutive on/off pairs even for zero-duration
      // recoveries and on/off powers that happen to be equal.
      if (nextIsOn &&
          segment.duration > 0 &&
          segment.powerLow.isFinite &&
          segment.powerLow > 0) {
        intervals.add([step]);
      }
      nextIsOn = !nextIsOn;
      current = null;
    } else {
      nextIsOn = true;
      if (!isTarget(segment) ||
          (hasQualityWork && (segment.minPower + segment.maxPower) / 2 < .80)) {
        current = null;
        continue;
      }
      if (current == null) {
        current = [];
        intervals.add(current);
      }
      current.add(step);
    }
  }
  return intervals;
}
