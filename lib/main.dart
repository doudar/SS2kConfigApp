/*
 * Copyright (C) 2020  Anthony Doud
 * All rights reserved
 *
 * SPDX-License-Identifier: GPL-2.0-only
 */

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart'
    show
        kDebugMode,
        kIsWeb,
        defaultTargetPlatform,
        TargetPlatform,
        visibleForTesting;
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:app_links/app_links.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'services/strava_service.dart';
import 'services/rider_profiles.dart';
import 'services/intervals_service.dart';
import 'screens/scan_screen.dart';
import 'screens/workout_screen.dart';
import 'screens/onboarding/onboarding_wizard.dart';
import 'package:fvp/fvp.dart' as fvp;
import 'utils/onboarding/onboarding_state.dart';
import 'utils/onboarding/wizard_session.dart';
import 'utils/theme_provider.dart';
import 'utils/device_data.dart' show DeviceData;
import 'utils/demo.dart' show demoModeBypass;
import 'utils/app_release_service.dart';
import 'utils/presets.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterBluePlus.setLogLevel(kDebugMode ? LogLevel.verbose : LogLevel.warning);
  fvp.registerWith(
    options: {
      'platforms': ['windows', 'macos', 'linux'],
    },
  );

  runApp(
    ChangeNotifierProvider(
      create: (_) => ThemeProvider(),
      child: const SmartSpin2kApp(),
    ),
  );
}

//
// This widget shows discovery or onboarding, independent of BLE availability.
//
class SmartSpin2kApp extends StatefulWidget {
  const SmartSpin2kApp({Key? key}) : super(key: key);

  @override
  State<SmartSpin2kApp> createState() => _SmartSpin2kAppState();
}

class _SmartSpin2kAppState extends State<SmartSpin2kApp> {
  static const String _dismissedAppReleaseKey = 'dismissed_app_release';
  static const MethodChannel _powerChannel = MethodChannel(
    'com.example.ss2kconfigapp/power',
  );
  BluetoothAdapterState _adapterState = BluetoothAdapterState.unknown;
  StreamSubscription? _linkSubscription;
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  final GlobalKey<ScaffoldMessengerState> _scaffoldKey =
      GlobalKey<ScaffoldMessengerState>();

  late StreamSubscription<BluetoothAdapterState> _adapterStateStateSubscription;
  // Start false on native so a clean install shows the wizard, not a ScanScreen flash.
  // kIsWeb stays true because the wizard is never shown on web.
  bool _onboardingCompleted = kIsWeb;
  bool _showScanHome = false;

  void _showPairingPrompt(
    String name,
    Future<void> approval,
    Future<BluetoothDevice> Function() useWorkout,
  ) => _showConnectionDialog(name, approval, useWorkout);

