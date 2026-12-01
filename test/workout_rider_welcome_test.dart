import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ss2kconfigapp/utils/workout/workout_rider_welcome.dart';

void main() {
  testWidgets(
    'offers the right Intervals action and rider setup in a narrow card',
    (tester) async {
      var intervalsActions = 0;
      var riderActions = 0;

      Future<void> show({
        required bool connected,
        bool reconnect = false,
        bool busy = false,
      }) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 280,
              child: WorkoutRiderWelcome(
                riderName: 'Duke',
                connected: connected,
                needsReconnect: reconnect,
                onIntervals: busy ? null : () => intervalsActions++,
                onSetupRider: () => riderActions++,
              ),
            ),
          ),
        ),
      );

      await show(connected: false);
      expect(find.text('Set up your coach, Duke'), findsOneWidget);
      await tester.tap(find.text('Connect to Intervals.icu'));
      await tester.tap(find.text('Set up rider profile'));
      expect(riderActions, 1);

      await show(connected: true);
      await tester.tap(find.text('Refresh Intervals.icu'));
      expect(find.text('Connect to Intervals.icu'), findsNothing);

      await show(connected: true, reconnect: true);
      await tester.tap(find.text('Reconnect to Intervals.icu'));
      expect(intervalsActions, 3);

      await show(connected: false, busy: true);
      final primaryButton = find.byWidgetPredicate(
        (widget) => widget is FilledButton,
      );
      expect(tester.widget<FilledButton>(primaryButton).onPressed, isNull);
      expect(tester.takeException(), isNull);
    },
  );
}
