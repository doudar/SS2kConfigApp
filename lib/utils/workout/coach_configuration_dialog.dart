import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../../widgets/workout_dialog.dart';
import '../../widgets/smartspin_introduction.dart'
    show cyclingCoachGuideUrl, openSmartSpinLink;
import 'coach_profile_settings.dart';
import 'workout_coach.dart';
import 'workout_coach_week_forecast.dart';

Future<CoachConfiguration?> showCoachConfigurationDialog(
  BuildContext context,
  CoachConfiguration initial, {
  String Function(CoachConfiguration)? estimateWeeklyTime,
}) => showDialog<CoachConfiguration>(
  context: context,
  builder: (_) => _CoachConfigurationDialog(
    initial: initial,
    estimateWeeklyTime: estimateWeeklyTime,
  ),
);

class _CoachConfigurationDialog extends StatefulWidget {
  const _CoachConfigurationDialog({
    required this.initial,
    this.estimateWeeklyTime,
  });
  final CoachConfiguration initial;
  final String Function(CoachConfiguration)? estimateWeeklyTime;
  @override
  State<_CoachConfigurationDialog> createState() =>
      _CoachConfigurationDialogState();
}

enum _PlanTab { training, options, time }

enum _TimeSetting { daily, maximum, weekday }

typedef _PickedTime = ({int? minutes, bool useDailyPlan, bool flexibleRest});

class _CoachConfigurationDialogState extends State<_CoachConfigurationDialog> {
  late var principle = widget.initial.principle;
  late var methodology = widget.initial.methodology;
  late var ambition = widget.initial.ambition;
  late var execution = widget.initial.execution;
  late var profile = widget.initial.profile;
  late DateTime? target = widget.initial.targetDate;
  late int? preferredMinutes = widget.initial.preferredDailyMinutes;
  late int? maximumMinutes = widget.initial.maxSessionMinutes;
  late final weekdayMinutes = Map<int, int?>.of(widget.initial.weekdayMinutes);
  late bool flexibleMonday = widget.initial.flexibleMondayRest;
  late CoachEditorMode mode = widget.initial.editorMode;
  var tab = _PlanTab.training;
  late String weeklyTime;

  @override
  void initState() {
    super.initState();
    weeklyTime = _estimate();
  }

  String _estimate() =>
      widget.estimateWeeklyTime?.call(plan) ?? coachWeeklyTimeEstimate(plan);

  void _changePlan(VoidCallback change) => setState(() {
    change();
    weeklyTime = _estimate();
  });

  CoachConfiguration get plan => CoachConfiguration(
    editorMode: mode,
    principle: principle,
    methodology: methodology,
    ambition: ambition,
    execution: execution,
    profile: profile,
    targetDate: target,
    preferredDailyMinutes: preferredMinutes,
    maxSessionMinutes: maximumMinutes,
    weekdayMinutes: Map.unmodifiable(weekdayMinutes),
    flexibleMondayRest: flexibleMonday,
    startDate:
        methodology == widget.initial.methodology &&
            widget.initial.startDate != null
        ? widget.initial.startDate
        : DateUtils.dateOnly(DateTime.now()),
  );

  Future<void> _editTime(
    String title,
    int? initial,
    ValueChanged<_PickedTime> update,
    _TimeSetting setting, {
    bool usesDailyPlan = false,
    bool monday = false,
  }) async {
    final result = await showDialog<_PickedTime>(
      context: context,
      builder: (_) => _RideTimePicker(
        title: title,
        initial: initial,
        setting: setting,
        usesDailyPlan: usesDailyPlan,
        monday: monday,
        flexibleRest: monday && flexibleMonday && initial == 0,
      ),
    );
    if (mounted && result != null) _changePlan(() => update(result));
  }

