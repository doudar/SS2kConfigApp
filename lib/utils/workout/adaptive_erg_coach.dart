import 'dart:math' as math;

/// Deliberately has no DeviceData or command dependency. Live telemetry does not
/// yet establish all required evidence; see docs/adaptive_erg_pilot.md.
enum ErgRole { warmup, hard, recovery, easy, ramp, unknown }

enum ErgTargetValidity { verifiedWatts, unknown, suspicious }

enum ErgTrainerEvidence { trackingVerified, unknown, saturated, fault }

enum ErgAdaptationState { watching, notice, adjusted, original }

class ErgSample {
  const ErgSample({
    required this.at,
    required this.watts,
    required this.cadence,
    required this.hr,
    required this.powerAt,
    required this.cadenceAt,
    required this.hrAt,
  });
  final DateTime at, powerAt, cadenceAt, hrAt;
  final double watts, cadence, hr;
  bool get valid =>
      watts.isFinite &&
      watts > 0 &&
      watts < 2500 &&
      cadence.isFinite &&
      cadence >= 40 &&
      cadence <= 180 &&
      hr.isFinite &&
      hr >= 40 &&
      hr <= 230 &&
      [powerAt, cadenceAt, hrAt].every(
        (t) => !t.isAfter(at) && at.difference(t) <= const Duration(seconds: 2),
      );
}

class ErgWindow {
  const ErgWindow({
    required this.ride,
    required this.rep,
    required this.setup,
    required this.role,
    required this.target,
    required this.validity,
    required this.samples,
    required this.settledSeconds,
    required this.intervalSeconds,
    this.trainer = ErgTrainerEvidence.unknown,
    this.riderReportsStrain = false,
    this.recoveryWeek = false,
  });
  final String ride, rep, setup;
  final ErgRole role;
  final double target;
  final ErgTargetValidity validity;
  final List<ErgSample> samples;
  final int settledSeconds, intervalSeconds;
  final ErgTrainerEvidence trainer;
  final bool riderReportsStrain, recoveryWeek;

  bool reliable(DateTime now) {
    if (setup.isEmpty ||
        samples.length < 30 ||
        samples.any((s) => !s.valid) ||
        settledSeconds < 30 ||
        intervalSeconds < 120 ||
        validity != ErgTargetValidity.verifiedWatts ||
        !target.isFinite ||
        target <= 0 ||
        target > 2500 ||
        recoveryWeek)
      return false;
    if (samples.last.at.isAfter(now) ||
        now.difference(samples.last.at) > const Duration(seconds: 2))
      return false;
    for (var i = 1; i < samples.length; i++) {
      final gap = samples[i].at.difference(samples[i - 1].at);
      if (gap < const Duration(milliseconds: 500) ||
          gap > const Duration(milliseconds: 1500))
        return false;
    }
    final medianHr = ergMedian(samples.map((s) => s.hr));
    if (samples.any((s) => (s.hr - medianHr).abs() > 8)) return false;
    return samples.last.at.difference(samples.first.at) >=
        const Duration(seconds: 29);
  }
}

double ergMedian(Iterable<double> values) {
  final sorted = values.toList()..sort();
  final middle = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[middle]
      : (sorted[middle - 1] + sorted[middle]) / 2;
}

class ErgBaseline {
  const ErgBaseline({
    required this.ride,
    required this.setup,
    required this.at,
    required this.watts,
    required this.cadence,
    required this.hr,
  });
  final String ride, setup;
  final DateTime at;
  final double watts, cadence, hr;

  static ErgBaseline? fromWindow(ErgWindow w, DateTime now) {
    if (w.role != ErgRole.warmup ||
        !w.reliable(now) ||
        w.settledSeconds < 60 ||
        w.samples.length < 60)
      return null;
    final watts = ergMedian(w.samples.map((s) => s.watts));
    final cadence = ergMedian(w.samples.map((s) => s.cadence));
    final hr = ergMedian(w.samples.map((s) => s.hr));
    // Engineering quality bounds for this pilot, not readiness cutoffs.
    if (w.samples.any(
          (s) =>
              (s.watts - watts).abs() > math.max(5, watts * .05) ||
              (s.cadence - cadence).abs() > 5 ||
              (s.hr - hr).abs() > 5,
        ) ||
        (watts - w.target).abs() > math.max(5, w.target * .05))
      return null;
    return ErgBaseline(
      ride: w.ride,
      setup: w.setup,
      at: w.samples.last.at,
      watts: watts,
      cadence: cadence,
      hr: hr,
    );
  }

