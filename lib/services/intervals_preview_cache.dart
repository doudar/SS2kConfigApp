import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// A browser preview belongs to the workout's graph, independent of its
/// display name, location, or the time the library was last checked.
class IntervalsPreviewCache {
  IntervalsPreviewCache(this.libraryKey);

  final String libraryKey;
  final _previews = <String, Uint8List?>{};
  final _pending = <String, Future<Uint8List?>>{};
  final _names = Expando<String>();

  Future<Directory> _directory() async {
    final root = await getApplicationCacheDirectory();
    return Directory('${root.path}/intervals-previews-$libraryKey');
  }

  static Object? _ordered(Object? value) {
    if (value is List) return value.map(_ordered).toList();
    if (value is Map<String, dynamic>) {
      return SplayTreeMap<String, dynamic>.from(
        value.map((key, child) => MapEntry(key, _ordered(child))),
      );
    }
    return value;
  }

  static String _filename(Map<String, dynamic> workout) {
    final doc = workout['workout_doc'];
    final source = jsonEncode([
      _ordered(doc ?? workout['workout_file']),
      if (doc is Map && (doc['duration'] == null || doc['duration'] == 0))
        workout['moving_time'] ??
            workout['planned_duration'] ??
            workout['duration'],
    ]);
    return 'v1-${sha256.convert(utf8.encode(source))}.png';
  }

  Future<Uint8List?> get(
    Map<String, dynamic> workout,
    Future<Uint8List?> Function() render,
  ) async {
    // The browser keeps the same document until the snapshot changes.
    final name = _names[workout] ??= _filename(workout);
    if (_previews.containsKey(name)) return _previews[name];
    final pending = _pending[name] ??= _readOrRender(name, render);
    try {
      final bytes = await pending;
      if (identical(_pending[name], pending)) _previews[name] = bytes;
      return bytes;
    } finally {
      if (identical(_pending[name], pending)) _pending.remove(name);
    }
  }

  Future<Uint8List?> _readOrRender(
    String name,
    Future<Uint8List?> Function() render,
  ) async {
    File? file;
    try {
      file = File('${(await _directory()).path}/$name');
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        final data = ByteData.sublistView(bytes);
        // Check both the PNG signature and IEND before reusing a file.
        if (bytes.length >= 20 &&
            data.getUint32(0) == 0x89504e47 &&
            data.getUint32(bytes.length - 8) == 0x49454e44) {
          return bytes;
        }
      }
    } catch (_) {
      // A missing or unreadable cache doesn't prevent rendering.
    }
    final bytes = await render();
    if (bytes == null || file == null || !_pending.containsKey(name)) {
      return bytes;
    }
    try {
      await file.parent.create(recursive: true);
      if (_pending.containsKey(name)) await file.writeAsBytes(bytes);
    } catch (_) {
      // Keep the rendered image in memory when disk storage is unavailable.
    }
    return bytes;
  }

  static Set<String> _filenames(List<dynamic> folders) {
    final names = <String>{};
    void visit(List rows) {
      for (final row in rows.whereType<Map<String, dynamic>>()) {
        if (row['workout_doc'] != null || row['workout_file'] != null) {
          names.add(_filename(row));
        }
        if (row['children'] is List) visit(row['children']);
      }
    }

    visit(folders);
    return names;
  }

  /// Only sweep when a different library replaces the previous snapshot.
  Future<void> retain(List<dynamic> folders) async {
    try {
      final directory = await _directory();
      final onDisk = await directory.exists();
      if (!onDisk && _previews.isEmpty) return;
      final names = folders.isEmpty
          ? <String>{}
          : await compute(_filenames, folders);
      _previews.removeWhere((name, _) => !names.contains(name));
      _pending.removeWhere((name, _) => !names.contains(name));
      if (!onDisk) return;
      await for (final file in directory.list(followLinks: false)) {
        if (file is File && !names.contains(file.uri.pathSegments.last)) {
          await file.delete();
        }
      }
      if (names.isEmpty) await directory.delete();
    } catch (_) {
      // Cleanup is best effort. Content keys prevent stale previews being reused.
    }
  }

  Future<void> clear() {
    _previews.clear();
    _pending.clear();
    return retain(const []);
  }
}
