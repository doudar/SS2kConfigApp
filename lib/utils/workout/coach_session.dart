import 'workout_parser.dart';

enum CoachSession {
  steady,
  longIntervals,
  shortHiit;

  /// Classify the prescribed work, not its average intensity: recovery between
  /// hard repetitions can make a HIIT session look like an endurance ride.
  static CoachSession fromSegments(List<WorkoutSegment> segments) {
    var shortHard = 0;
    var hardRepeats = 0;
    var longHard = 0;
    var sustained = 0;
    var workSeconds = 0;
    var aboveThreshold = 0;
    void finishEffort() {
      if (workSeconds <= 120 ||
          (workSeconds <= 300 && aboveThreshold == workSeconds)) {
        shortHard += aboveThreshold;
        if (aboveThreshold > 0) hardRepeats++;
      } else {
        longHard += aboveThreshold;
      }
      if (workSeconds >= 180) sustained += workSeconds;
      workSeconds = 0;
      aboveThreshold = 0;
    }

    for (final segment in segments) {
      final power = segment.minPower;
      if (power >= .85 &&
          segment.type != SegmentType.warmup &&
          segment.type != SegmentType.cooldown) {
        // Adjacent threshold steps form one sustained effort, even when an
        // over-under workout encodes each power change as a short interval.
        workSeconds += segment.duration;
        if (power >= 1.05) aboveThreshold += segment.duration;
      } else {
        finishEffort();
      }
    }
    finishEffort();
    if (hardRepeats >= 2 && shortHard >= 180) return CoachSession.shortHiit;
    if (longHard >= 480 || sustained >= 600) {
      return CoachSession.longIntervals;
    }
    return CoachSession.steady;
  }
}
