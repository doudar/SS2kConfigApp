import 'dart:async';
import 'dart:convert';
import 'dart:io'
    show ContentType, HandshakeException, HttpRequest, HttpServer,
        InternetAddress, Platform, SocketException;
import 'package:http/http.dart' as http;
import 'rider_profiles.dart';
import 'package:flutter/material.dart';
import '../widgets/workout_dialog.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:url_launcher/url_launcher.dart';
import '../config/env.dart';

class StravaService {
  /// Signals completed login/logout, including asynchronous mobile callbacks.
  static final connectionChanges = ValueNotifier<int>(0);

  // Keep the current endpoint first while Strava rolls out the dedicated host.
  static const _uploadUrl = 'https://www.strava.com/api/v3/uploads';
  static const _backupUploadUrl = 'https://v3.api.strava.com/uploads';
  static const String _authUrl = 'https://www.strava.com/oauth/authorize';
  static const String _mobileAuthUrl = 'https://www.strava.com/oauth/mobile/authorize';
  static const String _tokenUrl = 'https://www.strava.com/oauth/token';
  static const String _redirectUri = 'smartspin2k://redirect';
  
  // Keys for storing tokens in SharedPreferences
  static const String _accessTokenKey = 'strava_access_token';
  static const String _refreshTokenKey = 'strava_refresh_token';
  static const String _expiresAtKey = 'strava_expires_at';

  static const _scopeKey = 'strava_scope';
  static const _athleteIdKey = 'strava_athlete_id';
  static final _refreshing = <(String, String), Future<bool>>{};

  // Get stored tokens
  static Future<Map<String, String?>> getStoredTokens({String? riderId}) async {
    final prefs = await RiderPreferences.open(riderId: riderId);
    return {
      'accessToken': prefs.getString(_accessTokenKey),
      'refreshToken': prefs.getString(_refreshTokenKey),
      'expiresAt': prefs.getString(_expiresAtKey),
      'scope': prefs.getString(_scopeKey),
      'athleteId': prefs.getString(_athleteIdKey),
    };
  }

  // Store tokens
  static Future<bool> _storeTokens(
    String riderId,
    String accessToken,
    String refreshToken,
    String expiresAt, {
    String? scope,
    String? athleteId,
    String? state,
    String? previousRefresh,
  }) async {
    final prefs = await RiderPreferences.open(riderId: riderId);
    if (previousRefresh != null && prefs.getString(_refreshTokenKey) != previousRefresh) return false;
    if (state != null && !RiderProfiles.finishAuthorization('strava', riderId, state)) return false;
    final saved = await Future.wait([
      prefs.setString(_accessTokenKey, accessToken),
      prefs.setString(_refreshTokenKey, refreshToken),
      prefs.setString(_expiresAtKey, expiresAt),
      if (scope == null) prefs.remove(_scopeKey) else prefs.setString(_scopeKey, scope),
      if (athleteId == null) prefs.remove(_athleteIdKey) else prefs.setString(_athleteIdKey, athleteId),
    ]);
    connectionChanges.value++;
    return saved.every((ok) => ok);
  }

  // Clear stored tokens
  static Future<void> clearTokens({String? riderId}) async {
    final prefs = await RiderPreferences.open(riderId: riderId);
    await Future.wait([
      RiderProfiles.cancelAuthorization('strava', prefs),
      prefs.remove(_accessTokenKey),
      prefs.remove(_refreshTokenKey),
      prefs.remove(_expiresAtKey),
      prefs.remove(_athleteIdKey),
      prefs.remove(_scopeKey),
    ]);
    connectionChanges.value++;
  }

  // Check if user is authenticated (refresh if needed)
  static Future<bool> isAuthenticated({String? riderId}) async {
    final owner = riderId ?? await RiderProfiles.activeId();
    final tokens = await getStoredTokens(riderId: owner);
    if (tokens['accessToken'] == null) return false;

    // Check if token is expired
    if (tokens['expiresAt'] != null) {
      final expiresAt = int.tryParse(tokens['expiresAt']!);
      if (expiresAt == null) return false;
      if (DateTime.now().millisecondsSinceEpoch / 1000 >= expiresAt) {
        // Token is expired, try to refresh
        final refresh = tokens['refreshToken'];
        if (refresh == null) return false;
        final key = (owner, refresh);
        return await (_refreshing[key] ??= _refreshToken(refresh, owner)
            .whenComplete(() { _refreshing.remove(key); }));
      }
    }

    return true;
  }

