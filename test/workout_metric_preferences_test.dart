import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/utils/workout/workout_metric_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'defaults retain the legacy order and automatic HR visibility',
    () async {
      final settings = await WorkoutMetricPreferences.load();
      expect(settings.order, WorkoutMetricPreferences.defaultMetricOrder);
      expect(settings.visible, isNull);
    },
  );

  test(
    'legacy order keeps hidden/missing slots and appends new metrics once',
    () async {
      SharedPreferences.setMockInitialValues({
        'workout_metric_order': [
          'Distance',
          'Heart Rate',
          'Power',
          'Power',
          'Retired',
        ],
      });
      final settings = await WorkoutMetricPreferences.load();
      expect(settings.order.take(3), ['Distance', 'Heart Rate', 'Power']);
      expect(settings.order.toSet().length, 9);
      expect(settings.order.length, 9);
      expect(settings.order, isNot(contains('Retired')));
      expect(settings.visible, isNull);
      await WorkoutMetricPreferences.save(
        WorkoutMetricSettings(
          order: settings.order,
          visible: {'Power', 'Distance'},
        ),
      );
      final reopened = await WorkoutMetricPreferences.load();
      expect(reopened.order, settings.order);
      expect(reopened.visible, {'Power', 'Distance'});
    },
  );

  test('reset clears both new selection and legacy order', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('workout_metric_order', ['Target', 'Power']);
    await WorkoutMetricPreferences.save(
      WorkoutMetricSettings(
        order: ['Distance', 'Target'],
        visible: {'Distance'},
      ),
    );
    await WorkoutMetricPreferences.reset();
    final settings = await WorkoutMetricPreferences.load();
    expect(settings.order, WorkoutMetricPreferences.defaultMetricOrder);
    expect(settings.visible, isNull);
    expect(prefs.containsKey('workout_metric_order'), isFalse);
    expect(prefs.containsKey('classic_workout_metrics_v1'), isFalse);
  });

  test(
    'corrupt settings recover to legacy order; empty visibility recovers',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('workout_metric_order', ['Target', 'Power']);
      for (final value in ['invalid', '{}', '{"order": [42]}']) {
        await prefs.setString('classic_workout_metrics_v1', value);
        expect((await WorkoutMetricPreferences.load()).order.first, 'Target');
      }
      await prefs.setString(
        'classic_workout_metrics_v1',
        jsonEncode({
          'order': ['Cadence'],
          'visible': ['Retired'],
        }),
      );
      final recovered = await WorkoutMetricPreferences.load();
      expect(recovered.order.first, 'Cadence');
      expect(recovered.visible, isNull);
    },
  );
}
