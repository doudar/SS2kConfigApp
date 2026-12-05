import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

/// Display preferences only. Hidden metrics retain their slot in [order].
class WorkoutMetricSettings {
  final List<String> order;
  // Null uses the defaults, including HR; explicit selections survive upgrades.
  final Set<String>? visible;

  WorkoutMetricSettings({required Iterable<String> order, Set<String>? visible})
    : order = WorkoutMetricPreferences.normalizeOrder(order),
      visible = visible == null ? null : Set.of(visible);
}

class WorkoutMetricPreferences {
  static const _metricOrderKey = 'workout_metric_order';
  static const _settingsKey = 'classic_workout_metrics_v1';

  static const defaultMetricOrder = [
    'Elapsed Time',
    'Power',
    'Target',
    'Cadence',
    'Heart Rate',
    'Next Block',
    'Remaining Time',
    'Speed',
    'Distance',
  ];

  static List<String> normalizeOrder(Iterable<String> order) => [
    ...{...order.where(defaultMetricOrder.contains), ...defaultMetricOrder},
  ];

  static Future<WorkoutMetricSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = prefs.getString(_settingsKey);
    if (encoded != null) {
      try {
        final data = jsonDecode(encoded) as Map<String, dynamic>;
        final order = (data['order'] as List).cast<String>();
        final visible = (data['visible'] as List?)?.cast<String>().toSet();
        // Invalid/empty selections recover to the original visibility defaults.
        final known = visible?.intersection(defaultMetricOrder.toSet());
        return WorkoutMetricSettings(
          order: order,
          visible: known == null || known.isEmpty ? null : known,
        );
      } on FormatException catch (_) {
        // Fall back to the legacy order if settings are corrupt.
      } on TypeError catch (_) {
        // Fall back to the legacy order if settings are corrupt.
      }
    }
    return WorkoutMetricSettings(
      order: prefs.getStringList(_metricOrderKey) ?? defaultMetricOrder,
    );
  }

  static Future<void> save(WorkoutMetricSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _settingsKey,
      jsonEncode({
        'order': settings.order,
        'visible': settings.visible?.toList(),
      }),
    );
  }

  static Future<void> reset() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_settingsKey);
    await prefs.remove(_metricOrderKey);
  }

  static Future<List<String>> getMetricOrder() async => (await load()).order;

  static Future<void> saveMetricOrder(List<String> order) async {
    final current = await load();
    await save(WorkoutMetricSettings(order: order, visible: current.visible));
  }
}
