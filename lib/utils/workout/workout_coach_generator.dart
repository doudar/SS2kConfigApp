part of 'workout_coach.dart';

const _threeMinuteHiitVariant = 3;

int _coachVariantCount(CoachSession session) => switch (session) {
  CoachSession.steady => 7,
  CoachSession.longIntervals => 4,
  CoachSession.shortHiit => 5,
};

/// Builds a launchable ZWO session from the day's prescription. Adjust duration
/// first so a larger load buys more riding at the intended intensity.
CoachCandidate? generateCoachWorkout({
  required CoachGoal goal,
  required CoachSession session,
  required bool easy,
  required double targetTss,
  required int maxSeconds,
  required double maxIntensity,
  required double maxPeak,
  required double maxTss,
  required int variation,
  bool sweetSpot = false,
  int? maxIntervalSeconds,
}) {
  if (!targetTss.isFinite ||
      targetTss <= 0 ||
      maxTss.isNaN ||
      maxTss <= 0 ||
      maxPeak.isNaN ||
      maxPeak <= 0 ||
      maxIntensity.isNaN ||
      maxIntensity <= 0 ||
      (easy && session != CoachSession.steady)) {
    return null;
  }
  final variant = variation % _coachVariantCount(session);
  if (maxIntervalSeconds != null) {
    final minWork = switch (session) {
      CoachSession.steady => 0,
      CoachSession.longIntervals => 600,
      CoachSession.shortHiit when variant == _threeMinuteHiitVariant => 360,
      CoachSession.shortHiit => 180,
    };
    if (maxIntervalSeconds < minWork) return null;
  }
  final minSeconds = switch (session) {
    CoachSession.steady => 300,
    CoachSession.longIntervals => 1260,
    // Five minutes to warm up, two three-minute efforts, a three-minute
    // recovery between them and three minutes to cool down.
    CoachSession.shortHiit when variant == _threeMinuteHiitVariant => 1020,
    CoachSession.shortHiit => 900,
  };
  final limit = math.min(maxSeconds, 4 * 3600);
  if (limit < minSeconds) return null;
  final target = math.min(targetTss, maxTss);
  final roughIntensity = switch (session) {
    CoachSession.steady => easy ? .55 : .69,
    CoachSession.longIntervals => .83,
    CoachSession.shortHiit => .85,
  };
  var seconds = (target * 36 / (roughIntensity * roughIntensity))
      .clamp(minSeconds.toDouble(), limit.toDouble())
      .round();
  late List<WorkoutSegment> steps;
  late double scale;
  // Re-estimate against the same 30-second power model that scores the
  // library. A small final power adjustment accounts for integer step lengths.
  for (var attempt = 0; attempt < 3; attempt++) {
    steps = _coachSteps(
      goal,
      session,
      easy,
      variant,
      seconds,
      sweetSpot,
      maxIntervalSeconds,
    );
    final load = WorkoutTrainingLoad.estimate(steps)!;
    final peak = steps.map((s) => s.maxPower).reduce(math.max);
    final peakLimit = sweetSpot && session == CoachSession.longIntervals
        ? math.min(.94, maxPeak)
        : maxPeak;
    final scaleLimit = math.min(
      maxIntensity / load.intensity,
      peakLimit / peak,
    );
    final preferredScale = math.min(1.0, scaleLimit);
    final next = (target * 36 / math.pow(load.intensity * preferredScale, 2))
        .clamp(minSeconds.toDouble(), limit.toDouble())
        .round();
    scale = math.min(math.sqrt(target / load.tss), math.min(1.04, scaleLimit));
    if ((next - seconds).abs() < 10 || attempt == 2) break;
    seconds = next;
  }
  // Do not turn intervals into endurance by scaling beneath their zone.
  if (scale < (sweetSpot ? .88 / .90 : .94)) return null;
  final focus = _coachRideFocus(goal, session, easy, sweetSpot, variant);
  // Round down at serialization so even an exact weekly budget is respected.
  String power(double value) =>
      ((value * scale * 10000).floor() / 10000).toString();
  final xml = StringBuffer('<workout_file><author>SmartSpin2k Coach</author>')
    ..write(
      '<name>${focus.name}</name><description>${focus.description}</description>',
    )
    ..write('<sportType>bike</sportType><workout>');
  final cues = <int, String>{
    math.min(15, steps.first.duration ~/ 2): focus.description,
    seconds ~/ 2: focus.cue,
    seconds - steps.last.duration:
        'Let the power fall and ease your legs back to a comfortable spin.',
  };
  var elapsed = 0;
  for (final step in steps) {
    final duration = step.duration;
    final String tag;
    if (step.isRamp) {
      tag = step.type == SegmentType.warmup ? 'Warmup' : 'Cooldown';
      final first = step.getPowerAtTime(0);
      final last = step.getPowerAtTime(duration);
      xml.write(
        '<$tag Duration="$duration" PowerLow="${power(first)}" PowerHigh="${power(last)}">',
      );
    } else {
      tag = 'SteadyState';
      xml.write('<$tag Duration="$duration" Power="${power(step.powerLow)}">');
    }
    for (final cue in cues.entries) {
      final offset = cue.key - elapsed;
      if (offset >= 0 && offset < duration) {
        // Text events disappear with their step. Start the prompt early enough
        // to be read when its nominal time is near a power change.
        final start = math.min(offset, math.max(0, duration - 10));
        xml.write(
          '<textevent timeoffset="$start" message="${cue.value}" duration="${math.min(10, duration)}"/>',
        );
      }
    }
    xml.write('</$tag>');
    elapsed += duration;
  }
  xml.write('</workout></workout_file>');
  final candidate = CoachCandidate.fromChoice(
    WorkoutLobbyChoice(content: xml.toString(), source: 'COACH GENERATED'),
  );
  if (candidate == null ||
      candidate.session != session ||
      !candidate.hasVariedMainSet ||
      candidate.intensity > maxIntensity ||
      candidate.peakIntensity > maxPeak ||
      (maxIntervalSeconds != null &&
          candidate.intervalWorkSeconds > maxIntervalSeconds) ||
      candidate.tss > maxTss)
    return null;
  return candidate;
}

