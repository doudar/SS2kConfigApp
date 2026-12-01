import 'package:flutter/material.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math show sqrt, max;
import 'dart:io';
import 'package:clock/clock.dart';
import '../../services/rider_profiles.dart';
import '../device_data.dart';
import '../device_transport_state.dart';
import 'workout_parser.dart';
import 'coach_execution_result.dart';
import 'workout_storage.dart';
import 'sounds.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

class TrackPoint {
  final DateTime timestamp;
  final double lat;
  final double lon;
  final double elevation;
  final int heartRate;
  final int cadence;
  final int power;
  final double speed; // Speed in m/s
  final int? workoutSecond;
  final int? measuredWatts;

  TrackPoint({
    required this.timestamp,
    required this.lat,
    required this.lon,
    required this.elevation,
    required this.heartRate,
    required this.cadence,
    required this.power,
    required this.speed,
    this.workoutSecond,
    this.measuredWatts,
  });

  Map<String, dynamic> toJson() {
    return {
      'timestamp': timestamp.toIso8601String(),
      'lat': lat,
      'lon': lon,
      'elevation': elevation,
      'heartRate': heartRate,
      'cadence': cadence,
      'power': power,
      'speed': speed,
      if (workoutSecond != null) 'workoutSecond': workoutSecond,
      if (measuredWatts != null) 'measuredWatts': measuredWatts,
    };
  }

  factory TrackPoint.fromJson(Map<String, dynamic> json) {
    return TrackPoint(
      timestamp: DateTime.parse(json['timestamp'] as String),
      lat: (json['lat'] as num).toDouble(),
      lon: (json['lon'] as num).toDouble(),
      elevation: (json['elevation'] as num).toDouble(),
      heartRate: (json['heartRate'] as num).toInt(),
      cadence: (json['cadence'] as num).toInt(),
      power: (json['power'] as num).toInt(),
      speed: (json['speed'] as num).toDouble(),
      workoutSecond: json['workoutSecond'] as int?,
      measuredWatts: json['measuredWatts'] as int?,
    );
  }
}

class WorkoutController extends ChangeNotifier {
  // Static map to store device-specific controllers
  static final Map<String, WorkoutController> _instances = {};
  bool _isDisposed = false;
  String? _riderId;
  String? get riderId => _riderId;
  int _riderRevision = 0;
  late Future<void> _ready;
  late final ConnectedEpochWatcher _connectedEpochWatcher;
  static const _targetUpdateInterval = Duration(seconds: 2);
  DateTime? _lastTargetUpdate;
  WorkoutSegment? _lastTargetSegment;

  List<WorkoutSegment> segments = [];
  String? workoutName;
  double maxPower = 0;
  double totalDuration = 0;
  double ftpValue = 200; // Default FTP value
  bool isPlaying = false;
  double progressPosition = 0;
  Timer? progressTimer;
  Map<int, double> actualPowerPoints = {}; // Map time index to power value
  Map<int, int> actualHrPoints = {}; // Map time index to HR value
  Map<int, int> actualCadencePoints = {}; // Map time index to Cadence value
  final List<double> _powerPointsList = [];
  final List<double> _hrPointsList = [];
  final List<double> _cadencePointsList = [];
  double _workoutProgressTime =
      0; // Track workout's progress position (authoritative source for duration/elapsed time)
  double _skippedTime =
      0; // Time skipped by user actions; excluded from elapsed
  int currentSegmentTimeRemaining = 0;
  final DeviceData deviceData;
  final BluetoothDevice device;
  bool _isCountingDown = false;
  String? _currentWorkoutContent;
  int? _manualSelectionDay;
  String? _coachPrescription;
  int? _prescriptionDay;
  double? _executionFtp;
  final _skippedRanges = <({int start, int end})>[];
  bool get hasManualWorkoutSelection =>
      _manualSelectionDay == _localDay(clock.now());
  static int _localDay(DateTime date) =>
      date.year * 10000 + date.month * 100 + date.day;
  static const _freeRideContent =
      '<workout_file><name>Free Ride</name><workout><FreeRide Duration="0"/></workout></workout_file>';
  double _totalDistance = 0; // Track total distance in meters
  double _lastAltitude = 100.0; // Starting altitude in meters
  double _totalAscent = 0; // Track total ascent in meters
  bool _isFreeRide = false; // True when workout is entirely free ride segments
  bool _isUnlimitedFreeRide =
      false; // True when free ride has no predefined end time

  // Store track points during workout
  final List<TrackPoint> trackPoints = [];
  DateTime? _workoutStartTime; // Base timestamp for calculating absolute times
  double _lastTrackPointTime =
      0; // Last track point time in workout progress seconds
  int _lastRecordedSecond = -1; // Track last whole-second data point recorded
  String? _inProgressFilePath;
  Future<void>? _pendingFlush;
  // Journal I/O belongs to the controller's lifecycle, even when a caller
  // temporarily supplies another clock/zone to advance the workout timer.
  final _storageZone = Zone.current;
  DateTime? _lastWorkoutStateSave;
  static const int _flushIntervalTrackPoints =
      60; // track points recorded ~once/sec in startProgress before flushing
  static const Duration _workoutStateSaveInterval = Duration(seconds: 30);

