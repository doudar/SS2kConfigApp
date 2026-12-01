import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/services/intervals_service.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach_card.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach_repository.dart';
import 'package:ss2kconfigapp/utils/workout/workout_lobby_choice.dart';
import 'package:ss2kconfigapp/utils/workout/workout_rider_welcome.dart';
import 'workout_coach_test.dart' as fixtures;

Map<String, dynamic> plan(String name, {bool freeRide = false}) => {
  'workout_file':
      '<workout_file><name>$name</name><workout>'
      '${freeRide ? '<FreeRide Duration="900"/>' : '<SteadyState Duration="600" Power="0.7"/>'}'
      '</workout></workout_file>',
};

Widget app({
  required Future<Map<String, dynamic>?> Function() loadToday,
  Future<bool> Function()? isConnected,
  Future<void> Function(BuildContext)? reconnect,
  Future<CoachData> Function(double, {bool refreshRemote})? load,
  ValueChanged<WorkoutLobbyChoice>? onSelect,
  ValueChanged<WorkoutLobbyChoice?>? onDefaultChanged,
  ValueChanged<WorkoutLobbyChoice?>? onPrescriptionChanged,
  Widget Function(BuildContext, Widget)? builder,
  VoidCallback? onSetupRider,
  Future<WorkoutLobbyChoice?> Function({
    required String riderId,
    required DateTime day,
  })?
  randomLibraryWorkout,
  CoachData? data,
  double ftp = 200,
}) => MaterialApp(
  theme: ThemeData.dark(),
  home: Scaffold(
    body: SingleChildScrollView(
      child: WorkoutCoachCard(
        ftp: ftp,
        onSelect: onSelect ?? (_) {},
        onDefaultChanged: onDefaultChanged,
        onPrescriptionChanged: onPrescriptionChanged,
        builder: builder,
        onSetupRider: onSetupRider,
        randomLibraryWorkout:
            randomLibraryWorkout ?? WorkoutLobbyChoice.randomLibraryWorkout,
        onBrowse: () {},
        isConnected: isConnected ?? () async => true,
        reconnect: reconnect ?? (_) async {},
        loadToday: loadToday,
        load:
            load ??
            (_, {bool refreshRemote = false}) async =>
                data ??
                CoachData(
                  history: [],
                  candidates: fixtures.choices,
                  configuration: const CoachConfiguration(
                    preferredDailyMinutes: null,
                    weekdayMinutes: {},
                  ),
                ),
        saveConfiguration: (_) async {},
      ),
    ),
  ),
);

