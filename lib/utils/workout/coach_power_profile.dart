/// A compact snapshot of the Intervals.icu 90-day cycling power curve.
class CoachPowerProfile {
  const CoachPowerProfile({
    required this.syncedAt,
    required this.bestWatts,
    this.criticalPower,
    this.wPrimeJoules,
  });

  static const durations = [5, 60, 300, 1200];
  final DateTime syncedAt;
  final Map<int, int> bestWatts;
  final int? criticalPower, wPrimeJoules;

  static int? _positiveInt(dynamic value) =>
      value is int && value > 0 ? value : null;

  static CoachPowerProfile? fromResponse(dynamic response, DateTime syncedAt) {
    if (response is! Map || response['list'] is! List) {
      throw const FormatException('Invalid power curve response');
    }
    final curves = response['list'] as List;
    if (curves.isEmpty) return null;
    if (curves.first is! Map) throw const FormatException('Invalid curve');
    final curve = curves.first as Map;
    final seconds = curve['secs'];
    final watts = curve['watts'] ?? curve['values'];
    if ((seconds != null || watts != null) &&
        (seconds is! List || watts is! List)) {
      throw const FormatException('Invalid power curve samples');
    }
    if (seconds == null && curve['powerModels'] is! List) {
      throw const FormatException('Missing power curve fields');
    }
    final best = <int, int>{};
    if (seconds is List && watts is List) {
      if (seconds.length != watts.length) {
        throw const FormatException('Mismatched power curve samples');
      }
      for (final duration in durations) {
        final index = seconds.indexOf(duration);
        final power = index < 0 ? null : _positiveInt(watts[index]);
        if (power != null) best[duration] = power;
      }
    }
    final models = curve['powerModels'];
    final model = models is List
        ? models.whereType<Map>().where((m) => m['type'] == 'MS_2P').firstOrNull
        : null;
    final cp = _positiveInt(model?['criticalPower']);
    final wPrime = _positiveInt(model?['wPrime']);
    if (best.isEmpty && cp == null && wPrime == null) return null;
    return CoachPowerProfile(
      syncedAt: syncedAt,
      bestWatts: best,
      criticalPower: cp,
      wPrimeJoules: wPrime,
    );
  }

  Map<String, dynamic> toJson() => {
    'bestWatts': {
      for (final entry in bestWatts.entries) '${entry.key}': entry.value,
    },
    if (criticalPower != null) 'cp': criticalPower,
    if (wPrimeJoules != null) 'wPrime': wPrimeJoules,
  };

  static CoachPowerProfile? fromCache(dynamic row, DateTime syncedAt) {
    if (row is! Map) return null;
    final values = row['bestWatts'];
    final best = <int, int>{
      if (values is Map)
        for (final duration in durations)
          if (_positiveInt(values['$duration']) case final int watts)
            duration: watts,
    };
    final cp = _positiveInt(row['cp']);
    final wPrime = _positiveInt(row['wPrime']);
    if (best.isEmpty && cp == null && wPrime == null) return null;
    return CoachPowerProfile(
      syncedAt: syncedAt,
      bestWatts: best,
      criticalPower: cp,
      wPrimeJoules: wPrime,
    );
  }
}