  // Factory constructor to get device-specific instance
  factory WorkoutController(DeviceData deviceData, BluetoothDevice device) {
    final deviceId = device.remoteId.str;
    if (!_instances.containsKey(deviceId)) {
      _instances[deviceId] = WorkoutController._internal(deviceData, device);
    }
    return _instances[deviceId]!;
  }

  WorkoutController._internal(this.deviceData, this.device) {
    _connectedEpochWatcher = ConnectedEpochWatcher(
      transportState: deviceData.transportState,
      onNewConnectedEpoch: (_) {
        if (isPlaying) _updateTargetPower(force: true);
      },
    )..attach();
    _ready = _initializeController();
  }

  // Override dispose to only mark as disposed
  @override
  void dispose() {
    _isDisposed = true;
    _connectedEpochWatcher.dispose();
    super.dispose();
  }

  // Method to cleanup when completely done with a device
  void cleanup() {
    progressTimer?.cancel();
    _isDisposed = true;
    _connectedEpochWatcher.dispose();
    final deviceId = device.remoteId.str;
    _instances.remove(deviceId);
    super.dispose();
  }

  // Getter for speed calculation
  double get speedMph {
    if (!isPlaying) return 0.0;
    final currentPower = deviceData.ftmsData.watts.toDouble();
    return currentPower > 0 ? 1.5 * math.sqrt(currentPower) : 0.0;
  }

  /// Loads only the active rider’s saved selection and FTP. The lobby calls this
  /// after a switch and when reusing a controller for another device.
  Future<void> switchRider() async {
    await _ready;
    final id = await RiderProfiles.activeId();
    if (id == _riderId) return;
    if (_workoutStartTime != null) await stopWorkout();
    _ready = _initializeController(riderId: id, clearPrevious: true);
    await _ready;
  }

  Future<void> _initializeController({
    String? riderId,
    bool clearPrevious = false,
  }) async {
    final revision = ++_riderRevision;
    final id = riderId ?? await RiderProfiles.activeId();
    if (revision != _riderRevision || _isDisposed) return;
    _riderId = id;
    if (clearPrevious) {
      progressTimer?.cancel();
      _resetProgress();
      segments = [];
      workoutName = null;
      totalDuration = 0;
      maxPower = 0;
      ftpValue = 200;
      _currentWorkoutContent = null;
      _manualSelectionDay = null;
      _coachPrescription = null;
      _prescriptionDay = null;
      _inProgressFilePath = null;
      _lastWorkoutStateSave = null;
      _lastTargetUpdate = null;
      _lastTargetSegment = null;
      _lastRecordedSecond = -1;
      currentSegmentTimeRemaining = 0;
      trackPoints.clear();
      _isFreeRide = false;
      _isUnlimitedFreeRide = false;
      _isCountingDown = false;
    }
    final ftp = await WorkoutStorage.loadFTP(riderId: id);
    final savedState = await WorkoutStorage.loadWorkoutState(riderId: id);
    var journal = await WorkoutStorage.loadInProgressFilePath(riderId: id);
    if (journal != null && !await File(journal).exists()) {
      journal = null;
      await WorkoutStorage.saveInProgressFilePath(null, riderId: id);
    }
    if (revision != _riderRevision || _isDisposed) return;
    ftpValue = ftp;
    _inProgressFilePath = journal;
    final workoutContent = savedState['workoutContent'] as String?;
    _restoreCoachingState(savedState);

    if (workoutContent != null) {
      _restoreSelectionDay(savedState, workoutContent);
      final resumable =
          journal != null ||
          savedState['wasPlaying'] == true ||
          (savedState['progressPosition'] as num? ?? 0) > 0 ||
          (savedState['workoutProgressTime'] as num? ?? 0) > 0;
      // Fetch today's plan before exposing an old, unstarted automatic ride.
      if (!resumable && !hasManualWorkoutSelection) {
        if (clearPrevious) notifyListeners();
        return;
      }
      // Load the saved workout
      loadWorkout(workoutContent, isResume: true);

      // Restore progress
      final savedProgress = savedState['progressPosition'];
      if (savedProgress is num) {
        progressPosition = savedProgress.toDouble();
      }
      final savedWorkoutProgress = savedState['workoutProgressTime'];
      if (savedWorkoutProgress is num) {
        _workoutProgressTime = savedWorkoutProgress.toDouble();
        _lastTrackPointTime = _workoutProgressTime.floorToDouble();
      }
      final savedSkippedTime = savedState['skippedTime'];
      if (savedSkippedTime is num) {
        _skippedTime = savedSkippedTime.toDouble();
      }

      // Ensure unlimited free rides cover restored progress
      _ensureFreeRideDuration();
      if (_isUnlimitedFreeRide && totalDuration > 0) {
        progressPosition = _workoutProgressTime / totalDuration;
      }

      // Do not auto-resume on app launch; wait for explicit user action.
      isPlaying = false;
    }
    if (clearPrevious) notifyListeners();
  }

