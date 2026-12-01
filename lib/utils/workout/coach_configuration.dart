part of 'workout_coach.dart';

enum CoachPrinciple {
  consistency(
    'Consistency',
    'Build a regular riding habit with manageable sessions.',
  ),
  aerobicBase(
    'Aerobic endurance',
    'Build endurance by extending comfortable riding time.',
  ),
  progressiveOverload(
    'Progressive overload',
    'Build fitness by increasing load as your completed rides support it.',
  ),
  recoveryFirst(
    'Recovery first',
    'Leave extra recovery time between demanding rides as you rebuild fitness.',
  );

  const CoachPrinciple(this.label, this.description);
  final String label, description;
}

enum CoachMethodology {
  pyramidal(
    'Pyramidal',
    'Expect mostly aerobic rides, some sustained work and occasional short, hard intervals.',
  ),
  polarized(
    'Polarized',
    'Expect easy aerobic riding around short, hard interval days, aiming for one demanding session in five.',
  ),
  sweetSpot(
    'Sweet spot',
    'Expect controlled efforts around 90% of FTP on quality days to build sustained power.',
  ),
  blockPeriodization(
    'Block periodization',
    'Expect a week focused on short intervals, followed by an easier week to absorb the work.',
  ),
  reversePeriodization(
    'Reverse periodization',
    'Start with shorter interval sessions, then build aerobic durability through longer rides.',
  );

  const CoachMethodology(this.label, this.description);
  final String label, description;
}

enum CoachAmbition {
  maintain(
    'Maintain',
    'Staying close to your usual ride load limits extra fatigue.',
  ),
  build(
    'Build steadily',
    'Load increases in measured steps, so expect some fatigue after larger sessions.',
  ),
  stretch(
    'Push further',
    'Larger steps can build capacity faster and leave more fatigue between rides.',
  );

  const CoachAmbition(this.label, this.description);
  final String label, description;
}

enum CoachExecution {
  autoregulated('Recovery-guided'),
  tssDriven('TSS-driven');

  const CoachExecution(this.label);
  final String label;
}

enum CoachEditorMode { basic, advanced }

enum CoachPreset {
  balanced(
    'Balanced training',
    CoachPrinciple.consistency,
    CoachMethodology.pyramidal,
    CoachAmbition.build,
  ),
  maintain(
    'Stay consistent',
    CoachPrinciple.consistency,
    CoachMethodology.pyramidal,
    CoachAmbition.maintain,
  ),
  endurance(
    'Ride farther',
    CoachPrinciple.aerobicBase,
    CoachMethodology.pyramidal,
    CoachAmbition.build,
  ),
  timeEfficient(
    'Make short rides count',
    CoachPrinciple.progressiveOverload,
    CoachMethodology.sweetSpot,
    CoachAmbition.build,
  ),
  raceFitness(
    'Build race fitness',
    CoachPrinciple.progressiveOverload,
    CoachMethodology.polarized,
    CoachAmbition.stretch,
  ),
  returnToRiding(
    'Ease back in',
    CoachPrinciple.recoveryFirst,
    CoachMethodology.pyramidal,
    CoachAmbition.maintain,
  );

  const CoachPreset(
    this.label,
    this.principle,
    this.methodology,
    this.ambition,
  );
  final String label;
  final CoachPrinciple principle;
  final CoachMethodology methodology;
  final CoachAmbition ambition;
}

enum CoachPhase {
  normal('Training'),
  qualityBlock('Interval block'),
  recoveryBlock('Recovery week'),
  deload('Deload week'),
  earlyIntensity('Early intensity'),
  enduranceBuild('Endurance build'),
  taper('Taper'),
  event('Target event'),
  transition('Transition');

  const CoachPhase(this.label);
  final String label;
}

class CoachConfiguration {
  static const defaultDailyMinutes = 45;
  static const defaultWeekdayMinutes = {
    DateTime.monday: 0,
    DateTime.saturday: 90,
    DateTime.sunday: 90,
  };

