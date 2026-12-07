import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../utils/app_release_service.dart';

class AppUpdateBanner extends StatefulWidget {
  const AppUpdateBanner({
    super.key,
    this.installedTag = const String.fromEnvironment('GITHUB_RELEASE_TAG'),
    this.assetSuffix = const String.fromEnvironment('GITHUB_ASSET_SUFFIX'),
  });

  final String installedTag;
  final String assetSuffix;

  @override
  State<AppUpdateBanner> createState() => _AppUpdateBannerState();
}

class _AppUpdateBannerState extends State<AppUpdateBanner> {
  static const _dismissedKey = 'dismissed_app_release';
  static const _installer = MethodChannel('com.smartspin2k.app/update');
  AppRelease? _release;
  AppLifecycleListener? _lifecycle;
  DateTime? _lastCheck;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.installedTag.isNotEmpty && widget.assetSuffix.isNotEmpty) {
      _lifecycle = AppLifecycleListener(onResume: _checkForUpdate);
      _checkForUpdate();
    }
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  Future<void> _checkForUpdate() async {
    final now = DateTime.now();
    final lastCheck = _lastCheck;
    if (_busy ||
        (lastCheck != null &&
            now.difference(lastCheck) < const Duration(minutes: 15))) {
      return;
    }
    _lastCheck = now;
    try {
      final release = await AppReleaseService.check(
        widget.installedTag,
        widget.assetSuffix,
      );
      if (!mounted || release == null) return;
      final prefs = await SharedPreferences.getInstance();
      if (mounted) {
        setState(() {
          _release = prefs.getString(_dismissedKey) == release.version
              ? null
              : release;
          _error = null;
        });
      }
    } catch (error) {
      debugPrint('Unable to check for an app update: $error');
    }
  }

  Future<void> _dismiss(AppRelease release) async {
    setState(() => _release = null);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_dismissedKey, release.version);
    } catch (error) {
      debugPrint('Unable to save the skipped app version: $error');
    }
  }

  Future<void> _install(AppRelease release) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (widget.assetSuffix == '.apk') {
        await AppReleaseService.downloadApk(release);
        if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
        await _installer.invokeMethod<void>('installApk');
      } else {
        final opened = await launchUrl(
          release.downloadUrl,
          mode: LaunchMode.externalApplication,
        );
        if (!opened) throw StateError('Could not open download');
      }
    } catch (error) {
      debugPrint('Unable to install the app update: $error');
      if (mounted) {
        setState(() => _error = 'Couldn’t open the update. Try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final release = _release;
    if (release == null) return const SizedBox.shrink();
    final android = widget.assetSuffix == '.apk';
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: MaterialBanner(
        leading: const Icon(Icons.system_update_alt),
        content: Text(
          _error ??
              (_busy && android
                  ? 'Downloading and verifying the update…'
                  : 'SmartSpin2k Companion ${release.version} is available.'),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => _dismiss(release),
            child: const Text('Skip this version'),
          ),
          FilledButton(
            onPressed: _busy ? null : () => _install(release),
            child: Text(android ? 'Install update' : 'Download update'),
          ),
        ],
      ),
    );
  }
}
