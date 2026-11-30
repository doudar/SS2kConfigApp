import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../services/intervals_service.dart';
import '../../services/intervals_workout_converter.dart';
import 'workout_coach.dart';
import 'workout_coach_repository.dart';
import 'workout_lobby_choice.dart';
import 'workout_painter.dart';
import 'workout_fitness_trend.dart';
import 'workout_training_load.dart';

class WorkoutCoachCard extends StatefulWidget {
  const WorkoutCoachCard({
    super.key,
    required this.ftp,
    required this.onSelect,
    required this.onBrowse,
    this.load = WorkoutCoachRepository.load,
    this.saveGoal = WorkoutCoachRepository.saveGoal,
    this.reconnect = IntervalsService.authenticate,
    this.isConnected = IntervalsService.isAuthenticated,
    this.loadToday = IntervalsService.getTodaysWorkout,
  });
  final double ftp;
  final ValueChanged<WorkoutLobbyChoice> onSelect;
  final VoidCallback onBrowse;
  final Future<CoachData> Function(double, {bool refreshRemote}) load;
  final Future<void> Function(CoachGoal) saveGoal;
  final Future<void> Function(BuildContext) reconnect;
  final Future<bool> Function() isConnected;
  final Future<Map<String, dynamic>?> Function() loadToday;
  @override
  State<WorkoutCoachCard> createState() => _WorkoutCoachCardState();
}

class _WorkoutCoachCardState extends State<WorkoutCoachCard>
    with WidgetsBindingObserver {
  CoachData? _data;
  CoachAdvice? _advice;
  WorkoutLobbyChoice? _todayChoice;
  int _todayRevision = 0;
  CoachGoal? _goal;
  String? _alternativeContent;
  bool _failed = false;
  bool _refreshing = true, _reconnecting = false;
  bool? _connected;
  bool _refreshingIntervals = false;
  int _revision = 0;
  Timer? _dayTimer;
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
    unawaited(_refreshToday());
    setState(() {
      _data = null;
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
    // Never leave a previous date/account's plan actionable during a refresh.
    setState(() => _todayChoice = null);
    try {
      final connected = await widget.isConnected();
      if (!mounted || revision != _todayRevision) return;
      setState(() => _connected = connected);
      if (!connected) return;
      final event = await widget.loadToday().timeout(
        const Duration(seconds: 15),
      );
      if (!mounted || revision != _todayRevision || event == null) return;
      final content = IntervalsWorkoutConverter.convertEventToZwo(event);
      if (content == null) return;
      final choice = WorkoutLobbyChoice(
        content: content,
        source: 'TODAY · INTERVALS.ICU',
      );
      if (choice.workout.segments.isEmpty) return;
      setState(() => _todayChoice = choice);
    } catch (_) {
      // Keep the local recommendation usable if today's plan is unavailable.
      if (mounted && revision == _todayRevision && _connected == null) {
        setState(() => _connected = false);
      }
    }
  }

  void _updateAdvice(CoachData data) {
    _data = data;
    _goal ??= data.goal;
    _advice = WorkoutCoach.recommend(
      history: data.history,
      candidates: data.candidates,
      now: DateTime.now(),
      goal: _goal!,
      incomplete: data.incomplete,
      wellness: data.wellness,
    );
  }

  Future<void> _refresh() async {
    final revision = ++_revision;
    if (mounted) setState(() => _refreshing = true);
    try {
      // The first result uses local files and cached data. Network refresh is
      // separate, so it cannot hold up the card or any workout controls.
      final local = await widget.load(widget.ftp, refreshRemote: false);
      if (!mounted || revision != _revision) return;
      setState(() {
        _updateAdvice(local);
        _failed = false;
      });
      final refreshed = await widget.load(widget.ftp, refreshRemote: true);
      if (!mounted || revision != _revision) return;
      setState(() => _updateAdvice(refreshed));
    } catch (_) {
      if (mounted && revision == _revision && _data == null)
        setState(() => _failed = true);
    } finally {
      if (mounted && revision == _revision) setState(() => _refreshing = false);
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
    setState(() => _refreshingIntervals = true);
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
      if (mounted) setState(() => _refreshingIntervals = false);
    }
  }

  Future<void> _reconnect() async {
    if (_reconnecting || _refreshingIntervals) return;
    setState(() => _reconnecting = true);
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
      if (mounted) setState(() => _reconnecting = false);
    }
  }

  @override
  void didUpdateWidget(covariant WorkoutCoachCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ftp != widget.ftp) unawaited(_refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refresh());
      unawaited(_refreshToday());
      _scheduleDay();
    }
  }

  Future<void> _setGoal(CoachGoal goal) async {
    setState(() {
      _goal = goal;
      _alternativeContent = null;
      if (_data != null) _updateAdvice(_data!);
    });
    try {
      await widget.saveGoal(goal);
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Your goal is set for this visit, but could not be saved.',
            ),
          ),
        );
    }
  }

  @override
  void dispose() {
    _dayTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    IntervalsService.connectionChanges.removeListener(_accountChanged);
    WorkoutCoachRepository.changes.removeListener(_refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
    // Revalidate the displayed option when history, fitness or the pool changes.
    final candidate =
        suggestions
            .where((c) => c.choice.content == _alternativeContent)
            .firstOrNull ??
        advice?.candidate;
    final planned = _todayChoice;
    final choice = planned ?? (advice?.rest == true ? null : candidate?.choice);
    final plannedSeconds = planned?.workout.segments.fold<int>(
      0,
      (sum, segment) => sum + math.max(0, segment.duration),
    );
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
          DropdownButtonFormField<CoachGoal>(
            key: ValueKey(_goal),
            initialValue: _goal ?? CoachGoal.consistent,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Your fitness goal',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final goal in CoachGoal.values)
                DropdownMenuItem(
                  value: goal,
                  child: Text(goal.label, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (goal) {
              if (goal != null) unawaited(_setGoal(goal));
            },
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
                    ? 'Scheduled for today on Intervals.icu.'
                    : advice?.reason) ??
                (_failed
                    ? 'Ride suggestions are unavailable right now. Your workout library is ready.'
                    : 'Looking at your recent rides and available workouts.'),
            style: const TextStyle(color: muted, height: 1.4),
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
                  advice.rest
                      ? 'Recommended TSS today: 0 · Rest day'
                      : 'Recommended TSS today: ~${advice.recommendedTss.round()}',
                  style: const TextStyle(
                    color: accent,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            if (data?.wellness != null)
              WorkoutFitnessTrend(history: trendHistory, now: now),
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
                        ? () => setState(() {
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
              TextButton.icon(
                onPressed:
                    _connected == null || _refreshingIntervals || _reconnecting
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
                      hasCurrentFitness
                          ? 'Include your ride history'
                          : 'Connect your fitness data',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      hasCurrentFitness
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
