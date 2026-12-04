class IntervalsWorkoutConverter {
  /// Preview/estimation callers can ignore an unimportable workout.
  static String? convertEventToZwo(Map<String, dynamic> workout) {
    try {
      return importEventToZwo(workout);
    } catch (_) {
      return null;
    }
  }

  /// Interactive import callers must show the reason before changing selection.
  static String importEventToZwo(Map<String, dynamic> workout) {
    final workoutDoc = workout['workout_doc'];
    final workoutFile = workout['workout_file'];
    if (workoutDoc == null && workoutFile == null) {
      _reject('Workout', 'No structured workout or ZWO file is available.');
    }
    if (workoutDoc != null &&
        (workoutDoc is! Map || workoutDoc.keys.any((key) => key is! String))) {
      _reject('Workout', 'The structured workout document is invalid.');
    }
    final doc = workoutDoc is Map
        ? Map<String, dynamic>.from(workoutDoc)
        : <String, dynamic>{'workout_file': workoutFile};
    doc['name'] ??= workout['name'];
    doc['description'] ??= workout['description'];
    // Preserve deliberate no-step free rides and their scheduled duration.
    if (doc['duration'] == null || doc['duration'] == 0) {
      doc['duration'] =
          workout['moving_time'] ??
          workout['planned_duration'] ??
          workout['duration'] ??
          doc['duration'];
    }
    try {
      return convertToZwo(doc);
    } on FormatException {
      rethrow;
    } catch (_) {
      _reject('Workout', 'The structured workout contains invalid fields.');
    }
  }

  static Never _reject(String location, String reason) {
    throw FormatException(
      '$location: $reason '
      'Use timed power steps or a timed free ride in Intervals.icu, then re-import.',
    );
  }

  static int _seconds(dynamic raw, {bool allowZero = false}) {
    final value = _toNum(raw);
    if (value == null ||
        !value.isFinite ||
        value < 0 ||
        (!allowZero && value == 0) ||
        value != value.roundToDouble()) {
      throw const FormatException('A valid whole-second duration is required.');
    }
    return value.toInt();
  }

  static void _validateStepSemantics(
    Map<String, dynamic> step,
    String location,
  ) {
    for (final flag in ['maxeffort', 'freeride', 'ramp', 'until_lap_press']) {
      if (step[flag] != null && step[flag] is! bool) {
        _reject(location, 'The $flag flag is invalid.');
      }
    }
    if (step['maxeffort'] == true) {
      _reject(location, 'Max-effort steps are not supported by this importer.');
    }
    if (step['until_lap_press'] == true) {
      _reject(location, 'Until-lap steps are not supported by this importer.');
    }
    if (step['distance'] != null) {
      final distance = _toNum(step['distance']);
      if (distance == null || !distance.isFinite || distance < 0) {
        _reject(location, 'The distance is invalid.');
      }
      if (distance > 0) {
        _reject(
          location,
          'Distance-based steps are not supported by this importer.',
        );
      }
    }
  }

  /// Converts an Intervals.icu workout document to ZWO format for the workout controller
  static String convertToZwo(Map<String, dynamic> workoutDoc) {
    final workoutFile = workoutDoc['workout_file'];

    if (workoutFile is String) {
      // If it's already a ZWO file, return as-is
      if (workoutFile.trim().startsWith('<')) {
        return workoutFile;
      }
    }

    // If it's structured data, convert to ZWO format
    final description = workoutDoc['description'] ?? '';
    final name = _deriveWorkoutName(workoutDoc, description);
    final target = workoutDoc['target']?.toString().toUpperCase();
    if (target != null && !['POWER', 'W', 'AUTO', 'A'].contains(target)) {
      _reject(
        'Workout',
        'The primary target must be power; HR, pace and unknown targets are unsupported.',
      );
    }
    final steps = workoutDoc['steps'] ?? [];
    if (steps is! List) {
      _reject('Workout', 'The steps must be a list.');
    }

    // Attempt to find FTP in multiple locations
    num? ftp = _toNum(workoutDoc['ftp']);
    if (ftp == null && workoutDoc['sportSettings'] is Map) {
      ftp = _toNum(workoutDoc['sportSettings']['ftp']);
    }

    // Debug print
    print('IntervalsConverter: Converting "$name". Found FTP: $ftp');

    final buffer = StringBuffer();
    buffer.writeln('<?xml version="1.0" encoding="UTF-8"?>');
    buffer.writeln('<workout_file>');
    buffer.writeln('  <author>Intervals.icu</author>');
    buffer.writeln('  <name>${_escapeXml(name)}</name>');
    buffer.writeln(
      '  <description>${_escapeXml(description.toString())}</description>',
    );
    buffer.writeln('  <sportType>bike</sportType>');
    buffer.writeln('  <tags/>');
    buffer.writeln('  <workout>');

    _emitSteps(buffer, steps, ftp: ftp);

    // An absent/empty list intentionally represents a free ride. Malformed
    // lists and unsupported workout semantics must never become this default.
    if (steps.isEmpty) {
      _validateStepSemantics(workoutDoc, 'Workout');
      if (workoutDoc['power'] != null ||
          workoutDoc['hr'] != null ||
          workoutDoc['pace'] != null ||
          workoutDoc['ramp'] == true ||
          workoutFile != null) {
        _reject('Workout', 'No supported timed steps are available.');
      }
      int duration;
      try {
        duration = _seconds(workoutDoc['duration'] ?? 0, allowZero: true);
      } on FormatException catch (error) {
        _reject('Workout', error.message);
      }
      buffer.writeln('    <FreeRide Duration="$duration"/>');
    }
    buffer.writeln('  </workout>');
    buffer.writeln('</workout_file>');

    return buffer.toString();
  }

  static void _emitSteps(
    StringBuffer buffer,
    List steps, {
    num? ftp,
    String parent = '',
  }) {
    for (var index = 0; index < steps.length; index++) {
      final location = parent.isEmpty
          ? 'Step ${index + 1}'
          : '$parent.${index + 1}';
      final raw = steps[index];
      if (raw is! Map || raw.keys.any((key) => key is! String)) {
        _reject(location, 'The step is not a supported object.');
      }
      final step = Map<String, dynamic>.from(raw);
      _validateStepSemantics(step, location);
      if (step['steps'] != null) {
        final children = step['steps'];
        if (children is! List || children.isEmpty) {
          _reject(location, 'A repeat group must contain supported steps.');
        }
        if (step['power'] != null ||
            step['freeride'] == true ||
            step['ramp'] == true) {
          _reject(
            location,
            'A repeat group cannot also define its own power step.',
          );
        }
        final rawRepeat =
            step['reps'] ?? step['repeat'] ?? step['repeats'] ?? step['count'];
        int reps;
        try {
          reps = _seconds(rawRepeat ?? 1);
          if (step['duration'] != null)
            _seconds(step['duration'], allowZero: true);
        } on FormatException {
          _reject(location, 'The repeat count or group duration is invalid.');
        }
        for (var i = 0; i < reps; i++) {
          _emitSteps(buffer, children, ftp: ftp, parent: location);
        }
      } else {
        if ([
          'reps',
          'repeat',
          'repeats',
          'count',
        ].any((key) => step[key] != null)) {
          _reject(location, 'A repeat count requires nested steps.');
        }
        try {
          _convertSingleStep(buffer, step, ftp: ftp);
        } on FormatException catch (error) {
          _reject(location, error.message);
        } catch (_) {
          _reject(location, 'The step contains invalid or unsupported fields.');
        }
      }
    }
  }

  static num? _toNum(dynamic v) {
    if (v is num) return v;
    if (v is String) return num.tryParse(v);
    return null;
  }

  static void _convertSingleStep(
    StringBuffer buffer,
    Map<String, dynamic> step, {
    num? ftp,
  }) {
    final duration = _seconds(step['duration'] ?? step['length']);

    final cadence = _extractCadence(step['cadence']);

    final text = step['text']?.toString();
    final textOffset = _toNum(step['text_offset'])?.toInt() ?? 0;
    final textDuration = _toNum(step['text_duration'])?.toInt() ?? 10;

    if (step['freeride'] == true) {
      final freeRideText = _buildTextEventMessage(
        baseText: text,
        durationSeconds: duration,
        isFreeRide: true,
        cadenceRpm: cadence,
      );
      _writeSegmentElement(
        buffer,
        'FreeRide',
        ' Duration="$duration"${cadence != null ? ' Cadence="${cadence.toInt()}"' : ''}',
        _buildTextEventXml(freeRideText, textOffset, textDuration),
      );
      return;
    }

    // Intervals.icu step may have a nested 'power' map or explicit values.
    num? start;
    num? end;
    num? value;
    String? units;

    final power = step['power'];
    if (power is Map) {
      final pMap = power;
      start = _toNum(pMap['start'] ?? pMap['low']);
      end = _toNum(pMap['end'] ?? pMap['high']);
      value = _toNum(pMap['value'] ?? pMap['target']);
      units = pMap['units']?.toString();
    } else if (power is num || power is String) {
      value = _toNum(power);
    }

    // Legacy fields fallback
    start ??= _toNum(step['power_low']);
    end ??= _toNum(step['power_high']);
    value ??= _toNum(step['power']);

    if (power != null && power is! Map && power is! num && power is! String) {
      throw const FormatException('The power target has an unsupported shape.');
    }
    // Zone identifiers (including custom zone strings) are not FTP fractions.
    // Only Intervals can resolve them using the athlete's zone definitions.
    final normalizedUnits = units?.trim().toLowerCase();
    final isPowerZone = normalizedUnits?.replaceAll('_', '') == 'powerzone';
    final needsFtp = isPowerZone || normalizedUnits == 'w';
    if (!isPowerZone) {
      final fields = power is Map ? power : {'value': power};
      for (final raw in [
        for (final key in ['start', 'low', 'end', 'high', 'value', 'target'])
          fields[key],
        step['power_low'],
        step['power_high'],
      ]) {
        if (raw == null) continue;
        final number = _toNum(raw);
        if (number == null || !number.isFinite || number < 0) {
          throw const FormatException(
            'The power target must contain valid nonnegative numbers.',
          );
        }
      }
    }
    if (needsFtp && (ftp == null || !ftp.isFinite || ftp <= 0)) {
      throw const FormatException('Power targets require a valid workout FTP.');
    }
    if (isPowerZone) {
      final resolved = step['_power'];
      if (resolved is! Map) {
        throw const FormatException(
          'Intervals power zones are unresolved. Refresh the workout.',
        );
      }
      // Replace the whole target atomically: never mix watts and zone indexes
      // when just one of the resolved endpoints is missing or malformed.
      start = _toNum(resolved['start'] ?? resolved['low']);
      end = _toNum(resolved['end'] ?? resolved['high']);
      value = _toNum(resolved['value'] ?? resolved['target']);
      for (final key in ['start', 'low', 'end', 'high', 'value', 'target']) {
        if (resolved[key] != null) {
          final watts = _toNum(resolved[key]);
          if (watts == null || !watts.isFinite || watts < 0) {
            throw const FormatException('Intervals resolved power is invalid.');
          }
        }
      }
      if (step['ramp'] != true &&
          !((start != null && end != null) || value != null)) {
        throw const FormatException(
          'Intervals resolved steady power is incomplete.',
        );
      }
    }
    if ((start == null) != (end == null)) {
      throw const FormatException('Both power range endpoints are required.');
    }
    if (value == null && (start == null || end == null)) {
      throw const FormatException(
        'A numeric power target or explicit free-ride step is required; HR/pace-only steps are unsupported.',
      );
    }
    if (step['ramp'] == true && (start == null || end == null)) {
      throw const FormatException('Intervals ramp endpoints are incomplete.');
    }
    for (final target in [start, end, value]) {
      if (target != null && (!target.isFinite || target < 0)) {
        throw const FormatException('Intervals power target is invalid.');
      }
    }

    double scale(num v) {
      if (needsFtp) {
        final fraction = v / ftp!;
        if (!fraction.isFinite) {
          throw const FormatException('Intervals power fraction is invalid.');
        }
        return fraction;
      }
      // Intervals documents percentages as 50 for 50%, including legacy
      // unitless fields. ZWO stores fractions. Do not clamp sprint targets.
      if (normalizedUnits == null || normalizedUnits == '%ftp') {
        return v / 100.0;
      }
      throw FormatException('Unsupported Intervals power units: $units');
    }

    final isRamp = step['ramp'] == true;
    if (isRamp) {
      // Emit a Ramp block with fractional FTP targets
      final low = scale(start!);
      final high = scale(end!);
      final rampText = _buildTextEventMessage(
        baseText: text,
        durationSeconds: duration,
        isRamp: true,
        rampLowFraction: low,
        rampHighFraction: high,
        cadenceRpm: cadence,
      );
      _writeSegmentElement(
        buffer,
        'Ramp',
        ' Duration="$duration" PowerLow="$low" PowerHigh="$high"${cadence != null ? ' Cadence="${cadence.toInt()}"' : ''}',
        _buildTextEventXml(rampText, textOffset, textDuration),
      );
      return;
    }

    // Steady state: if both start & end provided but not ramp, use average as per Intervals.icu convention.
    num? avg;
    if (start != null && end != null) {
      avg = (start + end) / 2.0;
    }
    final steadyVal = avg ?? value!;

    final steadyFraction = scale(steadyVal);
    final steadyText = _buildTextEventMessage(
      baseText: text,
      durationSeconds: duration,
      steadyFraction: steadyFraction,
      cadenceRpm: cadence,
    );

    _writeSegmentElement(
      buffer,
      'SteadyState',
      ' Duration="$duration" Power="$steadyFraction"${cadence != null ? ' Cadence="${cadence.toInt()}"' : ''}',
      _buildTextEventXml(steadyText, textOffset, textDuration),
    );
  }

  static void _writeSegmentElement(StringBuffer buffer, String tagName, String attributes, String? textEventXml) {
    if (textEventXml != null) {
      buffer.writeln('    <$tagName$attributes>');
      buffer.writeln(textEventXml);
      buffer.writeln('    </$tagName>');
    } else {
      buffer.writeln('    <$tagName$attributes/>' );
    }
  }

  static String _escapeXml(String input) {
    return input
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }
  
  static String _deriveWorkoutName(Map<String, dynamic> doc, String? description) {
    final preferredKeys = ['name', 'title', 'workoutName'];
    for (final key in preferredKeys) {
      final value = doc[key];
      if (value is String && value.trim().isNotEmpty) {
        return value.trim();
      }
    }

    if (description != null && description.trim().isNotEmpty) {
      final trimmed = description.trim();
      final delimiterIndex = trimmed.indexOf(':');
      if (delimiterIndex > 0) {
        final candidate = trimmed.substring(0, delimiterIndex).trim();
        if (candidate.isNotEmpty) {
          return candidate;
        }
      }

      final firstLine = trimmed.split(RegExp(r'[\r\n]')).first.trim();
      if (firstLine.isNotEmpty) {
        return firstLine.length > 80 ? firstLine.substring(0, 80).trim() : firstLine;
      }
    }

    return 'Intervals.icu Workout';
  }


  /// Extracts basic workout info from Intervals.icu event
  static Map<String, dynamic> extractWorkoutInfo(Map<String, dynamic> event) {
    return {
      'name': event['name'] ?? 'Intervals.icu Workout',
      'description': event['description'] ?? '',
      'duration': event['planned_duration'] ?? 0,
      'tss': event['planned_tss'] ?? 0,
      'if': event['planned_if'] ?? 0,
    };
  }

  static double? _extractCadence(dynamic cadenceField) {
    if (cadenceField == null) return null;
    if (cadenceField is num) return cadenceField.toDouble();
    if (cadenceField is String) return double.tryParse(cadenceField);
    if (cadenceField is Map) {
      final value = cadenceField['value'];
      if (value is num) return value.toDouble();
      if (value is String) return double.tryParse(value);
    }
    return null;
  }

  static String? _buildTextEventMessage({
    String? baseText,
    required int durationSeconds,
    bool isRamp = false,
    bool isFreeRide = false,
    double? rampLowFraction,
    double? rampHighFraction,
    double? steadyFraction,
    double? cadenceRpm,
  }) {
    final List<String> summaryParts = [];
    final durationLabel = _formatDurationLabel(durationSeconds);
    if (durationLabel != null) {
      summaryParts.add(durationLabel);
    }

    if (isRamp && rampLowFraction != null && rampHighFraction != null) {
      summaryParts.add('ramp ${_formatPercent(rampLowFraction)}-${_formatPercent(rampHighFraction)}% ftp');
    } else if (isFreeRide) {
      summaryParts.add('free ride');
    } else if (steadyFraction != null) {
      summaryParts.add('${_formatPercent(steadyFraction)}% ftp');
    }

    if (cadenceRpm != null) {
      summaryParts.add('${cadenceRpm.round()}rpm');
    }

    final trimmedBase = baseText?.trim() ?? '';

    if (summaryParts.isEmpty) {
      return trimmedBase.isEmpty ? null : trimmedBase;
    }

    final summaryText = summaryParts.join(' ');
    final summaryNeedsPeriod = summaryText.isNotEmpty && !_endsWithTerminal(summaryText);
    final summaryWithPunctuation = summaryText.isEmpty
        ? ''
        : summaryNeedsPeriod
            ? '$summaryText.'
            : summaryText;

    if (trimmedBase.isEmpty) {
      return summaryWithPunctuation.isEmpty ? null : summaryWithPunctuation;
    }

    final separator = trimmedBase.endsWith(' ') ? '' : ' ';
    final baseNeedsSpace = summaryWithPunctuation.isNotEmpty;
    final combined = baseNeedsSpace
        ? trimmedBase + separator + summaryWithPunctuation
        : trimmedBase;

    if (_endsWithTerminal(combined)) {
      return combined;
    }

    return '$combined.';
  }

  static String? _formatDurationLabel(int seconds) {
    if (seconds <= 0) return null;
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    final secs = seconds % 60;

    final buffer = StringBuffer();
    if (hours > 0) buffer.write('${hours}hr');
    if (minutes > 0) buffer.write('${minutes}min');
    if (secs > 0 || buffer.isEmpty) buffer.write('${secs}sec');
    return buffer.toString();
  }

  static String _formatPercent(double fraction) {
    final percent = (fraction * 100).clamp(-1000.0, 10000.0);
    final rounded = percent.round();
    return rounded.toString();
  }

  static bool _endsWithTerminal(String value) {
    if (value.isEmpty) return false;
    const terminals = ['.', '!', '?'];
    return terminals.any((terminal) => value.trim().endsWith(terminal));
  }

  static String? _buildTextEventXml(String? message, int offset, int duration) {
    if (message == null || message.trim().isEmpty) return null;
    return '      <textevent timeoffset="$offset" message="${_escapeXml(message.trim())}" duration="$duration"/>';
  }
}
