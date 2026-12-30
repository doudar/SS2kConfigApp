import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'intervals_preview_cache.dart';

typedef WorkoutFolders = List<Map<String, dynamic>>;

/// One folder tree per rider and authorization. Store the original JSON in
/// app support storage so an offline ride survives temporary cache eviction.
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
  late final previews = IntervalsPreviewCache(key);
  Digest? _digest;
  bool _saved = false;
  WorkoutFolders? _folders;
  DateTime? _updated;
  Future<void>? _reading;
  bool _restored = false;
  Future<WorkoutFolders>? _refreshing;
  bool _invalidated = false;

  Future<File> _file() async {
    final directory = await getApplicationSupportDirectory();
    return File('${directory.path}/intervals-library-$key.json');
  }

  static (Digest, WorkoutFolders?) _decode((Uint8List, Digest?) input) {
    final (bytes, previous) = input;
    final digest = sha256.convert(bytes);
    if (digest == previous) return (digest, null);
    final value = jsonDecode(utf8.decode(bytes));
    if (value is! List || !value.every((row) => row is Map<String, dynamic>)) {
      throw const FormatException('Invalid Intervals.icu library');
    }
    return (digest, value.cast<Map<String, dynamic>>());
  }

  Future<void> _restore() async {
    try {
      final file = await _file();
      final updated = await file.lastModified();
      final (digest, folders) = await compute(_decode, (
        await file.readAsBytes(),
        null,
      ));
      _digest = digest;
      _saved = true;
      _folders = folders;
      _updated = updated;
    } catch (_) {
      // The OS may evict the file, or an old cache may be unreadable.
    }
  }

  Future<WorkoutFolders> read() async {
    if (!_restored) {
      await (_reading ??= _restore());
      _restored = true;
    }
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
        final input = (bytes, _digest);
        final (digest, folders) = bytes.length < 50 * 1024
            ? _decode(input)
            : await compute(_decode, input);
        if (_invalidated) return [];
        if (folders != null) {
          _digest = digest;
          _saved = false;
          _folders = folders;
          await previews.retain(folders);
        }
        if (_invalidated) return [];
        _updated = DateTime.now();
        try {
          final file = await _file();
          if (_saved && await file.exists()) {
            // Keep the tree and its derived coach candidates. Only the next
            // eligibility check depends on the time of this successful read.
            await file.setLastModified(_updated!);
            return _folders!;
          }
          await file.parent.create(recursive: true);
          final staging = File('${file.path}.tmp');
          await staging.writeAsBytes(bytes);
          if (_invalidated) {
            await staging.delete();
          } else {
            await staging.rename(file.path);
            _saved = true;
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
    _digest = null;
    _saved = false;
    _folders = null;
    _updated = null;
    await previews.clear();
    try {
      final file = await _file();
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Disk cache is optional.
    }
  }
}