  // Refresh token
  static Future<bool> _refreshToken(String refreshToken, String riderId) async {
    try {
      final response = await http.post(
        Uri.parse(_tokenUrl),
        body: {
          'client_id': Environment.stravaClientId,
          'client_secret': Environment.stravaClientSecret,
          'refresh_token': refreshToken,
          'grant_type': 'refresh_token',
        },
      );

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        final current = await getStoredTokens(riderId: riderId);
        if (current['refreshToken'] != refreshToken) return false;
        return await _storeTokens(
          riderId,
          data['access_token'],
          data['refresh_token'],
          data['expires_at'].toString(),
          previousRefresh: refreshToken,
          athleteId: current['athleteId'],
          scope: data['scope']?.toString() ?? current['scope'],
        );
      }
      return false;
    } catch (e) {
      debugPrint('Error refreshing token: $e');
      return false;
    }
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
        title: const Text('Connecting to Strava'),
        content: const Text(
          'You will be redirected to Strava to authorize SmartSpin2k.\n\n'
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
    // Helper to show a snack bar safely
    if (riderId != await RiderProfiles.activeId() || !context.mounted) return;
    final state = await RiderProfiles.beginAuthorization('strava', riderId);
    void showSnack(String msg) {
      if (!context.mounted) return;
      final scaffold = ScaffoldMessenger.maybeOf(context);
      scaffold?.showSnackBar(
        SnackBar(content: Text(msg), duration: const Duration(seconds: 3)),
      );
    }

    Future<bool> _tryLaunch(Uri uri, {LaunchMode mode = LaunchMode.platformDefault}) async {
      debugPrint('[StravaAuth] Attempting launch: ${uri.host} (mode=$mode)');
      try {
        final can = await canLaunchUrl(uri);
        if (!can) {
          debugPrint('[StravaAuth] canLaunchUrl returned false for: ${uri.host}');
          return false;
        }
        final launched = await launchUrl(uri, mode: mode);
        debugPrint('[StravaAuth] launchUrl result for ${uri.host}: $launched');
        return launched;
      } catch (e) {
        debugPrint('[StravaAuth] Exception launching ${uri.host}: $e');
        return false;
      }
    }

    // Desktop platforms cannot handle the custom scheme callback; use a local loopback redirect
    if (!Platform.isAndroid && !Platform.isIOS) {
      const int port = 8723;
      final redirectUri = 'http://localhost:$port/redirect';
      final params = {
        'client_id': Environment.stravaClientId,
        'redirect_uri': redirectUri,
        'response_type': 'code',
        'state': state,
        'approval_prompt': 'force',
        'scope': 'activity:write,read',
      };

      final webStandardUrl = Uri.parse(_authUrl).replace(queryParameters: params);

      HttpServer? server;
      try {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, port, shared: false);
      } catch (e) {
        debugPrint('[StravaAuth] Failed to bind local redirect server: $e');
        showSnack('Unable to start local redirect listener for Strava auth');
        return;
      }

      await _tryLaunch(webStandardUrl, mode: LaunchMode.externalApplication);

      HttpRequest request;
      try {
        request = await server.first.timeout(const Duration(minutes: 2));
      } catch (e) {
        debugPrint('[StravaAuth] No callback received: $e');
        await server.close(force: true);
        showSnack('No response received from Strava (timeout)');
        return;
      }

      final code = request.uri.queryParameters['code'];

      // Friendly response in the browser
      request.response.headers.contentType = ContentType.html;
      request.response.statusCode = 200;
      request.response.write('<html><body><h3>Strava authorization received. You can close this window.</h3></body></html>');
      await request.response.close();
      await server.close(force: true);

      if (code == null) {
        showSnack('No authorization code returned from Strava');
        return;
      }

      final success = await handleAuthCallback(
        code,
        state: request.uri.queryParameters['state'],
        scope: request.uri.queryParameters['scope'],
      );
      showSnack(success ? 'Strava connected' : 'Failed to connect to Strava');
      return;
    }

    // Build common query params for mobile platforms
    final params = {
      'client_id': Environment.stravaClientId,
      'redirect_uri': _redirectUri,
      'response_type': 'code',
      'state': state,
      'approval_prompt': 'force',
      'scope': 'activity:write,read',
    };

