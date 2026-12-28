import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ss2kconfigapp/services/intervals_service.dart';
import 'package:ss2kconfigapp/services/rider_profiles.dart';

/// Complete a synthetic OAuth login for the active rider.
Future<void> connectIntervals({
  required String accessToken,
  required String athleteId,
  String? scope,
  String? refreshToken,
}) async {
  final state = await RiderProfiles.beginAuthorization(
    'intervals',
    await RiderProfiles.activeId(),
  );
  final connected = await http.runWithClient(
    () => IntervalsService.handleAuthCallback('code', state: state),
    () => MockClient(
      (_) async => http.Response(
        jsonEncode({
          'access_token': accessToken,
          'athlete_id': athleteId,
          if (scope != null) 'scope': scope,
          if (refreshToken != null) 'refresh_token': refreshToken,
        }),
        200,
      ),
    ),
  );
  expect(connected, isTrue);
}
