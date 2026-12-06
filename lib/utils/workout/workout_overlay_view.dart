import 'package:flutter/material.dart';

import 'arcade/arcade_segment_profile.dart';
import 'workout_controller.dart';
import 'workout_painter.dart';
import 'workout_visuals.dart';

// A figure space occupies one digit position without displaying a leading zero.
String _digits(int value) => value.toString().padLeft(3, '\u2007');
const _numberStyle = TextStyle(fontFamily: 'monospace');

/// Compact workout content drawn on a transparent Android window.
class WorkoutOverlayView extends StatelessWidget {
  const WorkoutOverlayView({
    super.key,
    required this.controller,
    required this.finished,
  });

  final WorkoutController controller;
  final bool finished;

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0x40141414),
    borderRadius: const BorderRadius.all(Radius.circular(8)),
    clipBehavior: Clip.antiAlias,
    child: DefaultTextStyle.merge(
      style: const TextStyle(
        shadows: [
          Shadow(color: Colors.black, blurRadius: 3),
          Shadow(color: Colors.black, offset: Offset(0, 1), blurRadius: 2),
        ],
      ),
      child: FittedBox(
        child: SizedBox(
          width: 240,
          height: 120,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
            child: ListenableBuilder(
              listenable: controller,
              builder: (context, _) {
                if (finished) {
                  return const Center(
                    child: Text(
                      'Workout complete',
                      style: TextStyle(color: Colors.white, fontSize: 20),
                    ),
                  );
                }
                final metrics = controller.deviceData.ftmsData;
                final freeRide = controller.isFreeRide;
                final time = freeRide
                    ? controller.formatDuration(controller.elapsedSeconds)
                    : arcadeIntervalDuration(
                        controller.currentSegmentTimeRemaining,
                      );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: 2,
                      child: Row(
                        children: [
                          _MetricReading(
                            label: 'Power',
                            value: metrics.watts,
                            unit: 'W',
                            color: WorkoutVisuals.power,
                          ),
                          if (!freeRide)
                            _MetricReading(
                              label: 'Target',
                              value: metrics.targetERG,
                              unit: 'W',
                              color: WorkoutVisuals.gold,
                            ),
                          _MetricReading(
                            label: 'Cadence',
                            value: metrics.cadence,
                            unit: 'RPM',
                            color: WorkoutVisuals.cadence,
                          ),
                        ],
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(text: time, style: _numberStyle),
                                  TextSpan(
                                    text: freeRide ? ' elapsed' : ' left',
                                  ),
                                ],
                              ),
                              semanticsLabel: freeRide
                                  ? '$time elapsed'
                                  : '$time left in interval',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                              ),
                            ),
                          ),
                        ),
                        if (metrics.heartRate > 0) ...[
                          const SizedBox(width: 4),
                          Expanded(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.favorite,
                                    size: 12,
                                    color: WorkoutVisuals.heartRate,
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    '${_digits(metrics.heartRate)} BPM',
                                    semanticsLabel:
                                        'Heart rate, ${metrics.heartRate} beats per minute',
                                    style: _numberStyle.copyWith(
                                      color: WorkoutVisuals.heartRate,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (!freeRide) ...[
                      const SizedBox(height: 3),
                      Expanded(child: _intervalProfile()),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    ),
  );

  Widget _intervalProfile() {
    final segment = controller.currentSegment;
    final index = segment == null ? 0 : controller.segments.indexOf(segment);
    final ahead = controller.segments.skip(index).take(5).toList();
    final duration = ahead.fold<int>(0, (sum, step) => sum + step.duration);
    return Semantics(
      label: 'Current interval and upcoming workout profile',
      image: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: ColoredBox(
          color: const Color(0x55000000),
          child: CustomPaint(
            painter: WorkoutPainter.preview(
              ahead,
              progress: duration > 0
                  ? controller.currentSegmentElapsedSeconds / duration
                  : 0,
              highlightCurrent: true,
            ),
          ),
        ),
      ),
    );
  }
}

class _MetricReading extends StatelessWidget {
  const _MetricReading({
    required this.label,
    required this.value,
    required this.unit,
    required this.color,
  });
  final String label;
  final int value;
  final String unit;
  final Color color;

  @override
  Widget build(BuildContext context) => Expanded(
    child: FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(color: Colors.white, fontSize: 14),
          ),
          Text.rich(
            TextSpan(
              text: _digits(value),
              children: [
                TextSpan(text: ' $unit', style: const TextStyle(fontSize: 12)),
              ],
            ),
            style: _numberStyle.copyWith(
              color: color,
              fontSize: 25,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    ),
  );
}
