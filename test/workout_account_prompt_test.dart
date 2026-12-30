import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/services/intervals_service.dart';
import 'package:ss2kconfigapp/services/rider_profiles.dart';
import 'package:ss2kconfigapp/services/strava_service.dart';
import 'package:ss2kconfigapp/utils/workout/workout_account_prompt.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach_repository.dart';
import 'package:ss2kconfigapp/utils/workout/workout_lobby.dart';

import 'support/intervals_login.dart';

Widget app({
  Future<void> Function(BuildContext)? intervals,
  Future<void> Function(BuildContext)? strava,
}) => MaterialApp(
  theme: ThemeData.dark(),
  home: Scaffold(
    body: SingleChildScrollView(
      child: WorkoutAccountPrompt(
        connectIntervals: intervals ?? (_) async {},
        connectStrava: strava ?? (_) async {},
      ),
    ),
  ),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets(
    'suggests only unconnected services and respects existing expired credentials',
    (tester) async {
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.text('Connect Intervals.icu'), findsOneWidget);
      expect(find.text('Connect Strava'), findsOneWidget);

      // A mobile callback can complete after the browser has already closed.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('strava_access_token', 'test-token');
      await prefs.setString('strava_expires_at', '0');
      StravaService.connectionChanges.value++;
      await tester.pumpAndSettle();
      expect(find.text('Connect Strava'), findsNothing);
      expect(find.text('Connect Intervals.icu'), findsOneWidget);

      await connectIntervals(accessToken: 'test-token', athleteId: 'alex');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('workout-account-prompt')),
        findsNothing,
      );

      await StravaService.clearTokens();
      await tester.pumpAndSettle();
      expect(find.text('Connect Strava'), findsOneWidget);
      expect(find.text('Connect Intervals.icu'), findsNothing);
    },
  );

  testWidgets('dismissal persists across lobby visits', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Dismiss account suggestions'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('workout-account-prompt')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('workout-account-prompt')), findsNothing);
  });

  testWidgets(
    'only the revoked rider gets a reconnect reminder, even after dismissing suggestions',
    (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => null,
      );
      await connectIntervals(accessToken: 'alex-token', athleteId: 'alex');
      final sam = (await RiderProfiles.create('Sam', 1)).active;
      await connectIntervals(accessToken: 'sam-token', athleteId: 'sam');
      await tester.pumpWidget(
        app(
          intervals: (_) =>
              connectIntervals(accessToken: 'new-token', athleteId: 'sam'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Dismiss account suggestions'));
      await tester.pumpAndSettle();

      await http.runWithClient(
        () => IntervalsService.getTodaysWorkout(riderId: sam.id),
        () => MockClient((_) async => http.Response('', 401)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Reconnect Intervals.icu'), findsOneWidget);
      expect(find.text('Connect Strava'), findsNothing);
      await RiderProfiles.select(RiderProfiles.primary);
      await tester.pumpAndSettle();
      expect(find.text('Reconnect Intervals.icu'), findsNothing);
      expect(find.text('Connect Intervals.icu'), findsNothing);
      expect(await IntervalsService.isAuthenticated(), isTrue);

      await RiderProfiles.select(sam.id);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reconnect Intervals.icu'));
      await tester.pumpAndSettle();
      expect(find.text('Reconnect Intervals.icu'), findsNothing);
      expect(find.text('Connect Strava'), findsNothing);
      expect(await IntervalsService.isAuthenticated(), isTrue);
    },
  );

  testWidgets(
    'the Classic lobby shows one reconnect action with or without the coach visible',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => null,
      );
      await connectIntervals(accessToken: 'alice-token', athleteId: 'alice');
      await IntervalsService.handleAuthorizationResponse(
        http.Response('', 401),
        riderId: RiderProfiles.primary,
        accessToken: 'alice-token',
      );
      // Let the coach parse bundled workouts outside the widget test clock.
      final data = await tester.runAsync(() => WorkoutCoachRepository.load(200));
      expect(data?.needsReconnect, isTrue);
      for (final width in [1100.0, 390.0]) {
        tester.view.physicalSize = Size(width, 850);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: WorkoutLobby(
                name: '',
                segments: const [],
                endless: false,
                ftp: 200,
                onStart: null,
                onSetupRider: () {},
                onFtp: (_) {},
                onSelect: (_) {},
                onBrowse: () {},
                loadChoices: () async => [],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        // Both the initial and refreshed coach loads await the real-clock cache.
        for (var i = 0; i < 2; i++) {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pumpAndSettle();
        }
        expect(find.text('Reconnect Intervals.icu'), findsOneWidget);
        expect(find.text('Connect to Intervals.icu'), findsNothing);
      }
    },
  );

  testWidgets(
    'login routes correctly, prevents duplicate launches, and refreshes after success',
    (tester) async {
      final pending = Completer<void>();
      var intervals = 0;
      var strava = 0;
      await tester.pumpWidget(
        app(
          intervals: (_) async {
            intervals++;
            await pending.future;
          },
          strava: (_) async {
            strava++;
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Connect Intervals.icu'));
      await tester.pump();
      await tester.tap(find.text('Connect Intervals.icu'));
      expect(intervals, 1);
      expect(strava, 0);
      await connectIntervals(accessToken: 'test-token', athleteId: 'alex');
      pending.complete();
      await tester.pumpAndSettle();
      expect(find.text('Connect Intervals.icu'), findsNothing);
      await tester.tap(find.text('Connect Strava'));
      await tester.pumpAndSettle();
      expect(strava, 1);
      // Returning without tokens (for example, cancelling login) keeps the CTA.
      expect(find.text('Connect Strava'), findsOneWidget);
    },
  );

  testWidgets('connected accounts never flash a suggestion during loading', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'intervals_access_token': 'test-token',
      'strava_access_token': 'test-token',
    });
    await tester.pumpWidget(app());
    expect(find.byKey(const ValueKey('workout-account-prompt')), findsNothing);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('workout-account-prompt')), findsNothing);
  });

  testWidgets('suggestions fit small screens with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
          child: Scaffold(
            body: SingleChildScrollView(
              child: WorkoutAccountPrompt(
                connectIntervals: (_) async {},
                connectStrava: (_) async {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Connect Strava'));
    expect(find.text('Connect Strava').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