  Map<String, Object> toJson() => {
    'ride': ride,
    'setup': setup,
    'at': at.toIso8601String(),
    'watts': watts,
    'cadence': cadence,
    'hr': hr,
  };
  static ErgBaseline? fromJson(Map<String, dynamic> j) {
    final at = DateTime.tryParse(j['at']?.toString() ?? '');
    final w = j['watts'], c = j['cadence'], h = j['hr'];
    if (at == null ||
        j['ride'] is! String ||
        j['setup'] is! String ||
        w is! num ||
        c is! num ||
        h is! num ||
        !w.isFinite ||
        w <= 0 ||
        w >= 2500 ||
        !c.isFinite ||
        c < 40 ||
        c > 180 ||
        !h.isFinite ||
        h < 40 ||
        h > 230)
      return null;
    return ErgBaseline(
      ride: j['ride'],
      setup: j['setup'],
      at: at,
      watts: w.toDouble(),
      cadence: c.toDouble(),
      hr: h.toDouble(),
    );
  }
}

/// Pure fixture pilot. A future live adapter must prove target provenance,
/// source/setup compatibility, freshness and exclusion of trainer limitations.
class AdaptiveErgCoach {
  AdaptiveErgCoach({
    required this.enabled,
    required this.ride,
    required this.setup,
    this.history = const [],
  });
  final bool enabled;
  final String ride, setup;
  final List<ErgBaseline> history;
  static const reduction = .05; // One-time conservative beta design constant.
  static const noticeDuration = Duration(seconds: 5);
  ErgAdaptationState state = ErgAdaptationState.watching;
  final _missedReps = <String>{};
  DateTime? _elevatedAt, _lastEvidence, _noticeAt, _lastMissEnd;
  String? _noticeRep;
  String? message;
  bool _used = false;
  bool _applied = false;
  bool _eligible = false;

  String get recap => state == ErgAdaptationState.adjusted
      ? 'Remaining eligible hard intervals eased by 5%.'
      : _applied
      ? 'Hard intervals eased by 5%; original targets restored.'
      : 'No ERG adjustment.';

  String? compareWarmup(ErgWindow w, DateTime now) {
    message = null;
    _elevatedAt = null;
    _missedReps.clear();
    _eligible = false;
    _lastMissEnd = null;
    if (!enabled ||
        state != ErgAdaptationState.watching ||
        w.ride != ride ||
        w.setup != setup)
      return null;
    final current = ErgBaseline.fromWindow(w, now);
    if (current == null) return null;
    final candidates =
        history
            .where(
              (b) =>
                  b.hr.isFinite &&
                  b.hr >= 40 &&
                  b.hr <= 230 &&
                  b.ride != ride &&
                  b.setup == setup &&
                  !b.at.isAfter(now) &&
                  now.difference(b.at) <= const Duration(days: 28) &&
                  (b.watts - current.watts).abs() <=
                      math.max(5, current.watts * .05) &&
                  (b.cadence - current.cadence).abs() <= 5,
            )
            .toList()
          ..sort((a, b) => b.at.compareTo(a.at));
    final rides = <String>{};
    final recent = candidates.where((b) => rides.add(b.ride)).take(7).toList();
    if (recent.length < 3) return null;
    final usual = ergMedian(recent.map((b) => b.hr));
    if (recent.any((b) => (b.hr - usual).abs() > 8)) return null;
    final difference = current.hr - usual;
    _elevatedAt = difference > 10 ? now : null;
    _missedReps.clear();
    message = difference > 10
        ? 'Your heart rate is higher than usual at this power. How are you feeling?'
        : difference < -5
        ? 'Nice work. Your heart rate is lower than usual at this power. We’ll stick with the plan.'
        : 'Your heart rate is right around your usual for this power. We’ll stick with the plan.';
    return message;
  }

