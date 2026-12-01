import 'dart:math' as math;
import 'package:xml/xml.dart';
import 'coach_power_profile.dart';
import 'workout_coach.dart' show CoachAdvice, CoachCandidate;
import 'workout_lobby_choice.dart';
import 'workout_parser.dart';

enum CoachPowerBasis {
  ftp('FTP'),
  powerDuration('Power duration and W′'),
  criticalPower('Critical power'),
  mlss('Measured lactate threshold'),
  metabolic('Metabolic test zones');

  const CoachPowerBasis(this.label);
  final String label;
}

/// Measured anchors stay separate from Intervals.icu modeled values and FTP.
class CoachPrescriptionProfile {
  const CoachPrescriptionProfile({
    this.basis = CoachPowerBasis.ftp,
    this.cp,
    this.wPrimeKj,
    this.mlss,
    this.fatMax,
    this.map,
  });
  final CoachPowerBasis basis;
  final int? cp, mlss, fatMax, map;
  final double? wPrimeKj;
  String get label => basis.label;

  Map<String, dynamic> toJson() => {
    'basis': basis.name,
    'cp': cp,
    'wPrimeKj': wPrimeKj,
    'mlss': mlss,
    'fatMax': fatMax,
    'map': map,
  };
  factory CoachPrescriptionProfile.fromJson(Map row) {
    int? watts(String key) {
      final n = row[key];
      return n is int && n > 0 && n <= 2500 ? n : null;
    }

    final w = row['wPrimeKj'];
    return CoachPrescriptionProfile(
      basis:
          CoachPowerBasis.values
              .where((b) => b.name == row['basis'])
              .firstOrNull ??
          CoachPowerBasis.ftp,
      cp: watts('cp'),
      mlss: watts('mlss'),
      fatMax: watts('fatMax'),
      map: watts('map'),
      wPrimeKj: w is num && w > 0 && w <= 100 ? w.toDouble() : null,
    );
  }