    // Native Strava app deep link attempt first (both platforms)
    final stravaAppUrl = Uri.parse('strava://oauth/mobile/authorize').replace(queryParameters: params);

    // Platform-specific web endpoints
    final webMobileUrl = Uri.parse(_mobileAuthUrl).replace(queryParameters: params); // iOS preferred
    final webStandardUrl = Uri.parse(_authUrl).replace(queryParameters: params);   // Android fallback

    // Strategy:
    // 1. Try native app deep link.
    // 2. If iOS: try in-app webview (mobile auth URL) then external browser.
    // 3. If Android: try external browser directly if native fails.
    bool launched = false;

    // Step 1: Native app
    launched = await _tryLaunch(stravaAppUrl, mode: LaunchMode.externalApplication);

    if (!launched) {
      if (Platform.isIOS) {
        // Step 2 (iOS): in-app webview attempt
        debugPrint('[StravaAuth] Falling back to iOS in-app webview');
        try {
          await launchUrlString(
            webMobileUrl.toString(),
            mode: LaunchMode.inAppWebView,
            webViewConfiguration: const WebViewConfiguration(
              enableJavaScript: true,
              enableDomStorage: true,
            ),
          );
          launched = true;
        } catch (e) {
          debugPrint('[StravaAuth] iOS in-app webview launch failed: $e');
        }
        // If still not launched, final fallback external browser
        if (!launched) {
          debugPrint('[StravaAuth] Falling back to iOS external browser');
          launched = await _tryLaunch(webMobileUrl, mode: LaunchMode.externalApplication);
        }
      } else if (Platform.isAndroid) {
        // Android: go straight to external standard auth endpoint
        debugPrint('[StravaAuth] Falling back to Android external auth');
        launched = await _tryLaunch(webStandardUrl, mode: LaunchMode.externalApplication);
      } else {
        // Other platforms (desktop/web) - try standard URL in external browser
        debugPrint('[StravaAuth] Non-mobile platform fallback to standard URL');
        launched = await _tryLaunch(webStandardUrl, mode: LaunchMode.externalApplication);
      }
    }

    if (!launched) {
      showSnack('Unable to open Strava authorization page');
    }
    return;

