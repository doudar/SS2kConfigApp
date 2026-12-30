import 'dart:math';
import 'package:flutter/material.dart';
import 'workout_visuals.dart';
import 'workout_metric_preferences.dart';

class WorkoutMetricRow extends StatefulWidget {
  final List<WorkoutMetric> metrics;
  const WorkoutMetricRow({super.key, required this.metrics});

  @override
  State<WorkoutMetricRow> createState() => _WorkoutMetricRowState();
}

class _WorkoutMetricRowState extends State<WorkoutMetricRow> {
  WorkoutMetricSettings _settings = WorkoutMetricSettings(
    order: WorkoutMetricPreferences.defaultMetricOrder,
  );
  bool _loaded = false;
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final settings = await WorkoutMetricPreferences.load();
    if (mounted)
      setState(() {
        _settings = settings;
        _loaded = true;
      });
  }

  Set<String> get _visible =>
      _settings.visible ?? WorkoutMetricPreferences.defaultMetricOrder.toSet();

  Future<void> _customize() async {
    if (!_loaded) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _CustomizeMetrics(
        settings: _settings,
        visible: _visible,
        onChanged: (settings) {
          if (mounted) setState(() => _settings = settings);
        },
        onReset: () {
          if (!mounted)
            return WorkoutMetricPreferences.defaultMetricOrder.toSet();
          setState(
            () => _settings = WorkoutMetricSettings(
              order: WorkoutMetricPreferences.defaultMetricOrder,
            ),
          );
          return _visible;
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final byLabel = {for (final metric in widget.metrics) metric.label: metric};
    final metrics = [
      for (final label in _settings.order)
        if (_visible.contains(label) && byLabel.containsKey(label))
          byLabel[label]!,
    ];
    return InkWell(
      onTap: _loaded ? _customize : null,
      borderRadius: BorderRadius.circular(12),
      child: Row(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final screenHeight = MediaQuery.sizeOf(context).height;
                final short = screenHeight < 500;
                // A third row would squeeze the graph on shorter phones.
                final maxRows = short
                    ? 1
                    : (screenHeight < _threeRowMinHeight ? 2 : 3);
                final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
                final minWidth = _minimumColumnWidth(context, metrics);
                final columns = max(
                  1,
                  (constraints.maxWidth / minWidth).floor(),
                );
                final rows = max(
                  1,
                  min(maxRows, (metrics.length / columns).ceil()),
                );
                final count = max(1, (metrics.length / rows).ceil());
                final width = max(constraints.maxWidth, count * minWidth);
                final overflows = width > constraints.maxWidth;
                final tileHeight = short ? 66.0 : (rows == 3 ? 70.0 : 76.0);
                // Scrollbars inset themselves by the screen's safe area. This card
                // is mid-screen, so that would draw the bar across the values.
                return MediaQuery.removePadding(
                  context: context,
                  removeLeft: true,
                  removeTop: true,
                  removeRight: true,
                  removeBottom: true,
                  child: Scrollbar(
                    controller: _scrollController,
                    thumbVisibility: true,
                    child: SingleChildScrollView(
                      controller: _scrollController,
                      scrollDirection: Axis.horizontal,
                      // Keeps the bar clear of the units.
                      padding: EdgeInsets.only(bottom: overflows ? 10 : 0),
                      child: SizedBox(
                        width: width,
                        child: Wrap(
                          children: [
                            for (var i = 0; i < metrics.length; i++)
                              ClassicMetricValue(
                                key: ValueKey(metrics[i].label),
                                metric: metrics[i],
                                width: width / count,
                                height: tileHeight * max(1.0, scale),
                                divider: i % count != 0,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          IconButton(
            tooltip: 'Customize metrics',
            onPressed: _loaded ? _customize : null,
            icon: const Icon(Icons.tune, color: WorkoutVisuals.muted),
          ),
        ],
      ),
    );
  }
}

const _threeRowMinHeight = 840.0;
const _clockLabels = {'Elapsed Time', 'Next Block', 'Remaining Time'};
const _primaryLabels = {'Power', 'Target'};
const _tilePadding = EdgeInsets.symmetric(horizontal: 8, vertical: 6);
const _labelStyle = TextStyle(fontSize: 10, color: WorkoutVisuals.muted);

TextStyle _valueStyle(String label) {
  final primary = _primaryLabels.contains(label);
  return TextStyle(
    fontSize: primary ? 28 : (_clockLabels.contains(label) ? 16 : 22),
    height: 1,
    fontWeight: primary ? FontWeight.w800 : FontWeight.w500,
    fontFeatures: const [FontFeature.tabularFigures()],
  );
}

/// Sized from typical values, not live ones, so columns never shift mid-ride.
/// Rarer, longer values scale down inside their tile.
double _minimumColumnWidth(BuildContext context, List<WorkoutMetric> metrics) {
  final base = DefaultTextStyle.of(context).style;
  final bold = MediaQuery.boldTextOf(context);
  final painter = TextPainter(
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
  );
  double measure(String text, TextStyle style) {
    painter.text = TextSpan(
      text: text,
      style: base
          .merge(style)
          .copyWith(fontWeight: bold ? FontWeight.bold : null),
    );
    painter.layout();
    return painter.width;
  }

  var widest = 0.0;
  for (final WorkoutMetric(:label) in metrics) {
    final sample = _clockLabels.contains(label)
        ? '00:00:00'
        : (_primaryLabels.contains(label) ? '0000' : '00.00');
    widest = max(widest, measure(label, _labelStyle));
    widest = max(widest, measure(sample, _valueStyle(label)));
  }
  painter.dispose();
  return widest.ceilToDouble() + _tilePadding.horizontal;
}

/// The Classic live bar shares one surface; summary cards stay unchanged.
class ClassicMetricValue extends StatelessWidget {
  const ClassicMetricValue({
    super.key,
    required this.metric,
    required this.width,
    required this.height,
    this.divider = false,
  });
  final WorkoutMetric metric;
  final double width;
  final double height;
  final bool divider;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '${metric.label}: ${metric.value} ${metric.unit ?? ''}',
      excludeSemantics: true,
      child: Container(
        width: width,
        height: height,
        padding: _tilePadding,
        foregroundDecoration: BoxDecoration(
          border: divider
              ? const Border(left: BorderSide(color: Colors.white10))
              : null,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(metric.label, textAlign: TextAlign.center, style: _labelStyle),
            const SizedBox(height: 4),
            Expanded(
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    metric.value,
                    key: ValueKey('metric-value-${metric.label}'),
                    maxLines: 1,
                    style: _valueStyle(metric.label).copyWith(
                      color: switch (metric.label) {
                        'Power' => WorkoutVisuals.power,
                        'Cadence' => WorkoutVisuals.cadence,
                        'Heart Rate' => WorkoutVisuals.heartRate,
                        'Target' => WorkoutVisuals.gold,
                        _ =>
                          _clockLabels.contains(metric.label)
                              ? WorkoutVisuals.muted
                              : Colors.white,
                      },
                    ),
                  ),
                ),
              ),
            ),
            Text(
              metric.unit ?? '',
              style: const TextStyle(
                fontSize: 9,
                height: 1.2,
                color: WorkoutVisuals.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CustomizeMetrics extends StatefulWidget {
  const _CustomizeMetrics({
    required this.settings,
    required this.visible,
    required this.onChanged,
    required this.onReset,
  });
  final WorkoutMetricSettings settings;
  final Set<String> visible;
  final ValueChanged<WorkoutMetricSettings> onChanged;
  final Set<String> Function() onReset;
  @override
  State<_CustomizeMetrics> createState() => _CustomizeMetricsState();
}

class _CustomizeMetricsState extends State<_CustomizeMetrics> {
  late List<String> _order = List.of(widget.settings.order);
  late Set<String> _visible = Set.of(widget.visible);
  late bool _usesDefaultVisibility = widget.settings.visible == null;
  // Serialize writes so quick taps cannot persist an older state last.
  Future<void> _pendingSave = Future.value();

  void _save({bool visibilityChanged = false}) {
    if (visibilityChanged) _usesDefaultVisibility = false;
    final settings = WorkoutMetricSettings(
      order: _order,
      visible: _usesDefaultVisibility ? null : _visible,
    );
    widget.onChanged(settings);
    _pendingSave = _pendingSave.then(
      (_) => WorkoutMetricPreferences.save(settings),
    );
  }

  void _move(int from, int to) {
    setState(() => _order.insert(to, _order.removeAt(from)));
    _save();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: MediaQuery.sizeOf(context).height * .85,
    child: Column(
      children: [
        Expanded(
          child: ReorderableListView.builder(
            header: const Column(
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Text(
                    'Customize metrics',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    'Choose what appears in the Classic bar. Recording and workout controls stay the same.',
                  ),
                ),
              ],
            ),
            buildDefaultDragHandles: false,
            itemCount: _order.length,
            onReorderItem: _move,
            itemBuilder: (context, index) {
              final label = _order[index];
              final selected = _visible.contains(label);
              return Row(
                key: ValueKey('customize-$label'),
                children: [
                  Checkbox(
                    semanticLabel: 'Show $label',
                    value: selected,
                    onChanged: selected && _visible.length == 1
                        ? null
                        : (show) {
                            setState(() {
                              show!
                                  ? _visible.add(label)
                                  : _visible.remove(label);
                            });
                            _save(visibilityChanged: true);
                          },
                  ),
                  Expanded(child: Text(label)),
                  IconButton(
                    tooltip: 'Move $label earlier',
                    onPressed: index == 0
                        ? null
                        : () => _move(index, index - 1),
                    icon: const Icon(Icons.arrow_upward, size: 20),
                  ),
                  IconButton(
                    tooltip: 'Move $label later',
                    onPressed: index == _order.length - 1
                        ? null
                        : () => _move(index, index + 1),
                    icon: const Icon(Icons.arrow_downward, size: 20),
                  ),
                  ReorderableDragStartListener(
                    index: index,
                    child: const Tooltip(
                      message: 'Drag to reorder',
                      child: ColoredBox(
                        color: Colors.transparent,
                        child: SizedBox(
                          width: 48,
                          height: 48,
                          child: Icon(Icons.drag_handle),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Wrap(
              spacing: 16,
              alignment: WrapAlignment.end,
              children: [
                TextButton(
                  onPressed: () {
                    setState(() {
                      _order = List.of(
                        WorkoutMetricPreferences.defaultMetricOrder,
                      );
                      _visible = Set.of(widget.onReset());
                      _usesDefaultVisibility = true;
                    });
                    _pendingSave = _pendingSave.then(
                      (_) => WorkoutMetricPreferences.reset(),
                    );
                  },
                  child: const Text('Reset to default'),
                ),
                FilledButton(
                  onPressed: () async {
                    await _pendingSave;
                    if (context.mounted) Navigator.pop(context);
                  },
                  child: const Text('Done'),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

class MetricBox extends StatelessWidget {
  final WorkoutMetric metric;
  final double width;
  final double height;
  final Color? valueColor;

  const MetricBox({
    super.key,
    required this.metric,
    this.width = 120,
    this.height = 68,
    this.valueColor,
  });

  Color get _accent => switch (metric.label) {
    'Power' => WorkoutVisuals.power,
    'Target' => WorkoutVisuals.gold,
    'Cadence' => WorkoutVisuals.cadence,
    'Heart Rate' => WorkoutVisuals.heartRate,
    _ => Colors.white,
  };

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '${metric.label}: ${metric.value} ${metric.unit ?? ''}',
      excludeSemantics: true,
      child: Container(
        width: width,
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: WorkoutVisuals.panel,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.white.withValues(alpha: .07)),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                metric.label.toUpperCase(),
                style: const TextStyle(
                  fontSize: 9,
                  letterSpacing: 1,
                  color: WorkoutVisuals.muted,
                ),
              ),
            ),
            const SizedBox(height: 3),
            Expanded(
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    metric.value,
                    key: ValueKey('metric-value-${metric.label}'),
                    style: TextStyle(
                      fontSize: 26,
                      height: 1,
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: valueColor ?? _accent,
                    ),
                  ),
                ),
              ),
            ),
            // Units get their own fixed row so they never shift the number.
            Text(
              metric.unit ?? '',
              style: const TextStyle(
                fontSize: 9,
                height: 1.2,
                color: WorkoutVisuals.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class WorkoutMetric {
  final String label;
  final String value;
  final String? unit;

  const WorkoutMetric({required this.label, required this.value, this.unit});

  factory WorkoutMetric.power({required int watts}) {
    return WorkoutMetric(label: 'Power', value: watts.toString(), unit: 'W');
  }

  factory WorkoutMetric.heartRate({required int bpm}) {
    return WorkoutMetric(
      label: 'Heart Rate',
      value: bpm.toString(),
      unit: 'BPM',
    );
  }

  factory WorkoutMetric.cadence({required int rpm}) {
    return WorkoutMetric(label: 'Cadence', value: rpm.toString(), unit: 'RPM');
  }

  factory WorkoutMetric.elapsedTime({required int seconds}) {
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    final remainingSeconds = seconds % 60;

    return WorkoutMetric(
      label: 'Elapsed Time',
      value:
          '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}:${remainingSeconds.toString().padLeft(2, '0')}',
    );
  }

  factory WorkoutMetric.remainingTime({
    required int totalSeconds,
    required int elapsedSeconds,
    required double workoutProgressSeconds,
    bool isUnlimited = false,
  }) {
    if (isUnlimited) {
      return const WorkoutMetric(label: 'Remaining Time', value: '--:--:--');
    }
    final remainingSeconds = totalSeconds - workoutProgressSeconds.round();
    final hours = remainingSeconds ~/ 3600;
    final minutes = (remainingSeconds % 3600) ~/ 60;
    final seconds = remainingSeconds % 60;

    return WorkoutMetric(
      label: 'Remaining Time',
      value:
          '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}',
    );
  }

  factory WorkoutMetric.speed({required double mph}) {
    return WorkoutMetric(
      label: 'Speed',
      value: mph.toStringAsFixed(1),
      unit: 'MPH',
    );
  }

  factory WorkoutMetric.distance({required double miles}) {
    return WorkoutMetric(
      label: 'Distance',
      value: miles.toStringAsFixed(2),
      unit: 'MI',
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WorkoutMetric &&
          runtimeType == other.runtimeType &&
          label == other.label &&
          value == other.value &&
          unit == other.unit;

  @override
  int get hashCode => label.hashCode ^ value.hashCode ^ unit.hashCode;
}
