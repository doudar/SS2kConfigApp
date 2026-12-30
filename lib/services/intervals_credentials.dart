import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'rider_profiles.dart';

/// One protected record per rider, including the grant's account and scopes.
/// The non-secret link state prevents a fresh install from adopting an old
/// primary rider's keychain entry. Pending removals survive a locked keychain.
class IntervalsCredentials {
  IntervalsCredentials._(this.prefs);

  final RiderPreferences prefs;
  static const _state = 'intervals_connection_v1';
  static const _legacyKeys = {
    'accessToken': 'intervals_access_token',
    'refreshToken': 'intervals_refresh_token',
    'expiresAt': 'intervals_expires_at',
    'athleteId': 'intervals_athlete_id',
    'tokenType': 'intervals_token_type',
    'scope': 'intervals_scope',
  };
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: false, migrateWithBackup: true),
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
    ),
    mOptions: MacOsOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
    ),
  );
  String get _key => 'ss2k_intervals_v1_${prefs.riderId}';
  bool get revoked =>
      const {'reconnect', 'revoking'}.contains(prefs.getString(_state));
  bool get unlinked => prefs.getString(_state) != 'linked' && !_hasLegacy;
  bool get _hasLegacy =>
      _legacyKeys.values.any((key) => prefs.get(key) != null);

  // A phone can lock after sending a request. Remember only a fingerprint
  // in memory so the rejected grant can still be retired without a second
  // successful keychain read. Reconnecting replaces the fingerprint.
  static final _issued = <String, Digest>{};
  bool matches(String token) =>
      prefs.getString(_state) == 'linked' &&
      _issued[prefs.riderId] == sha256.convert(utf8.encode(token));

  // Serialize migration, replacement and compare-and-remove. Never hold this
  // queue while waiting for an HTTP response or the user's OAuth approval.
  static final _pending = <String, Future<void>>{};
  static Future<T> forRider<T>(
    String? riderId,
    Future<T> Function(IntervalsCredentials store) action,
  ) async {
    final prefs = await RiderPreferences.open(riderId: riderId);
    final id = prefs.riderId;
    final previous = _pending[id];
    final done = Completer<void>();
    _pending[id] = done.future;
    try {
      if (previous != null) await previous;
      return await action(IntervalsCredentials._(prefs));
    } finally {
      done.complete();
      if (_pending[id] == done.future) _pending.remove(id);
    }
  }

  /// Upgrade inactive riders too. A locked keychain must not prevent startup
  /// or cause the only copy of an existing authorization to be destroyed.
  static Future<void> migrateHousehold() async {
    try {
      for (final rider in (await RiderProfiles.load()).riders) {
        await forRider(rider.id, (store) async {
          final state = store.prefs.getString(_state);
          if (state == 'revoking' || state == 'disconnecting') {
            await store.clear(reconnect: state == 'revoking');
          } else if (store._hasLegacy) {
            await store.read();
          }
        });
      }
    } catch (_) {
      debugPrint(
        'Intervals.icu migration deferred until preferences are available.',
      );
    }
  }

  Future<void> _removeLegacy() async {
    await Future.wait([
      for (final key in _legacyKeys.values)
        if (prefs.get(key) != null) prefs.remove(key),
    ]);
  }

  Future<Map<String, String?>> read() async {
    try {
      final state = prefs.getString(_state);
      if (state == null) {
        if (!_hasLegacy) return const {};
        final legacy = {
          for (final entry in _legacyKeys.entries)
            entry.key: prefs.getString(entry.value),
        };
        if (legacy['accessToken']?.trim().isNotEmpty != true) {
          await _removeLegacy();
          return const {};
        }
        await save(legacy);
        return legacy;
      }
      // A crash after committing a migration must never resurrect old tokens.
      if (_hasLegacy) await _removeLegacy();
      if (state != 'linked') return const {};
      final value = await _storage.read(key: _key);
      if (value == null) return const {};
      final tokens = Map<String, String?>.from(jsonDecode(value) as Map);
      final token = tokens['accessToken'];
      if (token != null && token.trim().isNotEmpty) {
        _issued[prefs.riderId] = sha256.convert(utf8.encode(token));
        return tokens;
      }
    } catch (_) {
      // Never send credentials read from preferences when migration fails.
      debugPrint('Intervals.icu protected storage unavailable.');
    }
    return const {};
  }

  Future<void> save(Map<String, String?> tokens) async {
    final encoded = jsonEncode(tokens);
    await _storage.write(key: _key, value: encoded);
    if (await _storage.read(key: _key) != encoded ||
        !await prefs.setString(_state, 'linked')) {
      throw StateError('Could not save Intervals.icu authorization.');
    }
    _issued[prefs.riderId] = sha256.convert(
      utf8.encode(tokens['accessToken']!),
    );
    await _removeLegacy();
  }

  Future<void> clear({required bool reconnect}) async {
    // Stop use even if secure storage is temporarily locked during deletion.
    _issued.remove(prefs.riderId);
    await prefs.setString(_state, reconnect ? 'revoking' : 'disconnecting');
    await _removeLegacy();
    try {
      await _storage.delete(key: _key);
    } catch (_) {
      debugPrint('Intervals.icu protected storage cleanup deferred.');
      return;
    }
    if (reconnect) {
      await prefs.setString(_state, 'reconnect');
    } else {
      await prefs.remove(_state);
    }
  }
}