({String name, String description, String cue}) _coachRideFocus(
  CoachGoal goal,
  CoachSession session,
  bool easy,
  bool sweetSpot,
  int variant,
) {
  if (session == CoachSession.steady) {
    return switch (variant) {
      0 => (
        name: easy ? 'Gentle switchbacks' : 'Switchback climb',
        description: easy
            ? 'Let the resistance rise and fall in little steps. Keep your breathing easy through the top of each rise.'
            : 'Climb a staircase of small power lifts, then ease down one step at a time.',
        cue:
            'Keep the same comfortable cadence as the resistance changes under you.',
      ),
      1 => (
        name: easy ? 'Light feet' : 'Cadence play',
        description:
            'Short lifts break up longer cruising stretches. Try a quicker, lighter pedal stroke on each lift.',
        cue:
            'On the next lift, let your feet turn a little faster while keeping your hips quiet.',
      ),
      2 => (
        name: easy ? 'Gentle progression' : 'Negative split',
        description: easy
            ? 'Start very lightly and follow five small steps. The last should still feel like an easy spin.'
            : 'Start at a relaxed pace and build through five plateaus. Save your firmest riding for the last one.',
        cue:
            'Halfway through. Carry the same smooth rhythm into the higher steps.',
      ),
      3 => (
        name: easy ? 'Two gentle rises' : 'Twin summits',
        description:
            'Ride two broad climbs with an easy valley between them. Match your rhythm on the second ascent.',
        cue:
            'Let the valley feel easy so you can repeat the first climb smoothly.',
      ),
      4 => (
        name: easy ? 'Easy paceline' : 'Rolling paceline',
        description: easy
            ? 'Imagine sharing an easy group spin. Take a longer turn, ease back, then take a shorter turn.'
            : 'Imagine sharing the front of a group ride. Alternate longer and shorter pulls with easy stretches on the wheel.',
        cue:
            'Ease off as soon as each pull ends. Use the lighter sections to reset your shoulders.',
      ),
      5 => (
        name: easy ? 'Easy glides' : 'Headwind stretches',
        description: easy
            ? 'Take three gentle turns at the same light power. Each lasts a little longer before you ease back.'
            : 'Ride three increasingly long stretches into the wind. Keep the power even and take an easy spin between them.',
        cue:
            'Hold the same rhythm as the stretches get longer. Let your legs soften during each reset.',
      ),
      _ => (
        name: easy ? 'Quiet valley' : 'Valley crossing',
        description:
            'Step down from the ridge into a long, easy valley. Retrace the same power steps on the way back up.',
        cue:
            'Enjoy the valley floor. When the resistance rises, aim for the cadence you used on the way down.',
      ),
    };
  }
  if (session == CoachSession.shortHiit) {
    return switch (variant) {
      0 => (
        name: 'One-minute attacks',
        description:
            'Lift above threshold for one minute at a time, with easy spinning between attacks.',
        cue:
            'Ride the opening seconds without a sprint so you can hold power through the whole minute.',
      ),
      1 => (
        name: 'Forty-second jumps',
        description:
            'Alternate forty-second jumps with forty-second floats. Find a repeatable gear for each jump.',
        cue:
            'Look for the same power on the last few jumps as on the first few.',
      ),
      2 => (
        name: 'Ninety-second breakaways',
        description:
            'Settle into ninety-second efforts above threshold, then ease back before the next breakaway.',
        cue:
            'Let your breathing settle during each float and keep the next effort evenly paced.',
      ),
      _threeMinuteHiitVariant => (
        name: 'Three-minute pursuit',
        description:
            'Hold a strong, even effort for three minutes. Spin lightly for three minutes between repeats.',
        cue:
            'Find your rhythm in the first minute so you can keep the same pressure through the third.',
      ),
      _ => (
        name: 'Thirty-thirty sets',
        description:
            'Alternate thirty seconds hard with thirty seconds easy. Take two full minutes of easy spinning between sets.',
        cue:
            'Carry a little speed into each short effort. Use the longer breaks to ready yourself for a new set.',
      ),
    };
  }
  final intensity = sweetSpot
      ? 'Sweet spot'
      : goal == CoachGoal.performance
      ? 'Threshold'
      : 'Tempo';
  return switch (variant) {
    0 => (
      name: '$intensity repeats',
      description:
          'Ride evenly paced efforts of equal length. Use the recovery between them to reset.',
      cue:
          'Match the start and finish of each effort. Save enough to repeat it.',
    ),
    1 => (
      name: '$intensity staircase',
      description:
          'Each sustained effort lasts a little longer than the last. Start patiently and finish in rhythm.',
      cue: 'Settle into the longer efforts before checking the time remaining.',
    ),
    2 => (
      name: '$intensity crisscross',
      description:
          'Make small changes of power inside each sustained interval. Spin easily between intervals.',
      cue:
          'Follow the small power changes with steady legs. The full recovery comes between intervals.',
    ),
    _ => (
      name: '$intensity countdown',
      description:
          'Tackle the longest interval first, then ride progressively shorter efforts at the same power.',
      cue:
          'The longest effort sets your pace. Aim to repeat that pressure as the intervals shorten.',
    ),
  };
}