  void _showConnectionDialog(
    String name,
    Future<void> approval,
    Future<BluetoothDevice?> Function() alternative, [
    void Function()? allowLegacy,
  ]) {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    var selected = false;
    Future<void> selectAlternative() async {
      if (selected) return;
      selected = true;
      BluetoothDevice? workout;
      try {
        workout = await alternative();
      } catch (error) {
        debugPrint('Workout connection failed: $error');
        if (navigator.mounted) {
          ScaffoldMessenger.of(navigator.context).showSnackBar(
            SnackBar(
              content: Text('Could not change the connection to $name. $error'),
            ),
          );
        }
      }
      if (!mounted || !navigator.mounted) return;
      setState(() => _showScanHome = true);
      final device = workout;
      if (device == null) {
        navigator.popUntil((route) => route.isFirst);
      } else {
        unawaited(
          navigator.pushAndRemoveUntil<void>(
            MaterialPageRoute<void>(
              settings: const RouteSettings(name: '/WorkoutScreen'),
              builder: (_) => WorkoutScreen(device: device),
            ),
            (route) => route.isFirst,
          ),
        );
      }
    }

    final route = DialogRoute<void>(
      context: navigator.context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: AlertDialog(
          constraints: allowLegacy == null
              ? const BoxConstraints(minWidth: 280, maxWidth: 440)
              : null,
          scrollable: allowLegacy == null,
          title: Text(
            allowLegacy == null
                ? 'Pair with ${name.isEmpty ? 'SmartSpin2k' : name}'
                : 'Use older firmware on $name?',
          ),
          content: allowLegacy == null
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Image.asset(
                      'assets/images/hold_shifter_buttons.png',
                      width: 180,
                      height: 108,
                      excludeFromSemantics: true,
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Press and hold both shifter buttons together to pair for settings and firmware updates. To ride without pairing, choose Workout only.',
                    ),
                  ],
                )
              : const Text(
                  'This trainer previously supported encrypted connections. It now reports older firmware. Allow unencrypted settings and updates? The app will remember your choice and switch back automatically when it detects secure firmware.',
                ),
          actions: [
            TextButton(
              onPressed: selectAlternative,
              child: Text(allowLegacy == null ? 'Workout only' : 'Cancel'),
            ),
            if (allowLegacy != null)
              FilledButton(
                onPressed: allowLegacy,
                child: const Text('Use older firmware'),
              ),
          ],
        ),
      ),
    );
    unawaited(navigator.push(route));
    approval.then<void>(
      (_) {
        if (!selected && route.isActive) navigator.removeRoute(route);
      },
      onError: (Object error) {
        if (selected || !navigator.mounted) return;
        if (route.isActive) navigator.removeRoute(route);
        ScaffoldMessenger.of(navigator.context).showSnackBar(
          SnackBar(
            content: Text(
              allowLegacy == null
                  ? 'Pairing did not finish. $error'
                  : 'Connection closed.',
            ),
          ),
        );
      },
    );
  }

  void _showLegacyPrompt(
    String name,
    Future<void> approval,
    void Function() allow,
    Future<void> Function() disconnect,
  ) => _showConnectionDialog(name, approval, () async {
    await disconnect();
    return null;
  }, allow);

  @override
  void initState() {
    super.initState();
    DeviceData.pairingPrompt = _showPairingPrompt;
    DeviceData.legacyConnectionPrompt = _showLegacyPrompt;
    if (!kIsWeb) {
      try {
        _adapterStateStateSubscription = FlutterBluePlus.adapterState.listen((
          state,
        ) {
          _adapterState = state;
          if (mounted) {
            setState(() {});
          }
        });
      } catch (e) {
        debugPrint('Error listening to adapter state: $e');
        _adapterState = BluetoothAdapterState.on;
      }
    } else {
      _adapterState = BluetoothAdapterState.on;
    }
    _initDeepLinkHandling();
    _requestBatteryOptimizationExemption();
    _checkOnboardingState();
    unawaited(
      PresetManager.removeSavedWifiCredentials().catchError(
        (Object e) => debugPrint('Saved copy cleanup failed: ${e.runtimeType}'),
      ),
    );
    // React to markCompleted() fired mid-session (e.g. CompletionStep).
    OnboardingState.completedNotifier.addListener(_onCompletedNotifierChanged);
    // React to demo-mode tap-target activated from ScanScreen or WelcomeStep.
    demoModeBypass.addListener(_onDemoModeChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_checkForAppUpdate());
    });
  }

  Future<void> _checkForAppUpdate() async {
    if (kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android ||
        !standaloneApkUpdates) {
      return;
    }

    try {
      final packageInfo = await PackageInfo.fromPlatform();
      if (!mounted ||
          !supportsApkUpdates(
            platform: defaultTargetPlatform,
            installerStore: packageInfo.installerStore,
          )) {
        return;
      }

      final release = await const AppReleaseService().fetchLatest();
      final apkUrl = release?.androidApkUrl;
      if (!mounted || release == null || apkUrl == null) return;

      final installedVersion =
          '${packageInfo.version}+${packageInfo.buildNumber}';
      if (!isAppVersionNewer(release.version, installedVersion)) return;

      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_dismissedAppReleaseKey) == release.version) return;

      if (!mounted) return;
      _showAppUpdateBanner(
        release: release,
        installedVersion: installedVersion,
        destination: Uri.parse(apkUrl),
      );
    } catch (error) {
      debugPrint('Unable to check for an app update: $error');
    }
  }

  void _showAppUpdateBanner({
    required AppRelease release,
    required String installedVersion,
    required Uri destination,
  }) {
    final messenger = _scaffoldKey.currentState;
    if (messenger == null) return;

    messenger.hideCurrentMaterialBanner();
    messenger.showMaterialBanner(
      MaterialBanner(
        leading: const Icon(Icons.system_update_alt),
        content: Text(
          'SmartSpin2k Companion ${release.version} is available. '
          'You have $installedVersion.',
        ),
        actions: [
          TextButton(
            onPressed: () async {
              messenger.hideCurrentMaterialBanner();
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString(_dismissedAppReleaseKey, release.version);
            },
            child: const Text('NOT NOW'),
          ),
          FilledButton.tonal(
            onPressed: () async {
              messenger.hideCurrentMaterialBanner();
              final launched = await launchUrl(
                destination,
                mode: LaunchMode.externalApplication,
              );
              if (!launched) {
                messenger.showSnackBar(
                  const SnackBar(
                    content: Text('Unable to open the app update page.'),
                  ),
                );
              }
            },
            child: const Text('UPDATE'),
          ),
        ],
      ),
    );
  }

  void _onCompletedNotifierChanged() {
    if (OnboardingState.completedNotifier.value && mounted) {
      setState(() => _onboardingCompleted = true);
    }
  }

  void _onDemoModeChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _checkOnboardingState() async {
    final completed = await OnboardingState.isCompleted();
    if (mounted) {
      setState(() => _onboardingCompleted = completed);
    }
  }

  Future<void> _requestBatteryOptimizationExemption() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }

    try {
      final isIgnoringBatteryOptimizations =
          await _powerChannel.invokeMethod<bool>(
            'isIgnoringBatteryOptimizations',
          ) ??
          false;

      if (!isIgnoringBatteryOptimizations) {
        await _powerChannel.invokeMethod('requestIgnoreBatteryOptimizations');
      }
    } catch (e) {
      debugPrint('Unable to request battery optimization exemption: $e');
    }
  }

  void _initDeepLinkHandling() {
    // The stream includes the link that launched the app as well as later links.
    _linkSubscription = AppLinks().uriLinkStream.listen(
      _handleDeepLink,
      onError: (Object error) => debugPrint('Deep link error: $error'),
    );
  }

  Future<void> _handleDeepLink(Uri uri) async {
    if (uri.scheme != 'smartspin2k') return;
    final isStrava = uri.host == 'redirect' || uri.host == 'localhost';
    if (!isStrava && uri.host != 'intervals_redirect') return;
    final household = RiderProfiles.changes.value;
    final provider = isStrava ? 'Strava' : 'Intervals.icu';
    final error = uri.queryParameters['error'];
    final code = uri.queryParameters['code'];
    String message;
    var success = false;
    if (error != null) {
      message = '$provider authentication error: $error';
    } else if (code != null && code.isNotEmpty) {
      success = isStrava
          ? await StravaService.handleAuthCallback(
              code,
              state: uri.queryParameters['state'],
              scope: uri.queryParameters['scope'],
            )
          : await IntervalsService.handleAuthCallback(
              code,
              state: uri.queryParameters['state'],
            );
      message = success
          ? 'Successfully connected to $provider'
          : 'Failed to connect to $provider';
    } else {
      return;
    }
    if (!mounted || household != RiderProfiles.changes.value) return;
    _scaffoldKey.currentState?.showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: success ? Colors.green : Colors.red,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  @override
  void dispose() {
    if (DeviceData.pairingPrompt == _showPairingPrompt) {
      DeviceData.pairingPrompt = null;
    }
    if (DeviceData.legacyConnectionPrompt == _showLegacyPrompt) {
      DeviceData.legacyConnectionPrompt = null;
    }
    _adapterStateStateSubscription.cancel();
    _linkSubscription?.cancel();
    OnboardingState.completedNotifier.removeListener(
      _onCompletedNotifierChanged,
    );
    demoModeBypass.removeListener(_onDemoModeChanged);
    super.dispose();
  }

  @visibleForTesting
  Widget buildHomeScreen({
    required BluetoothAdapterState adapterState,
    required bool onboardingCompleted,
    required bool demoMode,
  }) {
    // Network discovery and Dircon work even when the BLE adapter is off.
    if (onboardingCompleted || demoMode || _showScanHome) {
      return const ScanScreen();
    } else {
      return ChangeNotifierProvider(
        create: (_) => WizardSession(),
        child: const OnboardingWizard(),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final screen = buildHomeScreen(
      adapterState: _adapterState,
      onboardingCompleted: _onboardingCompleted,
      demoMode: demoModeBypass.value,
    );

    final themeProvider = Provider.of<ThemeProvider>(context);
    return MaterialApp(
      scaffoldMessengerKey: _scaffoldKey,
      navigatorKey: _navigatorKey,
      themeMode: ThemeMode.dark,
      theme: themeProvider.darkTheme,
      darkTheme: themeProvider.darkTheme,
      home: screen,
    );
  }
}