  Future<bool> restoreSavedWorkoutState({bool autoPlay = false}) async {
    final savedState = await WorkoutStorage.loadWorkoutState(riderId: _riderId);
    final workoutContent = savedState['workoutContent'] as String?;
    if (workoutContent == null) {
      return false;
    }

    _inProgressFilePath = await WorkoutStorage.loadInProgressFilePath(
      riderId: _riderId,
    );
    if (_inProgressFilePath != null) {
      final inProgressFile = File(_inProgressFilePath!);
      if (!await inProgressFile.exists()) {
        _inProgressFilePath = null;
        await WorkoutStorage.saveInProgressFilePath(null, riderId: _riderId);
      }
    }

    isPlaying = false;
    _restoreCoachingState(savedState);
    _restoreSelectionDay(savedState, workoutContent);
    loadWorkout(workoutContent, isResume: true);

    final savedProgress = savedState['progressPosition'];
    if (savedProgress is num) {
      progressPosition = savedProgress.toDouble();
    }
    final savedWorkoutProgress = savedState['workoutProgressTime'];
    if (savedWorkoutProgress is num) {
      _workoutProgressTime = savedWorkoutProgress.toDouble();
      _lastTrackPointTime = _workoutProgressTime.floorToDouble();
    }
    final savedSkippedTime = savedState['skippedTime'];
    if (savedSkippedTime is num) {
      _skippedTime = savedSkippedTime.toDouble();
    }

    // Ensure unlimited free rides cover restored progress
    _ensureFreeRideDuration();
    if (_isUnlimitedFreeRide && totalDuration > 0) {
      progressPosition = _workoutProgressTime / totalDuration;
    }

    if (autoPlay) {
      _freezeCoachPrescription();
      isPlaying = true;
      await _prepareInProgressFile();
      _updateTargetPower(force: true, resetSimulationFirst: true);
      startProgress();
    }

    _saveWorkoutState();
    if (!_isDisposed) {
      notifyListeners();
    }

    return true;
  }

  WorkoutSegment? get currentSegment {
    if (segments.isEmpty) return null;
    int totalTime = 0;
    for (var segment in segments) {
      totalTime += segment.duration;
      if (totalTime > _workoutProgressTime) {
        return segment;
      }
    }
    return segments.last;
  }

  int get currentSegmentElapsedSeconds {
    if (segments.isEmpty) return 0;
    int totalTime = 0;
    for (var segment in segments) {
      if (totalTime + segment.duration > _workoutProgressTime) {
        return _workoutProgressTime.floor() - totalTime;
      }
      totalTime += segment.duration;
    }
    return 0;
  }

  // Helper method to reset simulation parameters
  void _resetSimulationParameters() => deviceData.resetWorkoutSimulation();
  void _releaseWorkoutControl() => deviceData.endWorkoutControl();

  Future<void> _prepareInProgressFile() async {
    if (progressPosition == 0 && _inProgressFilePath != null) {
      await clearInProgressFile();
    }
    await _ensureInProgressFile();
  }

  Future<File> _ensureInProgressFile() async {
    if (_inProgressFilePath != null) {
      final file = File(_inProgressFilePath!);
      if (await file.exists()) {
        return file;
      }
    }

    final Directory appDir = await RiderProfiles.documents(riderId: _riderId);
    final Directory workoutsDir = Directory(
      '${appDir.path}${Platform.pathSeparator}workouts',
    );
    if (!await workoutsDir.exists()) {
      await workoutsDir.create(recursive: true);
    }

    final timestamp = clock.now().toIso8601String().replaceAll(':', '-');
    final filePath =
        '${workoutsDir.path}${Platform.pathSeparator}workout_in_progress_$timestamp.jsonl';
    final inProgressFile = File(filePath);
    final metadata = {
      'type': 'metadata',
      'workoutName': workoutName ?? 'Unnamed Workout',
      'startTime': (_workoutStartTime ?? clock.now()).toIso8601String(),
    };

    await inProgressFile.writeAsString(
      '${jsonEncode(metadata)}\n',
      mode: FileMode.write,
    );
    _inProgressFilePath = filePath;
    await WorkoutStorage.saveInProgressFilePath(filePath, riderId: _riderId);
    return inProgressFile;
  }

  Future<void> _appendTrackPointsToInProgressFile(
    List<TrackPoint> points,
  ) async {
    if (points.isEmpty) return;
    final file = await _ensureInProgressFile();
    final sink = file.openWrite(mode: FileMode.append);
    for (final point in points) {
      final payload = point.toJson()..['type'] = 'trackPoint';
      sink.writeln(jsonEncode(payload));
    }
    await sink.flush();
    await sink.close();
  }

  List<TrackPoint> _snapshotTrackPoints() {
    // TrackPoint is immutable, so a shallow copy is sufficient.
    return List<TrackPoint>.from(trackPoints);
  }

  void _removeFirstTrackPoints(int count) {
    if (trackPoints.length >= count) {
      trackPoints.removeRange(0, count);
    } else {
      trackPoints.clear();
    }
  }

  void _scheduleInProgressFlush({bool force = false}) {
    if (_pendingFlush != null || trackPoints.isEmpty) return;
    if (!force && trackPoints.length < _flushIntervalTrackPoints) return;
    final points = _snapshotTrackPoints();
    _pendingFlush = _storageZone.run(
      () => _appendTrackPointsToInProgressFile(points)
          .then((_) => _removeFirstTrackPoints(points.length))
          .catchError((Object error) {
            // Keep this batch in memory for the next checkpoint or export.
            debugPrint('Error saving in-progress workout: $error');
          })
          .whenComplete(() => _pendingFlush = null),
    );
  }