List<WorkoutSegment> _coachSteps(
  CoachGoal goal,
  CoachSession session,
  bool easy,
  int variant,
  int seconds,
  bool sweetSpot,
  int? maxIntervalSeconds,
) {
  final quality = session != CoachSession.steady;
  final warmup = quality
      ? (seconds ~/ 6).clamp(300, 600)
      : (seconds ~/ 10).clamp(60, 420);
  final cooldown = quality
      ? (seconds ~/ 10).clamp(180, 360)
      : (seconds ~/ 12).clamp(60, 300);
  final main = seconds - warmup - cooldown;
  final steps = <WorkoutSegment>[
    WorkoutSegment(
      type: SegmentType.warmup,
      duration: warmup,
      powerLow: .42,
      powerHigh: easy ? .54 : .71,
      isRamp: true,
    ),
  ];
  void hold(int duration, double power) {
    if (duration > 0) {
      steps.add(
        WorkoutSegment(
          type: SegmentType.steadyState,
          duration: duration,
          powerLow: power,
        ),
      );
    }
  }

  // Use cumulative boundaries so every shape fills the prescribed time exactly.
  void pattern(int duration, List<(int, double)> parts, int laps) {
    final lapWeight = parts.fold<int>(0, (sum, part) => sum + part.$1);
    var weight = 0;
    var elapsed = 0;
    for (var lap = 0; lap < laps; lap++) {
      for (final (length, power) in parts) {
        weight += length;
        final end = duration * weight ~/ (lapWeight * laps);
        hold(end - elapsed, power);
        elapsed = end;
      }
    }
  }

  int laps(int duration, int lapSeconds) =>
      math.max(1, (duration / lapSeconds).round());
  void aerobic(int duration, {bool descending = false}) => pattern(
    duration,
    descending ? [(1, .73), (1, .65)] : [(1, .65), (1, .73)],
    laps(duration, 720),
  );

  switch (session) {
    case CoachSession.steady:
      final low = easy ? .49 : .61;
      final high = easy ? .62 : .78;
      final lower = low + (high - low) * .27;
      final middle = (low + high) / 2;
      final upper = low + (high - low) * .76;
      switch (variant) {
        case 0:
          pattern(main, [
            (1, low),
            (1, middle),
            (1, upper),
            (1, high),
            (1, upper),
            (1, middle),
          ], laps(main, 960));
        case 1:
          pattern(main, [(3, lower), (1, high)], laps(main, 300));
        case 2:
          pattern(main, [
            (1, low),
            (1, lower),
            (1, middle),
            (1, upper),
            (1, high),
          ], 1);
        case 3:
          pattern(main, [
            (2, lower),
            (2, upper),
            (1, high),
            (2, low),
            (2, lower),
            (2, upper),
            (1, high),
          ], 1);
        case 4:
          pattern(main, [
            (3, upper),
            (2, low),
            (1, high),
            (2, lower),
          ], laps(main, 600));
        case 5:
          pattern(main, [
            (2, upper),
            (1, low),
            (3, upper),
            (1, low),
            (4, upper),
          ], 1);
        case 6:
          pattern(main, [
            (2, high),
            (2, upper),
            (2, lower),
            (3, low),
            (2, lower),
            (2, upper),
            (2, high),
          ], 1);
      }
    case CoachSession.longIntervals:
      final maxCount = maxIntervalSeconds == null
          ? 5
          : (maxIntervalSeconds ~/ 300).clamp(2, 5);
      final count = (main / [840, 960, 1080, 960][variant]).ceil().clamp(
        2,
        maxCount,
      );
      final recovery = (main * .2 ~/ (count - 1)).clamp(120, 240);
      final available = main - recovery * (count - 1);
      final work = math.min(
        math.min(available, maxIntervalSeconds ?? available),
        count * (goal == CoachGoal.performance ? 600 : 720),
      );
      final leadIn = available - work;
      if (leadIn > 0) aerobic(leadIn);
      final base = sweetSpot
          ? .90
          : switch (goal) {
              CoachGoal.performance => .96,
              CoachGoal.endurance => .91,
              _ => .89,
            };
      final totalWeight = variant == 1 || variant == 3
          ? 4 * count + count * (count - 1) ~/ 2
          : count;
      var weight = 0;
      for (var i = 0; i < count; i++) {
        final next =
            weight +
            switch (variant) {
              1 => 4 + i,
              3 => 4 + (count - 1 - i),
              _ => 1,
            };
        final interval =
            next * work ~/ totalWeight - weight * work ~/ totalWeight;
        weight = next;
        if (variant == 2) {
          pattern(interval, [
            (1, base),
            (1, base + .025),
          ], math.max(1, interval ~/ 180));
        } else {
          hold(interval, base + .01);
        }
        if (i < count - 1) hold(recovery, .57);
      }
    case CoachSession.shortHiit:
      if (variant == 4) {
        const reset = 120;
        // Each set has one fewer float than effort. Reserve the full reset
        // between sets before deciding how many 30-second repeats will fit.
        final maxSets = maxIntervalSeconds == null
            ? 6
            : (maxIntervalSeconds ~/ 90).clamp(2, 6);
        final sets = ((main + reset) ~/ (6 * 60 - 30 + reset)).clamp(
          2,
          maxSets,
        );
        final setSeconds = main - (sets - 1) * reset;
        final maxRepeats = maxIntervalSeconds == null
            ? 6
            : (maxIntervalSeconds ~/ (sets * 30)).clamp(3, 6);
        final repeats = ((setSeconds + 30 * sets) ~/ (60 * sets)).clamp(
          3,
          maxRepeats,
        );
        final extra = setSeconds - sets * (60 * repeats - 30);
        aerobic(extra ~/ 2);
        for (var set = 0; set < sets; set++) {
          for (var rep = 0; rep < repeats; rep++) {
            hold(30, 1.18);
            if (rep + 1 < repeats) hold(30, .55);
          }
          if (set + 1 < sets) hold(reset, .55);
        }
        aerobic(extra - extra ~/ 2, descending: true);
        break;
      }
      final on = [60, 40, 90, 180][variant];
      final off = [60, 40, 75, 180][variant];
      final count = ((main + off) ~/ (on + off)).clamp(
        2,
        math.min(1080, maxIntervalSeconds ?? 1080) ~/ on,
      );
      // Longer sessions add aerobic work around the sets. The hard dose tops
      // out at 18 minutes and every fourth repeat has a longer reset if time allows.
      final spare = main - count * on - (count - 1) * off;
      final breaks = variant == _threeMinuteHiitVariant ? 0 : (count - 1) ~/ 4;
      final extraRecovery = breaks == 0 ? 0 : (spare ~/ breaks).clamp(0, 90);
      final enduranceSeconds = spare - breaks * extraRecovery;
      aerobic(enduranceSeconds ~/ 2);
      for (var i = 0; i < count; i++) {
        hold(on, [1.17, 1.18, 1.12, 1.12][variant]);
        if (i < count - 1)
          hold(off + ((i + 1) % 4 == 0 ? extraRecovery : 0), .55);
      }
      aerobic(enduranceSeconds - enduranceSeconds ~/ 2, descending: true);
  }
  steps.add(
    WorkoutSegment(
      type: SegmentType.cooldown,
      duration: cooldown,
      powerLow: .42,
      powerHigh: easy ? .54 : .66,
      isRamp: true,
    ),
  );
  return steps;
}
