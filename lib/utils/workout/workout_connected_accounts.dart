import 'dart:async';
import 'package:flutter/material.dart';
import '../../services/strava_service.dart';
import '../../services/rider_profiles.dart';
import '../../services/intervals_service.dart';
import '../../widgets/workout_dialog.dart';

typedef _AccountStatus = ({bool connected, bool reconnect});

class WorkoutConnectedAccounts {
  static Widget buildConnectedAccountsMenu(
    BuildContext context, {
    String? riderId,
  }) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _ConnectedAccountTile(
        name: 'Strava',
        brand: Image.asset(
          'assets/btn_strava_connectwith_orange.png',
          width: 193,
          height: 48,
          fit: BoxFit.contain,
          excludeFromSemantics: true,
        ),
        changes: StravaService.connectionChanges,
        readStatus: () async => (
          connected: await StravaService.isAuthenticated(riderId: riderId),
          reconnect: false,
        ),
        authenticate: StravaService.authenticate,
        disconnect: () => StravaService.clearTokens(riderId: riderId),
      ),
      const SizedBox(height: 10),
      _ConnectedAccountTile(
        name: 'Intervals.icu',
        brand: Image.asset(
          'assets/intervals.png',
          width: 48,
          height: 48,
          fit: BoxFit.contain,
          excludeFromSemantics: true,
        ),
        changes: IntervalsService.connectionChanges,
        readStatus: () async {
          final status = await IntervalsService.connectionStatus(
            riderId: riderId,
          );
          return (
            connected: status == IntervalsConnection.connected,
            reconnect: status == IntervalsConnection.reconnect,
          );
        },
        authenticate: IntervalsService.authenticate,
        disconnect: () => IntervalsService.clearTokens(riderId: riderId),
      ),
    ],
  );

  static Future<void> showConnectedAccountsDialog(BuildContext context) async {
    unawaited(IntervalsService.checkConnection());
    await showDialog<void>(
      context: context,
      builder: (context) => ListenableBuilder(
        listenable: RiderProfiles.changes,
        builder: (context, _) => FutureBuilder(
          future: RiderProfiles.load(),
          builder: (context, snapshot) {
            final rider = snapshot.connectionState == ConnectionState.done
                ? snapshot.data?.active
                : null;
            return WorkoutDialog(
              title: const Text('Connected apps'),
              subtitle: rider == null ? null : 'Accounts for ${rider.name}',
              icon: Icons.link_rounded,
              showClose: true,
              content: snapshot.hasError
                  ? const Text('Unable to load this rider.')
                  : rider == null
                  ? const LinearProgressIndicator()
                  : buildConnectedAccountsMenu(context, riderId: rider.id),
            );
          },
        ),
      ),
    );
  }
}

class _ConnectedAccountTile extends StatefulWidget {
  const _ConnectedAccountTile({
    required this.name,
    required this.brand,
    required this.changes,
    required this.readStatus,
    required this.authenticate,
    required this.disconnect,
  });
  final String name;
  final Widget brand;
  final Listenable changes;
  final Future<_AccountStatus> Function() readStatus;
  final Future<void> Function(BuildContext) authenticate;
  final Future<void> Function() disconnect;
  @override
  State<_ConnectedAccountTile> createState() => _ConnectedAccountTileState();
}

class _ConnectedAccountTileState extends State<_ConnectedAccountTile> {
  bool _busy = false;

  Future<void> _activate(bool connected) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (!connected) {
        await widget.authenticate(context);
        return;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => WorkoutDialog(
          title: Text('Disconnect ${widget.name}'),
          icon: Icons.link_off_rounded,
          content: Text(
            'Are you sure you want to disconnect your ${widget.name} account?',
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('CANCEL'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('DISCONNECT'),
            ),
          ],
        ),
      );
      if (confirmed == true && mounted) {
        await widget.disconnect();
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('${widget.name} account disconnected')),
          );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  // OAuth callbacks and revocations can arrive while this dialog is open.
  // Listen for changes instead of polling the keychain every second.
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.changes,
    builder: (context, _) => FutureBuilder(
      future: widget.readStatus(),
      builder: (context, snapshot) {
        final status = snapshot.connectionState == ConnectionState.done
            ? snapshot.data
            : null;
        return WorkoutOptionTile(
          leading: widget.brand,
          title: Text(widget.name),
          subtitle: Text(
            _busy
                ? 'Updating connection…'
                : snapshot.hasError
                ? 'Unable to check connection'
                : status == null
                ? 'Checking connection…'
                : status.connected
                ? 'Connected · Tap to disconnect'
                : status.reconnect
                ? 'Access ended · Tap to reconnect'
                : 'Connect with ${widget.name}',
          ),
          onTap: status == null || _busy
              ? null
              : () => _activate(status.connected),
        );
      },
    ),
  );
}