  Future<void> _flushInProgressTrackPoints({bool force = false}) async {
    await _pendingFlush;
    _scheduleInProgressFlush(force: force);
    await _pendingFlush;
  }

  Future<List<TrackPoint>> _readInProgressTrackPoints() async {
    if (_inProgressFilePath == null) return [];
    final file = File(_inProgressFilePath!);
    if (!await file.exists()) return [];

    final lines = await file.readAsLines();
    final points = <TrackPoint>[];
    for (final line in lines) {
      if (line.trim().isEmpty) continue;
      final data = jsonDecode(line);
      if (data is Map<String, dynamic> && data['type'] == 'trackPoint') {
        points.add(TrackPoint.fromJson(data));
      }
    }
    return points;
  }

  Future<List<TrackPoint>> getExportTrackPoints() async {
    await _pendingFlush;
    final storedPoints = await _readInProgressTrackPoints();
    if (storedPoints.isEmpty) {
      return List<TrackPoint>.from(trackPoints);
    }
    if (trackPoints.isEmpty) {
      return storedPoints;
    }
    // Both lists are appended in time order; merge to preserve sorted timestamps.
    final merged = <TrackPoint>[];
    int storedIndex = 0;
    int memoryIndex = 0;
    while (storedIndex < storedPoints.length &&
        memoryIndex < trackPoints.length) {
      final storedPoint = storedPoints[storedIndex];
      final memoryPoint = trackPoints[memoryIndex];
      if (storedPoint.timestamp.isBefore(memoryPoint.timestamp)) {
        merged.add(storedPoint);
        storedIndex++;
      } else {
        merged.add(memoryPoint);
        memoryIndex++;
      }
    }
    if (storedIndex < storedPoints.length) {
      merged.addAll(storedPoints.sublist(storedIndex));
    }
    if (memoryIndex < trackPoints.length) {
      merged.addAll(trackPoints.sublist(memoryIndex));
    }
    return merged;
  }

