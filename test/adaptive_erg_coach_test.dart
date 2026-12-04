import 'package:flutter_test/flutter_test.dart';
import 'package:ss2kconfigapp/utils/workout/adaptive_erg_coach.dart';

final now = DateTime.utc(2026, 12, 4, 12);
List<ErgSample> samples(
  DateTime end, {
  int count = 60,
  double watts = 130,
  double hr = 120,
  double cadence = 85,
  bool stale = false,
  bool unstable = false,
  bool gap = false,
}) => List.generate(count, (i) {
  final at = end.subtract(
    Duration(seconds: count - 1 - i + (gap && i == 0 ? 5 : 0)),
  );
  return ErgSample(
    at: at,
    watts: watts,
    cadence: cadence,
    hr: unstable && i.isEven ? hr + 30 : hr,
    powerAt: at,
    cadenceAt: at,
    hrAt: stale ? at.subtract(const Duration(seconds: 3)) : at,
  );
});
ErgWindow window({
  String rep = 'warmup',
  ErgRole role = ErgRole.warmup,
  DateTime? at,
  double target = 130,
  double watts = 130,
  double hr = 120,
  String setup = 'verified-fixture-A',
  String ride = 'current',
  ErgTargetValidity validity = ErgTargetValidity.verifiedWatts,
  ErgTrainerEvidence trainer = ErgTrainerEvidence.trackingVerified,
  bool strain = true,
  bool recoveryWeek = false,
  int settled = 60,
  int duration = 180,
  bool stale = false,
  bool unstable = false,
  bool gap = false,
  int count = 60,
}) => ErgWindow(
  ride: ride,
  rep: rep,
  setup: setup,
  role: role,
  target: target,
  validity: validity,
  samples: samples(
    at ?? now,
    watts: watts,
    hr: hr,
    stale: stale,
    unstable: unstable,
    gap: gap,
    count: count,
  ),
  settledSeconds: settled,
  intervalSeconds: duration,
  trainer: trainer,
  riderReportsStrain: strain,
  recoveryWeek: recoveryWeek,
);
List<ErgBaseline> history() => List.generate(
  3,
  (i) => ErgBaseline(
    ride: 'previous$i',
    setup: 'verified-fixture-A',
    at: now.subtract(Duration(days: i + 1)),
    watts: 130,
    cadence: 85,
    hr: 120 + i.toDouble(),
  ),
);
AdaptiveErgCoach coach({bool enabled = true, List<ErgBaseline>? baseline}) =>
    AdaptiveErgCoach(
      enabled: enabled,
      ride: 'current',
      setup: 'verified-fixture-A',
      history: baseline ?? history(),
    );
DateTime prime(AdaptiveErgCoach c) {
  c.compareWarmup(window(hr: 140), now);
  for (var i = 1; i <= 2; i++) {
    final t = now.add(Duration(minutes: i * 2));
    c.observe(
      window(
        rep: 'hard$i',
        role: ErgRole.hard,
        at: t,
        target: 220,
        watts: 180,
        hr: 155,
      ),
      t,
    );
  }
  return now.add(const Duration(minutes: 4));
}

bool notice(AdaptiveErgCoach c, DateTime t, {int seconds = 10}) =>
    c.beginRecoveryNotice(
      window(rep: 'recovery', role: ErgRole.recovery, at: t),
      t,
      Duration(seconds: seconds),
    );
int next(
  AdaptiveErgCoach c,
  DateTime t, {
  ErgRole role = ErgRole.hard,
  int target = 220,
  bool fresh = true,
  bool boundary = true,
  bool manual = false,
  bool recoveryWeek = false,
  int duration = 180,
  ErgTargetValidity validity = ErgTargetValidity.verifiedWatts,
}) => c.targetForNext(
  next: window(
    rep: 'next',
    role: role,
    at: t,
    target: target.toDouble(),
    recoveryWeek: recoveryWeek,
    duration: duration,
    validity: validity,
  ),
  now: t,
  originalWatts: target,
  naturalBoundary: boundary,
  freshControlEvidence: fresh,
  manualOverride: manual,
);