  void observe(ErgWindow w, DateTime now) {
    if (!enabled || _used || state != ErgAdaptationState.watching) return;
    _eligible = false;
    if (w.ride != ride ||
        w.setup != setup ||
        !w.reliable(now) ||
        w.trainer != ErgTrainerEvidence.trackingVerified ||
        w.role != ErgRole.hard ||
        !w.riderReportsStrain ||
        _elevatedAt == null ||
        now.isBefore(_elevatedAt!) ||
        now.difference(_elevatedAt!) > const Duration(minutes: 10)) {
      _missedReps.clear();
      return;
    }
    // Repeated sustained misses after settling, across distinct hard reps.
    if (w.samples.every((s) => s.watts < w.target * .95)) {
      if (_missedReps.contains(w.rep)) {
        _eligible = _missedReps.length >= 2;
        return;
      }
      if (_lastMissEnd != null && !w.samples.first.at.isAfter(_lastMissEnd!)) {
        _missedReps.clear();
        return;
      }
      _missedReps.add(w.rep);
      _lastMissEnd = w.samples.last.at;
      _lastEvidence = now;
      _eligible = _missedReps.length >= 2;
    } else {
      _missedReps.clear();
    }
  }

  bool beginRecoveryNotice(
    ErgWindow recovery,
    DateTime now,
    Duration remaining,
  ) {
    if (!enabled ||
        _used ||
        state != ErgAdaptationState.watching ||
        !_eligible ||
        _lastEvidence == null ||
        now.isBefore(_lastEvidence!) ||
        now.difference(_lastEvidence!) > const Duration(seconds: 30) ||
        recovery.ride != ride ||
        recovery.setup != setup ||
        recovery.role != ErgRole.recovery ||
        !recovery.reliable(now) ||
        recovery.trainer != ErgTrainerEvidence.trackingVerified ||
        remaining < noticeDuration)
      return false;
    state = ErgAdaptationState.notice;
    _noticeAt = now;
    _noticeRep = recovery.rep;
    message = 'Easing the remaining hard intervals by 5%';
    return true;
  }

  /// Called only at a natural interval boundary in the fixture runner.
  /// No reduction midway through an interval, on skip, or after stale data.
  int targetForNext({
    required ErgWindow next,
    required DateTime now,
    required int originalWatts,
    required bool naturalBoundary,
    required bool freshControlEvidence,
    bool manualOverride = false,
  }) {
    if (!enabled) return originalWatts;
    if (!naturalBoundary || !freshControlEvidence || manualOverride) {
      cancel();
      return originalWatts;
    }
    final hard =
        next.role == ErgRole.hard &&
        next.intervalSeconds >= 120 &&
        !next.recoveryWeek &&
        next.validity == ErgTargetValidity.verifiedWatts &&
        next.target.isFinite &&
        next.target > 0 &&
        next.target <= 2500 &&
        next.target.round() == originalWatts &&
        next.ride == ride &&
        next.setup == setup &&
        next.trainer == ErgTrainerEvidence.trackingVerified;
    if (state == ErgAdaptationState.notice) {
      if (_noticeAt == null ||
          now.difference(_noticeAt!) < noticeDuration ||
          now.difference(_noticeAt!) > const Duration(seconds: 30) ||
          next.rep == _noticeRep ||
          !hard) {
        cancel();
        return originalWatts;
      }
      state = ErgAdaptationState.adjusted;
      _used = true;
      _applied = true;
      message = null;
    }
    return state == ErgAdaptationState.adjusted && hard
        ? (originalWatts * (1 - reduction)).round()
        : originalWatts;
  }

  /// Pause, stop, skip, reconnect, opt-out, decline or manual override invalidates
  /// pending evidence. Never issue a command here (especially mid-interval).
  void cancel() {
    state = ErgAdaptationState.original;
    _used = true;
    _eligible = false;
    message = null;
    _missedReps.clear();
  }
}