  Widget _time(bool wide) {
    Widget timeTile(
      String label,
      int? minutes,
      ValueChanged<int?> update,
      _TimeSetting setting,
    ) => ListTile(
      dense: true,
      minVerticalPadding: 4,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      title: Text(label),
      subtitle: Text(
        minutes == null
            ? 'Coach decides'
            : setting == _TimeSetting.daily
            ? '$minutes min, including completed rides'
            : '$minutes min, firm limit',
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _editTime(
        label,
        minutes,
        (choice) => update(choice.minutes),
        setting,
      ),
    );
    final defaults = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _estimateText(),
        const SizedBox(height: 4),
        timeTile(
          'Preferred time per day',
          preferredMinutes,
          (v) => preferredMinutes = v,
          _TimeSetting.daily,
        ),
        const SizedBox(height: 6),
        timeTile(
          'Maximum per session',
          maximumMinutes,
          (v) => maximumMinutes = v,
          _TimeSetting.maximum,
        ),
      ],
    );
    final weekdays = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Weekday availability',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 2),
        const SizedBox(height: 4),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = (constraints.maxWidth - 18) / 4;
            final locale = Localizations.localeOf(context).toLanguageTag();
            // The first of January 2024 was a Monday.
            return Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (int day = DateTime.monday; day <= DateTime.sunday; day++)
                  SizedBox(
                    width: width,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 2,
                          vertical: 3,
                        ),
                      ),
                      onPressed: () => _editTime(
                        DateFormat.EEEE(locale).format(DateTime(2024, 1, day)),
                        weekdayMinutes[day],
                        (choice) {
                          if (day == DateTime.monday)
                            flexibleMonday = choice.flexibleRest;
                          if (choice.useDailyPlan) {
                            weekdayMinutes.remove(day);
                          } else {
                            weekdayMinutes[day] = choice.minutes;
                          }
                        },
                        _TimeSetting.weekday,
                        usesDailyPlan: !weekdayMinutes.containsKey(day),
                        monday: day == DateTime.monday,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            DateFormat.E(locale).format(DateTime(2024, 1, day)),
                          ),
                          if (day == DateTime.monday &&
                              flexibleMonday &&
                              weekdayMinutes[day] == 0)
                            Text(
                              'Flex rest',
                              style: Theme.of(context).textTheme.bodySmall,
                            )
                          else
                            _weekdayDuration(
                              context,
                              weekdayMinutes.containsKey(day)
                                  ? weekdayMinutes[day]
                                  : preferredMinutes,
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
    return wide
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: defaults),
              const SizedBox(width: 24),
              Expanded(child: weekdays),
            ],
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [defaults, const SizedBox(height: 12), weekdays],
          );
  }

  Widget _weekdayDuration(BuildContext context, int? minutes) => Text(
    switch (minutes) {
      null => 'Auto',
      0 => 'Rest',
      final n => '$n min',
    },
    semanticsLabel: minutes == null ? 'Coach decides' : null,
    style: Theme.of(context).textTheme.bodySmall,
  );

  Future<void> _pickEvent() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final latest = DateTime(today.year + 10, today.month, today.day);
    final date = await showDatePicker(
      context: context,
      helpText: 'Target event',
      initialDate:
          target != null && !target!.isBefore(today) && !target!.isAfter(latest)
          ? target
          : today,
      firstDate: today,
      lastDate: latest,
    );
    if (mounted && date != null) _changePlan(() => target = date);
  }

  Widget _pick<T>({
    required String label,
    required T? value,
    String? hint,
    required List<T> choices,
    required String Function(T) name,
    required ValueChanged<T> change,
  }) => DropdownButtonFormField<T>(
    initialValue: value,
    decoration: InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
      isDense: true,
    ),
    isExpanded: true,
    hint: hint == null ? null : Text(hint),
    items: [
      for (final choice in choices)
        DropdownMenuItem(
          value: choice,
          child: Text(
            name(choice),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ],
    onChanged: (selected) {
      if (selected != null) _changePlan(() => change(selected));
    },
  );

  Widget _choices() => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      _pick(
        label: 'Training principle',
        value: principle,
        choices: CoachPrinciple.values,
        name: (v) => v.label,
        change: (v) => principle = v,
      ),
      const SizedBox(height: 12),
      _pick(
        label: 'Methodology',
        value: methodology,
        choices: CoachMethodology.values,
        name: (v) => v.label,
        change: (v) => methodology = v,
      ),
      const SizedBox(height: 12),
      _pick(
        label: 'Ambition',
        value: ambition,
        choices: CoachAmbition.values,
        name: (v) => v.label,
        change: (v) => ambition = v,
      ),
    ],
  );

  Widget _preset() => _pick<CoachPreset>(
    label: 'Training goal',
    value: plan.preset,
    hint: 'Custom plan',
    choices: CoachPreset.values,
    name: (v) => v.label,
    change: (v) {
      principle = v.principle;
      methodology = v.methodology;
      ambition = v.ambition;
    },
  );

  Widget _estimateText() => Semantics(
    liveRegion: true,
    child: Text(
      weeklyTime,
      style: Theme.of(
        context,
      ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
    ),
  );

  Widget _modeSwitch() => SegmentedButton<CoachEditorMode>(
    segments: const [
      ButtonSegment(value: CoachEditorMode.basic, label: Text('Basic')),
      ButtonSegment(value: CoachEditorMode.advanced, label: Text('Advanced')),
    ],
    style: const ButtonStyle(visualDensity: VisualDensity.compact),
    selected: {mode},
    showSelectedIcon: false,
    onSelectionChanged: (selection) => setState(() {
      mode = selection.single;
      if (tab == _PlanTab.options && mode == CoachEditorMode.basic)
        tab = _PlanTab.training;
    }),
  );

  Widget _options() => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      _pick(
        label: 'Daily adjustments',
        value: execution,
        choices: CoachExecution.values,
        name: (v) => v.label,
        change: (v) => execution = v,
      ),
      const SizedBox(height: 8),
      ListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        minVerticalPadding: 2,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        leading: const Icon(Icons.monitor_heart_outlined),
        title: const Text('Power prescription'),
        subtitle: Text(profile.label),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          final updated = await showCoachProfileSettings(context, profile);
          if (mounted && updated != null) _changePlan(() => profile = updated);
        },
      ),
      const SizedBox(height: 4),
      ListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        minVerticalPadding: 2,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        leading: const Icon(Icons.event_outlined),
        title: const Text('Target event'),
        subtitle: Text(
          target == null
              ? 'Set a date for a taper'
              : MaterialLocalizations.of(context).formatMediumDate(target!),
        ),
        trailing: target == null
            ? const Icon(Icons.chevron_right)
            : IconButton(
                onPressed: () => _changePlan(() => target = null),
                tooltip: 'Clear event date',
                icon: const Icon(Icons.close),
              ),
        onTap: _pickEvent,
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final theme = Theme.of(context);
    final wide = size.width >= 690;
    final summary = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (tab == _PlanTab.training) ...[
          _estimateText(),
          const SizedBox(height: 6),
        ],
        Text(
          tab == _PlanTab.options
              ? execution == CoachExecution.autoregulated
                    ? 'Daily load responds to fitness and fatigue. Available HRV, sleep, resting heart rate and rider check-ins can call for easier riding or rest.'
                    : 'Daily TSS follows your weekly load budget and riding frequency. Recent hard rides and adverse recovery signals can still shorten a session or call for rest.'
              : plan.description,
          style: theme.textTheme.bodyMedium?.copyWith(height: 1.4),
        ),
      ],
    );
    final fields = tab == _PlanTab.options
        ? _options()
        : mode == CoachEditorMode.basic
        ? _preset()
        : _choices();
    final content = tab == _PlanTab.time
        ? _time(wide)
        : wide
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: fields),
              const SizedBox(width: 24),
              Expanded(child: summary),
            ],
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [fields, const SizedBox(height: 16), summary],
          );
    return WorkoutDialog(
      title: Wrap(
        spacing: 16,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [const Text('Coaching plan'), _modeSwitch()],
      ),
      icon: Icons.tune,
      showClose: true,
      maxWidth: wide ? 750 : 450,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 4,
            runSpacing: 2,
            children: [
              for (final page in _PlanTab.values)
                if (mode == CoachEditorMode.advanced ||
                    page != _PlanTab.options)
                  ChoiceChip(
                    showCheckmark: false,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                    label: Text(switch (page) {
                      _PlanTab.training => 'Training',
                      _PlanTab.time => 'Time Commitment',
                      _PlanTab.options => 'Options',
                    }),
                    selected: tab == page,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => setState(() => tab = page),
                  ),
            ],
          ),
          const SizedBox(height: 10),
          content,
        ],
      ),
      actions: [
        TextButton.icon(
          onPressed: () => openSmartSpinLink(context, cyclingCoachGuideUrl),
          icon: const Icon(Icons.menu_book_outlined, size: 18),
          label: const Text('Coaching guide'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, plan),
          child: const Text('Save plan'),
        ),
      ],
    );
  }
}

