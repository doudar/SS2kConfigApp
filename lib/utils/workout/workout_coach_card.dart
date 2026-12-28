import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../services/intervals_service.dart';
import '../../services/rider_profiles.dart';
import '../../services/intervals_workout_converter.dart';
import 'workout_coach.dart';
import 'coach_configuration_dialog.dart';
import 'workout_coach_week.dart';
import 'workout_coach_week_calendar.dart';
import 'workout_coach_week_forecast.dart';
import 'workout_coach_repository.dart';
import 'workout_lobby_choice.dart';
import 'workout_rider_welcome.dart';
import 'workout_painter.dart';
import 'workout_fitness_trend.dart';
import 'workout_training_load.dart';

class WorkoutCoachCard extends StatefulWidget {
  const WorkoutCoachCard({
    super.key,
    required this.ftp,
    required this.onSelect,
    required this.onBrowse,
    this.onDefaultChanged,
    this.onPrescriptionChanged,
    this.builder,
    this.lobbyBuilder,
    this.onSetupRider,
    this.riderName,
    this.randomLibraryWorkout = WorkoutLobbyChoice.randomLibraryWorkout,
    this.load = WorkoutCoachRepository.load,
    this.saveConfiguration = WorkoutCoachRepository.saveConfiguration,
    this.reconnect = IntervalsService.authenticate,
    this.isConnected = IntervalsService.isAuthenticated,
    this.loadToday,
    this.loadTodaysWorkouts = _loadCalendar,
  });
  final double ftp;
  final ValueChanged<WorkoutLobbyChoice> onSelect;
  final VoidCallback onBrowse;
  final ValueChanged<WorkoutLobbyChoice?>? onDefaultChanged;
  final ValueChanged<WorkoutLobbyChoice?>? onPrescriptionChanged;
  final Widget Function(BuildContext, Widget card)? builder;
  final Widget Function(BuildContext, Widget card, bool setupFirst)?
  lobbyBuilder;
  final VoidCallback? onSetupRider;
  final String? riderName;
  final Future<WorkoutLobbyChoice?> Function({
    required String riderId,
    required DateTime day,
  })
  randomLibraryWorkout;
  final Future<CoachData> Function(double, {bool refreshRemote}) load;
  final Future<void> Function(CoachConfiguration) saveConfiguration;
  final Future<void> Function(BuildContext) reconnect;
  final Future<bool> Function() isConnected;
  final Future<Map<String, dynamic>?> Function()? loadToday;
  final Future<List<Map<String, dynamic>>> Function() loadTodaysWorkouts;
  static Future<List<Map<String, dynamic>>> _loadCalendar() =>
      IntervalsService.getTodaysWorkouts(reportFailure: true);
  @override
  State<WorkoutCoachCard> createState() => _WorkoutCoachCardState();
}