void main() {
  test(
    'overlapping reps, stale baseline history and uncertain warmup invalidate evidence',
    () {
      final c = coach();
      c.compareWarmup(window(hr: 140), now);
      final t = now.add(const Duration(minutes: 2));
      for (final rep in ['a', 'b']) {
        c.observe(
          window(
            rep: rep,
            role: ErgRole.hard,
            at: t,
            target: 220,
            watts: 180,
            hr: 155,
          ),
          t,
        );
      }
      expect(notice(c, t), isFalse);
      final ready = coach();
      final end = prime(ready);
      expect(ready.compareWarmup(window(stale: true, at: end), end), isNull);
      expect(ready.message, isNull);
      expect(notice(ready, end), isFalse);
      final old = history()
          .map(
            (b) => ErgBaseline(
              ride: b.ride,
              setup: b.setup,
              at: now.subtract(const Duration(days: 29)),
              watts: b.watts,
              cadence: b.cadence,
              hr: b.hr,
            ),
          )
          .toList();
      expect(coach(baseline: old).compareWarmup(window(), now), isNull);
      final shown = coach();
      final at = prime(shown);
      expect(notice(shown, at), isTrue);
      expect(notice(shown, at.add(const Duration(seconds: 2))), isFalse);
      expect(next(shown, at.add(const Duration(seconds: 5))), 209);
    },
  );
  test(
    'baseline requires steady measured warmup, freshness, settling and history',
    () {
      expect(ErgBaseline.fromWindow(window(), now), isNotNull);
      for (final w in [
        window(stale: true),
        window(unstable: true),
        window(gap: true),
        window(settled: 59),
        window(count: 59),
        window(watts: 0),
        window(watts: 100),
        window(role: ErgRole.ramp),
        window(validity: ErgTargetValidity.unknown),
        window(setup: ''),
        window(recoveryWeek: true),
      ]) {
        expect(ErgBaseline.fromWindow(w, now), isNull);
      }
      for (final c in [
        coach(baseline: []),
        coach(baseline: history().take(2).toList()),
        coach(baseline: List.filled(3, history().first)),
        AdaptiveErgCoach(
          enabled: true,
          ride: 'current',
          setup: 'different',
          history: history(),
        ),
      ]) {
        expect(c.compareWarmup(window(), now), isNull);
        expect(c.message, isNull);
      }
    },
  );
  test('low and normal copy keep plan, high HR alone is a check-in', () {
    expect(
      coach().compareWarmup(window(hr: 110), now),
      'Nice work. Your heart rate is lower than usual at this power. We’ll stick with the plan.',
    );
    expect(
      coach().compareWarmup(window(), now),
      'Your heart rate is right around your usual for this power. We’ll stick with the plan.',
    );
    final c = coach();
    expect(
      c.compareWarmup(window(hr: 140), now),
      contains('How are you feeling?'),
    );
    expect(notice(c, now), isFalse);
    expect(next(c, now), 220);
    expect(coach().compareWarmup(window(stale: true), now), isNull);
  });
  test(
    'one 5 percent reduction after complete recovery notice, never compounds',
    () {
      final c = coach();
      final t = prime(c);
      expect(notice(c, t), isTrue);
      expect(c.state, ErgAdaptationState.notice);
      expect(c.message, 'Easing the remaining hard intervals by 5%');
      final boundary = t.add(const Duration(seconds: 5));
      expect(next(c, boundary), 209);
      expect(next(c, boundary.add(const Duration(minutes: 3))), 209);
      expect(c.state, ErgAdaptationState.adjusted);
      expect(c.recap, contains('5%'));
      expect(next(c, boundary, role: ErgRole.recovery, target: 100), 100);
      expect(next(c, boundary, role: ErgRole.ramp, target: 180), 180);
      expect(next(c, boundary, duration: 30), 220);
      expect(next(c, boundary, recoveryWeek: true), 220);
    },
  );
  test('one rep or duplicate rep observations never qualify', () {
    final c = coach();
    c.compareWarmup(window(hr: 140), now);
    final t = now.add(const Duration(minutes: 2));
    final miss = window(
      rep: 'one',
      role: ErgRole.hard,
      at: t,
      target: 220,
      watts: 180,
      hr: 155,
    );
    c.observe(miss, t);
    c.observe(miss, t);
    expect(notice(c, t), isFalse);
  });
  test(
    'unknown trainer, limits, faults, no strain, unstable HR and target quality block',
    () {
      final bad = <ErgWindow Function(DateTime)>[
        (t) => window(
          role: ErgRole.hard,
          at: t,
          target: 220,
          watts: 180,
          trainer: ErgTrainerEvidence.unknown,
        ),
        (t) => window(
          role: ErgRole.hard,
          at: t,
          target: 220,
          watts: 180,
          trainer: ErgTrainerEvidence.saturated,
        ),
        (t) => window(
          role: ErgRole.hard,
          at: t,
          target: 220,
          watts: 180,
          trainer: ErgTrainerEvidence.fault,
        ),
        (t) => window(
          role: ErgRole.hard,
          at: t,
          target: 220,
          watts: 180,
          strain: false,
        ),
        (t) => window(
          role: ErgRole.hard,
          at: t,
          target: 220,
          watts: 180,
          stale: true,
        ),
        (t) => window(
          role: ErgRole.hard,
          at: t,
          target: 220,
          watts: 180,
          unstable: true,
        ),
        (t) => window(role: ErgRole.hard, at: t, target: 220, watts: 220),
        (t) => window(
          role: ErgRole.ramp,
          at: t,
          target: 522,
          watts: 180,
          validity: ErgTargetValidity.suspicious,
        ),
        (t) => window(
          role: ErgRole.hard,
          at: t,
          target: 522,
          watts: 180,
          validity: ErgTargetValidity.unknown,
        ),
        (t) => window(
          role: ErgRole.hard,
          at: t,
          target: 220,
          watts: 180,
          recoveryWeek: true,
        ),
        (t) => window(
          role: ErgRole.hard,
          at: t,
          target: 220,
          watts: 180,
          duration: 30,
        ),
        (t) => window(
          role: ErgRole.hard,
          at: t,
          target: 220,
          watts: 180,
          settled: 10,
        ),
      ];
      for (final make in bad) {
        final c = coach();
        final t = prime(c);
        c.observe(make(t), t);
        expect(notice(c, t), isFalse);
        expect(next(c, t), 220);
      }
    },
  );
  test(
    'notice must last five seconds; cancel, restore and control changes lock ride',
    () {
      for (final mode in [
        'early',
        'stale',
        'late',
        'skip',
        'manual',
        'cancel',
        'restore',
      ]) {
        final c = coach();
        final t = prime(c);
        expect(notice(c, t, seconds: 4), isFalse);
        expect(notice(c, t), isTrue);
        if (mode == 'restore') {
          expect(next(c, t.add(const Duration(seconds: 5))), 209);
          c.cancel();
        }
        if (mode == 'cancel') c.cancel();
        final at = t.add(
          Duration(
            seconds: mode == 'early'
                ? 4
                : mode == 'late'
                ? 31
                : 5,
          ),
        );
        expect(
          next(
            c,
            at,
            fresh: mode != 'stale',
            boundary: mode != 'skip',
            manual: mode == 'manual',
          ),
          220,
        );
        c.observe(
          window(role: ErgRole.hard, at: at, target: 220, watts: 180),
          at,
        );
        expect(notice(c, at), isFalse);
        expect(next(c, at.add(const Duration(seconds: 5))), 220);
      }
    },
  );
  test(
    'opt-out and missing baseline always preserve exact original target',
    () {
      for (final c in [coach(enabled: false), coach(baseline: [])]) {
        final t = prime(c);
        expect(notice(c, t), isFalse);
        for (final watts in [0, 76, 157, 174, 220, 522]) {
          expect(
            next(c, t.add(const Duration(seconds: 5)), target: watts),
            watts,
          );
        }
        expect(c.message, isNull);
      }
    },
  );
}
