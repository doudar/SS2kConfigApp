import 'package:flutter_test/flutter_test.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach_recovery.dart';
import 'package:ss2kconfigapp/utils/workout/workout_lobby_choice.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach_repository.dart';

final now = DateTime(2026, 9, 10, 12);
CoachCandidate candidate(
  String name,
  double power,
  int seconds, {
  String source = 'BUILT-IN',
  bool varied = true,
}) {
  final steps = varied
      ? '<IntervalsT Repeat="2" OnDuration="${seconds ~/ 4}" OffDuration="${seconds ~/ 4}" OnPower="${power + .045}" OffPower="${power - .045}"/>'
      : '<SteadyState Duration="$seconds" Power="$power"/>';
  return CoachCandidate.fromChoice(
    WorkoutLobbyChoice(
      source: source,
      content:
          '<workout_file><name>$name</name><workout>$steps</workout></workout_file>',
    ),
  )!;
}

CoachRide ride(
  int days,
  double? tss, {
  String? id,
  bool remote = false,
  int seconds = 3600,
}) => CoachRide(
  id: id ?? '$days',
  start: now.subtract(Duration(days: days)),
  seconds: seconds,
  tss: tss,
  remote: remote,
);
List<CoachRide> baseline() => [
  for (final day in [8, 10, 12, 15, 17, 19, 22, 24, 26, 29, 31, 33])
    ride(day, 50),
];
final choices = [
  candidate('Easy spin', .55, 2400),
  candidate('Endurance', .7, 3600, source: 'YOUR LIBRARY'),
  candidate('Tempo', .85, 2400, source: 'INTERVALS.ICU'),
];

