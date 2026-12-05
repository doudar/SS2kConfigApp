import 'package:flutter/material.dart';
import '../services/rider_profiles.dart';
import '../utils/workout/workout_connected_accounts.dart';
import 'workout_dialog.dart';
import '../utils/workout/adaptive_erg_setup.dart';

const _avatars = [
  (Icons.directions_bike, 'Bicycle', Color(0xff70ddc0)),
  (Icons.landscape, 'Mountain', Color(0xff8db9ff)),
  (Icons.bolt, 'Lightning', Color(0xffffcc73)),
  (Icons.waves, 'Waves', Color(0xff81d4fa)),
  (Icons.local_florist, 'Flower', Color(0xffeba3d9)),
  (Icons.wb_sunny, 'Sun', Color(0xffffab91)),
];

Widget riderIcon(int avatar, {double size = 22}) {
  final entry = _avatars[avatar];
  return Icon(entry.$1, color: entry.$3, size: size);
}

Future<RiderHousehold?> showRiderProfiles(
  BuildContext context,
  RiderHousehold household,
) async {
  if (household.needsSetup)
    return _edit(context, household, household.active, setup: true);
  return showDialog<RiderHousehold>(
    barrierDismissible: false,
    context: context,
    builder: (context) => _Picker(household),
  );
}

class _Picker extends StatefulWidget {
  const _Picker(this.household);
  final RiderHousehold household;
  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  bool busy = false;
  String? error;
  Future<void> act(Future<RiderHousehold?> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final result = await action();
      if (mounted && result != null) Navigator.pop(context, result);
    } catch (_) {
      if (mounted)
        setState(() => error = 'Could not save the rider. Try again.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: WorkoutDialog(
      title: const Text('Household riders'),
      icon: Icons.group_outlined,
      showClose: !busy,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final r in widget.household.riders)
            ListTile(
              leading: riderIcon(r.avatar),
              title: Text(r.name),
              subtitle: r.id == widget.household.active.id
                  ? const Text('Current rider')
                  : null,
              onTap: busy ? null : () => act(() => RiderProfiles.select(r.id)),
              trailing: IconButton(
                tooltip: 'Edit ${r.name}',
                onPressed: busy
                    ? null
                    : () => act(() => _edit(context, widget.household, r)),
                icon: const Icon(Icons.edit_outlined),
              ),
            ),
          if (error != null) Text(error!),
        ],
      ),
      actions: [
        TextButton.icon(
          onPressed: busy
              ? null
              : () => showAdaptiveErgSetup(context, widget.household.active.id),
          icon: const Icon(Icons.monitor_heart_outlined),
          label: const Text('Coach Setup'),
        ),
        TextButton.icon(
          onPressed: busy
              ? null
              : () => WorkoutConnectedAccounts.showConnectedAccountsDialog(
                  context,
                ),
          icon: const Icon(Icons.link),
          label: const Text('Connected apps'),
        ),
        FilledButton.icon(
          onPressed: busy
              ? null
              : () => act(() => _edit(context, widget.household, null)),
          icon: const Icon(Icons.person_add_alt),
          label: const Text('Add rider'),
        ),
      ],
    ),
  );
}

Future<RiderHousehold?> _edit(
  BuildContext context,
  RiderHousehold household,
  RiderProfile? rider, {
  bool setup = false,
}) => showDialog<RiderHousehold>(
  barrierDismissible: false,
  context: context,
  builder: (context) =>
      _RiderEditor(household: household, rider: rider, setup: setup),
);

class _RiderEditor extends StatefulWidget {
  const _RiderEditor({
    required this.household,
    required this.rider,
    required this.setup,
  });
  final RiderHousehold household;
  final RiderProfile? rider;
  final bool setup;
  @override
  State<_RiderEditor> createState() => _RiderEditorState();
}

class _RiderEditorState extends State<_RiderEditor> {
  late final name = TextEditingController(text: widget.rider?.name ?? '');
  late int avatar =
      widget.rider?.avatar ?? widget.household.riders.length % _avatars.length;
  bool saving = false;
  String? error;
  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving) return;
    if (name.text.trim().isEmpty) {
      setState(() => error = 'Enter a rider name.');
      return;
    }
    setState(() => saving = true);
    try {
      final rider = widget.rider;
      final next = rider == null
          ? await RiderProfiles.create(name.text, avatar)
          : await RiderProfiles.update(rider.id, name.text, avatar);
      if (mounted) Navigator.pop(context, next);
    } catch (_) {
      if (mounted)
        setState(() => error = 'Could not save this rider. Try again.');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: WorkoutDialog(
      title: Text(
        widget.setup
            ? 'Set up your rider profile'
            : widget.rider == null
            ? 'Add a rider'
            : 'Edit rider',
      ),
      icon: Icons.person_outline,
      showClose: !saving,
      subtitle: widget.setup
          ? 'Your existing rides and connected accounts belong to this rider. You can add more riders from the workout header.'
          : widget.rider == null
          ? 'The new rider starts with a separate history and can connect their own Strava and Intervals.icu accounts.'
          : null,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: name,
            maxLength: 40,
            textCapitalization: TextCapitalization.words,
            onSubmitted: (_) => save(),
            decoration: InputDecoration(
              labelText: 'Rider name',
              errorText: error,
            ),
          ),
          const Text('Rider icon'),
          Wrap(
            children: [
              for (var i = 0; i < _avatars.length; i++)
                IconButton.filledTonal(
                  tooltip: _avatars[i].$2,
                  isSelected: avatar == i,
                  style: IconButton.styleFrom(
                    side: avatar == i
                        ? BorderSide(color: _avatars[i].$3, width: 2)
                        : BorderSide.none,
                  ),
                  onPressed: () => setState(() => avatar = i),
                  icon: riderIcon(i),
                ),
            ],
          ),
        ],
      ),
      actions: [
        FilledButton(
          onPressed: saving ? null : save,
          child: Text(widget.rider == null ? 'Add and switch' : 'Save rider'),
        ),
      ],
    ),
  );
}