class _WorkoutCoachCardState extends State<WorkoutCoachCard>
    with WidgetsBindingObserver {
  CoachData? _data;
  CoachAdvice? _advice;
  List<WorkoutLobbyChoice> _todayChoices = const [];
  (DateTime, String)? _selectedCalendarWorkout;
  List<int> _todayDurations = const [];
  List<CoachRide> _history = const [];
  int _todayRevision = 0;
  CoachConfiguration? _configuration;
  String? _alternativeContent;
  bool _failed = false;
  bool _refreshing = true, _reconnecting = false;
  bool? _connected;
  bool _refreshingIntervals = false;
  bool _configuring = false;
  int _revision = 0;
  Timer? _dayTimer;
  DateTime? _calendarDay, _adviceDay;
  bool? _emptyHistory;
  bool _calendarFailed = false;
  (String, DateTime)? _libraryKey;
  bool _libraryReady = false;
  WorkoutLobbyChoice? _libraryChoice;
  (DateTime, String?)? _reportedDefault;
  (DateTime, String?)? _reportedPrescription;
  final _viewRevision = ValueNotifier(0);
  bool _updateQueued = false;

  CoachCandidate? get _candidate {
    final advice = _advice;
    if (_alternativeContent != null && advice != null) {
      for (final candidate in advice.alternatives) {
        if (candidate.choice.content == _alternativeContent) return candidate;
      }
    }
    return advice?.candidate;
  }

  WorkoutLobbyChoice? get _plannedChoice =>
      _todayChoices
          .where(
            (choice) =>
                _selectedCalendarWorkout == (_calendarDay, choice.content),
          )
          .firstOrNull ??
      _todayChoices.firstOrNull;

  WorkoutLobbyChoice? get _choice =>
      _plannedChoice ?? (_advice?.rest == true ? null : _candidate?.choice);

  bool get _waitingForRiderData =>
      widget.onSetupRider != null &&
      _todayChoices.isEmpty &&
      (_emptyHistory == null ||
          (_emptyHistory == true &&
              _calendarDay != DateUtils.dateOnly(DateTime.now())));

  bool get _setupFirst =>
      widget.onSetupRider != null &&
      _emptyHistory == true &&
      !_calendarFailed &&
      _calendarDay == DateUtils.dateOnly(DateTime.now()) &&
      _todayChoices.isEmpty;

  Future<void> _loadLibraryChoice((String, DateTime) key) async {
    WorkoutLobbyChoice? choice;
    try {
      choice = await widget.randomLibraryWorkout(riderId: key.$1, day: key.$2);
    } catch (_) {
      // The library and explicit Free Ride options stay available.
    }
    if (!mounted || _libraryKey != key) return;
    _update(() {
      _libraryReady = true;
      _libraryChoice = choice;
    });
  }

  // A coach dialog may be on a separate route from the lobby. Notify both
  // from the same resolved state, including when the card itself is hidden.
  void _update(VoidCallback change) {
    change();
    if (_updateQueued) return;
    _updateQueued = true;
    scheduleMicrotask(() {
      _updateQueued = false;
      if (!mounted) return;
      _viewRevision.value++;
      _reportDefault();
    });
  }

  void _reportDefault() {
    final callback = widget.onDefaultChanged;
    if (_waitingForRiderData) return;
    final day = DateUtils.dateOnly(DateTime.now());
    if (_calendarDay != day || (_todayChoices.isEmpty && _adviceDay != day))
      return;
    var choice = _choice;
    final prescribed = _setupFirst ? null : choice;
    final prescription = (day, prescribed?.content);
    if (_reportedPrescription != prescription) {
      _reportedPrescription = prescription;
      widget.onPrescriptionChanged?.call(prescribed);
    }
    if (callback == null) return;
    if (_setupFirst) {
      final key = (_data!.riderId, day);
      if (_libraryKey != key) {
        _libraryKey = key;
        _libraryReady = false;
        _libraryChoice = null;
        unawaited(_loadLibraryChoice(key));
      }
      if (!_libraryReady) return;
      choice = _libraryChoice;
    }
    final selection = (day, choice?.content);
    if (_reportedDefault == selection) return;
    _reportedDefault = selection;
    callback(choice);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    IntervalsService.connectionChanges.addListener(_accountChanged);
    WorkoutCoachRepository.changes.addListener(_refresh);
    unawaited(_refresh());
    unawaited(_refreshToday());
    _scheduleDay();
  }

  Future<void> _accountChanged() async {
    ++_revision;
    _selectedCalendarWorkout = null;
    _reportedPrescription = null;
    widget.onPrescriptionChanged?.call(null);
    unawaited(_refreshToday());
    _update(() {
      _adviceDay = null;
      _failed = false;
      _data = null;
      _emptyHistory = null;
      _advice = null;
      _alternativeContent = null;
    });
    try {
      await WorkoutCoachRepository.invalidateRemoteAttempt();
    } catch (_) {}
    if (mounted) unawaited(_refresh());
  }

  void _scheduleDay() {
    _dayTimer?.cancel();
    final now = DateTime.now();
    _dayTimer = Timer(
      DateTime(now.year, now.month, now.day + 1).difference(now),
      () {
        unawaited(_refresh());
        unawaited(_refreshToday());
        _scheduleDay();
      },
    );
  }

  Future<void> _refreshToday() async {
    final revision = ++_todayRevision;
    final date = DateUtils.dateOnly(DateTime.now());
    // Never leave a previous date/account's plan actionable during a refresh.
    _update(() {
      _calendarDay = null;
      _calendarFailed = false;
      _todayChoices = const [];
      _todayDurations = const [];
    });
    try {
      final connected = await widget.isConnected();
      if (!mounted || revision != _todayRevision) return;
      _update(() => _connected = connected);
      if (!connected) return;
      final single = widget.loadToday;
      final pending = single == null
          ? widget.loadTodaysWorkouts()
          : single().then((event) => [if (event != null) event]);
      final events = await pending.timeout(const Duration(seconds: 15));
      if (!mounted || revision != _todayRevision) return;
      final choices = <WorkoutLobbyChoice>[], durations = <int>[];
      for (final event in events) {
        try {
          final content = IntervalsWorkoutConverter.convertEventToZwo(event);
          if (content == null) continue;
          final choice = WorkoutLobbyChoice(
            content: content,
            source: 'TODAY · INTERVALS.ICU',
          );
          if (choice.workout.segments.isEmpty) continue;
          choices.add(choice);
          durations.add(
            choice.workout.segments.fold<int>(
              0,
              (s, step) => s + math.max(0, step.duration),
            ),
          );
        } catch (_) {
          // One malformed calendar workout need not hide another scheduled ride.
        }
      }
      _update(() {
        _todayChoices = choices;
        _todayDurations = durations;
      });
    } catch (_) {
      // Keep the local recommendation usable if today's plan is unavailable.
      if (mounted && revision == _todayRevision) {
        _update(() {
          _calendarFailed = true;
          _connected ??= false;
        });
      }
    } finally {
      if (mounted && revision == _todayRevision)
        _update(() => _calendarDay = date);
    }
  }

  void _updateAdvice(CoachData data) {
    final now = DateTime.now();
    _adviceDay = DateUtils.dateOnly(now);
    _data = data;
    _history = WorkoutCoach.mergeRides(data.history);
    _configuration ??= data.configuration;
    _advice = WorkoutCoach.recommend(
      history: data.history,
      candidates: data.candidates,
      now: now,
      configuration: _configuration!,
      ftp: widget.ftp.round(),
      powerProfile: data.powerProfile,
      incomplete: data.incomplete,
      wellness: data.wellness,
    );
  }

  Future<void> _refresh() async {
    final revision = ++_revision;
    if (mounted) _update(() => _refreshing = true);
    try {
      // The first result uses local files and cached data. Network refresh is
      // separate, so it cannot hold up the card or any workout controls.
      final local = await widget.load(widget.ftp, refreshRemote: false);
      if (!mounted || revision != _revision) return;
      _update(() {
        _updateAdvice(local);
        if (local.hasRiderData) _emptyHistory = false;
        _failed = false;
      });
      final refreshed = await widget.load(widget.ftp, refreshRemote: true);
      if (!mounted || revision != _revision) return;
      _update(() {
        _updateAdvice(refreshed);
        _emptyHistory =
            !refreshed.hasRiderData &&
            !refreshed.incomplete &&
            !refreshed.needsReconnect;
      });
    } catch (_) {
      if (mounted && revision == _revision)
        _update(() => _emptyHistory = false);
      final today = DateUtils.dateOnly(DateTime.now());
      if (mounted &&
          revision == _revision &&
          (_data == null || _adviceDay != today)) {
        _update(() {
          _adviceDay = today;
          _advice = null;
          _failed = true;
        });
      }
    } finally {
      if (mounted && revision == _revision) _update(() => _refreshing = false);
    }
  }

  Future<void> _reloadIntervals() async {
    // A manual refresh should bypass the background sync cooldown.
    await WorkoutCoachRepository.invalidateRemoteAttempt();
    if (!mounted) return;
    await Future.wait([_refreshToday(), _refresh()]);
  }

  Future<void> _refreshIntervals() async {
    if (_refreshingIntervals || _reconnecting) return;
    _update(() => _refreshingIntervals = true);
    try {
      await _reloadIntervals();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not refresh Intervals.icu. Please try again.'),
          ),
        );
      }
    } finally {
      if (mounted) _update(() => _refreshingIntervals = false);
    }
  }

  Future<void> _reconnect() async {
    if (_reconnecting || _refreshingIntervals) return;
    _update(() => _reconnecting = true);
    try {
      await widget.reconnect(context);
      if (mounted) await _reloadIntervals();
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not connect to Intervals.icu. Please try again.',
            ),
          ),
        );
    } finally {
      if (mounted) _update(() => _reconnecting = false);
    }
  }

  @override
  void didUpdateWidget(covariant WorkoutCoachCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ftp != widget.ftp) unawaited(_refresh());
    if ((oldWidget.onDefaultChanged == null &&
            widget.onDefaultChanged != null) ||
        (oldWidget.onPrescriptionChanged == null &&
            widget.onPrescriptionChanged != null) ||
        (oldWidget.onSetupRider == null) != (widget.onSetupRider == null)) {
      _update(() {
        _reportedDefault = null;
        _reportedPrescription = null;
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refresh());
      unawaited(_refreshToday());
      _scheduleDay();
    }
  }

  Future<void> _configure() async {
    if (_configuring || _configuration == null) return;
    _configuring = true;
    final household = RiderProfiles.changes.value;
    final account = IntervalsService.connectionChanges.value;
    bool current() =>
        mounted &&
        household == RiderProfiles.changes.value &&
        account == IntervalsService.connectionChanges.value;
    final data = _data;
    final now = DateTime.now();
    final ftp = widget.ftp.round();
    final todayCalendar = _todayChoices;
    WeekCalendar calendar = {};
    CoachConfiguration? config;
    try {
      if (data != null && data.account != 'local') {
        try {
          final rider = await RiderProfiles.activeId();
          await for (final snapshot in readCoachWeekCalendar(
            riderId: rider,
            account: data.account,
            now: now,
            cachedOnly: true,
          )) {
            calendar = snapshot;
          }
        } catch (_) {
          // The local coach preview also works without a readable calendar.
        }
      }
      if (!current() || !mounted) return;
      config = await showCoachConfigurationDialog(
        context,
        _configuration!,
        estimateWeeklyTime: (draft) => coachWeeklyTimeEstimate(
          draft,
          data: data,
          ftp: ftp,
          now: now,
          todayCalendar: todayCalendar,
          calendar: calendar,
        ),
      );
    } finally {
      _configuring = false;
    }
    if (!current() || config == null) return;
    _update(() {
      _configuration = config;
      _alternativeContent = null;
      if (_data != null) _updateAdvice(_data!);
    });
    try {
      await widget.saveConfiguration(config);
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Your coaching plan is active for this visit. Saving failed.',
            ),
          ),
        );
    }
  }

  @override
  void dispose() {
    _dayTimer?.cancel();
    _viewRevision.dispose();
    WidgetsBinding.instance.removeObserver(this);
    IntervalsService.connectionChanges.removeListener(_accountChanged);
    WorkoutCoachRepository.changes.removeListener(_refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final card = ListenableBuilder(
      listenable: _viewRevision,
      builder: (context, _) => _buildCard(context),
    );
    final lobbyBuilder = widget.lobbyBuilder;
    if (lobbyBuilder != null) {
      return ListenableBuilder(
        listenable: _viewRevision,
        builder: (context, _) => lobbyBuilder(context, card, _setupFirst),
      );
    }
    return widget.builder?.call(context, card) ?? card;
  }

  Widget _buildCard(BuildContext context) {
    if (_waitingForRiderData) {
      return const Padding(
        padding: EdgeInsets.all(20),
        child: Text('Checking this rider’s training data…'),
      );
    }
    if (_setupFirst) {
      return WorkoutRiderWelcome(
        riderName: widget.riderName,
        onSetupRider: widget.onSetupRider!,
        connected: _connected == true,
        onIntervals: _refreshingIntervals || _reconnecting
            ? null
            : _connected == true
            ? _refreshIntervals
            : _reconnect,
      );
    }
    const accent = Color(0xff8abaff);
    const muted = Color(0xffb7c8dd);
    final data = _data;
    final now = DateTime.now();
    final trendHistory = WorkoutFitnessTrend.visibleHistory(
      data?.wellness ?? const [],
      now,
    );
    final hasGraph = trendHistory.length >= 2;
    final today = DateTime(now.year, now.month, now.day);
    final hasCurrentFitness = trendHistory.any((row) => row.day == today);
    final showReconnect =
        !_refreshing &&
        data != null &&
        (data.needsReconnect ||
            (data.account != 'local' && !hasCurrentFitness));
    final advice = _advice;
    final suggestions = <CoachCandidate>[
      if (advice?.candidate != null) advice!.candidate!,
      ...?advice?.alternatives,
    ];
    final candidate = _candidate;
    final planned = _plannedChoice;
    final choice = _choice;
    final plannedSeconds = _todayDurations.firstOrNull;
    final timeNote = planned == null
        ? null
        : _configuration?.calendarTimeNote(now, _history, _todayDurations);
    final flexibleRest = _configuration?.prefersFlexibleRestOn(now) == true;
    final usingMondayTime =
        flexibleRest && planned == null && candidate != null;
    final remainingSeconds = _configuration?.remainingPreferredSeconds(
      now,
      _history,
      useDailyPreference: usingMondayTime,
    );
    final summary = [
      if (_configuration != null) _configuration!.summary,
      if (timeNote == null) ...[
        if (flexibleRest && !usingMondayTime)
          'Usual rest day'
        else if (_configuration?.preferredMinutesOn(now) == 0 &&
            !usingMondayTime)
          'Weekday off'
        else if (remainingSeconds != null)
          '${remainingSeconds ~/ 60} min left today',
        if (_configuration?.maxSessionMinutes case final max?)
          '$max min max/session',
      ],
    ].join(' · ');
    return Container(
      key: const ValueKey('workout-coach-card'),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [accent.withValues(alpha: .12), const Color(0xff10182e)],
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: accent.withValues(alpha: .24)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'YOUR NEXT SESSION',
            style: TextStyle(
              color: accent,
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.4,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              OutlinedButton.icon(
                onPressed: _configuration == null ? null : _configure,
                icon: const Icon(Icons.tune, size: 18),
                label: const Text('Coaching setup'),
              ),
              OutlinedButton.icon(
                onPressed:
                    data == null || advice == null || _configuration == null
                    ? null
                    : () => showCoachWeekAhead(
                        context,
                        data: data,
                        config: _configuration!,
                        todayAdvice: advice,
                        todayChoice: choice,
                        todayCalendar: _todayChoices,
                        ftp: widget.ftp.round(),
                        onLoad: (day, ride) {
                          if (day == _calendarDay &&
                              _todayChoices.any(
                                (c) => c.content == ride.content,
                              )) {
                            _update(
                              () => _selectedCalendarWorkout = (
                                day,
                                ride.content,
                              ),
                            );
                            _reportDefault();
                          }
                          widget.onSelect(ride);
                        },
                      ),
                icon: const Icon(Icons.calendar_view_week_outlined, size: 18),
                label: const Text('Training calendar'),
              ),
            ],
          ),
          if (_configuration != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                summary,
                style: const TextStyle(color: muted, fontSize: 12),
              ),
            ),
          const SizedBox(height: 16),
          Text(
            (planned != null ? 'Today’s planned ride' : advice?.title) ??
                (_failed
                    ? 'Choose a ride that feels right'
                    : 'Finding your next ride…'),
            style: const TextStyle(
              fontSize: 27,
              fontWeight: FontWeight.w800,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            (planned != null
                    ? (advice?.rest == true &&
                              timeNote?.contains(advice!.reason) != true
                          ? 'Scheduled on Intervals.icu. ${advice!.reason}'
                          : 'Scheduled for today on Intervals.icu.')
                    : advice?.reason) ??
                (_failed
                    ? 'Ride suggestions are unavailable right now. Your workout library is ready.'
                    : 'Looking at your recent rides and available workouts.'),
            style: const TextStyle(color: muted, height: 1.4),
          ),
          if (timeNote != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(timeNote, style: const TextStyle(color: accent)),
            ),
          if (advice != null) ...[
            const SizedBox(height: 12),
            Tooltip(
              message:
                  'Suggested load for your next session, based on your goal and recent training. Completed rides are already taken into account.',
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: .1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  planned != null
                      ? 'Calendar workout · ${WorkoutTrainingLoad.label(planned.estimatedTss)}'
                      : _configuration?.phaseOn(now) == CoachPhase.event &&
                            !advice.rest
                      ? 'Event load varies'
                      : advice.rest
                      ? 'Recommended TSS today: 0 · Rest day'
                      : 'Recommended TSS today: ~${advice.recommendedTss.round()}',
                  style: const TextStyle(
                    color: accent,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
          if (planned == null && advice?.rest == true) ...[
            const SizedBox(height: 24),
            const Icon(Icons.spa_outlined, size: 48, color: accent),
            const SizedBox(height: 12),
            const Text(
              'Recovery is part of getting stronger. Come back refreshed.',
              style: TextStyle(color: muted, height: 1.5),
            ),
          ] else if (choice != null) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    choice.name,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (planned == null)
                  IconButton(
                    key: const ValueKey('workout-coach-alternative'),
                    tooltip: suggestions.length > 1
                        ? 'Try another workout with similar training load'
                        : 'No other workouts with similar training load',
                    icon: const Icon(Icons.swap_horiz_rounded),
                    color: accent,
                    onPressed: suggestions.length > 1
                        ? () => _update(() {
                            final index = suggestions.indexOf(candidate!);
                            _alternativeContent =
                                suggestions[(index + 1) % suggestions.length]
                                    .choice
                                    .content;
                          })
                        : null,
                  ),
              ],
            ),
            const SizedBox(height: 6),
            if (choice.source.startsWith('COACH GENERATED') &&
                choice.workout.description?.isNotEmpty == true)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  choice.workout.description!,
                  style: const TextStyle(height: 1.3),
                ),
              ),
            Text(
              planned != null
                  ? '${planned.source} · ${plannedSeconds == 0 ? 'Open-ended ride' : '${(plannedSeconds! / 60).round()} min'} · ${WorkoutTrainingLoad.label(planned.estimatedTss)}'
                  : '${candidate!.choice.source} · ${(candidate.seconds / 60).round()} min · ${candidate.session == CoachSession.shortHiit
                        ? 'Short HIIT'
                        : candidate.session == CoachSession.longIntervals
                        ? 'Long intervals'
                        : candidate.intensity <= .65
                        ? 'Easy effort'
                        : candidate.intensity <= .8
                        ? 'Steady effort'
                        : 'Challenging effort'} · ${WorkoutTrainingLoad.label(candidate.tss)}',
              style: const TextStyle(color: accent, fontSize: 12),
            ),
            const SizedBox(height: 16),
            Semantics(
              label: planned != null
                  ? 'Today’s planned workout power profile'
                  : 'Suggested workout power profile',
              child: SizedBox(
                height: 48,
                width: double.infinity,
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: WorkoutPainter.preview(choice.workout.segments),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (choice != null)
                FilledButton.icon(
                  onPressed: () => widget.onSelect(choice),
                  icon: const Icon(Icons.playlist_add_check_rounded, size: 18),
                  label: Text(
                    planned != null
                        ? 'Load today’s ride'
                        : 'Load suggested ride',
                  ),
                ),
              TextButton.icon(
                onPressed: widget.onBrowse,
                icon: const Icon(Icons.folder_open, size: 18),
                label: const Text('Explore workouts'),
              ),
              if (!showReconnect || _connected == true)
                TextButton.icon(
                  onPressed:
                      _connected == null ||
                          _refreshingIntervals ||
                          _reconnecting
                      ? null
                      : _connected!
                      ? _refreshIntervals
                      : _reconnect,
                  icon: Icon(
                    _connected == true ? Icons.refresh : Icons.link,
                    size: 18,
                  ),
                  label: Text(
                    _reconnecting
                        ? 'Connecting to Intervals.icu…'
                        : _refreshingIntervals
                        ? 'Refreshing Intervals.icu…'
                        : _connected == null
                        ? 'Checking Intervals.icu…'
                        : _connected!
                        ? 'Refresh Intervals.icu'
                        : 'Connect to Intervals.icu',
                  ),
                ),
            ],
          ),
          if (advice != null) ...[
            if (data?.wellness != null)
              WorkoutFitnessTrend(history: trendHistory, now: now),
            if (data?.powerProfile case final profile?)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('90-day cycling power'),
                subtitle: Text(
                  'Intervals.icu · Synced ${MaterialLocalizations.of(context).formatShortDate(profile.syncedAt.toLocal())}',
                ),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (profile.bestWatts.isNotEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Best average power · ${profile.bestWatts.entries.map((e) {
                          final duration = e.key < 60 ? '${e.key} sec' : '${e.key ~/ 60} min';
                          return '$duration ${e.value} W';
                        }).join(' · ')}',
                      ),
                    ),
                  if (profile.criticalPower != null)
                    Text('Modeled critical power · ${profile.criticalPower} W'),
                  if (profile.wPrimeJoules != null)
                    Text(
                      'Modeled W′ · ${(profile.wPrimeJoules! / 1000).toStringAsFixed(1)} kJ',
                    ),
                  const SizedBox(height: 8),
                ],
              ),
            if (!hasGraph) ...[
              const SizedBox(height: 12),
              Text(
                '${advice.rides} completed ${advice.rides == 1 ? 'ride' : 'rides'} in the last 7 days',
                style: const TextStyle(color: muted, fontSize: 12),
              ),
              if (planned == null && advice.recoveryNote != null) ...[
                const SizedBox(height: 8),
                Text(
                  advice.recoveryNote!,
                  style: const TextStyle(color: muted, fontSize: 12),
                ),
              ],
            ],
          ],
          if (data != null) ...[
            // The graph already identifies Intervals.icu. Keep only actionable
            // sync/account messages alongside it, rather than repeating sources.
            if (!showReconnect &&
                (!hasGraph || data.incomplete || data.needsReconnect)) ...[
              const SizedBox(height: 8),
              Text(
                data.note,
                style: const TextStyle(color: muted, fontSize: 11, height: 1.4),
              ),
            ],
            if (showReconnect)
              Container(
                margin: const EdgeInsets.only(top: 12),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: .08),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: accent.withValues(alpha: .25)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      data.account == 'local'
                          ? 'Intervals.icu needs your permission'
                          : hasCurrentFitness
                          ? 'Include your ride history'
                          : 'Connect your fitness data',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      data.account == 'local'
                          ? data.note
                          : hasCurrentFitness
                          ? 'Reconnect Intervals.icu to review activity access, so workout suggestions can account for your completed rides.'
                          : 'Intervals.icu is connected, but today’s Fitness, Fatigue and Form are unavailable. Your connection may need wellness access. Reconnect and allow it to help tailor workout load and recovery days to your fitness.',
                      style: const TextStyle(
                        color: muted,
                        fontSize: 12,
                        height: 1.4,
                      ),
                    ),
                    if (!data.needsReconnect && !hasCurrentFitness) ...[
                      const SizedBox(height: 6),
                      const Text(
                        'If access is already enabled, check that your data has synced in Intervals.icu.',
                        style: TextStyle(
                          color: muted,
                          fontSize: 11,
                          height: 1.4,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: _reconnecting || _refreshingIntervals
                          ? null
                          : _reconnect,
                      icon: const Icon(Icons.link, size: 18),
                      label: Text(
                        _reconnecting
                            ? 'Connecting…'
                            : 'Reconnect Intervals.icu',
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}