void main() {
  group('interval execution feedback', () {
    CoachRide attempt(
      CoachExecutionStatus status, {
      int days = 4,
      double tss = 50,
      int unknown = 0,
    }) => CoachRide(
      id: 'attempt',
      start: now.subtract(Duration(days: days)),
      seconds: 3600,
      tss: tss,
      hasQualityEfforts: true,
      execution: CoachExecutionResult(
        status: status,
        plannedIntervals: 4,
        completedIntervals: status == CoachExecutionStatus.completed ? 4 : 2,
        unknownIntervals: unknown,
        peakTargetFraction: .93,
        prescribedSession: CoachSession.longIntervals,
        plannedWorkSeconds: 1200,
        completedWorkSeconds: status == CoachExecutionStatus.completed
            ? 1200
            : 600,
      ),
    );
    CoachAdvice prescribe(
      CoachRide attempted, {
      List<CoachRide> projected = const [],
      List<CoachCandidate> library = const [],
    }) => WorkoutCoach.recommend(
      history: [...baseline(), ride(2, 40), ride(6, 40), attempted],
      now: now,
      configuration: const CoachConfiguration(
        methodology: CoachMethodology.sweetSpot,
      ),
      target: CoachRange(400, 500),
      projectedRides: projected,
      candidates: library,
    );
    test(
      'the next comparable set respects the completed or partial work dose',
      () {
        final full = prescribe(attempt(CoachExecutionStatus.completed));
        expect(full.candidate!.session, CoachSession.longIntervals);
        expect(
          full.candidate!.intervalWorkSeconds,
          inInclusiveRange(601, 1260),
        );
        final partial = prescribe(
          attempt(CoachExecutionStatus.partial),
          library: [full.candidate!],
        );
        expect(partial.candidate!.session, CoachSession.longIntervals);
        expect(
          partial.candidate!.choice.content,
          isNot(full.candidate!.choice.content),
        );
        expect(partial.reason, contains('2 of 4'));
        for (final choice in [partial.candidate!, ...partial.alternatives]) {
          expect(choice.intervalWorkSeconds, lessThanOrEqualTo(600));
        }
      },
    );
    test(
      'stale, uncertain and superseded attempts do not limit the next set',
      () {
        for (final advice in [
          prescribe(attempt(CoachExecutionStatus.partial, days: 11)),
          prescribe(attempt(CoachExecutionStatus.partial, unknown: 1)),
          prescribe(
            attempt(CoachExecutionStatus.partial, days: 9),
            projected: [ride(5, 75)],
          ),
        ]) {
          expect(advice.reason, isNot(contains('2 of 4')));
          expect(advice.candidate!.intervalWorkSeconds, greaterThan(600));
        }
      },
    );
    test('a hard substitute receives actual load credit and recovery', () {
      final result = prescribe(
        attempt(CoachExecutionStatus.substituted, days: 0, tss: 110),
      );
      expect(result.rest, isTrue);
      expect(result.weekTss, 190);
      expect(result.reason, contains('110 TSS'));
    });
    test('short HIIT variants respect the cap on hard seconds', () {
      for (var variant = 0; variant < 5; variant++) {
        CoachCandidate? build(int cap) => generateCoachWorkout(
          goal: CoachGoal.performance,
          session: CoachSession.shortHiit,
          easy: false,
          targetTss: 35,
          maxSeconds: 3600,
          maxIntensity: .96,
          maxPeak: 1.25,
          maxTss: 45,
          variation: variant,
          maxIntervalSeconds: cap,
        );
        expect(build(150), isNull);
        final result = build(360)!;
        expect(result.intervalWorkSeconds, inInclusiveRange(180, 360));
        expect(result.session, CoachSession.shortHiit);
      }
    });
    test(
      'remote load and local execution survive dedupe and cache roundtrip',
      () {
        final local = attempt(CoachExecutionStatus.partial);
        final remote = ride(4, 58, id: 'remote', remote: true);
        final merged = WorkoutCoach.mergeRides([local, remote]).single;
        final cached = CoachRide.fromJson(merged.toJson());
        expect(cached.tss, 58);
        expect(cached.execution?.completedWorkSeconds, 600);
        expect(cached.execution?.status, CoachExecutionStatus.partial);
        expect(CoachRide.fromJson(remote.toJson()).execution, isNull);
      },
    );
  });

  test('a weekly training slot rotates through different aerobic formats', () {
    final names = <String>{};
    for (var week = 0; week < 7; week++) {
      final advice = WorkoutCoach.recommend(
        now: DateTime(2026, 12, 1 + 7 * week, 12),
        history: [],
        candidates: [],
        configuration: const CoachConfiguration(),
      );
      expect(advice.candidate!.session, CoachSession.steady);
      names.add(advice.candidate!.choice.name);
    }
    expect(names, hasLength(7));
  });
  group('training after a rested Sunday', () {
    final monday = DateTime(2026, 11, 30, 12);
    const ambitious = CoachConfiguration(
      ambition: CoachAmbition.stretch,
      methodology: CoachMethodology.polarized,
      principle: CoachPrinciple.progressiveOverload,
      maxSessionMinutes: 40,
    );
    CoachRide logged(int ago, {double tss = 45, bool high = false}) =>
        CoachRide(
          id: 'ride-$ago',
          start: monday.subtract(Duration(days: ago)),
          seconds: 3600,
          tss: tss,
          hasHighIntensityEfforts: high,
        );
    // The last four weeks include plenty of threshold work but no VO2 work.
    final completed = [
      logged(2),
      logged(4, tss: 78),
      logged(6),
      for (final d in [8, 10, 12, 15, 17, 19, 22, 24, 26]) logged(d, tss: 75),
    ];
    CoachAdvice suggest({
      CoachConfiguration config = ambitious,
      List<CoachRide>? rides,
      List<CoachRide> projected = const [],
      bool incomplete = false,
      int fatigue = 1,
    }) => WorkoutCoach.recommend(
      candidates: const [],
      now: monday,
      history: rides ?? completed,
      configuration: config,
      incomplete: incomplete,
      projectedRides: projected,
      wellness: [
        CoachWellness(
          day: DateTime(monday.year, monday.month, monday.day),
          fitness: 60,
          fatigueLoad: 52,
          fatigue: fatigue,
        ),
      ],
    );

    test(
      'an eligible polarized rider gets actual high intervals after Sunday off',
      () {
        final advice = suggest();
        expect(advice.rest, isFalse);
        expect(advice.reason, contains('Sunday'));
        expect(advice.candidate!.session, CoachSession.shortHiit);
        expect(advice.candidate!.seconds, lessThanOrEqualTo(40 * 60));
        expect(advice.candidate!.peakIntensity, greaterThanOrEqualTo(1.05));
        expect(
          suggest(
            rides: [
              for (final r in completed)
                if (r.id != 'ride-4') r,
              logged(4, tss: 78, high: true),
            ],
          ).candidate!.session,
          CoachSession.steady,
        );
      },
    );

    test(
      'aggressive sweet spot and pyramidal plans rotate in a top-end stimulus',
      () {
        final aerobicBlock = [
          for (final d in [2, 4, 6, 8, 10, 12, 15, 18, 21, 24]) logged(d),
        ];
        for (final method in [
          CoachMethodology.sweetSpot,
          CoachMethodology.pyramidal,
        ]) {
          final config = CoachConfiguration(
            ambition: CoachAmbition.stretch,
            methodology: method,
          );
          expect(
            suggest(config: config, rides: aerobicBlock).candidate!.session,
            CoachSession.shortHiit,
          );
          expect(
            suggest(
              config: config,
              rides: [...aerobicBlock, logged(16, high: true)],
            ).candidate!.session,
            CoachSession.longIntervals,
          );
        }
      },
    );

    test('longer generated HIIT repeats depend on completed training', () {
      final tuesday = monday.add(const Duration(days: 1));
      final previousIntervals = logged(9, high: true);
      CoachAdvice plan({bool experienced = false, bool forecastOnly = false}) =>
          WorkoutCoach.recommend(
            now: tuesday,
            history: [
              ...completed,
              logged(3),
              if (experienced) previousIntervals,
            ],
            projectedRides: [if (forecastOnly) previousIntervals],
            candidates: [],
            configuration: ambitious,
            wellness: [
              CoachWellness(
                day: DateTime(tuesday.year, tuesday.month, tuesday.day),
                fitness: 60,
                fatigueLoad: 52,
              ),
            ],
          );
      bool hasLongRepeats(CoachCandidate c) =>
          c.choice.workout.segments
              .where((s) => s.minPower >= 1.05 && s.duration == 180)
              .length >=
          2;
      for (final advice in [plan(), plan(forecastOnly: true)]) {
        expect(advice.candidate!.session, CoachSession.shortHiit);
        expect(
          [advice.candidate!, ...advice.alternatives].any(hasLongRepeats),
          isFalse,
        );
      }
      expect(hasLongRepeats(plan(experienced: true).candidate!), isTrue);
    });

    test(
      'availability, incomplete records, workload and recovery can retain Monday rest',
      () {
        const pinned = CoachConfiguration(
          ambition: CoachAmbition.stretch,
          flexibleMondayRest: false,
        );
        final crossesIntoSunday = CoachRide(
          id: 'late',
          start: DateTime(2026, 11, 28, 23, 55),
          seconds: 900,
          tss: 10,
        );
        for (final result in [
          suggest(config: const CoachConfiguration()),
          suggest(config: CoachConfiguration.fromJson(pinned.toJson())),
          suggest(incomplete: true),
          suggest(rides: []),
          suggest(fatigue: 4),
          suggest(rides: [...completed, logged(1)]),
          suggest(rides: [...completed, crossesIntoSunday]),
          suggest(projected: [logged(1)]),
        ]) {
          expect(result.rest, isTrue);
          expect(result.candidate, isNull);
        }
        final old = ambitious.toJson()..remove('flexibleMondayRest');
        expect(CoachConfiguration.fromJson(old).flexibleMondayRest, isTrue);
        (old['weekdayMinutes'] as Map)['2'] = old['preferredDailyMinutes'];
        expect(CoachConfiguration.fromJson(old).flexibleMondayRest, isTrue);
        old['weekdayMinutes'] = {'1': 0, '3': 0};
        expect(CoachConfiguration.fromJson(old).flexibleMondayRest, isFalse);
      },
    );
  });
  test(
    'new and legacy plans get the default week while saved time choices survive upgrades',
    () {
      final monday = DateTime(2026, 11, 30);
      List<int?> schedule(CoachConfiguration config) => List.generate(
        7,
        (i) => config.preferredMinutesOn(
          DateTime(monday.year, monday.month, monday.day + i),
        ),
      );
      for (final config in [
        const CoachConfiguration(),
        CoachConfiguration.fromLegacyGoal(CoachGoal.endurance),
        CoachConfiguration.fromJson({'ambition': 'stretch'}),
      ]) {
        expect(schedule(config), [0, 45, 45, 45, 45, 90, 90]);
        expect(
          WorkoutCoach.recommend(
            history: [],
            candidates: [],
            now: monday,
            configuration: config,
          ).rest,
          isTrue,
        );
        expect(config.maxSessionMinutes, isNull);
      }
      final saved = CoachConfiguration.fromJson({
        'maxSessionMinutes': 35,
        'preferredDailyMinutes': 65,
      });
      expect(schedule(saved), List.filled(7, 65));
      expect(saved.maxSessionMinutes, 35);
      final cleared = CoachConfiguration.fromJson(
        const CoachConfiguration(
          preferredDailyMinutes: null,
          weekdayMinutes: {},
        ).toJson(),
      );
      expect(schedule(cleared), List.filled(7, null));
    },
  );
  test(
    'Coach decides on one weekday ignores only the daily preference, including after saving',
    () {
      final plan = CoachConfiguration.fromJson(
        const CoachConfiguration(
          preferredDailyMinutes: 15,
          maxSessionMinutes: 30,
          weekdayMinutes: {DateTime.monday: null, DateTime.tuesday: 0},
        ).toJson(),
      );
      final monday = DateTime(2026, 11, 30, 12);
      final history = [
        CoachRide(
          id: 'morning',
          start: DateTime(2026, 11, 30, 8),
          seconds: 15 * 60,
          tss: 3,
        ),
      ];
      expect(plan.remainingPreferredSeconds(monday, history), isNull);
      expect(plan.preferredMinutesOn(DateTime(2026, 12, 1)), 0);
      expect(plan.preferredMinutesOn(DateTime(2026, 12, 2)), 15);
      expect(
        plan.calendarTimeNote(monday, history, [35 * 60]),
        'A scheduled ride exceeds your 30-minute session maximum.',
      );
      final advice = WorkoutCoach.recommend(
        history: history,
        candidates: [],
        now: monday,
        configuration: plan,
      );
      expect(advice.rest, isFalse);
      expect(advice.candidate!.seconds, lessThanOrEqualTo(30 * 60));
    },
  );

  test(
    'daily time can flex for a library match but the session maximum is firm',
    () {
      // An easy 32-minute ride is a close load match for a 30-minute preference.
      final library = candidate('Easy waves from library', .55, 32 * 60);
      CoachAdvice recommend(int maxMinutes) => WorkoutCoach.recommend(
        history: [],
        candidates: [library],
        now: now,
        configuration: CoachConfiguration(
          preferredDailyMinutes: 30,
          maxSessionMinutes: maxMinutes,
        ),
      );
      expect(recommend(45).candidate?.choice.name, library.choice.name);
      final shorter = recommend(30);
      expect(shorter.candidate!.choice.source, 'COACH GENERATED');
      expect(shorter.candidate!.seconds, lessThanOrEqualTo(1800));
      expect(shorter.candidate!.peakIntensity, lessThanOrEqualTo(.70));
      expect(shorter.alternatives.every((c) => c.seconds <= 1800), isTrue);
    },
  );

  test(
    'weekday budgets count completed riding, midnight crossings and explicit rest days',
    () {
      final morning = DateTime(2026, 11, 30, 10);
      final config = CoachConfiguration.fromJson(
        const CoachConfiguration(
          preferredDailyMinutes: 60,
          maxSessionMinutes: 40,
          weekdayMinutes: {DateTime.monday: 30, DateTime.tuesday: 0},
        ).toJson(),
      );
      expect(config.preferredMinutesOn(morning), 30);
      expect(config.preferredMinutesOn(DateTime(2026, 12, 2)), 60);
      final history = [
        CoachRide(
          id: 'overnight',
          start: DateTime(2026, 11, 29, 23, 52),
          seconds: 20 * 60,
          tss: 3,
        ),
      ];
      expect(config.remainingPreferredSeconds(morning, history), 18 * 60);
      CoachAdvice suggest(DateTime day) => WorkoutCoach.recommend(
        history: history,
        candidates: [],
        now: day,
        configuration: config,
      );
      final partial = suggest(morning);
      expect(partial.candidate!.seconds, lessThanOrEqualTo(18 * 60));
      history.add(
        CoachRide(
          id: 'morning',
          start: DateTime(2026, 11, 30, 9),
          seconds: 16 * 60,
          tss: 4,
        ),
      );
      expect(suggest(morning).rest, isTrue);
      expect(suggest(DateTime(2026, 12, 1, 9)).reason, contains('rest day'));
      expect(
        config.remainingPreferredSeconds(DateTime(2026, 12, 2), history),
        3600,
      );
      final invalid = CoachConfiguration.fromJson({
        'maxSessionMinutes': -15,
        'preferredDailyMinutes': '30',
        'weekdayMinutes': {'0': 5, '1': -10, '2': 0},
      });
      expect(invalid.maxSessionMinutes, isNull);
      expect(invalid.preferredDailyMinutes, isNull);
      expect(invalid.weekdayMinutes, {DateTime.tuesday: 0});
    },
  );

  test(
    'five-minute maximum still allows a varied ride within time and recovery bounds',
    () {
      final advice = WorkoutCoach.recommend(
        history: baseline(),
        candidates: choices,
        now: now,
        configuration: const CoachConfiguration(
          methodology: CoachMethodology.polarized,
          maxSessionMinutes: 5,
        ),
      );
      expect(advice.candidate!.seconds, 300);
      expect(advice.candidate!.hasVariedMainSet, isTrue);
      expect(advice.candidate!.session, CoachSession.steady);
    },
  );
  test('steady power estimates and ramp profiles use normalized intensity', () {
    expect(normalizedPower(List.filled(3600, 200)), 200);
    expect(
      candidate('Threshold', 1, 3600, varied: false).tss,
      closeTo(100, .01),
    );
    expect(
      candidate('Half power', .5, 3600, varied: false).tss,
      closeTo(25, .01),
    );
    expect(
      normalizedPower([
        ...List.filled(1800, 100.0),
        ...List.filled(1800, 300.0),
      ]),
      greaterThan(200),
    );
  });

  test('trained goals allow intervals while returning stays gentle', () {
    final endurance = WorkoutCoach.recommend(
      history: [...baseline(), ride(3, 40)],
      candidates: choices,
      now: now,
      goal: CoachGoal.endurance,
    );
    final performance = WorkoutCoach.recommend(
      history: baseline(),
      candidates: choices,
      now: now,
      goal: CoachGoal.performance,
    );
    final returning = WorkoutCoach.recommend(
      history: baseline(),
      candidates: choices,
      now: now,
      goal: CoachGoal.returning,
    );
    expect(endurance.candidate!.session, CoachSession.longIntervals);
    expect(performance.candidate!.session, isNot(CoachSession.steady));
    expect(returning.candidate!.intensity, lessThanOrEqualTo(.65));
  });

  test('short HIIT and sustained intervals alternate across ready days', () {
    final short = CoachCandidate.fromChoice(
      WorkoutLobbyChoice(
        source: 'TEST',
        content:
            '<workout_file><name>Short HIIT</name><workout>'
            '<SteadyState Duration="300" Power="0.6"/>'
            '<IntervalsT Repeat="20" OnDuration="30" OffDuration="90" OnPower="1.2" OffPower="0.5"/>'
            '<SteadyState Duration="300" Power="0.5"/>'
            '</workout></workout_file>',
      ),
    )!;
    final long = candidate('Sustained intervals', .85, 2400);
    expect(short.session, CoachSession.shortHiit);
    expect(long.session, CoachSession.longIntervals);
    expect(short.tss, inInclusiveRange(38, 57.5));
    final thisWeek = WorkoutCoach.recommend(
      history: baseline(),
      candidates: [short, long],
      now: now,
      goal: CoachGoal.performance,
    );
    final nextWeek = WorkoutCoach.recommend(
      history: [
        for (final r in baseline())
          CoachRide(
            id: r.id,
            start: r.start.add(const Duration(days: 7)),
            seconds: r.seconds,
            tss: r.tss,
          ),
      ],
      candidates: [short, long],
      now: now.add(const Duration(days: 7)),
      goal: CoachGoal.performance,
    );
    expect(
      {thisWeek.candidate!.session, nextWeek.candidate!.session},
      {CoachSession.shortHiit, CoachSession.longIntervals},
    );
  });

  test('continuous over-unders count as sustained work across short steps', () {
    final overUnders = CoachCandidate.fromChoice(
      WorkoutLobbyChoice(
        source: 'YOUR LIBRARY',
        content:
            '<workout_file><workout>'
            '<IntervalsT Repeat="10" OnDuration="30" OffDuration="60" OnPower="1.08" OffPower=".95"/>'
            '</workout></workout_file>',
      ),
    )!;
    expect(overUnders.session, CoachSession.longIntervals);
    expect(overUnders.hasVariedMainSet, isTrue);
  });

  test(
    'repeated four-minute work above threshold counts as high-intensity training',
    () {
      final intervals = CoachCandidate.fromChoice(
        WorkoutLobbyChoice(
          source: 'YOUR LIBRARY',
          content:
              '<workout_file><workout><IntervalsT Repeat="4" OnDuration="240" '
              'OffDuration="180" OnPower="1.12" OffPower=".55"/></workout></workout_file>',
        ),
      );
      expect(intervals!.session, CoachSession.shortHiit);
    },
  );

  test(
    'equally suitable workouts rotate by day and stay stable within a day',
    () {
      final alternatives = [
        candidate('Easy A', .6, 1800),
        candidate('Easy B', .6, 1800),
      ];
      CoachAdvice on(DateTime date) => WorkoutCoach.recommend(
        history: [],
        candidates: alternatives,
        now: date,
      );
      final first = on(now);
      expect(
        on(now.add(const Duration(hours: 2))).candidate!.choice.name,
        first.candidate!.choice.name,
      );
      expect(
        on(now.add(const Duration(days: 1))).candidate!.choice.name,
        isNot(first.candidate!.choice.name),
      );
    },
  );

  test('endurance intervals need a fresh quality day', () {
    final easy = candidate('Easy', .55, 2400);
    final steady = candidate('Endurance', .7, 3600);
    final sustained = candidate('Sustained', .85, 2400);
    final tuesday = now.add(const Duration(days: 5));
    final shiftedHistory = [
      for (final r in [...baseline(), ride(3, 40)])
        CoachRide(
          id: r.id,
          start: r.start.add(const Duration(days: 5)),
          seconds: r.seconds,
          tss: r.tss,
        ),
    ];
    final quality = WorkoutCoach.recommend(
      history: shiftedHistory,
      candidates: [easy, steady, sustained],
      now: tuesday,
      goal: CoachGoal.endurance,
    );
    expect(quality.candidate!.session, CoachSession.longIntervals);
    final afterHard = WorkoutCoach.recommend(
      history: [
        ...shiftedHistory,
        CoachRide(
          id: 'recent-hard',
          start: tuesday.subtract(const Duration(hours: 30)),
          seconds: 2400,
          tss: 50,
        ),
      ],
      candidates: [easy, steady, sustained],
      now: tuesday,
      goal: CoachGoal.endurance,
    );
    expect(afterHard.rest, isFalse);
    expect(afterHard.candidate!.intensity, lessThanOrEqualTo(.65));
  });

  test('completed quality sessions limit further intervals this week', () {
    final today = DateTime(now.year, now.month, now.day);
    final wellness = [CoachWellness(day: today, fitness: 50, fatigueLoad: 50)];
    final menu = [
      candidate('Easy', .55, 2400),
      candidate('Endurance', .7, 3600),
      candidate('Sustained', .85, 2400),
    ];
    final oneQuality = [...baseline(), ride(3, 70)];
    final consistent = WorkoutCoach.recommend(
      history: oneQuality,
      candidates: menu,
      now: now,
      goal: CoachGoal.consistent,
      wellness: wellness,
    );
    expect(consistent.candidate!.session, CoachSession.steady);
    final twoQuality = [...oneQuality, ride(5, 70)];
    final performance = WorkoutCoach.recommend(
      history: twoQuality,
      candidates: menu,
      now: now,
      goal: CoachGoal.performance,
      wellness: wellness,
    );
    expect(performance.candidate!.session, CoachSession.steady);
  });

  test('missing or sparse history does not manufacture a fitness baseline', () {
    for (final history in [
      <CoachRide>[],
      [ride(2, 30)],
    ]) {
      final advice = WorkoutCoach.recommend(
        history: history,
        candidates: choices,
        now: now,
        goal: CoachGoal.performance,
      );
      expect(advice.range, isNull);
      expect(advice.candidate!.intensity, lessThanOrEqualTo(.65));
    }
  });

  test('easy suggestions exclude short hard bursts despite low overall load', () {
    final bursts = CoachCandidate.fromChoice(
      WorkoutLobbyChoice(
        source: 'YOUR LIBRARY',
        content:
            '<workout_file><name>Bursts</name><workout>'
            '<SteadyState Duration="1790" Power="0.5"/>'
            '<SteadyState Duration="10" Power="1.3"/></workout></workout_file>',
      ),
    )!;
    expect(bursts.intensity, lessThan(.65));
    final advice = WorkoutCoach.recommend(
      history: [],
      candidates: [bursts],
      now: now,
    );
    expect(advice.candidate!.peakIntensity, lessThanOrEqualTo(.8));
    expect(advice.candidate!.choice.source, 'COACH GENERATED');
  });

  test('an empty library produces a ride at the prescribed load', () {
    final advice = WorkoutCoach.recommend(
      history: baseline(),
      candidates: [],
      now: now,
      goal: CoachGoal.performance,
    );
    expect(advice.rest, isFalse);
    final generated = advice.candidate!;
    expect(generated.choice.source, 'COACH GENERATED');
    expect(
      generated.tss,
      closeTo(advice.recommendedTss, advice.recommendedTss * .1),
    );
    expect(generated.hasVariedMainSet, isTrue);
  });

  test('flat main sets, cosmetic ramps and isolated power spikes are excluded', () {
    CoachCandidate fromSteps(String steps) => CoachCandidate.fromChoice(
      WorkoutLobbyChoice(
        source: 'YOUR LIBRARY',
        content: '<workout_file><workout>$steps</workout></workout_file>',
      ),
    )!;
    const flat = '<SteadyState Duration="1500" Power=".58"/>';
    for (final steps in [
      flat,
      '<Warmup Duration="300" PowerLow=".3" PowerHigh=".58"/>'
          '$flat<Cooldown Duration="300" PowerLow=".3" PowerHigh=".58"/>',
      '<SteadyState Duration="120" Power=".4"/>$flat'
          '<SteadyState Duration="120" Power=".4"/>',
      '<SteadyState Duration="600" Power=".50"/>'
          '<SteadyState Duration="1200" Power=".70"/>'
          '<SteadyState Duration="600" Power=".50"/>',
      '<SteadyState Duration="600" Power=".50"/>'
          '<IntervalsT Repeat="2" OnDuration="300" OffDuration="300" OnPower=".70" OffPower=".70"/>'
          '<SteadyState Duration="600" Power=".50"/>',
      '$flat<SteadyState Duration="5" Power=".75"/>$flat',
      '<IntervalsT Repeat="10" OnDuration="100" OffDuration="100" OnPower=".62" OffPower=".61"/>',
    ]) {
      expect(fromSteps(steps).hasVariedMainSet, isFalse, reason: steps);
    }
    expect(
      fromSteps(
        '<Ramp Duration="1200" PowerLow=".53" PowerHigh=".72"/>',
      ).hasVariedMainSet,
      isTrue,
    );
  });

  test('a varied library match wins and mismatches generate a substitute', () {
    CoachAdvice pick(List<CoachCandidate> candidates) =>
        WorkoutCoach.recommend(history: [], candidates: candidates, now: now);
    final target = pick([]).recommendedTss;
    final seconds = (target * 3600 / candidate('Reference', .6, 3600).tss)
        .round();
    final fit = candidate('Rolling recovery', .6, seconds);
    final flat = candidate('Flat recovery', .6, seconds, varied: false);
    final mismatch = candidate('Tiny spin', .6, 400);
    final matched = pick([fit, flat, mismatch]);
    expect(matched.candidate, same(fit));
    expect(matched.alternatives, isEmpty);
    for (final catalog in [
      [flat],
      [mismatch],
    ]) {
      final replacement = pick(catalog).candidate!;
      expect(replacement.choice.source, 'COACH GENERATED');
      expect(replacement.tss, closeTo(target, target * .10));
      expect(replacement.hasVariedMainSet, isTrue);
    }
  });

  test('weekly load suggests easy riding; a hard last day suggests rest', () {
    final fullWeek = WorkoutCoach.recommend(
      history: [...baseline(), ride(2, 85), ride(4, 85)],
      candidates: choices,
      now: now,
      goal: CoachGoal.performance,
    );
    expect(fullWeek.rest, isFalse);
    expect(fullWeek.candidate!.intensity, lessThanOrEqualTo(.65));
    expect(fullWeek.reason, contains('weekly training load'));
    final hardToday = WorkoutCoach.recommend(
      history: [
        ...baseline(),
        CoachRide(
          id: 'hard',
          start: now.subtract(const Duration(hours: 5)),
          seconds: 3600,
          tss: 110,
        ),
      ],
      candidates: choices,
      now: now,
      goal: CoachGoal.performance,
    );
    expect(hardToday.rest, isTrue);
    expect(hardToday.candidate, isNull);
  });

  test('a moderate ride today calls for easier riding', () {
    final advice = WorkoutCoach.recommend(
      history: [
        ...baseline(),
        CoachRide(
          id: 'moderate',
          start: now.subtract(const Duration(hours: 5)),
          seconds: 3600,
          tss: 60,
        ),
      ],
      candidates: choices,
      now: now,
      goal: CoachGoal.performance,
    );
    expect(advice.rest, isFalse);
    expect(advice.candidate!.intensity, lessThanOrEqualTo(.65));
    expect(advice.reason, contains('solid ride'));
  });

  test(
    'four consecutive rides are judged by load, not the number of rides',
    () {
      final spin = candidate('15 minute spin', .5, 900, varied: false);
      expect(spin.tss, closeTo(6.25, .01));
      final easy = WorkoutCoach.recommend(
        history: [
          ...baseline(),
          for (var day = 1; day <= 4; day++)
            ride(day, spin.tss, seconds: spin.seconds),
        ],
        candidates: choices,
        now: now,
        goal: CoachGoal.performance,
      );
      final demanding = WorkoutCoach.recommend(
        history: [
          ...baseline(),
          for (var day = 1; day <= 4; day++) ride(day, 60),
        ],
        candidates: choices,
        now: now,
        goal: CoachGoal.performance,
      );
      expect(easy.rides, 4);
      expect(demanding.rides, 4);
      expect(easy.rest, isFalse);
      expect(easy.candidate, isNotNull);
      expect(demanding.rest, isFalse);
      expect(demanding.candidate!.intensity, lessThanOrEqualTo(.65));
      expect(demanding.reason, contains('weekly training load'));
    },
  );

  test(
    'one short easy spin and one four-hour effort produce different advice',
    () {
      CoachAdvice after(CoachCandidate completed) => WorkoutCoach.recommend(
        history: [
          ...baseline(),
          CoachRide(
            id: 'completed',
            start: now.subtract(const Duration(hours: 5)),
            seconds: completed.seconds,
            tss: completed.tss,
          ),
        ],
        candidates: choices,
        now: now,
        goal: CoachGoal.performance,
      );
      final spin = candidate('15 minute spin', .5, 900);
      final longRide = candidate(
        'Four hour endurance',
        .75,
        14400,
        varied: false,
      );
      expect(longRide.tss, closeTo(225, .01));
      expect(after(spin).rides, 1);
      expect(after(longRide).rides, 1);
      expect(after(spin).rest, isFalse);
      expect(after(longRide).rest, isTrue);
    },
  );

  test('unknown ride load is uncertainty, not evidence of overload', () {
    final advice = WorkoutCoach.recommend(
      history: [
        ...baseline(),
        for (var day = 1; day <= 4; day++) ride(day, null, seconds: 14400),
      ],
      candidates: choices,
      now: now,
      goal: CoachGoal.performance,
    );
    expect(advice.unknownRides, 4);
    expect(advice.rest, isFalse);
    expect(advice.candidate!.intensity, lessThanOrEqualTo(.65));
    expect(advice.reason, contains('unavailable'));
  });

  test(
    'recovery after recent intensity and incomplete histories never recommends a hard ride',
    () {
      for (final incomplete in [false, true]) {
        final advice = WorkoutCoach.recommend(
          history: [
            ...baseline(),
            CoachRide(
              id: 'hard',
              start: now.subtract(const Duration(hours: 30)),
              seconds: 2400,
              tss: 55,
            ),
          ],
          candidates: choices,
          now: now,
          goal: CoachGoal.performance,
          incomplete: incomplete,
        );
        expect(advice.candidate!.intensity, lessThanOrEqualTo(.65));
      }
    },
  );

  test(
    'uploaded local ride counted once, preferring remote load, with rolling cutoff',
    () {
      final advice = WorkoutCoach.recommend(
        history: [
          ride(2, 40, id: 'local'),
          ride(2, 45, id: 'remote', remote: true),
          ride(8, 90),
          ride(-1, 100),
        ],
        candidates: choices,
        now: now,
      );
      expect(advice.weekTss, 45);
      expect(advice.rides, 1);
      final unknown = WorkoutCoach.recommend(
        history: [ride(2, null)],
        candidates: choices,
        now: now,
      );
      expect(unknown.unknownRides, 1);
      expect(unknown.candidate!.intensity, lessThanOrEqualTo(.65));
    },
  );

  test(
    'unbounded free rides have no invented load and noncycling history is excluded',
    () {
      expect(
        CoachCandidate.fromChoice(
          WorkoutLobbyChoice(
            source: 'TEST',
            content:
                '<workout_file><workout><FreeRide Duration="0"/></workout></workout_file>',
          ),
        ),
        isNull,
      );
      final history = parseIntervalsCoachRides([
        {
          'id': '1',
          'type': 'Run',
          'start_date_local': now.toIso8601String(),
          'moving_time': 3600,
          'icu_training_load': 80,
        },
        {
          'id': '2',
          'type': 'Ride',
          'start_date_local': now.toIso8601String(),
          'moving_time': 3600,
        },
      ]);
      expect(history.length, 1);
      expect(history.single.tss, isNull);
      final rows = parseIntervalsCoachChoices([
        {
          'children': [
            {
              'type': 'Ride',
              'name': 'Saved tempo',
              'workout_doc': {
                'steps': [
                  {
                    'duration': 1800,
                    'power': {'value': 80, 'units': '%ftp'},
                  },
                ],
              },
            },
          ],
        },
      ]);
      expect(parseCoachCandidates(rows).single.choice.source, 'INTERVALS.ICU');
    },
  );
}