  Future<void> clearInProgressFile() async {
    await _pendingFlush;
    final existingPath = _inProgressFilePath;
    _inProgressFilePath = null;
    await WorkoutStorage.saveInProgressFilePath(null, riderId: _riderId);
    if (existingPath == null) return;

    final file = File(existingPath);
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<void> togglePlayPause() async {
    if (isPlaying) {
      isPlaying = false;
      progressTimer?.cancel();
      _resetSimulationParameters();
      if (!_isDisposed) notifyListeners();
      if (_executionFtp != null) await _flushInProgressTrackPoints(force: true);
    } else {
      // The finish screen rewinds its progress bar. Pressing Play again starts
      // a new recording with its own dates and prescriptions.
      if (progressPosition == 0 && _workoutProgressTime > 0) {
        _resetProgress();
        await clearInProgressFile();
      }
      _freezeCoachPrescription();
      // Only reset these values if we're at the start of the workout
      if (progressPosition == 0) {
        _totalDistance = 0;
        _lastAltitude = 100.0;
        _totalAscent = 0;
        actualPowerPoints = {};
        trackPoints.clear();
        _workoutProgressTime = 0;
        _lastTrackPointTime = 0;
      }
      // Replaying a completed workout can start at zero without reloading it.
      _workoutStartTime ??= clock.now().subtract(
        Duration(
          milliseconds: (1000 * (_workoutProgressTime - _skippedTime)).round(),
        ),
      );
      await _prepareInProgressFile();
      isPlaying = true;
      _updateTargetPower(force: true, resetSimulationFirst: true);
      startProgress();
      if (!_isDisposed) notifyListeners();
    }
    await _saveWorkoutState(force: true);
  }

  Future<void> stopWorkout() async {
    isPlaying = false;
    progressTimer?.cancel();
    _releaseWorkoutControl();
    await _flushInProgressTrackPoints(force: true);
    await _saveWorkoutState(force: true);
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  void skipToNextSegment() {
    if (segments.isEmpty || !isPlaying) return;

    double segmentStartTime = 0;

    for (int i = 0; i < segments.length; i++) {
      if (_workoutProgressTime >= segmentStartTime &&
          _workoutProgressTime < segmentStartTime + segments[i].duration) {
        if (_executionFtp != null) {
          _skippedRanges.add((
            start: _workoutProgressTime.floor(),
            end: (segmentStartTime + segments[i].duration).round(),
          ));
        }
        // If this is the last segment, stop the workout
        if (i == segments.length - 1) {
          // Completing the route by skipping must not count its remaining
          // duration as ridden time, including Arcade enemy difficulty.
          _skippedTime += (totalDuration - _workoutProgressTime).clamp(
            0,
            double.infinity,
          );
          progressPosition = 1.0;
          _workoutProgressTime = totalDuration;
          isPlaying = false;
          progressTimer?.cancel();
          _releaseWorkoutControl();
          // Play workout end sound.
          workoutSoundGenerator.workoutEndSound();
          _saveWorkoutState(force: true);
          if (!_isDisposed) {
            notifyListeners();
          }
          return;
        }

        // Calculate the start time of the next segment
        double nextSegmentStart = segmentStartTime + segments[i].duration;

        // Update power history for skipped time
        final currentTime = _workoutProgressTime.round();
        final skippedTime = (nextSegmentStart - _workoutProgressTime).round();

        actualPowerPoints[currentTime + 1] = 0;
        actualPowerPoints[currentTime + skippedTime - 1] = 0;

        // Accumulate skipped time so elapsed excludes it
        final double skippedDelta = (nextSegmentStart - _workoutProgressTime)
            .clamp(0, double.infinity);
        _skippedTime += skippedDelta;

        // Set workout progress to the start of next segment
        _workoutProgressTime = nextSegmentStart;

        // Advance tracking variables to prevent backfilling of skipped time
        _lastTrackPointTime = _workoutProgressTime;
        _lastRecordedSecond = _workoutProgressTime.floor();

        progressPosition = _workoutProgressTime / totalDuration;
        _updateTargetPower();

        _saveWorkoutState(force: true);
        if (!_isDisposed) {
          notifyListeners();
        }
        return;
      }
      segmentStartTime += segments[i].duration;
    }
  }

  void _restoreSelectionDay(Map<String, dynamic> state, String content) {
    _manualSelectionDay = state['manualSelectionDay'] as int?;
    // Before selection ownership was saved, Anthony's Mix was loaded by
    // default. Other saved choices were explicitly loaded by the rider.
    if (!state.containsKey('manualSelectionDay') &&
        state['timestamp'] is int &&
        WorkoutParser.parseZwoFile(content).name !=
            WorkoutStorage.defaultWorkoutName) {
      _manualSelectionDay = _localDay(
        DateTime.fromMillisecondsSinceEpoch(state['timestamp'] as int),
      );
    }
  }

  /// Keep today's prescription even when the rider has picked another workout.
  void setCoachPrescription(String? content) {
    if (_riderId == null ||
        _isDisposed ||
        isPlaying ||
        _workoutStartTime != null ||
        _inProgressFilePath != null ||
        _workoutProgressTime > 0 ||
        _executionFtp != null)
      return;
    final day = _localDay(clock.now());
    if (_coachPrescription == content && _prescriptionDay == day) return;
    _coachPrescription = content;
    _prescriptionDay = day;
    if (_currentWorkoutContent != null) _saveWorkoutState(force: true);
  }

  void _freezeCoachPrescription() {
    if (_workoutStartTime == null &&
        _inProgressFilePath == null &&
        _workoutProgressTime == 0 &&
        _prescriptionDay == _localDay(clock.now()) &&
        _coachPrescription != null) {
      _executionFtp = ftpValue;
    }
  }

  void _restoreCoachingState(Map<String, dynamic> state) {
    final coaching = state['coaching'];
    _coachPrescription = coaching is Map
        ? coaching['content'] as String?
        : null;
    _prescriptionDay = coaching is Map ? coaching['day'] as int? : null;
    _executionFtp = coaching is Map
        ? (coaching['ftp'] as num?)?.toDouble()
        : null;
    _workoutStartTime = coaching is Map
        ? DateTime.tryParse(coaching['started'] as String? ?? '')
        : null;
    _skippedRanges.clear();
    if (coaching is Map && coaching['skips'] is List) {
      for (final pair in coaching['skips']) {
        if (pair case [int start, int end])
          _skippedRanges.add((start: start, end: end));
      }
    }
  }

  CoachExecutionResult? coachExecutionFor(List<TrackPoint> points) {
    final prescription = _coachPrescription;
    final selected = _currentWorkoutContent;
    final ftp = _executionFtp;
    if (prescription == null ||
        selected == null ||
        ftp == null ||
        points.isEmpty)
      return null;
    return CoachExecutionResult.evaluate(
      prescribedContent: prescription,
      selectedContent: selected,
      ftp: ftp,
      powerBySecond: {
        for (final point in points)
          if (point.workoutSecond != null && point.measuredWatts != null)
            point.workoutSecond!: point.measuredWatts!.toDouble(),
      },
      progressSeconds: _workoutProgressTime.floor(),
      skippedRanges: _skippedRanges,
    );
  }

  /// Applies the current calendar/coach pick while the rider is choosing a
  /// workout. A rest day leaves an open ride available without starting it.
  bool applySuggestedWorkout(String? content) {
    if (_isDisposed ||
        _riderId == null ||
        hasManualWorkoutSelection ||
        isPlaying ||
        _workoutStartTime != null ||
        _inProgressFilePath != null ||
        _isCountingDown ||
        progressPosition > 0 ||
        _workoutProgressTime > 0) {
      return false;
    }
    final target = content ?? _freeRideContent;
    if (_currentWorkoutContent == target) return false;
    loadWorkout(target, automatic: true);
    return true;
  }

  void loadWorkout(
    String xmlContent, {
    bool isResume = false,
    bool automatic = false,
  }) {
    try {
      final workoutData = WorkoutParser.parseZwoFile(xmlContent);

      // Detect free ride mode
      final bool allFreeRide =
          workoutData.segments.isNotEmpty &&
          workoutData.segments.every((s) => s.type == SegmentType.freeRide);
      final bool hasUnlimitedSegment = workoutData.segments.any(
        (s) => s.type == SegmentType.freeRide && s.duration == 0,
      );

      // For unlimited free rides, replace 0-duration segments with initial 1-hour duration
      List<WorkoutSegment> processedSegments;
      if (allFreeRide && hasUnlimitedSegment) {
        processedSegments = workoutData.segments.map((s) {
          if (s.duration == 0) {
            return WorkoutSegment(
              type: s.type,
              duration: 3600, // 1 hour initial duration
              powerLow: s.powerLow,
              powerHigh: s.powerHigh,
              isRamp: s.isRamp,
              repeat: s.repeat,
              onDuration: s.onDuration,
              offDuration: s.offDuration,
              onPower: s.onPower,
              offPower: s.offPower,
              cadence: s.cadence,
              cadenceLow: s.cadenceLow,
              cadenceHigh: s.cadenceHigh,
              textEvents: s.textEvents,
            );
          }
          return s;
        }).toList();
      } else {
        processedSegments = workoutData.segments;
      }

      double maxPowerTemp = 0;
      double totalDurationTemp = 0;

      for (var segment in processedSegments) {
        if (segment.isRamp) {
          maxPowerTemp = [
            maxPowerTemp,
            segment.powerLow,
            segment.powerHigh,
          ].reduce((curr, next) => curr > next ? curr : next);
        } else {
          maxPowerTemp = [
            maxPowerTemp,
            segment.powerLow,
          ].reduce((curr, next) => curr > next ? curr : next);
        }
        totalDurationTemp += segment.duration;
      }

      // For free rides, set max power to 3x FTP for a reasonable chart scale
      if (allFreeRide) {
        maxPowerTemp = 3.0;
      }

      maxPowerTemp *= 1.1;

      _isFreeRide = allFreeRide;
      _isUnlimitedFreeRide = allFreeRide && hasUnlimitedSegment;

      segments = processedSegments;
      workoutName = workoutData.name;
      maxPower = maxPowerTemp;
      totalDuration = totalDurationTemp;

      // Only reset these values if it's not a resume
      if (!isResume) {
        _manualSelectionDay = automatic ? null : _localDay(clock.now());
        _resetProgress();
      }

      _currentWorkoutContent = xmlContent;
      _releaseWorkoutControl();

      if (!isResume) _saveWorkoutState(force: true);
      if (!_isDisposed) {
        notifyListeners();
      }
    } catch (e) {
      rethrow;
    }
  }

  void _resetProgress() {
    _workoutStartTime = null;
    _executionFtp = null;
    _skippedRanges.clear();
    _isCountingDown = false;
    progressPosition = 0;
    actualPowerPoints = {};
    actualHrPoints = {};
    actualCadencePoints = {};
    _powerPointsList.clear();
    _hrPointsList.clear();
    _cadencePointsList.clear();
    _totalDistance = 0;
    _lastAltitude = 100.0;
    _totalAscent = 0;
    _workoutProgressTime = 0;
    _skippedTime = 0;
    _lastTrackPointTime = 0;
    isPlaying = false; // Ensure workout starts in stopped state for fresh loads
  }

  void resetWorkout() {
    if (_currentWorkoutContent != null) {
      loadWorkout(
        _currentWorkoutContent!,
        automatic: !hasManualWorkoutSelection,
      );
    }
  }

  void _updateTargetPower({
    bool force = false,
    bool resetSimulationFirst = false,
  }) {
    if (segments.isEmpty) return;

    final currentTime = _workoutProgressTime;
    double elapsedTime = 0;

    for (var segment in segments) {
      if (currentTime >= elapsedTime &&
          currentTime < elapsedTime + segment.duration) {
        double segmentProgress = (currentTime - elapsedTime) / segment.duration;
        double targetPower;

        if (segment.isRamp) {
          if (segment.type == SegmentType.cooldown) {
            // For cooldowns, start at powerHigh and decrease to powerLow
            targetPower =
                segment.powerHigh -
                (segment.powerHigh - segment.powerLow) * segmentProgress;
          } else {
            // For all other ramps, start at powerLow and increase to powerHigh
            targetPower =
                segment.powerLow +
                (segment.powerHigh - segment.powerLow) * segmentProgress;
          }
        } else {
          targetPower = segment.powerLow;
        }

        final now = clock.now();
        if (force ||
            !identical(segment, _lastTargetSegment) ||
            _lastTargetUpdate == null ||
            now.difference(_lastTargetUpdate!) >= _targetUpdateInterval) {
          deviceData.setWorkoutTargetPower(
            (targetPower * ftpValue).round(),
            force: force,
            resetSimulationFirst: resetSimulationFirst,
          );
          _lastTargetUpdate = now;
          _lastTargetSegment = segment;
        }
        currentSegmentTimeRemaining =
            ((elapsedTime + segment.duration) - currentTime).ceil();

        _handleSegmentCountdown(currentSegmentTimeRemaining);
        break;
      }
      elapsedTime += segment.duration;
    }
  }

  void startProgress() {
    progressTimer?.cancel();
    var lastTickTime = clock.now();

    // Initialize workout start time if not set
    if (_workoutStartTime == null) {
      // For resumed workouts, calculate the effective start time by subtracting progress
      _workoutStartTime = clock.now().subtract(
        Duration(
          milliseconds: ((_workoutProgressTime - _skippedTime) * 1000).round(),
        ),
      );
    }

    // Only reset track points if we're at the start of the workout
    if (progressPosition == 0) {
      _lastTrackPointTime = 0;
      trackPoints.clear();
    }
    // When starting/resuming, set to one second before current progress so the first timer tick records the current second and avoids a gap
    _lastRecordedSecond = _workoutProgressTime.floor() - 1;

    progressTimer = Timer.periodic(const Duration(milliseconds: 100), (timer) {
      if (_isDisposed || !isPlaying) {
        timer.cancel();
        return;
      }

      // Calculate actual time elapsed since last tick to prevent drift
      final now = clock.now();
      final elapsedMicros = now.difference(lastTickTime).inMicroseconds;
      lastTickTime = now;
      const micros = Duration.microsecondsPerSecond;
      final delta = elapsedMicros / micros;

      // Update workout progress time based on actual elapsed time
      // Keep exact timer boundaries when accumulating fractional seconds.
      _workoutProgressTime =
          ((_workoutProgressTime * micros).round() + elapsedMicros) / micros;
      progressPosition = _workoutProgressTime / totalDuration;

      if (progressPosition < 1.0) _updateTargetPower();

      // Store power value at current time index
      final currentPower = deviceData.ftmsData.watts.toDouble();
      final currentHeartRate = deviceData.ftmsData.heartRate;
      final currentCadence = deviceData.ftmsData.cadence;

      final int currentSecond = _workoutProgressTime.floor();
      final int startSecond = math.max(0, _lastRecordedSecond + 1);
      for (int second = startSecond; second <= currentSecond; second++) {
        actualPowerPoints[second] = currentPower;
        actualHrPoints[second] = currentHeartRate;
        actualCadencePoints[second] = currentCadence;
        _appendPointLists(
          second,
          currentPower,
          currentHeartRate,
          currentCadence,
        );
      }
      _lastRecordedSecond = currentSecond;

      // Calculate speed (m/s) from power
      double speedMps = speedMph * 0.44704; // Convert mph to m/s

      // Update total distance (in meters) using actual time delta
      _totalDistance += speedMps * delta;

      // Simulate altitude changes based on power output
      double newAltitude = 100.0 + (currentPower / 400.0) * .1;
      if (newAltitude > _lastAltitude) {
        _totalAscent += newAltitude - _lastAltitude;
      }
      _lastAltitude = newAltitude;

      // Store track point every second based on workout progress time
      while (_workoutProgressTime - _lastTrackPointTime >= 1.0) {
        final double nextPointTime = _lastTrackPointTime + 1.0;
        final sample = deviceData.lastMeasuredPower;
        // A delayed timer can emit several points in one tick. Only attribute
        // fresh sensor data to the second actually being observed.
        final measured =
            _executionFtp != null &&
            sample != null &&
            now.difference(sample.time).inSeconds.abs() < 3 &&
            _workoutProgressTime - nextPointTime < 1;
        final timestamp = (_workoutStartTime ?? now).add(
          Duration(
            milliseconds: ((nextPointTime - _skippedTime) * 1000).round(),
          ),
        );

        trackPoints.add(
          TrackPoint(
            timestamp: timestamp,
            // Legacy checkpoint coordinates. The exporter applies the ride map.
            lat: 44.8113,
            lon: -91.4985,
            elevation: _lastAltitude,
            heartRate: currentHeartRate,
            cadence: currentCadence,
            power: currentPower.round(),
            speed: speedMps,
            workoutSecond: _executionFtp == null
                ? null
                : nextPointTime.floor() - 1,
            measuredWatts: measured ? sample.watts : null,
          ),
        );
        _lastTrackPointTime = nextPointTime;
      }

      _scheduleInProgressFlush();

      // For unlimited free rides, extend duration when approaching the end
      if (_isUnlimitedFreeRide && _workoutProgressTime > totalDuration - 300) {
        _extendFreeRideDuration();
      }

      if (progressPosition >= 1.0) {
        //progressPosition = 0; we will reset the progress position in the workout_screen.dart so that the save file dialog triggers correctly.
        isPlaying = false;
        timer.cancel();
        _releaseWorkoutControl();
        // Play workout end sound.
        if (!_isDisposed) {
          workoutSoundGenerator.workoutEndSound();
        }
        _scheduleInProgressFlush(force: true);
        _saveWorkoutState(force: true);
        if (!_isDisposed) {
          notifyListeners();
        }
        return;
      }

      _saveWorkoutState();
      if (!_isDisposed) {
        notifyListeners();
      }
    });
  }

  void _appendPointLists(int second, double power, int heartRate, int cadence) {
    final int targetLength = second + 1;
    if (_powerPointsList.length < targetLength) {
      final double lastPower = _powerPointsList.isNotEmpty
          ? _powerPointsList.last
          : power;
      final double lastHr = _hrPointsList.isNotEmpty
          ? _hrPointsList.last
          : heartRate.toDouble();
      final double lastCadence = _cadencePointsList.isNotEmpty
          ? _cadencePointsList.last
          : cadence.toDouble();
      while (_powerPointsList.length < targetLength) {
        _powerPointsList.add(lastPower);
        _hrPointsList.add(lastHr);
        _cadencePointsList.add(lastCadence);
      }
    }

    _powerPointsList[second] = power;
    _hrPointsList[second] = heartRate.toDouble();
    _cadencePointsList[second] = cadence.toDouble();
  }

  void _handleSegmentCountdown(int timeRemaining) {
    if (!isPlaying) return; // Don't play sounds if workout isn't active

    if (timeRemaining <= 3 && timeRemaining > 0 && !_isCountingDown) {
      _isCountingDown = true;
      workoutSoundGenerator.intervalCountdownSound();
    } else if (timeRemaining > 3) {
      _isCountingDown = false;
    }
  }

  Future<void> _saveWorkoutState({bool force = false}) async {
    final now = clock.now();
    if (!force && _lastWorkoutStateSave != null) {
      final elapsed = now.difference(_lastWorkoutStateSave!);
      if (elapsed < _workoutStateSaveInterval) {
        return;
      }
    }

    _lastWorkoutStateSave = now;
    await WorkoutStorage.saveWorkoutState(
      riderId: _riderId,
      manualSelectionDay: _manualSelectionDay,
      coaching: {
        if (_coachPrescription != null) 'content': _coachPrescription,
        if (_prescriptionDay != null) 'day': _prescriptionDay,
        if (_executionFtp != null) 'ftp': _executionFtp,
        if (_workoutStartTime != null)
          'started': _workoutStartTime!.toIso8601String(),
        if (_skippedRanges.isNotEmpty)
          'skips': [
            for (final range in _skippedRanges) [range.start, range.end],
          ],
      },
      workoutContent: _currentWorkoutContent,
      progressPosition: progressPosition,
      workoutProgressTime: _workoutProgressTime,
      skippedTime: _skippedTime,
      isPlaying: isPlaying,
    );
  }

  // Get power points as a list up to current time
  List<double> getPowerPointsUpToNow() {
    return _powerPointsList;
  }

  // Get HR points as a list up to current time
  List<double> getHrPointsUpToNow() {
    return _hrPointsList;
  }

  // Get Cadence points as a list up to current time
  List<double> getCadencePointsUpToNow() {
    return _cadencePointsList;
  }

  /// Extends the last free ride segment by 1 hour.
  void _extendFreeRideDuration() {
    const extensionSeconds = 3600; // Add 1 hour
    for (int i = segments.length - 1; i >= 0; i--) {
      if (segments[i].type == SegmentType.freeRide) {
        final s = segments[i];
        segments[i] = WorkoutSegment(
          type: s.type,
          duration: s.duration + extensionSeconds,
          powerLow: s.powerLow,
          powerHigh: s.powerHigh,
          isRamp: s.isRamp,
          repeat: s.repeat,
          onDuration: s.onDuration,
          offDuration: s.offDuration,
          onPower: s.onPower,
          offPower: s.offPower,
          cadence: s.cadence,
          cadenceLow: s.cadenceLow,
          cadenceHigh: s.cadenceHigh,
          textEvents: s.textEvents,
        );
        totalDuration += extensionSeconds;
        break;
      }
    }
  }

  /// Ensures the free ride duration covers the current progress time.
  void _ensureFreeRideDuration() {
    if (!_isUnlimitedFreeRide) return;
    while (_workoutProgressTime > totalDuration - 300) {
      _extendFreeRideDuration();
    }
  }

  Future<void> updateFTP(double? newValue) async {
    if (newValue != null) {
      ftpValue = newValue;
      await WorkoutStorage.saveFTP(ftpValue, riderId: _riderId);
      if (!_isDisposed) {
        notifyListeners();
      }
    }
  }

  String formatDuration(int seconds) {
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    final remainingSeconds = seconds % 60;

    return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}:${remainingSeconds.toString().padLeft(2, '0')}';
  }

  // Getters for GPX file generation
  double get totalDistance => _totalDistance;
  double get currentAltitude => _lastAltitude;
  double get totalAscent => _totalAscent;

  // Getter for workout progress time
  double get workoutProgressSeconds => _workoutProgressTime;

  // Getter for elapsed seconds (based on workout progress time)
  int get elapsedSeconds =>
      (_workoutProgressTime - _skippedTime).clamp(0, double.infinity).round();

  // Free ride getters
  bool get isFreeRide => _isFreeRide;
  bool get isUnlimitedFreeRide => _isUnlimitedFreeRide;

  double? get averagePower {
    if (actualPowerPoints.isEmpty) return null;
    double sum = 0;
    for (final value in actualPowerPoints.values) {
      sum += value;
    }
    return sum / actualPowerPoints.length;
  }

  double? get averageCadence {
    if (actualCadencePoints.isEmpty) return null;
    int sum = 0;
    int count = 0;
    for (final value in actualCadencePoints.values) {
      if (value > 0) {
        sum += value;
        count++;
      }
    }
    if (count == 0) return null;
    return sum / count;
  }

  double? get averageHeartRate {
    if (actualHrPoints.isEmpty) return null;
    int sum = 0;
    int count = 0;
    for (final value in actualHrPoints.values) {
      if (value > 0) {
        sum += value;
        count++;
      }
    }
    if (count == 0) return null;
    return sum / count;
  }
}