  const CoachConfiguration({
    this.principle = CoachPrinciple.consistency,
    this.methodology = CoachMethodology.pyramidal,
    this.ambition = CoachAmbition.build,
    CoachEditorMode? editorMode,
    this.execution = CoachExecution.autoregulated,
    this.preferredDailyMinutes = defaultDailyMinutes,
    this.maxSessionMinutes,
    this.weekdayMinutes = defaultWeekdayMinutes,
    bool? flexibleMondayRest,
    this.startDate,
    this.targetDate,
    this.profile = const CoachPrescriptionProfile(),
  }) : _flexibleMondayRest = flexibleMondayRest,
       _editorMode = editorMode;
  final CoachPrinciple principle;
  final CoachMethodology methodology;
  final CoachAmbition ambition;
  final CoachEditorMode? _editorMode;

  CoachPreset? get preset => CoachPreset.values
      .where(
        (p) =>
            principle == p.principle &&
            methodology == p.methodology &&
            ambition == p.ambition,
      )
      .firstOrNull;

  // A saved editor preference wins. Older custom prescriptions open with
  // their settings visible, including individually measured power anchors.
  CoachEditorMode get editorMode =>
      _editorMode ??
      (preset == null ||
              targetDate != null ||
              execution != CoachExecution.autoregulated ||
              profile.basis != CoachPowerBasis.ftp ||
              profile.cp != null ||
              profile.wPrimeKj != null ||
              profile.mlss != null ||
              profile.fatMax != null ||
              profile.map != null
          ? CoachEditorMode.advanced
          : CoachEditorMode.basic);

  final CoachExecution execution;
  final int? preferredDailyMinutes, maxSessionMinutes;
  // A missing weekday inherits the daily preference, null delegates duration to
  // the coach, and zero reserves a rest day. Keys follow DateTime.weekday.
  final Map<int, int?> weekdayMinutes;
  final bool? _flexibleMondayRest;
  bool get flexibleMondayRest =>
      _flexibleMondayRest ?? identical(weekdayMinutes, defaultWeekdayMinutes);
  bool prefersFlexibleRestOn(DateTime date) =>
      flexibleMondayRest &&
      date.toLocal().weekday == DateTime.monday &&
      preferredMinutesOn(date) == 0;
  final DateTime? startDate, targetDate;

  int? preferredMinutesOn(DateTime date) {
    final weekday = date.toLocal().weekday;
    return weekdayMinutes.containsKey(weekday)
        ? weekdayMinutes[weekday]
        : preferredDailyMinutes;
  }

  /// Time already ridden counts toward the local day's preference, including
  /// the portion of a ride that crossed midnight.
  int? remainingPreferredSeconds(
    DateTime date,
    Iterable<CoachRide> history, {
    bool useDailyPreference = false,
  }) {
    final minutes = useDailyPreference
        ? preferredDailyMinutes
        : preferredMinutesOn(date);
    if (minutes == null) return null;
    final local = date.toLocal();
    final start = DateTime(local.year, local.month, local.day);
    final end = DateTime(local.year, local.month, local.day + 1);
    var remaining = minutes * 60;
    for (final ride in history) {
      final from = ride.start.isBefore(start) ? start : ride.start;
      final finish = ride.start.add(Duration(seconds: ride.seconds));
      final to = finish.isAfter(end) ? end : finish;
      if (to.isAfter(from)) remaining -= to.difference(from).inSeconds;
    }
    return math.max(0, remaining);
  }

  /// Scheduled sessions are owned by the rider's calendar. Surface conflicts
  /// without editing those workouts.
  String? calendarTimeNote(
    DateTime day,
    Iterable<CoachRide> history,
    Iterable<int> sessionSeconds,
  ) {
    final preferred = preferredMinutesOn(day);
    final remaining = remainingPreferredSeconds(day, history);
    final total = sessionSeconds.fold<int>(0, (a, b) => a + b);
    final limit = maxSessionMinutes;
    final notes = [
      if (preferred == 0)
        prefersFlexibleRestOn(day)
            ? 'This calendar session falls on your usual Monday rest day.'
            : 'You set this weekday as a rest day.'
      else if (remaining != null && total > remaining)
        'The scheduled riding exceeds your ${preferred}-minute daily preference.',
      if (limit != null && sessionSeconds.any((s) => s > limit * 60))
        'A scheduled ride exceeds your ${limit}-minute session maximum.',
    ];
    return notes.isEmpty ? null : notes.join(' ');
  }

  final CoachPrescriptionProfile profile;
  String get summary =>
      '${principle.label} · ${methodology.label} · ${ambition.label}';
  String get description =>
      '${principle.description} ${methodology.description} ${ambition.description}';

