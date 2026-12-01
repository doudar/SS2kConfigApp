import 'package:flutter/material.dart';

class WorkoutRiderWelcome extends StatelessWidget {
  const WorkoutRiderWelcome({
    super.key,
    required this.onSetupRider,
    required this.onIntervals,
    required this.connected,
    this.needsReconnect = false,
    this.riderName,
  });

  final VoidCallback onSetupRider;
  final VoidCallback? onIntervals;
  final bool connected, needsReconnect;
  final String? riderName;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final name = riderName?.trim();
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.directions_bike_rounded, color: colors.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      name == null || name.isEmpty
                          ? 'Set up your coach'
                          : 'Set up your coach, $name',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              needsReconnect
                  ? 'Reconnect Intervals.icu to give the coach access to your training history.'
                  : connected
                  ? 'Intervals.icu is connected. Refresh to check for ride history and planned workouts.'
                  : 'Connect Intervals.icu so your coach can use your ride history and planned workouts.',
            ),
            const SizedBox(height: 8),
            const Text(
              'You can start the selected workout now and record your first ride here.',
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: onIntervals,
                  icon: Icon(
                    connected && !needsReconnect
                        ? Icons.refresh
                        : Icons.link_rounded,
                  ),
                  label: Text(
                    needsReconnect
                        ? 'Reconnect to Intervals.icu'
                        : connected
                        ? 'Refresh Intervals.icu'
                        : 'Connect to Intervals.icu',
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: onSetupRider,
                  icon: const Icon(Icons.person_outline_rounded),
                  label: const Text('Set up rider profile'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
