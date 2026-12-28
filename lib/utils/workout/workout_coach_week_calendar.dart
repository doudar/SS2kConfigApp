import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../services/intervals_service.dart';
import '../../services/intervals_workout_converter.dart';
import '../../services/rider_profiles.dart';
import 'workout_coach_week_forecast.dart';
import 'workout_lobby_choice.dart';

typedef WeekCalendar = Map<DateTime, List<WorkoutLobbyChoice>>;

String _isoDay(DateTime date) => date.toIso8601String().substring(0, 10);

/// Use the athlete's local calendar dates, including across UTC midnight.
/// Cached results can appear immediately while the current week refreshes.
Stream<WeekCalendar> readCoachWeekCalendar({
  required String riderId,
  required String account,
  required DateTime now,
  int days = 7,
  bool cachedOnly = false,
  http.Client Function() createClient = http.Client.new,
}) async* {
  if (account == 'local' || account == '0' || account.isEmpty) return;
  final prefs = await RiderPreferences.open(riderId: riderId);
  final tokens = await IntervalsService.getStoredTokens(riderId: riderId);
  final token = tokens['accessToken'];
  if (token == null || token.isEmpty || tokens['athleteId'] != account) return;
  Future<bool> stillConnected() async {
    if (await RiderProfiles.activeId() != riderId) return false;
    final current = await IntervalsService.getStoredTokens(riderId: riderId);
    return current['accessToken'] == token && current['athleteId'] == account;
  }

  final key = '${IntervalsService.calendarCachePrefix}$account';
  final grants = tokens['scope']?.toUpperCase().split(RegExp(r'[,\s]+'));
  if (grants != null &&
      grants.any((g) => g.isNotEmpty) &&
      !grants.any((g) => g == 'CALENDAR:READ' || g == 'CALENDAR:WRITE')) {
    await prefs.remove(key);
    return;
  }
  final from = coachCalendarDate(now);
  final to = coachCalendarDate(now, days - 1);
  WeekCalendar calendarFrom(List rows) {
    final entries = <DateTime, List<WorkoutLobbyChoice>>{};
    for (final row in rows.whereType<Map>()) {
      try {
        final date = DateTime.parse(row['day'] as String);
        if (date.isBefore(from) || date.isAfter(to)) continue;
        final choice = WorkoutLobbyChoice(
          content: row['zwo'] as String,
          source: 'INTERVALS.ICU CALENDAR',
        );
        if (choice.workout.segments.isNotEmpty)
          (entries[date] ??= []).add(choice);
      } catch (_) {
        // Keep other scheduled rides when one entry cannot be loaded.
      }
    }
    return entries;
  }

  var showedCached = false;
  try {
    final cached = jsonDecode(prefs.getString(key) ?? '{}') as Map;
    if (cached['rows'] is List && cached['updated'] is int) {
      final age = now.difference(
        DateTime.fromMillisecondsSinceEpoch(cached['updated'] as int),
      );
      if (!age.isNegative && age <= const Duration(days: 2)) {
        showedCached = true;
        yield calendarFrom(cached['rows'] as List);
        if (cached['from'] == _isoDay(from) &&
            (cached['to'] as String? ?? _isoDay(coachCalendarDate(from, 6)))
                    .compareTo(_isoDay(to)) >=
                0 &&
            age < const Duration(minutes: 15))
          return;
      }
    }
  } catch (_) {
    // A previous or incomplete snapshot can be refreshed from the calendar.
  }

  // The stream may have been paused at the cached result during a disconnect.
  if (cachedOnly || (showedCached && !await stillConnected())) return;
  final client = createClient();
  try {
    final url = Uri.https('intervals.icu', '/api/v1/athlete/$account/events', {
      'oldest': _isoDay(from),
      'newest': _isoDay(to),
      'category': 'WORKOUT',
      'ext': 'zwo',
    });
    final response = await client
        .get(url, headers: {'Authorization': 'Bearer $token'})
        .timeout(const Duration(seconds: 8));
    // A response belongs to the requesting rider, even after a profile switch.
    if (await IntervalsService.handleAuthorizationResponse(
      response,
      riderId: riderId,
      accessToken: token,
    )) {
      yield {};
      return;
    }
    if (!await stillConnected()) return;
    if (response.statusCode == 403) {
      await prefs.remove(key);
      yield {};
      return;
    }
    if (response.statusCode != 200) return;
    final rows = <Map<String, String>>[];
    for (final event
        in (jsonDecode(utf8.decode(response.bodyBytes)) as List)
            .whereType<Map<String, dynamic>>()) {
      try {
        if (event['category'] != null && event['category'] != 'WORKOUT')
          continue;
        final day = (event['start_date_local'] as String).substring(0, 10);
        final encoded = event['workout_file_base64'];
        final file = encoded is String && encoded.isNotEmpty
            ? utf8.decode(base64Decode(encoded))
            : null;
        final document = {...event, if (file != null) 'workout_file': file};
        if (!IntervalsService.isRideWorkoutEvent(document)) continue;
        final zwo =
            file ?? IntervalsWorkoutConverter.convertEventToZwo(document);
        if (zwo != null) rows.add({'day': day, 'zwo': zwo});
      } catch (_) {
        // Other sport downloads or malformed events must not hide the week.
      }
    }
    final fresh = calendarFrom(rows);
    await prefs.setString(
      key,
      jsonEncode({
        'from': _isoDay(from),
        'to': _isoDay(to),
        'updated': now.millisecondsSinceEpoch,
        'rows': rows,
      }),
    );
    yield fresh;
  } catch (_) {
    // Offline riders keep the last usable calendar plus the local forecast.
  } finally {
    client.close();
  }
}
