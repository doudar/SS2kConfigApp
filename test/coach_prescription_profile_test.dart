import 'package:flutter_test/flutter_test.dart';
import 'package:ss2kconfigapp/utils/workout/coach_power_profile.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach.dart';
import 'package:ss2kconfigapp/utils/workout/workout_lobby_choice.dart';

void main() {
  final original = CoachCandidate.fromChoice(
    WorkoutLobbyChoice(
      source: 'LIBRARY',
      content:
          '<workout_file><name>Power check</name><workout><SteadyState Duration="300" Power="0.7"/>'
          '<IntervalsT Repeat="3" OnDuration="120" OffDuration="30" OnPower="1.3" OffPower="0.5"/></workout></workout_file>',
    ),
  )!;
  final advice = CoachAdvice(
    title: 'Intervals',
    reason: 'Quality day.',
    weekTss: 100,
    recommendedTss: original.tss,
    rides: 3,
    unknownRides: 0,
    candidate: original,
  );
  CoachAdvice apply(
    CoachPrescriptionProfile profile, {
    CoachPowerProfile? curve,
  }) => CoachPrescriptionProfile.adjust(
    advice,
    profile,
    ftp: 250,
    powerProfile: curve,
  );

  test(
    'critical power, MLSS and metabolic report change the watts in the loadable workout',
    () {
      final cp = apply(
        const CoachPrescriptionProfile(
          basis: CoachPowerBasis.criticalPower,
          cp: 220,
        ),
      ).candidate!;
      final threshold = apply(
        const CoachPrescriptionProfile(basis: CoachPowerBasis.mlss, mlss: 200),
      ).candidate!;
      final lab = apply(
        const CoachPrescriptionProfile(
          basis: CoachPowerBasis.metabolic,
          fatMax: 140,
          mlss: 210,
          map: 260,
        ),
      ).candidate!;
      expect(
        cp.choice.workout.segments.first.powerLow,
        closeTo(.7 * 220 / 250, .0001),
      );
      expect(
        threshold.choice.workout.segments.first.powerLow,
        closeTo(.7 * 200 / 250, .0001),
      );
      expect(
        lab.choice.workout.segments.first.powerLow,
        closeTo(140 / 250, .0001),
      );
      for (final c in [cp, threshold, lab]) {
        expect(c.seconds, original.seconds);
        expect(c.tss, lessThan(original.tss));
        expect(c.choice.estimatedTss, c.tss);
      }
    },
  );
  test('modeled W′ and the observed curve limit repeated hard efforts', () {
    final modeled = apply(
      const CoachPrescriptionProfile(basis: CoachPowerBasis.powerDuration),
      curve: CoachPowerProfile(
        syncedAt: DateTime(2026, 11),
        bestWatts: {60: 300, 300: 270},
        criticalPower: 220,
        wPrimeJoules: 6500,
      ),
    ).candidate!;
    final powers = modeled.choice.workout.segments
        .skip(1)
        .where((s) => s.duration == 120)
        .map((s) => s.powerLow * 250)
        .toList();
    expect(powers, hasLength(3));
    expect(powers.first, lessThan(270));
    expect(powers[1], lessThan(powers.first));
    expect(powers.last, greaterThanOrEqualTo(220));
  });
  test('missing measurements explain the FTP fallback', () {
    final fallback = apply(
      const CoachPrescriptionProfile(basis: CoachPowerBasis.mlss),
    );
    expect(fallback.candidate, same(original));
    expect(fallback.reason, contains('Using FTP'));
  });
}
