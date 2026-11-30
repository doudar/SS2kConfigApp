part of 'workout_coach.dart';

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
  final minSeconds = switch (session) {
    CoachSession.steady => 300,
    CoachSession.longIntervals => 1260,
    CoachSession.shortHiit => 900,
  };
  final limit = math.min(maxSeconds, 4 * 3600);
  if (limit < minSeconds) return null;
  final target = math.min(targetTss, maxTss);
  final variant = variation % 3;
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
    steps = _coachSteps(goal, session, easy, variant, seconds);
    final load = WorkoutTrainingLoad.estimate(steps)!;
    final peak = steps.map((s) => s.maxPower).reduce(math.max);
    final scaleLimit = math.min(maxIntensity / load.intensity, maxPeak / peak);
    final preferredScale = math.min(1.0, scaleLimit);
    final next = (target * 36 / math.pow(load.intensity * preferredScale, 2))
        .clamp(minSeconds.toDouble(), limit.toDouble())
        .round();
    scale = math.min(math.sqrt(target / load.tss), math.min(1.04, scaleLimit));
    if ((next - seconds).abs() < 10 || attempt == 2) break;
    seconds = next;
  }
  // Do not turn intervals into endurance by scaling beneath their zone.
  if (scale < .94) return null;
  final names = switch (session) {
    CoachSession.shortHiit => [
      'One-minute surges',
      'Punchy repeats',
      'Ninety-second surges',
    ],
    CoachSession.longIntervals =>
      goal == CoachGoal.performance
          ? ['Threshold steps', 'Threshold repeats', 'Threshold progression']
          : ['Tempo steps', 'Tempo repeats', 'Tempo progression'],
    CoachSession.steady =>
      easy
          ? ['Recovery rollers', 'Easy waves', 'Recovery steps']
          : ['Endurance rollers', 'Aerobic waves', 'Endurance steps'],
  };
  final description = switch (session) {
    CoachSession.shortHiit =>
      'Repeat short efforts above threshold, spinning easily between efforts.',
    CoachSession.longIntervals =>
      'Settle into sustained efforts and use the easier blocks to recover.',
    CoachSession.steady =>
      easy
          ? 'Let the power rise and fall gently. Keep your breathing relaxed throughout.'
          : 'Ride a series of aerobic steps with a controlled lift in power on each rise.',
  };
  // Round down at serialization so even an exact weekly budget is respected.
  String power(double value) =>
      ((value * scale * 10000).floor() / 10000).toString();
  final xml = StringBuffer('<workout_file><author>SmartSpin2k Coach</author>')
    ..write(
      '<name>${names[variant]}</name><description>$description</description>',
    )
    ..write('<sportType>bike</sportType><workout>');
  for (final step in steps) {
    final duration = step.duration;
    if (step.isRamp) {
      final tag = step.type == SegmentType.warmup ? 'Warmup' : 'Cooldown';
      final first = step.getPowerAtTime(0);
      final last = step.getPowerAtTime(duration);
      xml.write(
        '<$tag Duration="$duration" PowerLow="${power(first)}" PowerHigh="${power(last)}"/>',
      );
    } else {
      xml.write(
        '<SteadyState Duration="$duration" Power="${power(step.powerLow)}"/>',
      );
    }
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
      candidate.tss > maxTss)
    return null;
  return candidate;
}

List<WorkoutSegment> _coachSteps(
  CoachGoal goal,
  CoachSession session,
  bool easy,
  int variant,
  int seconds,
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

  void rollers(int duration, List<double> levels) {
    final cycles = math.max(1, (duration / 720).round());
    final count = cycles * levels.length;
    for (var i = 0; i < count; i++) {
      hold(
        (i + 1) * duration ~/ count - i * duration ~/ count,
        levels[(i + variant) % levels.length],
      );
    }
  }

  switch (session) {
    case CoachSession.steady:
      rollers(main, easy ? [.49, .55, .62, .54] : [.61, .7, .78, .68]);
    case CoachSession.longIntervals:
      final count = (main / 840).ceil().clamp(2, 5);
      final recovery = (main * .2 ~/ (count - 1)).clamp(120, 240);
      final available = main - recovery * (count - 1);
      final work = math.min(
        available,
        count * (goal == CoachGoal.performance ? 600 : 720),
      );
      final leadIn = available - work;
      if (leadIn > 0) rollers(leadIn, [.65, .73]);
      final base = switch (goal) {
        CoachGoal.performance => .96,
        CoachGoal.endurance => .91,
        _ => .89,
      };
      for (var i = 0; i < count; i++) {
        hold(
          (i + 1) * work ~/ count - i * work ~/ count,
          base + .02 * ((i + variant) % 3),
        );
        if (i < count - 1) hold(recovery, .57);
      }
    case CoachSession.shortHiit:
      final on = [60, 75, 90][variant];
      final off = [60, 60, 75][variant];
      final count = ((main + off) ~/ (on + off)).clamp(2, 1080 ~/ on);
      // Longer sessions add aerobic work around the sets. The hard dose tops
      // out at 18 minutes and every fourth repeat has a longer reset if time allows.
      final spare = main - count * on - (count - 1) * off;
      final breaks = (count - 1) ~/ 4;
      final extraRecovery = breaks == 0 ? 0 : (spare ~/ breaks).clamp(0, 90);
      final aerobic = spare - breaks * extraRecovery;
      rollers(aerobic ~/ 2, [.65, .73]);
      for (var i = 0; i < count; i++) {
        hold(on, [1.17, 1.14, 1.12][variant]);
        if (i < count - 1)
          hold(off + ((i + 1) % 4 == 0 ? extraRecovery : 0), .55);
      }
      rollers(aerobic - aerobic ~/ 2, [.72, .65]);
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
