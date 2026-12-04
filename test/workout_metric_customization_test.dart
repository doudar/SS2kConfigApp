import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/utils/workout/workout_metric_preferences.dart';
import 'package:ss2kconfigapp/utils/workout/workout_metric_row.dart';
import 'package:ss2kconfigapp/utils/workout/workout_visuals.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  List<WorkoutMetric> metrics({String hr = '\u2014'}) => [
    for (final label in WorkoutMetricPreferences.defaultMetricOrder)
      WorkoutMetric(label: label, value: label == 'Heart Rate' ? hr : '100'),
  ];
  Future<void> show(WidgetTester tester, {String hr = '\u2014'}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorkoutMetricRow(metrics: metrics(hr: hr)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Customize metrics'));
    await tester.pumpAndSettle();
  }

  Finder check(String label) => find.descendant(
    of: find.byKey(ValueKey('customize-$label')),
    matching: find.byType(Checkbox),
  );
  Future<void> toggle(WidgetTester tester, String label) async {
    await tester.ensureVisible(check(label));
    await tester.tap(check(label));
    await tester.pumpAndSettle();
  }

  Future<void> done(WidgetTester tester) async {
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
  }

  List<String> labels(WidgetTester tester) => tester
      .widgetList<ClassicMetricValue>(find.byType(ClassicMetricValue))
      .map((cell) => cell.metric.label)
      .toList();

  testWidgets(
    'bar tap opens settings; long press cannot reorder live metrics',
    (tester) async {
      await show(tester);
      final before = labels(tester);
      expect(find.byType(ReorderableListView), findsNothing);
      await tester.longPress(find.byKey(const ValueKey('Power')));
      await tester.pumpAndSettle();
      expect(labels(tester), before);
      if (find.text('Done').evaluate().isNotEmpty) await done(tester);
      await tester.tap(find.byKey(const ValueKey('Power')));
      await tester.pumpAndSettle();
      expect(find.text('Done'), findsOneWidget);
      expect(find.byType(ReorderableDragStartListener), findsWidgets);
    },
  );

  testWidgets('hidden slots survive reorder, live updates and reopening', (
    tester,
  ) async {
    await show(tester);
    await open(tester);
    await toggle(tester, 'Target');
    await toggle(tester, 'Heart Rate');
    await tester.tap(find.byTooltip('Move Target earlier'));
    await tester.pumpAndSettle();
    await done(tester);
    expect(labels(tester), isNot(contains('Target')));
    await show(tester, hr: '145');
    expect(labels(tester), isNot(contains('Target')));
    expect(labels(tester), isNot(contains('Heart Rate')));
    await tester.pumpWidget(const SizedBox.shrink());
    await show(tester);
    await open(tester);
    expect(tester.widget<Checkbox>(check('Target')).value, isFalse);
    await toggle(tester, 'Target');
    await done(tester);
    expect(labels(tester).take(3), ['Elapsed Time', 'Target', 'Power']);
    expect((await WorkoutMetricPreferences.load()).order.take(3), [
      'Elapsed Time',
      'Target',
      'Power',
    ]);
  });

  testWidgets(
    'explicitly selected missing HR retains its slot across reconnects',
    (tester) async {
      await show(tester);
      expect(labels(tester), contains('Heart Rate'));
      await open(tester);
      expect(tester.widget<Checkbox>(check('Heart Rate')).value, isTrue);
      await toggle(tester, 'Heart Rate');
      await toggle(tester, 'Heart Rate');
      await done(tester);
      final position = tester.getRect(find.byKey(const ValueKey('Heart Rate')));
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('metric-value-Heart Rate')))
            .data,
        '\u2014',
      );
      for (final hr in ['145', '\u2014', '138']) {
        await show(tester, hr: hr);
        expect(
          tester.getRect(find.byKey(const ValueKey('Heart Rate'))),
          position,
        );
        expect(labels(tester).indexOf('Heart Rate'), 4);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await show(tester);
      expect(labels(tester), contains('Heart Rate'));
      expect(
        tester.getRect(find.byKey(const ValueKey('Heart Rate'))),
        position,
      );
    },
  );

  testWidgets('default HR is visible without a signal and stays in place', (
    tester,
  ) async {
    await show(tester);
    final position = tester.getRect(find.byKey(const ValueKey('Heart Rate')));
    await show(tester, hr: '145');
    expect(tester.getRect(find.byKey(const ValueKey('Heart Rate'))), position);
    await show(tester);
    expect(tester.getRect(find.byKey(const ValueKey('Heart Rate'))), position);
  });

  testWidgets(
    'last metric cannot be hidden; reset restores original defaults',
    (tester) async {
      await WorkoutMetricPreferences.save(
        WorkoutMetricSettings(order: ['Power', 'Distance'], visible: {'Power'}),
      );
      await show(tester);
      await open(tester);
      expect(tester.widget<Checkbox>(check('Power')).onChanged, isNull);
      await tester.tap(find.text('Reset to default'));
      await tester.pumpAndSettle();
      await done(tester);
      expect(labels(tester), WorkoutMetricPreferences.defaultMetricOrder);
      await tester.pumpWidget(const SizedBox.shrink());
      await show(tester);
      expect(labels(tester), WorkoutMetricPreferences.defaultMetricOrder);
    },
  );

  testWidgets('drag handle reorders the complete list, including hidden HR', (
    tester,
  ) async {
    await show(tester);
    await open(tester);
    await toggle(tester, 'Heart Rate');
    final power = find.byKey(const ValueKey('customize-Power'));
    final handle = find.descendant(
      of: power,
      matching: find.byType(ReorderableDragStartListener),
    );
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.moveBy(const Offset(0, -25));
    await tester.pump();
    await gesture.moveBy(const Offset(0, -70));
    await tester.pump(const Duration(milliseconds: 500));
    await gesture.up();
    await tester.pumpAndSettle();
    await done(tester);
    expect(labels(tester).take(2), ['Power', 'Elapsed Time']);
    expect(
      (await WorkoutMetricPreferences.load()).order.indexOf('Heart Rate'),
      4,
    );
  });
  testWidgets('reordering alone keeps default HR visibility without a signal', (
    tester,
  ) async {
    await show(tester);
    await open(tester);
    await tester.tap(find.byTooltip('Move Power earlier'));
    await tester.pumpAndSettle();
    await done(tester);
    expect((await WorkoutMetricPreferences.load()).visible, isNull);
    expect(labels(tester).first, 'Power');
    expect(labels(tester), contains('Heart Rate'));
    await show(tester, hr: '145');
    expect(labels(tester), contains('Heart Rate'));
  });

  testWidgets('legacy order defaults HR on and telemetry uses graph colors', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'workout_metric_order': ['Target', 'Power', 'Heart Rate', 'Cadence'],
    });
    await show(tester);
    expect(labels(tester).take(4), [
      'Target',
      'Power',
      'Heart Rate',
      'Cadence',
    ]);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('metric-value-Heart Rate')))
          .data,
      '\u2014',
    );
    for (final entry in {
      'Power': WorkoutVisuals.power,
      'Cadence': WorkoutVisuals.cadence,
      'Heart Rate': WorkoutVisuals.heartRate,
    }.entries) {
      final value = tester.widget<Text>(
        find.byKey(ValueKey('metric-value-${entry.key}')),
      );
      expect(value.style!.color, entry.value);
    }
  });
}
