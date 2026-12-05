import 'dart:convert';
import '../../services/rider_profiles.dart';
import 'adaptive_erg_coach.dart';

/// Device-local rider data only; never imports or syncs account data.
class AdaptiveErgStore {
  AdaptiveErgStore(this.owner);
  final RiderPreferences owner;
  static const enabledKey = 'adaptive_erg_enabled_v1';
  static const _baselineKey = 'adaptive_erg_baseline_v1';
  bool get enabled => owner.getBool(enabledKey) ?? false;
  Future<bool> setEnabled(bool enabled) => owner.setBool(enabledKey, enabled);
  List<ErgBaseline> load() {
    try {
      final rows = jsonDecode(owner.getString(_baselineKey) ?? '[]') as List;
      return rows
          .whereType<Map<String, dynamic>>()
          .map(ErgBaseline.fromJson)
          .whereType<ErgBaseline>()
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<bool> record(ErgWindow warmup, DateTime now) async {
    if (!enabled) return false;
    final baseline = ErgBaseline.fromWindow(warmup, now);
    if (baseline == null) return false;
    final rows =
        load()
            .where(
              (b) =>
                  b.ride != baseline.ride &&
                  !b.at.isAfter(now) &&
                  now.difference(b.at) <= const Duration(days: 28),
            )
            .toList()
          ..add(baseline);
    rows.sort((a, b) => b.at.compareTo(a.at));
    return owner.setString(
      _baselineKey,
      jsonEncode(rows.take(30).map((b) => b.toJson()).toList()),
    );
  }
}