  static CoachAdvice adjust(
    CoachAdvice advice,
    CoachPrescriptionProfile settings, {
    int? ftp,
    CoachPowerProfile? powerProfile,
    double maxTss = double.infinity,
    double maxIntensity = double.infinity,
    double maxPeak = double.infinity,
    int? maxIntervalSeconds,
  }) {
    if (advice.rest ||
        advice.candidate == null ||
        settings.basis == CoachPowerBasis.ftp)
      return advice;
    final cp = settings.cp ?? powerProfile?.criticalPower;
    final capacity = settings.wPrimeKj != null
        ? settings.wPrimeKj! * 1000
        : powerProfile?.wPrimeJoules?.toDouble();
    final best = powerProfile?.bestWatts ?? const <int, int>{};
    final usable =
        ftp != null &&
        ftp > 0 &&
        switch (settings.basis) {
          CoachPowerBasis.ftp => false,
          CoachPowerBasis.criticalPower => cp != null,
          CoachPowerBasis.powerDuration =>
            best.isNotEmpty || (cp != null && capacity != null),
          CoachPowerBasis.mlss => settings.mlss != null,
          CoachPowerBasis.metabolic =>
            settings.fatMax != null &&
                settings.mlss != null &&
                settings.map != null &&
                settings.fatMax! < settings.mlss! &&
                settings.mlss! < settings.map!,
        };
    CoachCandidate adapt(CoachCandidate original) {
      final headroom = [
        1.05,
        math.sqrt(maxTss / original.tss),
        maxIntensity / original.intensity,
        maxPeak / original.peakIntensity,
      ].reduce(math.min);
      var balance = capacity ?? 0.0;
      final builder = XmlBuilder();
      builder.element(
        'workout_file',
        nest: () {
          final source = XmlDocument.parse(original.choice.content);
          for (final entry in source.rootElement.childElements) {
            if (entry.name.local != 'workout') builder.xml(entry.toXmlString());
          }
          if (source.rootElement.getElement('name') == null) {
            builder.element('name', nest: original.choice.name);
          }
          builder.element(
            'workout',
            nest: () {
              for (final s in original.choice.workout.segments) {
                double target(double relative) {
                  final originalWatts = relative * ftp!;
                  double watts = originalWatts;
                  switch (settings.basis) {
                    case CoachPowerBasis.ftp:
                      break;
                    case CoachPowerBasis.criticalPower:
                      watts = relative * cp!;
                    case CoachPowerBasis.mlss:
                      watts = relative * settings.mlss!;
                    case CoachPowerBasis.metabolic:
                      // Piecewise interpolation between the lab's endurance, threshold and maximal aerobic anchors.
                      final fat = settings.fatMax!.toDouble(),
                          threshold = settings.mlss!.toDouble();
                      watts = relative <= .7
                          ? relative / .7 * fat
                          : relative <= 1
                          ? fat + (relative - .7) / .3 * (threshold - fat)
                          : threshold +
                                (relative - 1) /
                                    .2 *
                                    (settings.map! - threshold);
                    case CoachPowerBasis.powerDuration:
                      watts = relative * (cp ?? ftp);
                      if (relative > 1 && best.isNotEmpty) {
                        final cap = _curveCeiling(best, s.duration);
                        if (cap != null) watts = math.min(watts, cap * .93);
                      }
                      if (cp != null && capacity != null && watts > cp) {
                        watts = math.min(
                          watts,
                          cp +
                              math.max(0, balance - capacity * .2) / s.duration,
                        );
                      }
                  }
                  // Keep the intended session and prevent larger jumps when test anchors and FTP disagree.
                  return watts.clamp(
                        0,
                        originalWatts *
                            (relative <= .75
                                ? math.min(1.0, headroom)
                                : headroom),
                      ) /
                      ftp;
                }

                final low = target(s.powerLow),
                    high = s.isRamp ? target(s.powerHigh) : low;
                if (settings.basis == CoachPowerBasis.powerDuration &&
                    capacity != null &&
                    cp != null) {
                  final watts = (low + high) / 2 * ftp!;
                  // Differential W′ balance: expenditure above CP and gradual reconstitution below it.
                  balance = watts >= cp
                      ? math.max(0.0, balance - (watts - cp) * s.duration)
                      : capacity -
                            (capacity - balance) *
                                math.exp(-(cp - watts) * s.duration / capacity);
                }
                final tag = switch (s.type) {
                  SegmentType.warmup => 'Warmup',
                  SegmentType.cooldown => 'Cooldown',
                  SegmentType.ramp => 'Ramp',
                  _ => 'SteadyState',
                };
                builder.element(
                  tag,
                  attributes: {
                    'Duration': '${s.duration}',
                    if (s.isRamp) ...{
                      'PowerLow': low.toStringAsFixed(5),
                      'PowerHigh': high.toStringAsFixed(5),
                    } else
                      'Power': low.toStringAsFixed(5),
                    if (s.cadence != null) 'Cadence': s.cadence!,
                    if (s.cadenceLow != null) 'CadenceLow': s.cadenceLow!,
                    if (s.cadenceHigh != null) 'CadenceHigh': s.cadenceHigh!,
                  },
                  nest: () {
                    for (final e in s.textEvents) {
                      builder.element(
                        'textevent',
                        attributes: {
                          'timeoffset': '${e.timeOffset}',
                          'duration': '${e.duration}',
                          'message': e.message,
                          if (e.locIndex != null) 'locIndex': '${e.locIndex}',
                        },
                      );
                    }
                  },
                );
              }
            },
          );
        },
      );
      final adjusted =
          CoachCandidate.fromChoice(
            WorkoutLobbyChoice(
              content: builder.buildDocument().toXmlString(),
              source: '${original.choice.source} · ${settings.label}',
            ),
          ) ??
          original;
      // A changed power anchor can turn part of an aerobic lead-in into
      // interval work. Keep the bounded prescription if that happens.
      return maxIntervalSeconds != null &&
              adjusted.intervalWorkSeconds > maxIntervalSeconds
          ? original
          : adjusted;
    }

    final candidate = usable ? adapt(advice.candidate!) : advice.candidate!;
    final alternatives = usable
        ? advice.alternatives
              .map(adapt)
              .where((c) => (c.tss - candidate.tss).abs() <= candidate.tss * .1)
              .toList()
        : advice.alternatives;
    final target =
        usable &&
            (candidate.tss - advice.recommendedTss).abs() >
                advice.recommendedTss * .1
        ? candidate.tss
        : advice.recommendedTss;
    final model = settings.label.toLowerCase();
    final explanation = !usable
        ? 'Using FTP until your $model data is available.'
        : identical(candidate, advice.candidate) && maxIntervalSeconds != null
        ? 'Using FTP today to stay within your interval work limit.'
        : target == advice.recommendedTss
        ? 'Targets use $model.'
        : 'Your $model adjusts this workout to about ${target.round()} TSS.';
    return CoachAdvice(
      title: advice.title,
      reason: '${advice.reason} $explanation',
      weekTss: advice.weekTss,
      recommendedTss: target,
      rides: advice.rides,
      unknownRides: advice.unknownRides,
      range: advice.range,
      candidate: candidate,
      alternatives: alternatives,
      rest: advice.rest,
      estimated: advice.estimated,
      manualRange: advice.manualRange,
      recoveryNote: advice.recoveryNote,
    );
  }

  static double? _curveCeiling(Map<int, int> best, int seconds) {
    final durations = best.keys.where((d) => d > 0 && best[d]! > 0).toList()
      ..sort();
    if (durations.isEmpty ||
        seconds < durations.first ||
        seconds > durations.last)
      return null;
    final upper = durations.indexWhere((d) => d >= seconds);
    final hi = durations[upper];
    if (hi == seconds) return best[hi]!.toDouble();
    final lo = durations[upper - 1];
    final fraction = math.log(seconds / lo) / math.log(hi / lo);
    return best[lo]! + fraction * (best[hi]! - best[lo]!);
  }
}
