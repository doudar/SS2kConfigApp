import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/services.dart' show rootBundle;
import '../../services/rider_profiles.dart';
import 'workout_painter.dart';
import 'workout_parser.dart';
import 'workout_training_load.dart';

class WorkoutStorage {
  static const String _ftpKey = 'workout_ftp_value';
  static const String _workoutStateKey = 'workout_state';
  static const String _workoutContentKey = 'workout_content';
  static const String _workoutProgressTime = 'workout_progress_time';
  static const String _skippedTimeKey = 'workout_skipped_time';
  static const String _isPlayingKey = 'workout_is_playing';
  static const String _inProgressFilePathKey = 'workout_in_progress_file_path';
  static const String _savedWorkoutsKey = 'saved_workouts';
  static const String _workoutThumbnailPrefix = 'workout_thumbnail_profile_v3_';
  static const String _placeholderThumbnail = 'cGxhY2Vob2xkZXI=';
  static const String defaultWorkoutName = "Anthony's Mix";

  // Save FTP value
  static Future<void> saveFTP(double value, {String? riderId}) async {
    final prefs = await RiderPreferences.open(riderId: riderId);
    await prefs.setDouble(_ftpKey, value);
  }

  // Load FTP value
  static Future<double> loadFTP({String? riderId}) async {
    final prefs = await RiderPreferences.open(riderId: riderId);
    return prefs.getDouble(_ftpKey) ?? 200.0; // Default FTP value
  }

  // Save workout state
  static Future<void> saveWorkoutState({
    required String? workoutContent,
    required double progressPosition,
    required double workoutProgressTime,
    required double skippedTime,
    required bool isPlaying,
    int? manualSelectionDay,
    Map<String, dynamic>? coaching,
    String? riderId,
  }) async {
    final prefs = await RiderPreferences.open(riderId: riderId);
    // Keep the selection and its ownership in the same write. Calendar and
    // coach updates may arrive immediately before a rider picks another ride.
    final snapshot = <String, dynamic>{
      if (workoutContent != null) ...{
        'workoutContent': workoutContent,
        'manualSelectionDay': manualSelectionDay,
        if (coaching != null) 'coaching': coaching,
      },
      'progressPosition': progressPosition,
      'workoutProgressTime': workoutProgressTime,
      'skippedTime': skippedTime,
      'wasPlaying': isPlaying,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    };
    if (workoutContent == null) {
      // A progress-only save retains the previous selection.
      final previous = prefs.getString(_workoutStateKey);
      final saved = previous == null ? null : jsonDecode(previous) as Map;
      snapshot['workoutContent'] =
          saved?['workoutContent'] ?? prefs.getString(_workoutContentKey);
      if (saved?.containsKey('manualSelectionDay') == true) {
        snapshot['manualSelectionDay'] = saved!['manualSelectionDay'];
      }
      if (saved?['coaching'] != null) snapshot['coaching'] = saved!['coaching'];
    }
    await prefs.setString(_workoutStateKey, jsonEncode(snapshot));
  }

  // Load workout state
  static Future<Map<String, dynamic>> loadWorkoutState({String? riderId}) async {
    final prefs = await RiderPreferences.open(riderId: riderId);
    
    final stateJson = prefs.getString(_workoutStateKey);
    final state = stateJson == null
        ? <String, dynamic>{}
        : jsonDecode(stateJson) as Map<String, dynamic>;
    // Older builds kept workout content, progress and play state in separate keys.
    if (!state.containsKey('workoutContent')) {
      state['workoutContent'] = prefs.getString(_workoutContentKey);
      state['workoutProgressTime'] = prefs.getDouble(_workoutProgressTime) ?? 0.0;
      state['skippedTime'] = prefs.getDouble(_skippedTimeKey) ?? 0.0;
      state['wasPlaying'] = prefs.getBool(_isPlayingKey) ?? false;
    }
    double progress = (state['progressPosition'] as num?)?.toDouble() ?? 0;
    if (state['wasPlaying'] == true && state['timestamp'] is int) {
      final elapsed = DateTime.now().millisecondsSinceEpoch - (state['timestamp'] as int);
      progress = (progress + elapsed / Duration.millisecondsPerHour).clamp(0.0, 1.0);
    }
    state['progressPosition'] = progress;
    return state;
  }

  // Clear workout state
  static Future<void> clearWorkoutState({String? riderId}) async {
    final prefs = await RiderPreferences.open(riderId: riderId);
    await prefs.remove(_workoutStateKey);
    await prefs.remove(_workoutContentKey);
    await prefs.remove(_workoutProgressTime);
    await prefs.remove(_skippedTimeKey);
    await prefs.remove(_isPlayingKey);
    await prefs.remove(_inProgressFilePathKey);
  }

  static Future<void> saveInProgressFilePath(String? filePath, {String? riderId}) async {
    final prefs = await RiderPreferences.open(riderId: riderId);
    if (filePath == null) {
      await prefs.remove(_inProgressFilePathKey);
    } else {
      await prefs.setString(_inProgressFilePathKey, filePath);
    }
  }

  static Future<String?> loadInProgressFilePath({String? riderId}) async {
    final prefs = await RiderPreferences.open(riderId: riderId);
    return prefs.getString(_inProgressFilePathKey);
  }

