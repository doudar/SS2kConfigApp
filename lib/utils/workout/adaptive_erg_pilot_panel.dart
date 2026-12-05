import 'package:flutter/material.dart';
import 'adaptive_erg_coach.dart';
import 'workout_controller.dart';
import 'workout_parser.dart';
import 'workout_text_event_overlay.dart';
import 'workout_tts_settings.dart';

/// Presentation for the fixture pilot. It uses the workout's scrolling text and
/// configured voice; no modal, device command, or metrics tile is involved.
/// Intentionally not mounted in live workouts until telemetry gates are met.
class AdaptiveErgPilotPanel extends StatelessWidget {
  const AdaptiveErgPilotPanel({
    super.key,
    required this.coach,
    required this.secondsSinceNotice,
    required this.controller,
    required this.tts,
    required this.onChanged,
    this.currentAdjustedWatts,
  });
  final AdaptiveErgCoach coach;
  final int secondsSinceNotice;
  final WorkoutController controller;
  final WorkoutTTSSettings tts;
  final VoidCallback onChanged;
  final int? currentAdjustedWatts;
  static final _noticeSegment = WorkoutSegment(
    type: SegmentType.steadyState,
    duration: 120,
    powerLow: .5,
    textEvents: [
      TextEvent(
        timeOffset: 0,
        message: 'Easing the remaining hard intervals by 5%',
        duration: 5,
        fadeOutDuration: 0,
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final notice = coach.state == ErgAdaptationState.notice;
    final adjusted = coach.state == ErgAdaptationState.adjusted;
    final showNotice =
        notice && secondsSinceNotice >= 0 && secondsSinceNotice < 5;
    if (!notice && !adjusted) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showNotice) ...[
          SizedBox(
            height: 56,
            child: WorkoutTextEventOverlay(
              currentSegment: _noticeSegment,
              secondsIntoSegment: secondsSinceNotice,
              ttsSettings: tts,
              workoutController: controller,
            ),
          ),
          TextButton(
            onPressed: () {
              coach.cancel();
              onChanged();
            },
            child: const Text('Keep original targets'),
          ),
        ] else
          TextButton(
            onPressed: () {
              coach.cancel();
              onChanged();
            },
            child: const Text('Restore original targets'),
          ),
        if (adjusted && currentAdjustedWatts != null)
          Text(
            'Adjusted target: ' +
                currentAdjustedWatts.toString() +
                ' W (5% lower)',
          ),
      ],
    );
  }
}
