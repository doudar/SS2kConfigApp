import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/services/intervals_service.dart';
import 'package:ss2kconfigapp/services/intervals_workout_converter.dart';
import 'package:ss2kconfigapp/utils/workout/workout_parser.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final fallback in [false, true]) {
    test(
      'calendar requests resolved power, legacy date fallback: $fallback',
      () async {
        SharedPreferences.setMockInitialValues({
          'intervals_access_token': 'synthetic-test-token',
          'intervals_athlete_id': 'synthetic-test-athlete',
          'intervals_scope': 'CALENDAR:READ',
        });
        final requests = <Uri>[];
        final event = {
          'name': 'Synthetic cooldown',
          'type': 'Ride',
          'workout_doc': {
            'ftp': 174,
            'steps': [
              {
                'duration': 240,
                'ramp': true,
                'power': {'start': 3, 'end': 1, 'units': 'power_zone'},
                '_power': {'start': 157, 'end': 76},
              },
            ],
          },
        };
        await http.runWithClient(
          () async {
            final events = await IntervalsService.getTodaysWorkouts(
              reportFailure: true,
            );
            final xml = IntervalsWorkoutConverter.convertEventToZwo(
              events.single,
            );
            final ramp = WorkoutParser.parseZwoFile(xml!).segments.single;
            expect(ramp.getPowerAtTime(0) * 174, closeTo(157, .01));
            expect(ramp.getPowerAtTime(120) * 174, closeTo(116.5, .01));
            expect(ramp.getPowerAtTime(240) * 174, closeTo(76, .01));
          },
          () => MockClient((request) async {
            requests.add(request.url);
            expect(request.url.queryParameters['resolve'], 'true');
            if (fallback && requests.length == 1) return http.Response('', 404);
            return http.Response(jsonEncode([event]), 200);
          }),
        );
        expect(requests, hasLength(fallback ? 2 : 1));
        expect(requests.first.queryParameters['category'], 'WORKOUT');
      },
    );
  }
}