    /* Previous implementation retained below for reference (now replaced by unified strategy)
    if (Platform.isIOS) {
      // Try Strava app URL scheme first
      final stravaAppUrl = Uri.parse('strava://oauth/mobile/authorize')
          .replace(queryParameters: {
        'client_id': Environment.stravaClientId,
        'redirect_uri': _redirectUri,
        'response_type': 'code',
        'approval_prompt': 'auto',
        'scope': 'activity:write,read',
      });

      debugPrint('Attempting to launch Strava app URL: ${stravaAppUrl.toString()}');
      
      if (await canLaunchUrl(stravaAppUrl)) {
        await launchUrl(stravaAppUrl);
      } else {
        // Fall back to web OAuth
        final webUrl = Uri.parse(_mobileAuthUrl).replace(queryParameters: {
          'client_id': Environment.stravaClientId,
          'redirect_uri': _redirectUri,
          'response_type': 'code',
          'approval_prompt': 'auto',
          'scope': 'activity:write,read',
        });

        debugPrint('Falling back to web URL: ${webUrl.toString()}');

        await launchUrlString(
          webUrl.toString(),
          mode: LaunchMode.inAppWebView,
          webViewConfiguration: const WebViewConfiguration(
            enableJavaScript: true,
            enableDomStorage: true,
          ),
        );
      }
    } else if (Platform.isAndroid) {
      // Try Strava app URL scheme first for Android (similar to iOS)
      final stravaAppUrl = Uri.parse('strava://oauth/mobile/authorize')
          .replace(queryParameters: {
        'client_id': Environment.stravaClientId,
        'redirect_uri': _redirectUri,
        'response_type': 'code',
        'approval_prompt': 'auto',
        'scope': 'activity:write,read',
      });

      debugPrint('Attempting to launch Strava app URL: ${stravaAppUrl.toString()}');
      
      try {
        if (await canLaunchUrl(stravaAppUrl)) {
          await launchUrl(stravaAppUrl);
          return;
        }
      } catch (e) {
        debugPrint('Failed to launch Strava app: $e');
      }

      // Fall back to web OAuth if Strava app is not available
      final webUrl = Uri.parse(_authUrl).replace(queryParameters: {
        'client_id': Environment.stravaClientId,
        'redirect_uri': _redirectUri,
        'response_type': 'code',
        'approval_prompt': 'auto',
        'scope': 'activity:write,read',
      });

      debugPrint('Falling back to web URL: ${webUrl.toString()}');

      await launchUrlString(
        webUrl.toString(),
        mode: LaunchMode.externalApplication,
      );
    }
    */
  }

  // Handle OAuth callback
  static Future<bool> handleAuthCallback(
    String code, {
    String? state,
    String? scope,
  }) async {
    final riderId = await RiderProfiles.takeAuthorization('strava', state);
    if (riderId == null) return false;
    try {
      final response = await http.post(
        Uri.parse(_tokenUrl),
        body: {
          'client_id': Environment.stravaClientId,
          'client_secret': Environment.stravaClientSecret,
          'code': code,
          'grant_type': 'authorization_code',
        },
      );

      debugPrint('Auth callback response status: ${response.statusCode}');

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        return await _storeTokens(
          riderId,
          data['access_token'],
          data['refresh_token'],
          data['expires_at'].toString(),
          state: state!,
          athleteId: data['athlete']?['id']?.toString(),
          scope: data['scope']?.toString() ?? scope,
        );
      }
      return false;
    } catch (e) {
      debugPrint('Auth callback error: $e');
      return false;
    }
  }

  static bool _hasUploadScope(Map<String, String?> tokens) {
    final scope = tokens['scope'];
    return tokens['accessToken'] != null &&
        (scope == null || scope.split(RegExp(r'[,\s]+')).contains('activity:write'));
  }

  static Future<bool> canUpload({String? riderId}) async {
    final owner = riderId ?? await RiderProfiles.activeId();
    return await isAuthenticated(riderId: owner) && _hasUploadScope(await getStoredTokens(riderId: owner));
  }

  // A lost response can mean Strava already queued the ride. Only replay a
  // POST when the endpoint explicitly rejected it or moved to the backup.
  static bool _canRetryUpload(http.StreamedResponse response) {
    if (response.headers.containsKey('retry-after')) return false;
    return switch (response.statusCode) {
      301 || 302 || 307 || 308 =>
        response.headers['location'] == _backupUploadUrl,
      404 || 405 || 408 || 410 || 421 || 501 || 503 => true,
      _ => false,
    };
  }

  static Future<bool> uploadActivity(String filePath, String name, String description, {String? riderId}) async {
    final owner = riderId ?? await RiderProfiles.activeId();
    if (!await isAuthenticated(riderId: owner)) return false;

    try {
      final tokens = await getStoredTokens(riderId: owner);
      if (!_hasUploadScope(tokens)) return false;
      final accessToken = tokens['accessToken'];

      for (final url in const [_uploadUrl, _backupUploadUrl]) {
        if (url == _backupUploadUrl) {
          final current = await getStoredTokens(riderId: owner);
          if (current['accessToken'] != accessToken || !_hasUploadScope(current)) {
            return false;
          }
        }
        final file = await http.MultipartFile.fromPath('file', filePath);
        final request = http.MultipartRequest('POST', Uri.parse(url))
          ..followRedirects = false
          ..headers['Authorization'] = 'Bearer $accessToken'
          ..files.add(file)
          ..fields['data_type'] = 'fit'
          ..fields['name'] = name
          ..fields['description'] = description;

        final http.StreamedResponse response;
        try {
          response = await request.send();
        } catch (error) {
          // The multipart encoder finalizes the file just before reading it.
          // Before then a connection failure cannot have delivered the FIT.
          final connectionFailed = error is SocketException ||
              error is HandshakeException ||
              error is http.ClientException ||
              error is TimeoutException;
          if (!connectionFailed || file.isFinalized) rethrow;
          continue;
        }

        // Read to completion to close the client. A broken response body
        // doesn't change an upload already accepted with HTTP 201.
        response.stream.listen(null, onError: (Object _) {});
        debugPrint('Strava upload ${request.url.host}: ${response.statusCode}');
        if (response.statusCode == 201) return true;
        if (!_canRetryUpload(response)) return false;
      }
      return false;
    } catch (e) {
      debugPrint('Upload activity error: $e');
      return false;
    }
  }
}
