import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:io' show Platform, HttpServer, InternetAddress, ContentType, HttpRequest;
import 'package:http/http.dart' as http;
import 'intervals_library_cache.dart';
import 'intervals_workout_converter.dart';
import '../utils/workout/workout_storage.dart';
import 'rider_profiles.dart';
import 'package:flutter/material.dart';
import '../widgets/workout_dialog.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:url_launcher/url_launcher.dart';
import '../config/env.dart';

class IntervalsService {
  /// Signals completed login/logout, including asynchronous mobile callbacks.
  static final connectionChanges = ValueNotifier<int>(0);
  static const String _baseUrl = 'https://intervals.icu/api/v1';
  static const String _authUrl = 'https://intervals.icu/oauth/authorize';
  static const String _tokenUrl = 'https://intervals.icu/api/oauth/token';
  static const String _redirectUri = 'smartspin2k://intervals_redirect';
  // Intervals accepts each resource once. WRITE already includes READ access.
  static const String _oauthScopes = 'ACTIVITY:WRITE,LIBRARY:READ,CALENDAR:READ,WELLNESS:READ';
  
  // Keys for storing tokens in SharedPreferences
  static const String _accessTokenKey = 'intervals_access_token';
  static const String _refreshTokenKey = 'intervals_refresh_token';
  static const String _expiresAtKey = 'intervals_expires_at';
  static const String _athleteIdKey = 'intervals_athlete_id';
  static const String _tokenTypeKey = 'intervals_token_type';
  static const String _scopeKey = 'intervals_scope';

  // Get stored tokens
  static Future<Map<String, String?>> getStoredTokens({String? riderId}) async {
    final prefs = await RiderPreferences.open(riderId: riderId);
    return {
      'accessToken': prefs.getString(_accessTokenKey),
      'refreshToken': prefs.getString(_refreshTokenKey),
      'expiresAt': prefs.getString(_expiresAtKey),
      'athleteId': prefs.getString(_athleteIdKey),
      'tokenType': prefs.getString(_tokenTypeKey),
      'scope': prefs.getString(_scopeKey),
    };
  }

  // Store tokens
  static Future<bool> _storeTokens({
    required String riderId,
    required String state,
    required String accessToken,
    String? refreshToken,
    String? expiresAt,
    String? athleteId,
    String? tokenType,
    String? scope,
  }) async {
    final prefs = await RiderPreferences.open(riderId: riderId);
    if (!RiderProfiles.finishAuthorization('intervals', riderId, state)) return false;
    final clearingLibrary = _forgetLibrary(prefs);
    final saved = await Future.wait([
      prefs.setString(_accessTokenKey, accessToken),
      for (final (key, value) in [
        (_refreshTokenKey, refreshToken),
        (_expiresAtKey, expiresAt),
        (_athleteIdKey, athleteId),
        (_tokenTypeKey, tokenType),
        (_scopeKey, scope),
      ])
        if (value == null) prefs.remove(key) else prefs.setString(key, value),
    ]);
    await clearingLibrary;
    connectionChanges.value++;
    return saved.every((ok) => ok);
  }

  /// Account-scoped copies of rider data. The athlete id follows each prefix.
  static const coachCachePrefix = 'workout_coach_remote_';
  static const calendarCachePrefix = 'coach_calendar_week_';

  /// Remove activity, wellness, power and calendar data copied for this rider,
  /// including snapshots left by an account they used earlier.
  static Future<void> clearCopiedData(RiderPreferences prefs) async {
    final copies = [
      for (final prefix in [coachCachePrefix, calendarCachePrefix])
        prefs.key(prefix),
    ];
    await Future.wait([
      for (final key in prefs.prefs.getKeys().toList())
        if (copies.any(key.startsWith)) prefs.prefs.remove(key),
    ]);
  }

  // Disconnect: forget the authorization and everything copied with it.
  static Future<void> clearTokens({String? riderId}) async {
    final prefs = await RiderPreferences.open(riderId: riderId);
    await Future.wait([
      _forgetLibrary(prefs),
      RiderProfiles.cancelAuthorization('intervals', prefs),
      prefs.remove(_accessTokenKey),
      prefs.remove(_refreshTokenKey),
      prefs.remove(_expiresAtKey),
      prefs.remove(_athleteIdKey),
      prefs.remove(_tokenTypeKey),
      prefs.remove(_scopeKey),
      clearCopiedData(prefs),
    ]);
    connectionChanges.value++;
  }

