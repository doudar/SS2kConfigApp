import 'package:flutter/material.dart';
import '../../services/rider_profiles.dart';
import '../../widgets/workout_dialog.dart';
import 'adaptive_erg_store.dart';

Future<void> showAdaptiveErgSetup(BuildContext context, String riderId) async {
  final owner = await RiderPreferences.open(riderId: riderId);
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (_) => _Setup(AdaptiveErgStore(owner)),
  );
}

class _Setup extends StatefulWidget {
  const _Setup(this.store);
  final AdaptiveErgStore store;
  @override
  State<_Setup> createState() => _SetupState();
}

class _SetupState extends State<_Setup> {
  late bool enabled = widget.store.enabled;
  bool busy = false;
  String? error;
  @override
  Widget build(BuildContext context) => WorkoutDialog(
    title: const Text('Coach Setup'),
    icon: Icons.monitor_heart_outlined,
    showClose: !busy,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Adapt ERG workouts using your heart-rate baseline.',
          ),
          value: enabled,
          onChanged: busy
              ? null
              : (v) async {
                  setState(() => busy = true);
                  final ok = await widget.store.setEnabled(v!);
                  if (!mounted) return;
                  setState(() {
                    if (ok) enabled = v;
                    busy = false;
                    error = ok ? null : 'Could not save. Try again.';
                  });
                },
        ),
        const Text(
          'Only future hard work intervals may be reduced, once per ride. FTP and training plans stay the same. You can keep or restore original targets.',
        ),
        const SizedBox(height: 12),
        const Text(
          'Preview: automatic adjustment and baseline collection are inactive while compatible sensor and trainer evidence is unavailable. Your workouts keep their original targets.',
        ),
        if (error != null) Text(error!),
      ],
    ),
  );
}
