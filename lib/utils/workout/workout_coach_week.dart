import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../services/intervals_service.dart';
import '../../services/rider_profiles.dart';
import '../../widgets/smartspin_introduction.dart'
    show cyclingCoachGuideUrl, openSmartSpinLink;
import 'workout_coach.dart';
import 'workout_coach_repository.dart';
import 'workout_coach_week_calendar.dart';
import 'workout_coach_week_forecast.dart';
import 'workout_lobby_choice.dart';
import 'workout_painter.dart';

typedef _Pick = ({DateTime date, WorkoutLobbyChoice choice});

Future<void> showCoachWeekAhead(
  BuildContext context, {
  required CoachData data,
  required CoachConfiguration config,
  required CoachAdvice todayAdvice,
  WorkoutLobbyChoice? todayChoice,
  List<WorkoutLobbyChoice> todayCalendar = const [],
  required void Function(DateTime day, WorkoutLobbyChoice choice) onLoad,
  int? ftp,
  DateTime? now,
}) async {
  final household = RiderProfiles.changes.value;
  final connection = IntervalsService.connectionChanges.value;
  final rider = await RiderProfiles.activeId();
  bool current() =>
      household == RiderProfiles.changes.value &&
      connection == IntervalsService.connectionChanges.value;
  if (!context.mounted || !current()) return;
  final day = now ?? DateTime.now();
  // Use civil dates so DST and short months do not shorten the last page.
  final lastDay = DateTime.utc(
    day.year,
    day.month + 1,
    math.min(day.day, DateTime.utc(day.year, day.month + 2, 0).day),
  );
  final horizon =
      lastDay.difference(DateTime.utc(day.year, day.month, day.day)).inDays + 1;
  final pick = await showDialog<_Pick>(
    context: context,
    builder: (_) => _CoachWeek(
      horizon: horizon,
      forecast: (calendar, weeks) => forecastCoachWeek(
        now: day,
        weeks: weeks,
        data: data,
        config: config,
        todayAdvice: todayAdvice,
        todayChoice: todayChoice,
        calendar: {
          if (todayCalendar.isNotEmpty) coachCalendarDate(day): todayCalendar,
          ...calendar,
        },
        ftp: ftp,
      ),
      calendar: readCoachWeekCalendar(
        riderId: rider,
        account: data.account,
        now: day,
        days: horizon,
      ),
    ),
  );
  if (pick != null && context.mounted && current())
    onLoad(pick.date, pick.choice);
}

class _CoachWeek extends StatefulWidget {
  const _CoachWeek({
    required this.forecast,
    required this.calendar,
    required this.horizon,
  });
  final int horizon;
  final List<CoachWeekDay> Function(WeekCalendar, int weeks) forecast;
  final Stream<WeekCalendar> calendar;
  @override
  State<_CoachWeek> createState() => _CoachWeekState();
}

class _CoachWeekState extends State<_CoachWeek> {
  late List<CoachWeekDay> _days;
  late final StreamSubscription<WeekCalendar> _subscription;
  int? _selected;
  int _week = 0;
  WeekCalendar _calendar = {};

  @override
  void initState() {
    super.initState();
    _days = widget.forecast(_calendar, 1);
    _subscription = widget.calendar.listen((calendar) {
      if (mounted)
        setState(() {
          _calendar = calendar;
          _days = widget.forecast(_calendar, _week + 1);
        });
    });
    RiderProfiles.changes.addListener(_close);
    IntervalsService.connectionChanges.addListener(_close);
  }

  void _close() {
    if (mounted && ModalRoute.of(context)?.isCurrent == true)
      Navigator.of(context).pop();
  }

  void _changeWeek(int week) {
    setState(() {
      _week = week;
      if (_days.length < (week + 1) * 7) {
        _days = widget.forecast(_calendar, week + 1);
      }
      _selected = null;
    });
  }