  // Check if user is authenticated
  static Future<bool> isAuthenticated({String? riderId}) async {
    final tokens = await getStoredTokens(riderId: riderId);
    if (tokens['accessToken'] == null) return false;
    // Intervals.icu tokens typically do not include refresh or expiry in this flow.
    // If present in future, we can refresh; for now, presence of access token is enough.
    return true;
  }

  // Start OAuth flow
  static Future<void> authenticate(BuildContext context) async {
    final riderId = await RiderProfiles.activeId();
    if (!context.mounted) return;
    // Show instructions dialog
    await showDialog(
      context: context,
      builder: (context) => WorkoutDialog(
        icon: Icons.link_rounded,
        title: const Text('Connecting to Intervals.icu'),
        content: const Text(
          'You will be redirected to Intervals.icu to authorize SmartSpin2k.\n\n'
          'After authorizing, please select "Open in SmartSpin2k" when prompted.',
        ),
        actions: [
          TextButton(
            child: const Text('CONTINUE'),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );

    if (riderId != await RiderProfiles.activeId() || !context.mounted) return;
    final state = await RiderProfiles.beginAuthorization('intervals', riderId);
    void showSnack(String msg) {
      if (!context.mounted) return;
      final scaffold = ScaffoldMessenger.maybeOf(context);
      scaffold?.showSnackBar(
        SnackBar(content: Text(msg), duration: const Duration(seconds: 3)),
      );
    }

    Future<bool> _tryLaunch(Uri uri) async {
      try {
        if (!await canLaunchUrl(uri)) return false;
        return await launchUrl(uri, mode: LaunchMode.externalApplication);
      } catch (e) {
        debugPrint('[IntervalsAuth] launch failed for ${uri.host}: $e');
        return false;
      }
    }

    // Desktop loopback flow (Windows/macOS/Linux)
    if (!Platform.isAndroid && !Platform.isIOS) {
      const int port = 8724;
      final redirectUri = 'http://localhost:$port/intervals_redirect';
      final authUrl = Uri.parse(_authUrl).replace(queryParameters: {
        'client_id': Environment.intervalsClientId,
        'redirect_uri': redirectUri,
        'response_type': 'code',
        'state': state,
        'scope': _oauthScopes,
      });

      HttpServer? server;
      try {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, port, shared: false);
      } catch (e) {
        debugPrint('[IntervalsAuth] Failed to bind loopback server: $e');
        showSnack('Unable to start local redirect listener for Intervals.icu');
        return;
      }

      await _tryLaunch(authUrl);

      HttpRequest request;
      try {
        request = await server.first.timeout(const Duration(minutes: 2));
      } catch (e) {
        debugPrint('[IntervalsAuth] No callback received: $e');
        await server.close(force: true);
        showSnack('No response received from Intervals.icu');
        return;
      }

      final code = request.uri.queryParameters['code'];

      request.response.headers.contentType = ContentType.html;
      request.response.statusCode = 200;
      request.response.write('<html><body><h3>Intervals.icu authorization received. You can close this window.</h3></body></html>');
      await request.response.close();
      await server.close(force: true);

      if (code == null) {
        showSnack('No authorization code returned from Intervals.icu');
        return;
      }

      final success = await handleAuthCallback(
        code,
        state: request.uri.queryParameters['state'],
        redirectUri: redirectUri,
      );
      showSnack(success ? 'Intervals.icu connected' : 'Failed to connect to Intervals.icu');
      return;
    }

    // Mobile / custom-scheme flow
    final authUrl = Uri.parse(_authUrl).replace(queryParameters: {
      'client_id': Environment.intervalsClientId,
      'redirect_uri': _redirectUri,
      'response_type': 'code',
      'state': state,
      'scope': _oauthScopes,
    });

    await launchUrlString(
      authUrl.toString(),
      mode: LaunchMode.externalApplication,
    );
  }

  // Handle OAuth callback
  static Future<bool> handleAuthCallback(
    String code, {
    String? state,
    String redirectUri = _redirectUri,
  }) async {
    final riderId = await RiderProfiles.takeAuthorization('intervals', state);
    if (riderId == null) return false;
    try {
      final response = await http.post(
        Uri.parse(_tokenUrl),
        headers: {
          'Content-Type': 'application/x-www-form-urlencoded',
          'Accept': 'application/json',
        },
        body: {
          'client_id': Environment.intervalsClientId,
          'client_secret': Environment.intervalsClientSecret,
          'code': code,
          'grant_type': 'authorization_code',
          'redirect_uri': redirectUri,
        },
      );

      debugPrint('Intervals.icu auth callback response status: ${response.statusCode}');

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        return await _storeTokens(
          riderId: riderId,
          state: state!,
          accessToken: data['access_token'],
          refreshToken: data['refresh_token'],
          expiresAt: data['expires_at']?.toString(),
          athleteId: (data['athlete']?['id'] ?? data['athlete_id'])?.toString(),
          tokenType: data['token_type']?.toString(),
          scope: data['scope']?.toString(),
        );
      }
      return false;
    } catch (e) {
      debugPrint('Intervals.icu auth callback error: $e');
      return false;
    }
  }

  // Get today's planned workout
  static bool isRideWorkoutEvent(dynamic event) {
    if (event is! Map<String, dynamic> ||
        (event['workout_doc'] == null && event['workout_file'] == null)) return false;
    final sport = event['type']?.toString().toLowerCase();
    // Older events can omit sport. Explicit runs/swims are not trainer rides.
    return sport == null || sport.isEmpty || sport.contains('ride') || sport == 'bike' || sport == 'cycling';
  }

  static Future<Map<String, dynamic>?> getTodaysWorkout({String? riderId}) async =>
      (await getTodaysWorkouts(riderId: riderId)).firstOrNull;

  static Future<List<Map<String, dynamic>>> getTodaysWorkouts({
    String? riderId,
    bool reportFailure = false,
  }) async {
    try {
      final tokens = await getStoredTokens(riderId: riderId);
      final token = tokens['accessToken'], athlete = tokens['athleteId'];
      if (token == null || athlete == null || athlete == '0') return [];
      final scope = tokens['scope'];
      if (scope != null && scope.trim().isNotEmpty &&
          !scope.split(RegExp(r'[,\s]+')).any((s) => s == 'CALENDAR:READ' || s == 'CALENDAR:WRITE')) {
        if (reportFailure) throw StateError('Calendar access is unavailable.');
        return [];
      }
      final today = DateTime.now().toIso8601String().substring(0, 10);
      final base = '$_baseUrl/athlete/$athlete/events';
      final headers = {'Authorization': 'Bearer $token', 'Accept': 'application/json'};
      var readCalendar = false;
      // Resolved zone targets include watts and the FTP used to calculate them.
      for (final url in [
        Uri.parse(base).replace(queryParameters: {'oldest': today, 'newest': today, 'category': 'WORKOUT', 'resolve': 'true'}),
        Uri.parse('$base/${today.replaceAll('-', '')}').replace(queryParameters: {'resolve': 'true'}),
      ]) {
        final response = await http.get(url, headers: headers);
        if (response.statusCode == 401 || response.statusCode == 403) {
          if (reportFailure && !readCalendar) throw StateError('Calendar access is unavailable.');
          return [];
        }
        if (response.statusCode != 200) continue;
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        final events = decoded is Map ? decoded['events'] : decoded;
        if (events is! List) continue;
        readCalendar = true;
        final rides = events.whereType<Map<String, dynamic>>().where((event) {
          final date = event['start_date_local']?.toString();
          return (date == null || date.startsWith(today)) && isRideWorkoutEvent(event);
        }).toList();
        if (rides.isNotEmpty) return rides;
      }
      if (reportFailure && !readCalendar) throw StateError('Could not read the calendar.');
    } catch (error) {
      if (reportFailure) rethrow;
      debugPrint('Could not read today’s Intervals.icu calendar: $error');
    }
    return [];
  }

  static bool _hasUploadScope(Map<String, String?> tokens) {
    final scope = tokens['scope'];
    return tokens['accessToken'] != null && tokens['athleteId'] != null &&
        (scope == null || scope.split(RegExp(r'[,\s]+')).contains('ACTIVITY:WRITE'));
  }

  static Future<bool> canUpload({String? riderId}) async => _hasUploadScope(await getStoredTokens(riderId: riderId));

  // Upload completed workout
  static Future<bool> uploadWorkout(String filePath, String name, String description, {String? riderId}) async {
    try {
      final tokens = await getStoredTokens(riderId: riderId);
      if (!_hasUploadScope(tokens)) return false;
      final accessToken = tokens['accessToken'];
      final athleteId = tokens['athleteId'];
      
      if (athleteId == null) return false;
      
      var request = http.MultipartRequest(
        'POST',
        Uri.parse('$_baseUrl/athlete/$athleteId/activities'),
      );

      request.headers['Authorization'] = 'Bearer $accessToken';
      request.files.add(await http.MultipartFile.fromPath(
        'file',
        filePath,
      ));
      
      request.fields['name'] = name;
      request.fields['description'] = description;

      final response = await request.send();
      debugPrint('Intervals.icu upload response status: ${response.statusCode}');
      return response.statusCode == 200 || response.statusCode == 201;
    } catch (e) {
      debugPrint('Upload workout to Intervals.icu error: $e');
      return false;
    }
  }

  static final _libraries = <String, IntervalsLibraryCache>{};

  @visibleForTesting
  static void resetLibraryMemory() => _libraries.clear();

  static IntervalsLibraryCache? _libraryFor(RiderPreferences prefs) {
    final token = prefs.getString(_accessTokenKey);
    final athlete = prefs.getString(_athleteIdKey);
    if (token == null || token.isEmpty || athlete == null || athlete.isEmpty || athlete == '0') return null;
    final library = IntervalsLibraryCache(prefs.riderId, athlete, token, prefs.getString(_scopeKey));
    final existing = _libraries[prefs.riderId];
    if (existing?.key == library.key) return existing;
    return _libraries[prefs.riderId] = library;
  }

  static Future<void> _forgetLibrary(RiderPreferences prefs) async {
    final library = _libraryFor(prefs);
    _libraries.remove(prefs.riderId);
    await library?.invalidate();
  }

  /// The coach can use the last browsed library without polling for changes.
  static Future<WorkoutFolders> cachedWorkoutFolders({required String riderId}) async {
    final prefs = await RiderPreferences.open(riderId: riderId);
    final library = _libraryFor(prefs);
    if (library == null) return [];
    final folders = await library.read();
    return identical(_libraryFor(prefs), library) ? folders : [];
  }

  /// Derive a graph from the local document only on a preview cache miss.
  static Future<Uint8List?> workoutPreview(Map<String, dynamic> workout, {required String riderId}) async {
    final prefs = await RiderPreferences.open(riderId: riderId);
    final library = _libraryFor(prefs);
    if (library == null) return null;
    final bytes = await library.previews.get(workout, () async {
      final zwo = IntervalsWorkoutConverter.convertEventToZwo(workout);
      return zwo == null ? null : WorkoutStorage.renderWorkoutThumbnail(zwo);
    });
    return identical(_libraryFor(prefs), library) ? bytes : null;
  }

  /// Only the library picker refreshes folders, including workout documents.
  static Future<WorkoutFolders> getWorkoutFolders({
    String? riderId,
    bool forceRefresh = false,
  }) async {
    final prefs = await RiderPreferences.open(riderId: riderId);
    final library = _libraryFor(prefs);
    if (library == null) return [];
    final athlete = prefs.getString(_athleteIdKey);
    final token = prefs.getString(_accessTokenKey);
    final folders = await library.load(
      forceRefresh: forceRefresh,
      fetch: () => http.get(
        Uri.parse('$_baseUrl/athlete/$athlete/folders'),
        headers: {'Authorization': 'Bearer $token', 'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 15)),
    );
    return identical(_libraryFor(prefs), library) ? folders : [];
  }

  // Download a planned workout (event) in ZWO/MRC/ERG/FIT format using the official events download endpoint.
  static Future<String?> downloadEventWorkout({
    required int eventId,
    String ext = 'zwo',
  }) async {
    try {
      final tokens = await getStoredTokens();
      if (tokens['accessToken'] == null) return null;
      final accessToken = tokens['accessToken'];
      final athleteId = tokens['athleteId'];
      if (athleteId == null) return null;

      // Ensure extension has a leading dot
      final safeExt = ext.startsWith('.') ? ext : '.$ext';
      final url = Uri.parse('$_baseUrl/athlete/$athleteId/workoutId/$eventId/download$safeExt');
      debugPrint('Downloading workout: $url');
      final response = await http.get(
        url,
        headers: {
          'Authorization': 'Bearer $accessToken',
          'Accept': 'application/octet-stream, application/xml, text/plain, */*',
        },
      );
      debugPrint('Event download status: ${response.statusCode}');
      if (response.statusCode == 200) {
        final bytes = response.bodyBytes;
        // ZWO is XML text; try utf8 decode
        return utf8.decode(bytes);
      } else {
        debugPrint('Event download error body: ${response.body}');
      }
      return null;
    } catch (e) {
      debugPrint('Error downloading event workout: $e');
      return null;
    }
  }

  // Fetch planned workout events from the athlete's calendar as CSV and parse WORKOUT rows.
  // Returns a list of maps with keys: event_id (int), name, start_date_local, category, type, description, training_load.
  static Future<List<Map<String, dynamic>>> getCalendarWorkoutEvents({
    DateTime? from,
    DateTime? to,
  }) async {
    try {
      final tokens = await getStoredTokens();
      if (tokens['accessToken'] == null) return [];
      final accessToken = tokens['accessToken'];
      final athleteId = tokens['athleteId'];
      if (athleteId == null) return [];

      final now = DateTime.now();
      final start = from ?? now.subtract(const Duration(days: 7));
      final end = to ?? now.add(const Duration(days: 30));

      String fmt(DateTime d) => '${d.year}${d.month.toString().padLeft(2,'0')}${d.day.toString().padLeft(2,'0')}';
      final url = Uri.parse('$_baseUrl/athlete/$athleteId/events.csv?from=${fmt(start)}&to=${fmt(end)}');
      debugPrint('Fetching calendar events CSV: $url');
      final response = await http.get(
        url,
        headers: {
          'Authorization': 'Bearer $accessToken',
          'Accept': 'text/csv, text/plain, */*',
        },
      );
      debugPrint('Calendar events CSV status: ${response.statusCode}');
      if (response.statusCode != 200) {
        debugPrint('Calendar events CSV body: ${response.body}');
        return [];
      }

      final lines = const LineSplitter().convert(response.body);
      if (lines.length < 2) return [];
      final header = lines.first.split(',');
      // Indices based on provided sample
      final idIdx = header.indexOf('id');
      final categoryIdx = header.indexOf('category');
      final typeIdx = header.indexOf('type');
      final nameIdx = header.indexOf('name');
      final startIdx = header.indexOf('start_date_local');
      final descIdx = header.indexOf('description');
      final loadIdx = header.indexOf('icu_training_load');

      final events = <Map<String, dynamic>>[];
      for (var i = 1; i < lines.length; i++) {
        final rawLine = lines[i];
        if (rawLine.trim().isEmpty) continue;
        // Basic CSV split (will break if fields contain commas inside quotes; can enhance later)
        final cols = rawLine.split(',');
        if ([idIdx, categoryIdx, nameIdx].any((idx) => idx < 0 || idx >= cols.length)) continue;
        final category = cols[categoryIdx];
        if (category != 'WORKOUT') continue;
        int? eventId = int.tryParse(cols[idIdx]);
        final map = <String, dynamic>{
          'event_id': eventId,
          'name': nameIdx >= 0 && nameIdx < cols.length ? cols[nameIdx].replaceAll('"', '') : 'Workout',
          'category': category,
          'type': typeIdx >= 0 && typeIdx < cols.length ? cols[typeIdx] : null,
          'start_date_local': startIdx >= 0 && startIdx < cols.length ? cols[startIdx] : null,
          'description': descIdx >= 0 && descIdx < cols.length ? cols[descIdx].replaceAll('"', '') : null,
          'icu_training_load': loadIdx >= 0 && loadIdx < cols.length ? cols[loadIdx] : null,
        };
        events.add(map);
      }
      return events;
    } catch (e) {
      debugPrint('Error fetching calendar workout events: $e');
      return [];
    }
  }
}
