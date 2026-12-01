import 'dart:math';
import 'package:flutter/services.dart';
import '../../widgets/workout_library.dart';
import 'workout_parser.dart';
import 'workout_storage.dart';
import 'workout_training_load.dart';

/// A local launch choice, independent of scoring and any future player profile.
/// Keep the original workout content: selecting a card uses the normal loader.
class WorkoutLobbyChoice {
  WorkoutLobbyChoice({required this.content, required this.source})
    : workout = WorkoutParser.parseZwoFile(content);

  final String content;
  final String source;
  final WorkoutData workout;
  late final double? estimatedTss = WorkoutTrainingLoad.estimate(
    workout.segments,
  )?.tss;

  String get name => workout.name ?? 'Untitled workout';

  /// New riders can start any playable library entry. Shuffle references
  /// before reading assets so only the winning workout normally needs parsing.
  static Future<WorkoutLobbyChoice?> randomLibraryWorkout({
    required String riderId,
    required DateTime day,
  }) async {
    final entries = <({String value, bool bundled})>[];
    try {
      for (final row in await WorkoutStorage.getSavedWorkouts(
        riderId: riderId,
      )) {
        if (row['content'] case final String content) {
          entries.add((value: content, bundled: false));
        }
      }
    } catch (_) {
      // Bundled workouts are still available if the saved library is unreadable.
    }
    for (final asset in await WorkoutLibrary.loadAssetWorkouts()) {
      entries.add((value: asset.path, bundled: true));
    }
    // Date and rider keep the pick stable across refreshes and app restarts.
    var seed = day.year * 10000 + day.month * 100 + day.day;
    for (final unit in riderId.codeUnits) {
      seed = (31 * seed + unit) & 0x7fffffff;
    }
    entries.shuffle(Random(seed));
    for (final entry in entries) {
      try {
        final choice = WorkoutLobbyChoice(
          content: entry.bundled
              ? await rootBundle.loadString(entry.value)
              : entry.value,
          source: entry.bundled ? 'BUILT-IN' : 'YOUR LIBRARY',
        );
        if (choice.workout.segments.isNotEmpty) return choice;
      } catch (_) {
        // Continue through the shuffled library if an entry cannot be loaded.
      }
    }
    return null;
  }

  /// A small, cached shelf, not a second workout library or recommendation
  /// engine. Failure of one local entry must not hide the other choices.
  static Future<List<WorkoutLobbyChoice>> loadChoices({
    String? excludeName,
  }) async {
    final choices = <WorkoutLobbyChoice>[];
    void add(String content, String source) {
      try {
        final choice = WorkoutLobbyChoice(content: content, source: source);
        if (choice.name != excludeName &&
            choice.workout.segments.isNotEmpty &&
            !choices.any((other) => other.name == choice.name)) {
          choices.add(choice);
        }
      } catch (_) {
        // The full library remains available for managing invalid imports.
      }
    }

    try {
      final saved = await WorkoutStorage.getSavedWorkouts();
      // Pick from the whole library, skipping unusable or selected workouts.
      saved.shuffle();
      for (final entry in saved) {
        final content = entry['content'];
        if (content is String) add(content, 'YOUR LIBRARY');
        if (choices.isNotEmpty) break;
      }
    } catch (_) {
      // Still offer bundled workouts if the saved library cannot be read.
    }
    final assets = await WorkoutLibrary.loadAssetWorkouts();
    // Offer different lengths/intensities without implying a training plan.
    const featured = [
      'Recovery_Spin.zwo',
      'Tempo_Tuesday.zwo',
      'VO2_Blast.zwo',
    ];
    for (final filename in featured) {
      final matches = assets.where(
        (asset) => asset.path.endsWith('/$filename'),
      );
      if (matches.isEmpty) continue;
      try {
        add(await rootBundle.loadString(matches.first.path), 'BUILT-IN');
      } catch (_) {
        // Missing assets do not prevent starting the selected workout.
      }
    }
    return choices;
  }
}
