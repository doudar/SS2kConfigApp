import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

typedef WorkoutFolders = List<Map<String, dynamic>>;

/// One folder tree per rider and authorization. Store the original JSON in
/// app cache storage so a large library doesn't inflate every preferences write.
class IntervalsLibraryCache {
  IntervalsLibraryCache(
    String rider,
    String athlete,
    String token,
    String? scope,
  ) : key = sha256
          .convert(utf8.encode(jsonEncode([rider, athlete, token, scope])))
          .toString();

  final String key;
  WorkoutFolders? _folders;
  DateTime? _updated;
  Future<void>? _reading;
  Future<WorkoutFolders>? _refreshing;
  bool _invalidated = false;

  Future<File> _file() async {
    final directory = await getApplicationCacheDirectory();
    return File('${directory.path}/intervals-library-$key.json');
  }

  static WorkoutFolders _decode(Uint8List bytes) {
    final value = jsonDecode(utf8.decode(bytes));
    if (value is! List || !value.every((row) => row is Map<String, dynamic>)) {
      throw const FormatException('Invalid Intervals.icu library');
    }
    return value.cast<Map<String, dynamic>>();
  }

  Future<void> _restore() async {
    try {
      final file = await _file();
      final updated = await file.lastModified();
      final folders = await compute(_decode, await file.readAsBytes());
      _folders = folders;
      _updated = updated;
    } catch (_) {
      // The OS may evict the file, or an old cache may be unreadable.
    }
  }

  Future<WorkoutFolders> read() async {
    await (_reading ??= _restore());
    return _invalidated ? [] : _folders ?? [];
  }

  Future<WorkoutFolders> load({
    required Future<http.Response> Function() fetch,
    bool forceRefresh = false,
  }) async {
    await read();
    if (_invalidated) return [];
    final age = _updated == null ? null : DateTime.now().difference(_updated!);
    if (!forceRefresh &&
        age != null &&
        !age.isNegative &&
        age < const Duration(hours: 1)) {
      return _folders ?? [];
    }
    return _refreshing ??= _refresh(
      fetch,
    ).whenComplete(() => _refreshing = null);
  }

  Future<WorkoutFolders> _refresh(
    Future<http.Response> Function() fetch,
  ) async {
    try {
      final response = await fetch();
      if (_invalidated) return [];
      if (response.statusCode == 401 || response.statusCode == 403) {
        await _clear();
        return [];
      }
      if (response.statusCode == 200) {
        // Keep large folder trees off the UI isolate.
        final bytes = response.bodyBytes;
        final folders = bytes.length < 50 * 1024
            ? _decode(bytes)
            : await compute(_decode, bytes);
        if (_invalidated) return [];
        _folders = folders;
        _updated = DateTime.now();
        try {
          final file = await _file();
          await file.parent.create(recursive: true);
          final staging = File('${file.path}.tmp');
          await staging.writeAsBytes(bytes);
          if (_invalidated) {
            await staging.delete();
          } else {
            await staging.rename(file.path);
          }
        } catch (_) {
          // Still reuse the in-memory result if the cache isn't writable.
        }
      }
    } catch (_) {
      // A failed refresh must not replace or renew the last good tree.
    }
    return _invalidated ? [] : _folders ?? [];
  }

  Future<void> invalidate() async {
    _invalidated = true;
    await _clear();
  }

  Future<void> _clear() async {
    _folders = null;
    _updated = null;
    try {
      final file = await _file();
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Disk cache is optional.
    }
  }
}
