import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/services/intervals_service.dart';
import 'package:ss2kconfigapp/services/rider_profiles.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach_card.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach_recovery.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach_repository.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach_week.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach_week_calendar.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach_week_forecast.dart';
import 'package:ss2kconfigapp/utils/workout/workout_lobby_choice.dart';
import 'package:ss2kconfigapp/utils/workout/workout_painter.dart';

import 'support/intervals_login.dart';
import 'workout_coach_test.dart' as fixtures;

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  final now = DateTime(2026, 11, 30, 9);
  const data = CoachData(history: [], candidates: []);
  const config = CoachConfiguration(
    preferredDailyMinutes: null,
    weekdayMinutes: {},
  );
  final today = WorkoutCoach.recommend(
    configuration: config,
    history: [],
    candidates: [],
    now: now,
  );
  final intervals = fixtures
      .candidate('Climbing over-unders', .94, 2400)
      .choice;

  test(
    'weekly time uses planned sessions, daily availability and session limits',
    () {
      const unavailable = CoachConfiguration(
        weekdayMinutes: {1: 0, 2: 0, 3: 0, 4: 0, 5: 0, 6: 0, 7: 0},
      );
      expect(
        coachWeeklyTimeEstimate(unavailable, now: now),
        contains('0 hours'),
      );
      final scheduled = fixtures.candidate('Calendar ride', .65, 3600).choice;
      expect(
        coachWeeklyTimeEstimate(
          unavailable,
          now: now,
          todayCalendar: [scheduled],
          calendar: {
            coachCalendarDate(now, 1): [scheduled, scheduled],
          },
        ),
        contains('3 hours'),
      );
      const limited = CoachConfiguration(
        preferredDailyMinutes: null,
        weekdayMinutes: {},
        maxSessionMinutes: 10,
      );
      expect(coachWeeklyTimeEstimate(limited, now: now), contains('0.5 hours'));
      expect(
        coachWeeklyTimeEstimate(config, now: now),
        isNot(coachWeeklyTimeEstimate(limited, now: now)),
      );
    },
  );

  test('default week reserves Monday and allows longer weekend rides', () {
    const defaultPlan = CoachConfiguration();
    final history = [
      for (var ago = 1; ago <= 28; ago++)
        if (coachCalendarDate(now, -ago).weekday != DateTime.monday)
          CoachRide(
            id: 'ride-$ago',
            start: now.subtract(Duration(days: ago)),
            seconds: 7200,
            tss: 80,
            hasQualityEfforts: ago.isEven,
          ),
    ];
    final wellness = [
      CoachWellness(day: coachCalendarDate(now), fitness: 70, fatigueLoad: 45),
    ];
    final plan = forecastCoachWeek(
      now: now,
      data: CoachData(history: history, candidates: [], wellness: wellness),
      config: defaultPlan,
      todayAdvice: WorkoutCoach.recommend(
        now: now,
        history: history,
        candidates: [],
        wellness: wellness,
        configuration: defaultPlan,
      ),
    );
    expect(plan.first.date.weekday, DateTime.monday);
    expect(plan.first.sessions, isEmpty);
    expect(plan.first.reason, contains('usual rest day'));
    final weekdays = plan.sublist(1, 5).expand((d) => d.sessions);
    final weekend = plan.skip(5).expand((d) => d.sessions);
    expect(weekdays, isNotEmpty);
    expect(weekdays.every((s) => s.seconds <= 45 * 60), isTrue);
    expect(weekend.any((s) => s.seconds > 45 * 60), isTrue);
    expect(weekend.every((s) => s.seconds <= 90 * 60), isTrue);
  });

  test('forecasts seven dates using a generated workout and rest days', () {
    final days = forecastCoachWeek(
      now: now,
      data: data,
      config: config,
      todayAdvice: today,
    );
    expect(
      days.map((d) => d.date),
      List.generate(7, (i) => DateTime(2026, 11, 30 + i)),
    );
    expect(
      days.first.sessions.single.choice.content,
      today.candidate!.choice.content,
    );
    final rides = days.expand((d) => d.sessions);
    expect(rides, hasLength(3));
    expect(rides.map((r) => r.choice.name).toSet(), hasLength(3));
    for (final ride in rides) {
      expect(CoachCandidate.fromChoice(ride.choice)!.hasVariedMainSet, isTrue);
      expect(ride.intensity, greaterThan(0));
      expect(ride.tss, greaterThan(0));
    }
    expect(days.where((d) => d.sessions.isEmpty), hasLength(4));
    expect(data.history, isEmpty);
  });

  test(
    'rested Push further rider gets distinct rides and a polarized interval day',
    () {
      const plan = CoachConfiguration(
        principle: CoachPrinciple.progressiveOverload,
        methodology: CoachMethodology.polarized,
        ambition: CoachAmbition.stretch,
      );
      final history = [
        for (var ago = 2; ago <= 28; ago++)
          if ([
            DateTime.tuesday,
            DateTime.thursday,
            DateTime.friday,
            DateTime.saturday,
          ].contains(coachCalendarDate(now, -ago).weekday))
            CoachRide(
              id: 'ride-$ago',
              start: now.subtract(Duration(days: ago)),
              seconds: 3600,
              tss: 50,
              hasQualityEfforts: ago > 7 && ago.isEven,
            ),
      ];
      final wellness = [
        CoachWellness(
          day: coachCalendarDate(now),
          fitness: 45,
          fatigueLoad: 38,
        ),
      ];
      final todayAdvice = WorkoutCoach.recommend(
        configuration: plan,
        history: history,
        wellness: wellness,
        candidates: [],
        now: now,
      );
      final days = forecastCoachWeek(
        now: now,
        config: plan,
        data: CoachData(history: history, wellness: wellness, candidates: []),
        todayAdvice: todayAdvice,
      );
      final sessions = days.expand((d) => d.sessions).toList();
      expect(
        days.first.sessions.single.choice.content,
        todayAdvice.candidate!.choice.content,
      );
      expect(sessions.length, 5);
      expect(
        sessions.where((r) => r.session == CoachSession.shortHiit),
        isNotEmpty,
      );
      expect(
        sessions.map((s) => s.choice.name).toSet(),
        hasLength(sessions.length),
      );
    },
  );

  test('leaves the target event free and reserves a day before the event', () {
    final event = coachCalendarDate(now, 4);
    final plan = forecastCoachWeek(
      now: now,
      data: data,
      config: CoachConfiguration(targetDate: event),
      todayAdvice: today,
    );
    expect(plan[4].eventOnly, isTrue);
    expect(plan[4].emptyDayTitle, 'Target event');
    expect(plan[3].sessions, isEmpty);
  });

  test(
    'allocates available days and preserves calendar workouts on a day off',
    () {
      const preferences = CoachConfiguration(
        weekdayMinutes: {
          DateTime.monday: 0,
          DateTime.tuesday: 0,
          DateTime.thursday: 0,
          DateTime.saturday: 0,
        },
        maxSessionMinutes: 30,
      );
      final plan = forecastCoachWeek(
        now: now,
        data: data,
        config: preferences,
        todayAdvice: today,
        calendar: {
          coachCalendarDate(now, 1): [intervals],
        },
      );
      for (final day in [plan[0], plan[3], plan[5]]) {
        expect(day.sessions, isEmpty);
        expect(day.reason, contains('set this weekday as a rest day'));
      }
      expect(plan[1].sessions.single.choice, same(intervals));
      expect(plan[1].timeNote, contains('set this weekday as a rest day'));
      expect(plan[1].timeNote, contains('30-minute session maximum'));
      expect(plan.expand((d) => d.sessions), hasLength(3));
    },
  );

  testWidgets(
    'today and week account for all rides when explaining calendar conflicts',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      const preferences = CoachConfiguration(
        preferredDailyMinutes: 65,
        weekdayMinutes: {},
        maxSessionMinutes: 35,
      );
      final shorter = fixtures.candidate('Evening spin', .6, 1800).choice;
      final configData = CoachData(
        history: [],
        candidates: [],
        configuration: preferences,
      );
      WorkoutLobbyChoice? picked;
      WorkoutLobbyChoice? prescribed;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: WorkoutCoachCard(
                ftp: 250,
                onSelect: (ride) => picked = ride,
                onPrescriptionChanged: (ride) => prescribed = ride,
                onBrowse: () {},
                load: (_, {bool refreshRemote = false}) async => configData,
                isConnected: () async => true,
                loadTodaysWorkouts: () async => [
                  {'workout_file': intervals.content},
                  {'workout_file': shorter.content},
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final notes = find.textContaining('65-minute daily preference');
      expect(notes, findsOneWidget);
      expect(
        tester.widget<Text>(notes).data,
        contains('35-minute session maximum'),
      );
      await tester.tap(find.text('Training calendar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Today'));
      await tester.pumpAndSettle();
      final dialog = find.byType(Dialog);
      expect(find.descendant(of: dialog, matching: notes), findsOneWidget);
      expect(
        find.descendant(of: dialog, matching: find.text(shorter.name)),
        findsOneWidget,
      );
      final loadSecond = find
          .descendant(of: dialog, matching: find.text('Load workout'))
          .last;
      await tester.ensureVisible(loadSecond);
      await tester.tap(loadSecond);
      await tester.pumpAndSettle();
      expect(picked?.content, shorter.content);
      expect(prescribed?.content, shorter.content);
    },
  );

  test(
    'calendar workouts take precedence and consume a manual weekly budget',
    () {
      const budget = CoachRange(10, 15);
      const restToday = CoachAdvice(
        title: 'Off',
        reason: 'Rest',
        weekTss: 0,
        recommendedTss: 0,
        rides: 0,
        unknownRides: 0,
        rest: true,
        range: budget,
        manualRange: true,
      );
      final tomorrow = coachCalendarDate(now, 1);
      final days = forecastCoachWeek(
        now: now,
        data: data,
        config: config,
        todayAdvice: restToday,
        calendar: {
          tomorrow: [intervals, intervals],
        },
      );
      expect(days[1].sessions, hasLength(2));
      expect(days[1].scheduled, isTrue);
      expect(days[1].sessions.first.choice, same(intervals));
      expect(days.skip(2).every((d) => d.sessions.isEmpty), isTrue);
    },
  );

  test(
    'calendar honors read grants, filters sports and isolates each rider cache',
    () async {
      SharedPreferences.setMockInitialValues({
        'intervals_access_token': 'test',
        'intervals_athlete_id': 'i42',
        'intervals_scope': 'CALENDAR:READ',
      });
      var calls = 0;
      var requestedDays = 7;
      http.Client createClient() => MockClient((request) async {
        calls++;
        expect(request.method, 'GET');
        expect(request.url.queryParameters['oldest'], '2026-11-30');
        expect(
          request.url.queryParameters['newest'],
          requestedDays == 7 ? '2026-12-06' : '2026-12-30',
        );
        expect(request.headers['Authorization'], 'Bearer test');
        return http.Response(
          jsonEncode([
            for (final sport in ['Run', 'VirtualRide'])
              {
                'type': sport,
                'start_date_local': '2026-12-01T00:00:00',
                'workout_file_base64': base64Encode(
                  utf8.encode(intervals.content),
                ),
              },
          ]),
          200,
        );
      });
      Future<List<WeekCalendar>> read(
        String rider,
        DateTime day, {
        bool cachedOnly = false,
      }) => readCoachWeekCalendar(
        riderId: rider,
        account: 'i42',
        now: day,
        days: requestedDays,
        createClient: createClient,
        cachedOnly: cachedOnly,
      ).toList();
      expect(await read(RiderProfiles.primary, now, cachedOnly: true), isEmpty);
      expect(calls, 0);
      final first = await read(RiderProfiles.primary, now);
      final cached = await read(
        RiderProfiles.primary,
        now.add(const Duration(hours: 1)),
        cachedOnly: true,
      );
      expect(cached.single[DateTime(2026, 12, 1)]!.single.name, intervals.name);
      expect(calls, 1);
      expect(first.single[DateTime(2026, 12, 1)]!.single.name, intervals.name);
      expect(
        (await read(
          RiderProfiles.primary,
          now.add(const Duration(minutes: 1)),
        )).single.keys,
        hasLength(1),
      );
      expect(calls, 1);
      requestedDays = 31;
      await read(RiderProfiles.primary, now.add(const Duration(minutes: 2)));
      expect(calls, 2);
      requestedDays = 7;
      await read(RiderProfiles.primary, now.add(const Duration(minutes: 3)));
      expect(calls, 2);
      final next = await RiderProfiles.create('Second rider', 1);
      expect(await read(next.active.id, now), isEmpty);
      expect(calls, 2);
      await RiderProfiles.select(RiderProfiles.primary);
      await connectIntervals(
        accessToken: 'limited',
        athleteId: 'i42',
        scope: 'ACTIVITY:READ',
      );
      expect(await read(RiderProfiles.primary, now), isEmpty);
      expect(calls, 2);
    },
  );

  test('a paused calendar never refreshes with a revoked token', () async {
    SharedPreferences.setMockInitialValues({});
    await connectIntervals(accessToken: 'first', athleteId: 'i42');
    final prefs = await RiderPreferences.open();
    await prefs.setString(
      '${IntervalsService.calendarCachePrefix}i42',
      jsonEncode({
        'rows': [],
        'updated': now
            .subtract(const Duration(hours: 1))
            .millisecondsSinceEpoch,
      }),
    );
    var calls = 0;
    final calendar = StreamIterator(
      readCoachWeekCalendar(
        riderId: prefs.riderId,
        account: 'i42',
        now: now,
        createClient: () => MockClient((_) async {
          calls++;
          return http.Response('[]', 200);
        }),
      ),
    );
    expect(await calendar.moveNext(), isTrue);
    await IntervalsService.handleAuthorizationResponse(
      http.Response('', 401),
      riderId: prefs.riderId,
      accessToken: 'first',
    );
    expect(await calendar.moveNext(), isFalse);
    expect(calls, 0);
  });

  test(
    'a late calendar denial only disconnects the requesting rider',
    () async {
      SharedPreferences.setMockInitialValues({});
      final second = (await RiderProfiles.create('Second rider', 1)).active.id;
      await connectIntervals(accessToken: 'second', athleteId: 'i24');
      await RiderProfiles.select(RiderProfiles.primary);
      await connectIntervals(accessToken: 'first', athleteId: 'i42');
      final before = IntervalsService.connectionChanges.value;
      var calls = 0;
      Future<List<WeekCalendar>> read() => readCoachWeekCalendar(
        riderId: RiderProfiles.primary,
        account: 'i42',
        now: now,
        createClient: () => MockClient((request) async {
          calls++;
          expect(request.headers['Authorization'], 'Bearer first');
          await RiderProfiles.select(second);
          return http.Response('', 401);
        }),
      ).toList();
      expect((await read()).single, isEmpty);
      expect(IntervalsService.connectionChanges.value, before);
      expect(await IntervalsService.isAuthenticated(), isTrue);
      expect(await IntervalsService.needsReconnect(), isFalse);
      await RiderProfiles.select(RiderProfiles.primary);
      expect(await IntervalsService.isAuthenticated(), isFalse);
      expect(await IntervalsService.needsReconnect(), isTrue);
      expect(await read(), isEmpty);
      expect(calls, 1);
    },
  );

  for (final size in [const Size(320, 640), const Size(844, 390)]) {
    testWidgets('week overview, day detail, rest and loading at $size', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      DateTime? loadedDay;
      WorkoutLobbyChoice? loaded;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                child: const Text('Week'),
                onPressed: () => showCoachWeekAhead(
                  context,
                  data: data,
                  config: config,
                  todayAdvice: today,
                  now: now,
                  onLoad: (d, c) {
                    loadedDay = d;
                    loaded = c;
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Week'));
      await tester.pumpAndSettle();
      expect(find.text('Training calendar'), findsOneWidget);
      IconButton arrow(String label) => tester.widget<IconButton>(
        find.byWidgetPredicate(
          (widget) => widget is IconButton && widget.tooltip == label,
        ),
      );
      expect(arrow('Previous week').onPressed, isNull);
      for (var page = 1; page < 5; page++) {
        await tester.tap(find.byTooltip('Next week'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Week ${page + 1} of 5'), findsOneWidget);
        expect(find.text('Today'), findsNothing);
      }
      expect(arrow('Next week').onPressed, isNull);
      expect(find.text('12/30'), findsOneWidget);
      expect(find.text('12/31'), findsNothing);
      await tester.tap(find.text('12/30'));
      await tester.pumpAndSettle();
      expect(find.text('Wed, Dec 30, 2026'), findsOneWidget);
      await tester.tap(find.byTooltip('Back to week'));
      await tester.pumpAndSettle();
      for (var page = 4; page > 0; page--) {
        await tester.tap(find.byTooltip('Previous week'));
        await tester.pumpAndSettle();
      }
      final profiles = find.byWidgetPredicate(
        (widget) => widget is CustomPaint && widget.painter is WorkoutPainter,
      );
      expect(profiles, findsNWidgets(3));
      expect(find.text('12/6').hitTestable(), findsOneWidget);
      await tester.tap(find.text('12/1'));
      await tester.pumpAndSettle();
      expect(find.text('Rest day'), findsOneWidget);
      expect(find.text('Load workout'), findsNothing);
      expect(profiles, findsNothing);
      await tester.tap(find.byTooltip('Back to week'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('12/3'));
      await tester.pumpAndSettle();
      expect(profiles, findsOneWidget);
      final detail = forecastCoachWeek(
        now: now,
        data: data,
        config: config,
        todayAdvice: today,
      )[3].sessions.single.choice.workout;
      expect(find.text(detail.description!), findsOneWidget);
      await tester.tap(find.text('Load workout'));
      await tester.pumpAndSettle();
      expect(loadedDay, DateTime(2026, 12, 3));
      expect(loaded!.workout.segments, isNotEmpty);
      expect(find.text('Training calendar'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