class _RideTimePicker extends StatefulWidget {
  const _RideTimePicker({
    required this.title,
    required this.initial,
    required this.setting,
    required this.usesDailyPlan,
    required this.monday,
    required this.flexibleRest,
  });
  final String title;
  final int? initial;
  final _TimeSetting setting;
  final bool usesDailyPlan;
  final bool monday, flexibleRest;
  @override
  State<_RideTimePicker> createState() => _RideTimePickerState();
}

class _RideTimePickerState extends State<_RideTimePicker> {
  late final controller = TextEditingController(
    text: (widget.initial ?? 0) > 0 ? '${widget.initial}' : '',
  );
  String? error;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void _select(
    int? minutes, {
    bool useDailyPlan = false,
    bool flexibleRest = false,
  }) => Navigator.pop(context, (
    minutes: minutes,
    useDailyPlan: useDailyPlan,
    flexibleRest: flexibleRest,
  ));

  void _apply() {
    final minutes = int.tryParse(controller.text);
    if (minutes == null || minutes < 5 || minutes > 240) {
      setState(() => error = 'Enter 5 to 240 minutes.');
      return;
    }
    _select(minutes);
  }

  @override
  Widget build(BuildContext context) => WorkoutDialog(
    title: Text(widget.title),
    icon: Icons.schedule,
    showClose: true,
    maxWidth: 460,
    subtitle: widget.setting == _TimeSetting.maximum
        ? 'Every workout the coach recommends must fit within this time.'
        : widget.monday
        ? 'Flexible rest usually keeps Monday off. With Push further, a rested rider can train after a Sunday off. Choose Rest day to always keep Monday free.'
        : 'Riding already completed counts toward the daily total. Library rides can run up to 10% longer, capped at 5 extra minutes.',
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            if (widget.setting == _TimeSetting.weekday)
              ActionChip(
                avatar: widget.usesDailyPlan
                    ? const Icon(Icons.check, size: 16)
                    : null,
                label: const Text('Use daily plan'),
                onPressed: () => _select(null, useDailyPlan: true),
              ),
            ActionChip(
              avatar: !widget.usesDailyPlan && widget.initial == null
                  ? const Icon(Icons.check, size: 16)
                  : null,
              label: const Text('Coach decides'),
              onPressed: () => _select(null),
            ),
            if (widget.setting == _TimeSetting.weekday)
              ActionChip(
                avatar: widget.initial == 0 && !widget.flexibleRest
                    ? const Icon(Icons.check, size: 16)
                    : null,
                label: const Text('Rest day'),
                onPressed: () => _select(0),
              ),
            if (widget.monday)
              ActionChip(
                avatar: widget.flexibleRest
                    ? const Icon(Icons.check, size: 16)
                    : null,
                label: const Text('Flexible rest'),
                onPressed: () => _select(0, flexibleRest: true),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final minutes in [20, 30, 45, 60, 90])
              ActionChip(
                label: Text('$minutes min'),
                onPressed: () => _select(minutes),
              ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.done,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(3),
          ],
          decoration: InputDecoration(
            labelText: 'Custom minutes',
            hintText: '5–240',
            errorText: error,
            suffixIcon: IconButton(
              icon: const Icon(Icons.check),
              tooltip: 'Apply minutes',
              onPressed: _apply,
            ),
          ),
          onChanged: (_) {
            if (error != null) setState(() => error = null);
          },
          onSubmitted: (_) => _apply(),
        ),
      ],
    ),
  );
}
