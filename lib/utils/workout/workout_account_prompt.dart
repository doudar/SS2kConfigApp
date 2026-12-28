import 'dart:async';
import 'package:flutter/material.dart';
import '../../services/rider_profiles.dart';
import '../../services/intervals_service.dart';
import '../../services/strava_service.dart';

/// Optional account discovery shared by both pre-ride lobbies.
class WorkoutAccountPrompt extends StatefulWidget {
  const WorkoutAccountPrompt({
    super.key,
    this.connectIntervals = IntervalsService.authenticate,
    this.connectStrava = StravaService.authenticate,
    this.showReconnect = true,
  });

  final Future<void> Function(BuildContext) connectIntervals;
  final Future<void> Function(BuildContext) connectStrava;
  final bool showReconnect;

  @override
  State<WorkoutAccountPrompt> createState() => _WorkoutAccountPromptState();
}

class _WorkoutAccountPromptState extends State<WorkoutAccountPrompt>
    with WidgetsBindingObserver {
  static const _dismissedKey = 'workout_account_suggestions_dismissed';
  static const _accent = Color(0xff8abaff);
  RiderPreferences? _owner;
  bool _dismissed = false, _dismissedReconnect = false, _connecting = false;
  IntervalsConnection _intervals = IntervalsConnection.disconnected;
  bool _stravaConnected = false;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    RiderProfiles.changes.addListener(_riderChanged);
    IntervalsService.connectionChanges.addListener(_refresh);
    StravaService.connectionChanges.addListener(_refresh);
    unawaited(_refresh());
  }

  void _riderChanged() {
    setState(() {
      _owner = null;
      _dismissed = false;
      _dismissedReconnect = false;
    });
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final revision = ++_revision;
    try {
      final prefs = await RiderPreferences.open();
      // A revoked connection still needs attention when suggestions are off.
      // Read local state only, so an offline ride never triggers a refresh.
      final intervals = await IntervalsService.connectionStatus(
        riderId: prefs.riderId,
      );
      final dismissed = _dismissed || (prefs.getBool(_dismissedKey) ?? false);
      final strava = dismissed
          ? null
          : await StravaService.getStoredTokens(riderId: prefs.riderId);
      if (!mounted || revision != _revision) return;
      setState(() {
        _owner = prefs;
        _dismissed = _dismissed || dismissed;
        _intervals = intervals;
        if (intervals != IntervalsConnection.reconnect) {
          _dismissedReconnect = false;
        }
        _stravaConnected = strava?['accessToken']?.isNotEmpty ?? false;
      });
    } catch (_) {
      // Unknown account state should not be mistaken for a disconnected user.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  Future<void> _dismiss() async {
    final owner = _owner;
    if (owner == null) return;
    setState(() => _dismissed = true);
    try {
      await owner.setBool(_dismissedKey, true);
    } catch (_) {
      // Still honor dismissal for this visit if preferences are unavailable.
    }
  }

  Future<void> _connect(
    Future<void> Function(BuildContext) authenticate,
  ) async {
    if (_connecting) return;
    setState(() => _connecting = true);
    try {
      await authenticate(context);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Unable to connect right now. Try again from Connected apps.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _connecting = false);
        unawaited(_refresh());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    RiderProfiles.changes.removeListener(_riderChanged);
    IntervalsService.connectionChanges.removeListener(_refresh);
    StravaService.connectionChanges.removeListener(_refresh);
    super.dispose();
  }

  Widget _service({
    required String name,
    required String benefits,
    required IconData icon,
    required Future<void> Function(BuildContext) connect,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        name,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 6),
      Text(
        benefits,
        style: const TextStyle(color: Color(0xffc3cde0), height: 1.5),
      ),
      const SizedBox(height: 10),
      OutlinedButton.icon(
        onPressed: _connecting ? null : () => _connect(connect),
        icon: Icon(icon, size: 18),
        label: Text('Connect $name'),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    if (_owner == null) return const SizedBox.shrink();
    if (widget.showReconnect &&
        _intervals == IntervalsConnection.reconnect &&
        !_dismissedReconnect) {
      return Card(
        margin: const EdgeInsets.only(top: 20),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 12, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Intervals.icu access ended',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Dismiss reconnect reminder',
                    onPressed: () => setState(() => _dismissedReconnect = true),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
              const Text(
                'Your rides are still saved here. Reconnect to sync workouts and upload rides.',
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _connecting
                    ? null
                    : () => _connect(widget.connectIntervals),
                icon: const Icon(Icons.link, size: 18),
                label: const Text('Reconnect Intervals.icu'),
              ),
            ],
          ),
        ),
      );
    }
    final suggestIntervals = _intervals == IntervalsConnection.disconnected;
    if (_dismissed || (!suggestIntervals && _stravaConnected)) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Container(
        key: const ValueKey('workout-account-prompt'),
        padding: const EdgeInsets.fromLTRB(20, 12, 12, 20),
        decoration: BoxDecoration(
          color: const Color(0xff121e33),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: _accent.withValues(alpha: .24)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'MORE FROM EVERY RIDE',
                    style: TextStyle(
                      color: _accent,
                      fontSize: 11,
                      letterSpacing: 1.4,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Dismiss account suggestions',
                  onPressed: _dismiss,
                  icon: const Icon(Icons.close, size: 20),
                ),
              ],
            ),
            const Text(
              'Connect your training',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 16),
            LayoutBuilder(
              builder: (context, constraints) {
                final services = [
                  if (suggestIntervals)
                    _service(
                      name: 'Intervals.icu',
                      benefits:
                          'Bring in planned workouts and your workout library. Upload completed rides to track your training.',
                      icon: Icons.calendar_month_outlined,
                      connect: widget.connectIntervals,
                    ),
                  if (!_stravaConnected)
                    _service(
                      name: 'Strava',
                      benefits:
                          'Upload completed rides, follow your progress, and share your training with friends.',
                      icon: Icons.share_outlined,
                      connect: widget.connectStrava,
                    ),
                ];
                if (constraints.maxWidth >= 650 && services.length == 2) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: services[0]),
                      const SizedBox(width: 24),
                      Expanded(child: services[1]),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < services.length; i++) ...[
                      if (i > 0) const SizedBox(height: 18),
                      services[i],
                    ],
                  ],
                );
              },
            ),
            const SizedBox(height: 12),
            const Text(
              'Optional. You can connect anytime from the workout menu → Connected apps.',
              style: TextStyle(
                color: Color(0xffa4b5cc),
                fontSize: 12,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