  CoachGoal get goal => switch (principle) {
    CoachPrinciple.consistency => CoachGoal.consistent,
    CoachPrinciple.aerobicBase => CoachGoal.endurance,
    CoachPrinciple.progressiveOverload => CoachGoal.performance,
    CoachPrinciple.recoveryFirst => CoachGoal.returning,
  };

  factory CoachConfiguration.fromLegacyGoal(CoachGoal goal) => switch (goal) {
    CoachGoal.returning => const CoachConfiguration(
      principle: CoachPrinciple.recoveryFirst,
      ambition: CoachAmbition.maintain,
    ),
    CoachGoal.endurance => const CoachConfiguration(
      principle: CoachPrinciple.aerobicBase,
    ),
    CoachGoal.performance => const CoachConfiguration(
      principle: CoachPrinciple.progressiveOverload,
      ambition: CoachAmbition.stretch,
    ),
    CoachGoal.consistent => const CoachConfiguration(
      ambition: CoachAmbition.maintain,
    ),
  };

  Map<String, dynamic> toJson() => {
    'editorMode': editorMode.name,
    'principle': principle.name,
    'methodology': methodology.name,
    'ambition': ambition.name,
    'execution': execution.name,
    'profile': profile.toJson(),
    'preferredDailyMinutes': preferredDailyMinutes,
    'flexibleMondayRest': flexibleMondayRest,
    if (maxSessionMinutes != null) 'maxSessionMinutes': maxSessionMinutes,
    'weekdayMinutes': {
      for (final e in weekdayMinutes.entries) e.key.toString(): e.value,
    },
    if (startDate != null) 'startDate': startDate!.toIso8601String(),
    if (targetDate != null) 'targetDate': targetDate!.toIso8601String(),
  };

  factory CoachConfiguration.fromJson(
    Map value, {
    CoachGoal fallback = CoachGoal.consistent,
  }) {
    final legacy = CoachConfiguration.fromLegacyGoal(fallback);
    int? minutes(Object? n) => n is int && n >= 5 && n <= 240 ? n : null;
    // Early plans have no time fields. A saved null or empty override map
    // records an explicit choice to let the coach decide.
    final hasTimeSettings =
        value.containsKey('preferredDailyMinutes') ||
        value.containsKey('maxSessionMinutes') ||
        value.containsKey('weekdayMinutes');
    final overrides = <int, int?>{};
    if (value['weekdayMinutes'] case final Map saved) {
      for (final entry in saved.entries) {
        final day = int.tryParse('${entry.key}');
        final duration = entry.value == 0 ? 0 : minutes(entry.value);
        if (day != null &&
            day >= DateTime.monday &&
            day <= DateTime.sunday &&
            (duration != null || entry.value == null))
          overrides[day] = duration;
      }
    }
    T read<T extends Enum>(List<T> values, String key, T otherwise) =>
        values.where((v) => v.name == value[key]).firstOrNull ?? otherwise;
    // Older versions could save an explicit 45 for weekdays that inherited
    // 45. Compare effective availability so that representation migrates too.
    final legacyDaily = minutes(value['preferredDailyMinutes']);
    final defaultWeek = List.generate(7, (i) => i + 1).every((day) {
      final actual = overrides.containsKey(day) ? overrides[day] : legacyDaily;
      return actual == (defaultWeekdayMinutes[day] ?? legacyDaily);
    });
    return CoachConfiguration(
      editorMode: CoachEditorMode.values
          .where((m) => m.name == value['editorMode'])
          .firstOrNull,
      principle: read(CoachPrinciple.values, 'principle', legacy.principle),
      methodology: read(
        CoachMethodology.values,
        'methodology',
        legacy.methodology,
      ),
      ambition: read(CoachAmbition.values, 'ambition', legacy.ambition),
      execution: read(CoachExecution.values, 'execution', legacy.execution),
      preferredDailyMinutes: hasTimeSettings
          ? minutes(value['preferredDailyMinutes'])
          : defaultDailyMinutes,
      maxSessionMinutes: minutes(value['maxSessionMinutes']),
      weekdayMinutes: hasTimeSettings
          ? Map.unmodifiable(overrides)
          : defaultWeekdayMinutes,
      // Older plans persisted the shipped defaults and explicit overrides in
      // the same map. Preserve any customized rest schedule on upgrade.
      flexibleMondayRest: value['flexibleMondayRest'] is bool
          ? value['flexibleMondayRest'] as bool
          : !hasTimeSettings || defaultWeek,
      startDate: DateTime.tryParse('${value['startDate']}'),
      targetDate: DateTime.tryParse('${value['targetDate']}'),
      profile: value['profile'] is Map
          ? CoachPrescriptionProfile.fromJson(value['profile'] as Map)
          : legacy.profile,
    );
  }