  // Save a workout to the library
  static Future<void> saveWorkoutToLibrary({
    required String workoutContent,
    required String workoutName,
    required String thumbnailData,
  }) async {
    final prefs = await RiderPreferences.open();
    
    // Get existing workouts
    final workouts = await getSavedWorkouts(riderId: prefs.riderId);
    
    // Add new workout
    workouts.add({
      'name': workoutName,
      'content': workoutContent,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    });
    
    // Save updated workout list
    await prefs.setString(_savedWorkoutsKey, jsonEncode(workouts));
    
    // Save thumbnail separately (using workout name as key)
    await prefs.setString('$_workoutThumbnailPrefix$workoutName', thumbnailData);
  }

  static Future<void> saveOrUpdateWorkoutToLibrary({
    String? riderId,
    required String workoutContent,
    required String workoutName,
    required String thumbnailData,
  }) async {
    if (workoutName == defaultWorkoutName) {
      await updateWorkoutThumbnail(workoutName, thumbnailData, riderId: riderId);
      return;
    }

    final prefs = await RiderPreferences.open(riderId: riderId);
    final workouts = await getSavedWorkouts(riderId: prefs.riderId);

    workouts.removeWhere((workout) => workout['name'] == workoutName);
    workouts.add({
      'name': workoutName,
      'content': workoutContent,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    });

    await prefs.setString(_savedWorkoutsKey, jsonEncode(workouts));
    await prefs.setString('$_workoutThumbnailPrefix$workoutName', thumbnailData);
  }

  // Get list of saved workouts
  static Future<List<Map<String, dynamic>>> getSavedWorkouts({String? riderId}) async {
    final prefs = await RiderPreferences.open(riderId: riderId);
    final workoutsJson = prefs.getString(_savedWorkoutsKey);
    
    List<Map<String, dynamic>> workouts = [];
    if (workoutsJson != null) {
      final List<dynamic> decoded = jsonDecode(workoutsJson);
      workouts = decoded.cast<Map<String, dynamic>>();
    }

    // Check if default workout exists in the list
    bool hasDefaultWorkout = workouts.any((workout) => workout['name'] == defaultWorkoutName);

    if (!hasDefaultWorkout) {
      // Load default workout content from assets
      final defaultWorkoutContent = await rootBundle.loadString('assets/Anthonys_Mix.zwo');
      
      // Generate a basic thumbnail string (a placeholder until the actual thumbnail is generated)
      final placeholderThumbnail = base64Encode(utf8.encode('placeholder'));
      
      // Add default workout to the beginning of the list
      workouts.insert(0, {
        'name': defaultWorkoutName,
        'content': defaultWorkoutContent,
        'timestamp': 0, // Use 0 to ensure it stays at the top
      });

      // Save the updated list back to preferences
      await prefs.setString(_savedWorkoutsKey, jsonEncode(workouts));
      
      // Save the placeholder thumbnail
      await prefs.setString('$_workoutThumbnailPrefix$defaultWorkoutName', placeholderThumbnail);
    }
    
    return workouts;
  }

  // Get thumbnail for a workout
  static Future<String?> getWorkoutThumbnail(String workoutName) async {
    final prefs = await RiderPreferences.open();
    return prefs.getString('$_workoutThumbnailPrefix$workoutName');
  }

  static Future<String?> getOrGenerateWorkoutThumbnail({
    String? riderId,
    required String workoutName,
    required String workoutContent,
  }) async {
    final prefs = await RiderPreferences.open(riderId: riderId);
    final cached = prefs.getString('$_workoutThumbnailPrefix$workoutName');
    if (cached != null && cached != _placeholderThumbnail) {
      return cached;
    }

    final bytes = await renderWorkoutThumbnail(workoutContent);
    if (bytes == null) return null;
    final base64Data = base64Encode(bytes);
    await prefs.setString('$_workoutThumbnailPrefix$workoutName', base64Data);
    return base64Data;
  }

  /// Render independently of the saved library's name-based thumbnail cache.
  static Future<Uint8List?> renderWorkoutThumbnail(String workoutContent) async {
    try {
      final parsedWorkout = WorkoutParser.parseZwoFile(workoutContent);
      if (parsedWorkout.segments.isEmpty) return null;

      const size = ui.Size(100, 60);
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);

      final painter = WorkoutPainter.preview(parsedWorkout.segments);

      painter.paint(canvas, size);
      final picture = recorder.endRecording();
      final image = await picture.toImage(size.width.toInt(), size.height.toInt());
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      picture.dispose();
      if (byteData == null) return null;

      return Uint8List.sublistView(byteData);
    } catch (_) {
      return null;
    }
  }

  static String? buildWorkoutSummary(String workoutContent) =>
      WorkoutPlanMetrics.fromZwo(workoutContent).summary;

  // Delete a workout from the library
  static Future<void> deleteWorkout(String workoutName) async {
    // Prevent deletion of default workout
    if (workoutName == defaultWorkoutName) return;

    final prefs = await RiderPreferences.open();
    
    // Get existing workouts
    final workouts = await getSavedWorkouts(riderId: prefs.riderId);
    
    // Remove workout with matching name
    workouts.removeWhere((workout) => workout['name'] == workoutName);
    
    // Save updated workout list
    await prefs.setString(_savedWorkoutsKey, jsonEncode(workouts));
    
    // Remove thumbnail
    await prefs.remove('$_workoutThumbnailPrefix$workoutName');
  }

  // Update thumbnail for a workout
  static Future<void> updateWorkoutThumbnail(String workoutName, String thumbnailData, {String? riderId}) async {
    final prefs = await RiderPreferences.open(riderId: riderId);
    await prefs.setString('$_workoutThumbnailPrefix$workoutName', thumbnailData);
  }
}