void main() {
  testWidgets(
    'empty rider sees setup and gets a library workout after checks finish',
    (tester) async {
      const empty = CoachData(
        riderId: 'empty-rider',
        history: [],
        candidates: [],
      );
      final remote = Completer<CoachData>();
      final pick = Completer<WorkoutLobbyChoice?>();
      final defaults = <WorkoutLobbyChoice?>[];
      final prescriptions = <WorkoutLobbyChoice?>[];
      var reads = 0;
      Map<String, dynamic>? calendar;
      await tester.pumpWidget(
        app(
          loadToday: () async => calendar,
          onSetupRider: () {},
          onDefaultChanged: defaults.add,
          onPrescriptionChanged: prescriptions.add,
          load: (_, {bool refreshRemote = false}) async =>
              refreshRemote ? remote.future : empty,
          randomLibraryWorkout: ({required riderId, required day}) {
            expect(riderId, 'empty-rider');
            reads++;
            return pick.future;
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(WorkoutRiderWelcome), findsNothing);
      expect(defaults, isEmpty);
      remote.complete(empty);
      await tester.pumpAndSettle();
      expect(find.byType(WorkoutRiderWelcome), findsOneWidget);
      expect(find.text('Take a rest day'), findsNothing);
      expect(defaults, isEmpty);
      final library = fixtures.choices.first.choice;
      pick.complete(library);
      await tester.pumpAndSettle();
      expect(defaults, [library]);
      expect(prescriptions, [null]);
      calendar = plan('Scheduled ride');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.byType(WorkoutRiderWelcome), findsNothing);
      expect(defaults.last?.name, 'Scheduled ride');
      expect(prescriptions.last?.name, 'Scheduled ride');
      expect(reads, 1);
    },
  );

  testWidgets(
    'a failed sync or older saved ride does not trigger a first-rider prompt',
    (tester) async {
      var hasFiles = false;
      await tester.pumpWidget(
        app(
          loadToday: () async => null,
          onSetupRider: () {},
          onDefaultChanged: (_) {},
          randomLibraryWorkout: ({required riderId, required day}) async => fail(
            'A returning rider or failed sync must not use a random default',
          ),
          load: (_, {bool refreshRemote = false}) async {
            if (refreshRemote && !hasFiles) throw StateError('offline');
            return CoachData(
              history: [],
              candidates: [],
              hasLocalRides: hasFiles,
            );
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(WorkoutRiderWelcome), findsNothing);
      hasFiles = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.byType(WorkoutRiderWelcome), findsNothing);
    },
  );

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'a hidden coach resolves the calendar first and keeps the dialog in sync',
    (tester) async {
      final firstCalendar = Completer<Map<String, dynamic>?>();
      var opens = 0;
      final defaults = <WorkoutLobbyChoice?>[];
      await tester.pumpWidget(
        app(
          loadToday: () =>
              ++opens == 1 ? firstCalendar.future : Future.value(null),
          onDefaultChanged: defaults.add,
          onSelect: (_) =>
              fail('Automatic selection must not be treated as manual'),
          builder: (context, card) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => Dialog(child: SingleChildScrollView(child: card)),
            ),
            child: const Text('Open coach'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(defaults, isEmpty);
      firstCalendar.complete(plan('Scheduled tempo'));
      await tester.pumpAndSettle();
      expect(defaults.single?.name, 'Scheduled tempo');
      expect(find.text('Scheduled tempo'), findsNothing);
      await tester.tap(find.text('Open coach'));
      await tester.pumpAndSettle();
      expect(find.text('Scheduled tempo'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(defaults.length, 2);
      expect(defaults.last, isNotNull);
      expect(defaults.last!.name, isNot('Scheduled tempo'));
      expect(find.text(defaults.last!.name), findsOneWidget);
      expect(find.text('Scheduled tempo'), findsNothing);
    },
  );

  testWidgets(
    'resolving a rest day clears the previous automatic workout once',
    (tester) async {
      final defaults = <WorkoutLobbyChoice?>[];
      var hasCalendar = true;
      await tester.pumpWidget(
        app(
          loadToday: () async => hasCalendar ? plan('Scheduled ride') : null,
          onDefaultChanged: defaults.add,
          data: CoachData(
            candidates: fixtures.choices,
            history: [
              CoachRide(
                id: 'hard',
                start: DateTime.now().subtract(const Duration(hours: 1)),
                seconds: 3600,
                tss: 150,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(defaults.single?.name, 'Scheduled ride');
      hasCalendar = false;
      for (var i = 0; i < 2; i++) {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
      }
      expect(defaults.length, 2);
      expect(defaults.last, isNull);
    },
  );

  testWidgets(
    'manual refresh reloads plan and coach data without the cooldown',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'intervals_access_token': 'test-token',
        'intervals_athlete_id': 'athlete',
        'workout_coach_remote_athlete': jsonEncode({
          'attemptAt': DateTime.now().toIso8601String(),
        }),
      });
      final pending = Completer<Map<String, dynamic>?>();
      var plans = 0, remoteLoads = 0;
      await tester.pumpWidget(
        app(
          loadToday: () async =>
              ++plans == 1 ? plan('Original') : pending.future,
          load: (_, {bool refreshRemote = false}) async {
            if (refreshRemote) remoteLoads++;
            return CoachData(history: [], candidates: fixtures.choices);
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(remoteLoads, 1);
      expect(find.text('Connect to Intervals.icu'), findsNothing);
      await tester.ensureVisible(find.text('Refresh Intervals.icu'));
      await tester.tap(find.text('Refresh Intervals.icu'));
      await tester.pumpAndSettle();
      expect(plans, 2);
      expect(remoteLoads, 2);
      final prefs = await SharedPreferences.getInstance();
      expect(
        jsonDecode(prefs.getString('workout_coach_remote_athlete')!),
        isNot(contains('attemptAt')),
      );
      expect(
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, 'Refreshing Intervals.icu…'),
            )
            .onPressed,
        isNull,
      );
      pending.complete(plan('Updated'));
      await tester.pumpAndSettle();
      expect(find.text('Updated'), findsOneWidget);
      expect(find.text('Refresh Intervals.icu'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('connect authenticates, loads the plan, and tracks logout', (
    tester,
  ) async {
    var connected = false;
    var logins = 0, plans = 0;
    final auth = Completer<void>();
    await tester.pumpWidget(
      app(
        isConnected: () async => connected,
        reconnect: (_) async {
          logins++;
          await auth.future;
          connected = true;
        },
        loadToday: () async {
          plans++;
          return plan('Connected plan');
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(plans, 0);
    await tester.ensureVisible(find.text('Connect to Intervals.icu'));
    await tester.tap(find.text('Connect to Intervals.icu'));
    await tester.pump();
    expect(logins, 1);
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, 'Connecting to Intervals.icu…'),
          )
          .onPressed,
      isNull,
    );
    auth.complete();
    await tester.pumpAndSettle();
    expect(plans, 1);
    expect(find.text('Connected plan'), findsOneWidget);
    expect(find.text('Refresh Intervals.icu'), findsOneWidget);
    connected = false;
    IntervalsService.connectionChanges.value++;
    await tester.pumpAndSettle();
    expect(find.text('Connect to Intervals.icu'), findsOneWidget);
    expect(find.text('Connected plan'), findsNothing);
  });

  for (final fails in [false, true]) {
    testWidgets(
      'connect remains usable after ${fails ? 'failure' : 'cancel'}',
      (tester) async {
        await tester.pumpWidget(
          app(
            isConnected: () async => false,
            reconnect: (_) async {
              if (fails) throw Exception('Connection failed');
            },
            loadToday: () async => throw StateError('Not connected'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Connect to Intervals.icu'));
        await tester.tap(find.text('Connect to Intervals.icu'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextButton>(
                find.widgetWithText(TextButton, 'Connect to Intervals.icu'),
              )
              .onPressed,
          isNotNull,
        );
        expect(find.text('Load suggested ride'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('today overrides the suggestion and loads only when selected', (
    tester,
  ) async {
    var loads = 0;
    WorkoutLobbyChoice? selected;
    Future<Map<String, dynamic>?> loadToday() async {
      loads++;
      return plan('Planned tempo');
    }

    await tester.pumpWidget(
      app(loadToday: loadToday, onSelect: (choice) => selected = choice),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('workout-coach-card')), findsOneWidget);
    expect(find.byKey(const ValueKey('intervals-today-card')), findsNothing);
    expect(find.text('Planned tempo'), findsOneWidget);
    expect(
      find.textContaining('TODAY · INTERVALS.ICU · 10 min'),
      findsOneWidget,
    );
    expect(find.text('Load suggested ride'), findsNothing);
    expect(selected, isNull);
    await tester.ensureVisible(find.text('Load today’s ride'));
    await tester.tap(find.text('Load today’s ride'));
    expect(selected!.name, 'Planned tempo');
    expect(selected!.workout.segments.single.powerLow, .7);
    await tester.pumpWidget(app(loadToday: loadToday, ftp: 250));
    await tester.pumpAndSettle();
    expect(loads, 1);
  });

  testWidgets(
    'a planned free ride takes precedence over a rest recommendation',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        app(
          loadToday: () async => plan('Planned free ride', freeRide: true),
          data: CoachData(
            candidates: fixtures.choices,
            history: [
              CoachRide(
                id: 'hard',
                start: DateTime.now().subtract(const Duration(hours: 5)),
                seconds: 3600,
                tss: 110,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Take a rest day'), findsNothing);
      expect(find.text('Planned free ride'), findsOneWidget);
      expect(find.text('Load today’s ride'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final scenario in ['missing', 'failed', 'invalid', 'disconnected']) {
    testWidgets('$scenario plan falls back to the app recommendation', (
      tester,
    ) async {
      var loads = 0;
      await tester.pumpWidget(
        app(
          isConnected: () async => scenario != 'disconnected',
          loadToday: () async {
            loads++;
            if (scenario == 'failed') throw Exception('Offline');
            if (scenario == 'invalid') return {'name': 'No workout data'};
            return null;
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Load suggested ride'), findsOneWidget);
      expect(find.text('Load today’s ride'), findsNothing);
      expect(loads, scenario == 'disconnected' ? 0 : 1);
    });
  }

  testWidgets('refreshes on resume and clears the plan on account changes', (
    tester,
  ) async {
    var connected = true;
    var name = 'First plan';
    final pending = Completer<Map<String, dynamic>?>();
    var delayed = false;
    await tester.pumpWidget(
      app(
        isConnected: () async => connected,
        loadToday: () async => delayed ? pending.future : plan(name),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('First plan'), findsOneWidget);
    name = 'Updated plan';
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('First plan'), findsNothing);
    expect(find.text('Updated plan'), findsOneWidget);
    delayed = true;
    IntervalsService.connectionChanges.value++;
    await tester.pumpAndSettle();
    expect(find.text('Updated plan'), findsNothing);
    expect(find.text('Load suggested ride'), findsOneWidget);
    connected = false;
    IntervalsService.connectionChanges.value++;
    await tester.pumpAndSettle();
    pending.complete(plan('Stale plan'));
    await tester.pumpAndSettle();
    expect(find.text('Stale plan'), findsNothing);
    expect(find.text('Load today’s ride'), findsNothing);
    expect(find.text('Load suggested ride'), findsOneWidget);
    connected = true;
    delayed = false;
    IntervalsService.connectionChanges.value++;
    await tester.pumpAndSettle();
    expect(find.text('Updated plan'), findsOneWidget);
  });
}
