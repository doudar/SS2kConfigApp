import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/services/rider_profiles.dart';
import 'package:ss2kconfigapp/utils/workout/workout_lobby_choice.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'daily pick covers the full playable library of the selected rider',
    () async {
      String ride(String name) =>
          '<workout_file><name>$name</name><workout><FreeRide Duration="600"/></workout></workout_file>';
      final files = {
        'assets/workout_library/Unfeatured.zwo': ride('Unfeatured'),
        'assets/workout_library/Nested/Climb.zwo': ride('Hill ride'),
        'assets/workout_library/Corrupt.zwo': '<invalid',
      };
      binding.defaultBinaryMessenger.setMockMessageHandler('flutter/assets', (
        message,
      ) async {
        final path = utf8.decode(
          message!.buffer.asUint8List(
            message.offsetInBytes,
            message.lengthInBytes,
          ),
        );
        if (path == 'AssetManifest.bin') {
          return const StandardMessageCodec().encodeMessage({
            for (final key in files.keys)
              key: [
                {'asset': key},
              ],
          });
        }
        final content = files[path];
        return content == null
            ? null
            : ByteData.sublistView(Uint8List.fromList(utf8.encode(content)));
      });
      addTearDown(
        () => binding.defaultBinaryMessenger.setMockMessageHandler(
          'flutter/assets',
          null,
        ),
      );
      SharedPreferences.setMockInitialValues({
        for (final rider in ['primary', 'other'])
          RiderProfiles.keyFor(rider, 'saved_workouts'): jsonEncode([
            {'name': "Anthony's Mix", 'content': ride("Anthony's Mix")},
            {'name': rider, 'content': ride(rider)},
          ]),
      });
      final day = DateTime(2026, 11, 30);
      for (final rider in ['primary', 'other']) {
        Future<String?> pick(DateTime d) async =>
            (await WorkoutLobbyChoice.randomLibraryWorkout(
              riderId: rider,
              day: d,
            ))?.name;
        expect(await pick(day), await pick(day.add(const Duration(hours: 8))));
        final names = <String?>{};
        for (var i = 0; i < 48; i++) {
          names.add(await pick(DateTime(day.year, day.month, day.day + i)));
        }
        expect(names, {"Anthony's Mix", rider, 'Unfeatured', 'Hill ride'});
      }
    },
  );
}
