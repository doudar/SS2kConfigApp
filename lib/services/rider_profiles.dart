import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class RiderProfile {
  const RiderProfile(this.id, this.name, this.avatar);
  final String id, name;
  final int avatar;
}

class RiderHousehold {
  const RiderHousehold(this.riders, this.active, this.needsSetup);
  final List<RiderProfile> riders;
  final RiderProfile active;
  final bool needsSetup;
}

class RiderProfiles {
  static const primary = 'primary';
  static const _householdKey = 'rider_household_v1';
  static const _initialRider = RiderProfile(primary, 'Rider 1', 0);
  static final changes = ValueNotifier<int>(0);
  static Future<void>? _writes;
  static final _random = Random.secure();
  static final _exchanges = <(String, String), String>{};

  static String _randomId() =>
      base64Url.encode(List<int>.generate(18, (_) => _random.nextInt(256)));

  static RiderHousehold _read(SharedPreferences prefs) {
    final encoded = prefs.getString(_householdKey);
    if (encoded == null) {
      return const RiderHousehold([_initialRider], _initialRider, true);
    }
    final row = jsonDecode(encoded) as Map;
    final riders = (row['riders'] as List)
        .map(
          (r) => RiderProfile(
            r['id'] as String,
            r['name'] as String,
            r['avatar'] as int,
          ),
        )
        .toList();
    return RiderHousehold(
      List.unmodifiable(riders),
      riders.firstWhere((r) => r.id == row['active']),
      row['setup'] != true,
    );
  }

  static Future<RiderHousehold> load() async =>
      _read(await SharedPreferences.getInstance());
  static Future<String> activeId() async => (await load()).active.id;

  // Existing files and keys belong to the first rider, without copying tokens or moving rides.
  static String keyFor(String riderId, String key) =>
      riderId == primary ? key : 'rider_${riderId}_$key';
  static Future<Directory> documents({String? riderId}) async {
    final id = riderId ?? await activeId();
    final root = await getApplicationDocumentsDirectory();
    return id == primary ? root : Directory('${root.path}/riders/$id');
  }

  static Future<RiderHousehold> _update(
    RiderHousehold Function(RiderHousehold) change,
  ) {
    final result = (_writes ?? Future<void>.value()).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      final next = change(_read(prefs));
      final success = await prefs.setString(
        _householdKey,
        jsonEncode({
          'active': next.active.id,
          'setup': !next.needsSetup,
          'riders': [
            for (final r in next.riders)
              {'id': r.id, 'name': r.name, 'avatar': r.avatar},
          ],
        }),
      );
      if (!success) throw StateError('Could not save rider profiles.');
      changes.value++;
      return next;
    });
    final pending = result.then<void>((_) {}, onError: (Object _) {});
    _writes = pending;
    pending.whenComplete(() {
      if (identical(_writes, pending)) _writes = null;
    });
    return result;
  }

  static RiderProfile _profile(String id, String name, int avatar) {
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed.length > 40 || avatar < 0 || avatar > 5) {
      throw ArgumentError(
        'Enter a rider name of 1–40 characters and choose an avatar.',
      );
    }
    return RiderProfile(id, trimmed, avatar);
  }

  static Future<RiderHousehold> create(String name, int avatar) => _update((h) {
    final rider = _profile(_randomId(), name, avatar);
    return RiderHousehold([...h.riders, rider], rider, false);
  });

  static Future<RiderHousehold> update(String id, String name, int avatar) =>
      _update((h) {
        if (!h.riders.any((r) => r.id == id))
          throw ArgumentError('Unknown rider');
        final rider = _profile(id, name, avatar);
        return RiderHousehold(
          [for (final r in h.riders) r.id == id ? rider : r],
          h.active.id == id ? rider : h.active,
          false,
        );
      });

  static Future<RiderHousehold> select(String id) => _update(
    (h) =>
        RiderHousehold(h.riders, h.riders.firstWhere((r) => r.id == id), false),
  );
  static Future<RiderHousehold> completeSetup() =>
      _update((h) => RiderHousehold(h.riders, h.active, false));

  // The phone browser can return after a rider switch or app restart.
  // A new attempt supersedes older callbacks for this provider on the device.
  static Future<String> beginAuthorization(
    String provider,
    String riderId,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final state = _randomId();
    _exchanges.remove((provider, riderId));
    final ok = await prefs.setString(
      'rider_oauth_$provider',
      jsonEncode({
        'state': state,
        'rider': riderId,
        'at': DateTime.now().millisecondsSinceEpoch,
      }),
    );
    if (!ok) throw StateError('Could not start authorization.');
    return state;
  }

  static Future<String?> takeAuthorization(
    String provider,
    String? state,
  ) async {
    if (state == null || state.isEmpty) return null;
    final prefs = await SharedPreferences.getInstance();
    final key = 'rider_oauth_$provider';
    final row = jsonDecode(prefs.getString(key) ?? '{}') as Map;
    if (row['state'] != state) return null;
    final rider = _read(prefs).active.id;
    final removed = prefs.remove(key);
    final elapsed = DateTime.now().millisecondsSinceEpoch - (row['at'] as int);
    final valid =
        row['rider'] == rider &&
        elapsed >= 0 &&
        elapsed <= const Duration(minutes: 30).inMilliseconds;
    if (valid) _exchanges[(provider, rider)] = state;
    await removed;
    return valid ? rider : null;
  }

  // A newer login or explicit disconnect can supersede an in-flight token exchange.
  static bool finishAuthorization(
    String provider,
    String riderId,
    String state,
  ) {
    final key = (provider, riderId);
    if (_exchanges[key] != state) return false;
    _exchanges.remove(key);
    return true;
  }

  static Future<bool> cancelAuthorization(
    String provider,
    RiderPreferences owner,
  ) async {
    _exchanges.remove((provider, owner.riderId));
    final key = 'rider_oauth_$provider';
    final row = jsonDecode(owner.prefs.getString(key) ?? '{}') as Map;
    return row['rider'] != owner.riderId || await owner.prefs.remove(key);
  }
}

/// Captures the rider once, so operations spanning awaits keep the same owner.
class RiderPreferences {
  RiderPreferences._(this.prefs, this.riderId);
  final SharedPreferences prefs;
  final String riderId;
  static Future<RiderPreferences> open({String? riderId}) async {
    final prefs = await SharedPreferences.getInstance();
    return RiderPreferences._(
      prefs,
      riderId ?? RiderProfiles._read(prefs).active.id,
    );
  }

  String key(String name) => RiderProfiles.keyFor(riderId, name);
  Object? get(String name) => prefs.get(key(name));
  Future<bool> setInt(String name, int value) => prefs.setInt(key(name), value);
  String? getString(String name) => prefs.getString(key(name));
  double? getDouble(String name) => prefs.getDouble(key(name));
  bool? getBool(String name) => prefs.getBool(key(name));
  Future<bool> setString(String name, String value) =>
      prefs.setString(key(name), value);
  Future<bool> setDouble(String name, double value) =>
      prefs.setDouble(key(name), value);
  Future<bool> setBool(String name, bool value) =>
      prefs.setBool(key(name), value);
  Future<bool> remove(String name) => prefs.remove(key(name));
}