  @override
  void dispose() {
    _subscription.cancel();
    RiderProfiles.changes.removeListener(_close);
    IntervalsService.connectionChanges.removeListener(_close);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final index = _selected;
    final day = index == null ? null : _days[index];
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final week = _days.sublist(
      _week * 7,
      math.min((_week + 1) * 7, widget.horizon),
    );
    final pageCount = (widget.horizon / 7).ceil();
    final labelDate =
        week.first.date.year != week.last.date.year ||
            week.last.date.year != _days.first.date.year
        ? DateFormat.yMMMd()
        : DateFormat.MMMd();
    final sessions = week.expand((d) => d.sessions);
    final minutes = (sessions.fold<int>(0, (sum, s) => sum + s.seconds) / 60)
        .round();
    final hrs = minutes ~/ 60;
    final duration = hrs == 0
        ? '$minutes min'
        : ['${hrs}h', if (minutes % 60 > 0) '${minutes % 60}m'].join(' ');
    final rest = week.where((d) => d.sessions.isEmpty && !d.eventOnly).length;
    final summary = [
      '${sessions.length} ${sessions.length == 1 ? 'ride' : 'rides'}',
      if (sessions.isNotEmpty) duration,
      if (week.any((d) => d.eventOnly)) '1 event',
      '$rest rest ${rest == 1 ? 'day' : 'days'}',
    ].join(' · ');
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (day != null)
                    IconButton(
                      onPressed: () => setState(() => _selected = null),
                      icon: const Icon(Icons.arrow_back),
                      tooltip: 'Back to week',
                    ),
                  Expanded(
                    child: Text(
                      day == null
                          ? 'Training calendar'
                          : DateFormat('EEE, MMM d, y').format(day.date),
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () =>
                        openSmartSpinLink(context, cyclingCoachGuideUrl),
                    icon: const Icon(Icons.menu_book_outlined),
                    tooltip: 'Coaching guide',
                  ),
                  IconButton(
                    onPressed: _close,
                    icon: const Icon(Icons.close),
                    tooltip: 'Close calendar',
                  ),
                ],
              ),
              Flexible(
                child: SingleChildScrollView(
                  child: day == null
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                IconButton(
                                  tooltip: 'Previous week',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: _week == 0
                                      ? null
                                      : () => _changeWeek(_week - 1),
                                  icon: const Icon(Icons.chevron_left),
                                ),
                                Expanded(
                                  child: Text(
                                    '${labelDate.format(week.first.date)} – ${labelDate.format(week.last.date)}',
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.titleMedium,
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Next week',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: _week + 1 == pageCount
                                      ? null
                                      : () => _changeWeek(_week + 1),
                                  icon: const Icon(Icons.chevron_right),
                                ),
                              ],
                            ),
                            Text(
                              summary,
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: colors.onSurface,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              [
                                'Week ${_week + 1} of $pageCount',
                                ...week
                                    .map((d) => d.phase)
                                    .toSet()
                                    .where((p) => p != CoachPhase.normal)
                                    .map((p) => p.label),
                                'Updates as you ride',
                              ].join(' · '),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 8),
                            LayoutBuilder(
                              builder: (_, constraints) {
                                final columns = constraints.maxWidth >= 620
                                    ? 2
                                    : 1;
                                final width =
                                    (constraints.maxWidth - 8 * (columns - 1)) /
                                    columns;
                                return Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  children: [
                                    for (var i = 0; i < week.length; i++)
                                      SizedBox(
                                        width: width,
                                        child: _dayTile(week[i], _week * 7 + i),
                                      ),
                                  ],
                                );
                              },
                            ),
                          ],
                        )
                      : _dayDetail(day),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dayTile(CoachWeekDay day, int index) {
    final theme = Theme.of(context);
    final first = day.sessions.firstOrNull;
    final extra = day.sessions.length - 1;
    final minutes =
        (day.sessions.fold<int>(0, (sum, s) => sum + s.seconds) / 60).round();
    final colors = theme.colorScheme;
    final today = index == 0;
    final accent = today ? colors.primary : colors.onSurfaceVariant;
    final border = BorderRadius.circular(12);
    return Material(
      color: first == null
          ? colors.surfaceContainerLow
          : colors.surfaceContainerHighest,
      shape: RoundedRectangleBorder(
        borderRadius: border,
        side: BorderSide(
          color: today
              ? colors.primary.withValues(alpha: .65)
              : colors.outlineVariant.withValues(alpha: .6),
        ),
      ),
      child: InkWell(
        borderRadius: border,
        onTap: () => setState(() => _selected = index),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          child: LayoutBuilder(
            builder: (context, bounds) {
              final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
              final thumbnail =
                  first != null && bounds.maxWidth / textScale >= 225;
              return Row(
                children: [
                  SizedBox(
                    width: 46 * textScale.clamp(1, 1.6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          today ? 'Today' : DateFormat.E().format(day.date),
                          maxLines: 1,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: accent,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          DateFormat.Md().format(day.date),
                          maxLines: 1,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 39),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            first?.choice.name ?? day.emptyDayTitle,
                            maxLines: bounds.maxWidth < 300 ? 1 : 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: first == null
                                  ? colors.onSurfaceVariant
                                  : colors.onSurface,
                              fontWeight: first == null
                                  ? FontWeight.normal
                                  : FontWeight.bold,
                            ),
                          ),
                          if (first != null)
                            Text(
                              [
                                if (minutes > 0) '$minutes min',
                                first.effort,
                                if (extra > 0) '+$extra more',
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            )
                          else
                            Text(
                              day.reason,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (thumbnail)
                    SizedBox(
                      height: 29,
                      width: bounds.maxWidth >= 350 ? 82 : 50,
                      child: CustomPaint(
                        painter: WorkoutPainter.preview(
                          first.choice.workout.segments,
                        ),
                      ),
                    )
                  else if (first == null)
                    Icon(
                      day.eventOnly
                          ? Icons.flag_outlined
                          : Icons.bedtime_outlined,
                      size: 17,
                      color: colors.onSurfaceVariant,
                    ),
                  Icon(
                    day.scheduled ? Icons.event_available : Icons.chevron_right,
                    size: 16,
                    color: colors.onSurfaceVariant,
                    semanticLabel: day.scheduled
                        ? 'Scheduled on Intervals.icu'
                        : null,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _dayDetail(CoachWeekDay day) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          [
            if (day.phase != CoachPhase.normal) day.phase.label,
            if (day.scheduled) 'Intervals.icu calendar' else 'Coach forecast',
          ].join(' · '),
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.primary,
          ),
        ),
        if (day.sessions.isEmpty) ...[
          const SizedBox(height: 8),
          Text(day.emptyDayTitle, style: theme.textTheme.headlineSmall),
        ],
        if (day.timeNote case final note?) ...[
          const SizedBox(height: 6),
          Text(
            note,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
        ],
        for (final session in day.sessions) ...[
          const SizedBox(height: 6),
          Text(
            session.choice.name,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          Text(
            [
              session.effort,
              if (session.seconds > 0) '${(session.seconds / 60).round()} min',
              if (session.intensity != null)
                'IF ${session.intensity!.toStringAsFixed(2)}',
              if (session.tss != null) '${session.tss!.round()} TSS',
            ].join(' · '),
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 8),
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              color: theme.colorScheme.surfaceContainerHighest,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              child: SizedBox(
                height: 56,
                child: CustomPaint(
                  painter: WorkoutPainter.preview(
                    session.choice.workout.segments,
                  ),
                ),
              ),
            ),
          ),
          if (session.choice.workout.description?.trim()
              case final String description when description.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(description, style: theme.textTheme.bodyLarge),
          ],
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: () => Navigator.pop<_Pick>(context, (
                date: day.date,
                choice: session.choice,
              )),
              icon: const Icon(Icons.fitness_center, size: 18),
              label: const Text('Load workout'),
            ),
          ),
        ],
        if (!day.scheduled || day.sessions.isEmpty) ...[
          const SizedBox(height: 8),
          Text(day.reason, style: theme.textTheme.bodyMedium),
        ],
      ],
    );
  }
}