  // Count local calendar days across daylight-saving changes.
  static int _day(DateTime t) =>
      DateTime.utc(t.year, t.month, t.day).millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;
  CoachPhase phaseOn(DateTime date) {
    final today = _day(date);
    final remaining = targetDate == null ? null : _day(targetDate!) - today;
    if (remaining == 0) return CoachPhase.event;
    if (remaining != null && remaining > 0 && remaining < 7)
      return CoachPhase.taper;
    if (remaining != null && remaining < 0 && remaining >= -7)
      return CoachPhase.transition;
    // Saving the plan anchors its phases. An undated import stays in its
    // initial phase until the rider saves a plan with an actual start.
    final pastEvent = remaining != null && remaining < -7;
    final start = pastEvent ? _day(targetDate!) + 8 : _day(startDate ?? date);
    final elapsed = math.max(0, today - start);
    if (methodology == CoachMethodology.blockPeriodization) {
      return (elapsed ~/ 7).isEven
          ? CoachPhase.qualityBlock
          : CoachPhase.recoveryBlock;
    }
    if (methodology == CoachMethodology.reversePeriodization) {
      if (targetDate == null || pastEvent) {
        return elapsed % 42 < 21
            ? CoachPhase.earlyIntensity
            : CoachPhase.enduranceBuild;
      }
      final buildDays = math.max(1, _day(targetDate!) - start - 7);
      return elapsed < buildDays ~/ 2
          ? CoachPhase.earlyIntensity
          : CoachPhase.enduranceBuild;
    }
    if ((startDate != null || pastEvent) && (elapsed ~/ 7) % 4 == 3)
      return CoachPhase.deload;
    return CoachPhase.normal;
  }

  // Include today's proposed session in the rolling session distribution.
  CoachSession sessionFor({
    required CoachPhase phase,
    required bool ready,
    required int recentSessions,
    required int recentQuality,
    required int recentHighIntensity,
    required bool aerobicSinceQuality,
    bool dueAfterAerobicWeek = false,
    bool highIntensityThisWeek = false,
  }) {
    if (!ready ||
        phase == CoachPhase.recoveryBlock ||
        phase == CoachPhase.deload ||
        phase == CoachPhase.transition ||
        phase == CoachPhase.enduranceBuild)
      return CoachSession.steady;
    if (principle == CoachPrinciple.aerobicBase && !aerobicSinceQuality)
      return CoachSession.steady;
    if (principle == CoachPrinciple.recoveryFirst && recentSessions < 6)
      return CoachSession.steady;
    if (phase == CoachPhase.earlyIntensity || phase == CoachPhase.qualityBlock)
      return CoachSession.shortHiit;
    final share = (recentQuality + 1) / (recentSessions + 1);
    final topEndDue =
        recentHighIntensity == 0 &&
        ambition == CoachAmbition.stretch &&
        recentSessions >= 8;
    return switch (methodology) {
      CoachMethodology.polarized
          when share <= .20 ||
              (ambition == CoachAmbition.stretch &&
                  !highIntensityThisWeek &&
                  (recentHighIntensity + 1) / (recentSessions + 1) <= .20) =>
        CoachSession.shortHiit,
      CoachMethodology.sweetSpot when share <= .40 || dueAfterAerobicWeek =>
        topEndDue ||
                (ambition == CoachAmbition.stretch &&
                    recentQuality >= 3 &&
                    recentHighIntensity * 4 < recentQuality)
            ? CoachSession.shortHiit
            : CoachSession.longIntervals,
      CoachMethodology.pyramidal when share <= 1 / 3 || dueAfterAerobicWeek =>
        topEndDue ||
                (recentQuality >= 2 && recentHighIntensity * 3 < recentQuality)
            ? CoachSession.shortHiit
            : CoachSession.longIntervals,
      _ => CoachSession.steady,
    };
  }
}
