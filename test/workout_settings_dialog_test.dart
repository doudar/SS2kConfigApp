import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:ss2kconfigapp/widgets/workout_library.dart';
import 'package:ss2kconfigapp/widgets/workout_sort.dart';
import 'package:ss2kconfigapp/utils/workout/workout_storage.dart';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/services/intervals_service.dart';
import 'package:ss2kconfigapp/services/rider_profiles.dart';
import 'package:ss2kconfigapp/utils/device_data.dart';
import 'package:ss2kconfigapp/utils/theme_provider.dart';
import 'package:ss2kconfigapp/utils/workout/workout_controller.dart';
import 'package:ss2kconfigapp/utils/workout/workout_tts_settings.dart';
import 'package:ss2kconfigapp/utils/workout/sounds.dart';
import 'package:ss2kconfigapp/widgets/audio_coach_dialog.dart';
import 'package:ss2kconfigapp/widgets/workout_dialog.dart';
import 'package:ss2kconfigapp/widgets/workout_ftp_dialog.dart';
import 'package:ss2kconfigapp/widgets/workout_menu.dart';

import 'support/intervals_login.dart';

class _Controller implements WorkoutController {
  @override
  String get riderId => RiderProfiles.primary;
  @override
  bool isPlaying = false;
  @override
  double workoutProgressSeconds = 0;
  @override
  double ftpValue = 200;
  String? loaded;
  @override
  void loadWorkout(
    String xmlContent, {
    bool isResume = false,
    bool automatic = false,
  }) {
    loaded = xmlContent;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Data implements DeviceData {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const capture = bool.fromEnvironment('CAPTURE_WORKOUT_SETTINGS');
  late ThemeData appTheme;
  setUpAll(() async {
    final loaded = Completer<void>();
    final provider = ThemeProvider()..addListener(loaded.complete);
    await loaded.future;
    appTheme = provider.darkTheme;
    provider.dispose();
  });
  late WorkoutTTSSettings tts;
  late _Controller controller;
  final boundaryKey = GlobalKey();

  setUp(() async {
    controller = _Controller();
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      'saved_workouts': jsonEncode([
        {
          'name': WorkoutStorage.defaultWorkoutName,
          'content':
              '<workout_file><name>Test ride</name><workout><SteadyState Duration="600" Power="0.6"/></workout></workout_file>',
          'timestamp': 0,
        },
      ]),
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter_tts'), (
          call,
        ) async {
          if (call.method == 'getVoices')
            return [
              {
                'name': 'A long voice name that should fit on a phone',
                'locale': 'en-US',
              },
            ];
          if (call.method == 'getEngines') return <String>[];
          return 1;
        });
    tts = await WorkoutTTSSettings.create();
  });

  tearDown(() => tts.dispose());

  Future<void> host(
    WidgetTester tester, {
    Widget? dialog,
    double scale = 1,
    ValueChanged<Object?>? onResult,
    bool browse = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        themeMode: ThemeMode.dark,
        theme: appTheme,
        darkTheme: appTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: RepaintBoundary(key: boundaryKey, child: child!),
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: browse
                ? TextButton(
                    onPressed: () => WorkoutMenu(
                      workoutController: controller,
                      deviceData: _Data(),
                      device: BluetoothDevice.fromId('workout-settings-test'),
                      ttsSettings: tts,
                      onWorkoutLoaded: (_, {name}) {},
                    ).showWorkoutLibrary(context),
                    child: const Text('Browse'),
                  )
                : dialog == null
                ? WorkoutMenu(
                    workoutController: controller,
                    deviceData: _Data(),
                    device: BluetoothDevice.fromId('workout-settings-test'),
                    ttsSettings: tts,
                    onWorkoutLoaded: (_, {name}) {},
                  )
                : TextButton(
                    onPressed: () async {
                      final result = await showDialog<Object>(
                        context: context,
                        builder: (_) => dialog,
                      );
                      onResult?.call(result);
                    },
                    child: const Text('OPEN'),
                  ),
          ),
        ),
      ),
    );
    await tester.tap(
      browse
          ? find.text('Browse')
          : dialog == null
          ? find.byTooltip('Workout Menu')
          : find.text('OPEN'),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> openGroup(WidgetTester tester, String item) async {
    final group = switch (item) {
      'Voice coach' ||
      'Ride map' ||
      'On-screen messages' ||
      'Power target (FTP)' ||
      'Trainer setup' => 'Ride settings',
      _ => null,
    };
    if (group != null) await tapVisible(tester, find.text(group));
  }

  Future<void> backToRide(WidgetTester tester) async {
    if (find.text('Trainer setup').evaluate().isNotEmpty) {
      await tapVisible(tester, find.byTooltip('Close').last);
    }
    await tapVisible(tester, find.text('Back to ride'));
  }

  Future<void> screenshot(WidgetTester tester, String name) async {
    if (!capture) return;
    final boundary =
        boundaryKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File(
        'build/workout-settings-$name.png',
      ).writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets(
    'workout menus use the app dark theme and fit phones, landscape and large text',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      if (capture)
        await tester.runAsync(() async {
          await (FontLoader('Segoe UI')..addFont(
                File(
                  'C:/Windows/Fonts/segoeui.ttf',
                ).readAsBytes().then(ByteData.sublistView),
              ))
              .load();
          await (FontLoader('MaterialIcons')
                ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
              .load();
        });
      for (final size in [
        const Size(320, 568),
        const Size(844, 330),
        const Size(1200, 900),
      ]) {
        tester.view.physicalSize = size;
        for (final entry in {
          'Voice coach': 'Voice coach',
          'Ride map': 'Ride map',
          'On-screen messages': 'On-screen messages',
          'Connected apps': 'Connected apps',
          'Choose a workout': 'Choose a workout',
        }.entries) {
          await host(tester, scale: capture ? 1 : 2);
          final menuTheme = Theme.of(tester.element(find.text('Ride menu')));
          expect(menuTheme.brightness, Brightness.dark);
          expect(menuTheme.colorScheme, appTheme.colorScheme);
          expect(tester.takeException(), isNull);
          if (entry.key == 'Voice coach')
            await screenshot(tester, 'menu-${size.width.toInt()}-dark');
          await openGroup(tester, entry.key);
          await tapVisible(tester, find.text(entry.key));
          expect(
            find.descendant(
              of: find.byType(WorkoutDialog).last,
              matching: find.text(entry.value),
            ),
            findsOneWidget,
          );
          final fromSettings = [
            'Voice coach',
            'Ride map',
            'On-screen messages',
          ].contains(entry.key);
          expect(
            find.byType(WorkoutDialog),
            findsNWidgets(fromSettings ? 3 : 2),
          );
          expect(tester.takeException(), isNull);
          await screenshot(
            tester,
            '${entry.key.replaceAll(' ', '-').toLowerCase()}-${size.width.toInt()}-dark',
          );
          if (capture && entry.key != 'Choose a workout') {
            final scrolls = find.descendant(
              of: find.byType(WorkoutDialog).last,
              matching: find.byType(Scrollable),
            );
            for (final scroll in tester.stateList<ScrollableState>(scrolls)) {
              if (scroll.position.axis == Axis.vertical) {
                expect(
                  scroll.position.maxScrollExtent,
                  0,
                  reason: '${entry.key} at $size',
                );
              }
            }
          }
          final close = find.text('CLOSE');
          if (close.evaluate().isNotEmpty) {
            expect(close.hitTestable(), findsOneWidget);
            await tester.tap(close);
          } else {
            final closeButton = find.byTooltip('Close').last;
            expect(closeButton.hitTestable(), findsOneWidget);
            await tester.tap(closeButton);
          }
          await tester.pumpAndSettle();
          expect(
            find
                .text(fromSettings ? 'Ride settings' : 'Ride menu')
                .last
                .hitTestable(),
            findsOneWidget,
          );
          await backToRide(tester);
          expect(find.byType(WorkoutDialog), findsNothing);
          expect(tester.takeException(), isNull);
        }
      }
    },
  );

  testWidgets('ride destinations fit without scrolling on compact screens', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final size in [const Size(320, 568), const Size(844, 330)]) {
      tester.view.physicalSize = size;
      await host(tester);
      void expectVisible(List<String> labels) {
        for (final label in labels) {
          expect(
            find.text(label).hitTestable(),
            findsOneWidget,
            reason: '$size $label',
          );
        }
        expect(
          Scrollable.of(
            tester.element(find.text(labels.first)),
          ).position.maxScrollExtent,
          0,
        );
      }

      expectVisible([
        'Choose a workout',
        'Just ride',
        'Past rides',
        'Connected apps',
        'Ride settings',
        'Back to ride',
      ]);
      await tester.tap(find.text('Ride settings'));
      await tester.pumpAndSettle();
      expectVisible([
        'Voice coach',
        'Sound effects',
        'Ride map',
        'On-screen messages',
        'Power target (FTP)',
        'Trainer setup',
      ]);
      await backToRide(tester);
    }
  });

  testWidgets(
    'imported workouts sort by duration and load without changing selection',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      String plan(int seconds, double power) =>
          '<workout_file><workout><SteadyState Duration="$seconds" Power="$power"/></workout></workout_file>';
      await prefs.setString(
        'saved_workouts',
        jsonEncode([
          {
            'name': WorkoutStorage.defaultWorkoutName,
            'content': '<workout_file><workout/></workout_file>',
          },
          {'name': 'Long easy', 'content': plan(3600, .4)},
          {'name': 'Short hard', 'content': plan(1800, 1)},
        ]),
      );
      String? picked;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WorkoutLibrary(
              selectionMode: true,
              onWorkoutSelected: (name, _, _) => picked = name,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.widgetWithText(WorkoutOptionTile, 'Long easy'),
          matching: find.byType(Checkbox),
        ),
      );
      await tester.pumpAndSettle();
      for (final (sort, first) in [
        ('Shortest first', 'Short hard'),
        ('Longest first', 'Long easy'),
        ('Lowest TSS first', 'Long easy'),
        ('Highest TSS first', 'Short hard'),
      ]) {
        await tester.tap(find.byTooltip('Sort workouts'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.widgetWithText(CheckedPopupMenuItem<WorkoutSort>, sort),
        );
        await tester.pumpAndSettle();
        final titles = tester
            .widgetList<WorkoutOptionTile>(find.byType(WorkoutOptionTile))
            .map((w) => (w.title as Text).data)
            .toList();
        expect(titles.first, first);
        expect(titles.last, WorkoutStorage.defaultWorkoutName);
        expect(
          tester
              .widget<Checkbox>(
                find.descendant(
                  of: find.widgetWithText(WorkoutOptionTile, 'Long easy'),
                  matching: find.byType(Checkbox),
                ),
              )
              .value,
          isTrue,
        );
      }
      await tester.tap(find.text('Short hard'));
      expect(picked, 'Short hard');
    },
  );

  testWidgets(
    'Ride map saves the drawing and keeps canceled edits out of uploads',
    (tester) async {
      await host(tester);
      await openGroup(tester, 'Ride map');
      await tapVisible(tester, find.text('Ride map'));
      await tapVisible(tester, find.text('Workout skyline'));
      await tapVisible(tester, find.text('SmartSpin2k').last);
      await tapVisible(tester, find.text('Map center'));
      await tapVisible(tester, find.text('Eau Claire, WI').last);
      await tapVisible(tester, find.text('Save'));
      await tapVisible(tester, find.text('Ride map'));
      expect(find.text('SmartSpin2k').hitTestable(), findsOneWidget);
      await tapVisible(tester, find.text('SmartSpin2k'));
      await tapVisible(tester, find.text('No map').last);
      expect(find.text('Map center'), findsNothing);
      await tapVisible(tester, find.byTooltip('Close').last);
      await tapVisible(tester, find.text('Ride map'));
      expect(find.text('SmartSpin2k').hitTestable(), findsOneWidget);
      await tapVisible(tester, find.byTooltip('Close').last);
      await backToRide(tester);
    },
  );

  testWidgets('text and audio changes persist through the shared controls', (
    tester,
  ) async {
    await host(tester);
    await openGroup(tester, 'On-screen messages');
    await tapVisible(tester, find.text('On-screen messages'));
    final fontSlider = find.byType(Slider).first;
    await tester.ensureVisible(fontSlider);
    await tester.drag(fontSlider, const Offset(80, 0));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getDouble('workout_text_size'),
      tester.widget<Slider>(fontSlider).value,
    );
    expect(prefs.getDouble('workout_text_size'), isNotNull);
    await tapVisible(tester, find.text('CLOSE'));
    await backToRide(tester);
    await host(tester, dialog: AudioCoachDialog(ttsSettings: tts));
    await tapVisible(tester, find.byType(Slider).first);
    expect(prefs.getDouble('workout_tts_volume'), .5);
    await tapVisible(tester, find.text('Enable Audio Coach'));
    expect(prefs.getBool('workout_tts_enabled'), isFalse);
    expect(find.byType(Slider), findsNothing);
    await tapVisible(tester, find.text('CLOSE'));
  });

  testWidgets('sound effects toggle persists independently of voice coach', (
    tester,
  ) async {
    await host(tester);
    await openGroup(tester, 'Voice coach');
    final toggle = find.widgetWithText(SwitchListTile, 'Sound effects');
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    await tapVisible(tester, find.text('Sound effects'));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(WorkoutSoundGenerator.preferenceKey), isFalse);
    expect(tts.enabled, isTrue);

    await backToRide(tester);
    await host(tester);
    await openGroup(tester, 'Voice coach');
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    await tapVisible(tester, find.text('Voice coach'));
    await tapVisible(tester, find.text('Enable Audio Coach'));
    expect(tts.enabled, isFalse);
    await tapVisible(tester, find.text('CLOSE'));
    await tapVisible(tester, find.text('Sound effects'));
    expect(prefs.getBool(WorkoutSoundGenerator.preferenceKey), isTrue);
    expect(tts.enabled, isFalse);
    await backToRide(tester);
  });

  testWidgets('system back returns to ride settings without touching a ride', (
    tester,
  ) async {
    controller.isPlaying = true;
    controller.workoutProgressSeconds = 300;
    await host(tester);
    await openGroup(tester, 'Voice coach');
    await tapVisible(tester, find.text('Voice coach'));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(WorkoutDialog), findsNWidgets(2));
    expect(find.text('On-screen messages'), findsOneWidget);
    expect(controller.isPlaying, isTrue);
    expect(controller.workoutProgressSeconds, 300);
    expect(controller.loaded, isNull);
    await backToRide(tester);
  });

  testWidgets('Just ride is easy before starting and protects an active ride', (
    tester,
  ) async {
    await host(tester);
    await tapVisible(tester, find.text('Just ride'));
    expect(controller.loaded, contains('<FreeRide'));
    expect(find.text('Switch workouts?'), findsNothing);
    expect(controller.isPlaying, isFalse);
    await backToRide(tester);

    controller.loaded = null;
    controller.isPlaying = true;
    controller.workoutProgressSeconds = 300;
    await host(tester);
    await tapVisible(tester, find.text('Just ride'));
    expect(find.text('Switch workouts?'), findsOneWidget);
    await tapVisible(tester, find.text('Keep current ride'));
    expect(controller.loaded, isNull);
    expect(controller.isPlaying, isTrue);
    expect(find.byType(WorkoutDialog), findsOneWidget);
    await backToRide(tester);
  });

  testWidgets(
    'landing-page browsing and bundled library both return to the hub',
    (tester) async {
      await tester.runAsync(() => WorkoutLibrary.loadAssetWorkouts());
      await host(tester, browse: true);
      expect(find.byType(WorkoutDialog), findsNWidgets(2));
      expect(find.text('Import a workout file'), findsOneWidget);
      await tapVisible(tester, find.byTooltip('Close').last);
      expect(find.byType(WorkoutDialog), findsOneWidget);
      expect(find.text('Ride menu'), findsOneWidget);
      await tapVisible(tester, find.text('Choose a workout'));
      await tapVisible(tester, find.text('SmartSpin2k Library'));
      expect(find.text('Workout Library'), findsOneWidget);
      await tapVisible(tester, find.text('CLOSE'));
      expect(find.byType(WorkoutDialog), findsOneWidget);
      expect(find.text('Ride menu'), findsOneWidget);
      await backToRide(tester);
    },
  );

  testWidgets('bundled sorting loads the displayed workout', (tester) async {
    const contents = {
      'assets/workout_library/Endurance.zwo':
          '<workout_file><workout><SteadyState Duration="3600" Power="0.6"/></workout></workout_file>',
      'assets/workout_library/Sprint.zwo':
          '<workout_file><workout><SteadyState Duration="300" Power="1.2"/></workout></workout_file>',
    };
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    rootBundle.clear();
    messenger.setMockMessageHandler('flutter/assets', (request) async {
      final key = utf8.decode(
        request!.buffer.asUint8List(
          request.offsetInBytes,
          request.lengthInBytes,
        ),
      );
      if (key == 'AssetManifest.bin') {
        return const StandardMessageCodec().encodeMessage({
          for (final path in contents.keys)
            path: [
              {'asset': path},
            ],
        });
      }
      final content = contents[key];
      return content == null
          ? null
          : ByteData.sublistView(utf8.encode(content));
    });
    addTearDown(() {
      messenger.setMockMessageHandler('flutter/assets', null);
      rootBundle.clear();
    });
    await host(tester, browse: true);
    await tapVisible(tester, find.text('SmartSpin2k Library'));
    await tapVisible(tester, find.byTooltip('Sort workouts'));
    await tapVisible(
      tester,
      find.widgetWithText(CheckedPopupMenuItem<WorkoutSort>, 'Shortest first'),
    );
    final rows = tester.widgetList<WorkoutOptionTile>(
      find.descendant(
        of: find.byType(WorkoutDialog).last,
        matching: find.byType(WorkoutOptionTile),
      ),
    );
    final first = (rows.first.title as Text).data!;
    expect(first, 'Sprint');
    await tapVisible(tester, find.text(first));
    expect(controller.loaded, contents['assets/workout_library/Sprint.zwo']);
  });

  testWidgets('imported-workout arrow stays above working selection controls', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'saved_workouts',
      jsonEncode([
        for (var i = 0; i < 12; i++)
          {
            'name': i == 0
                ? WorkoutStorage.defaultWorkoutName
                : 'Imported ride $i',
            'content':
                '<workout_file><name>Test ride</name><workout/></workout_file>',
            'timestamp': i,
          },
      ]),
    );
    for (final scale in [1.0, 2.0]) {
      await host(tester, scale: scale);
      await tapVisible(tester, find.text('Choose a workout'));
      await tester.ensureVisible(find.text('Select All'));
      await tester.pumpAndSettle();
      final toolbar = find
          .ancestor(of: find.text('Select All'), matching: find.byType(Wrap))
          .first;
      final arrow = find.descendant(
        of: find.byType(WorkoutLibrary),
        matching: find.byIcon(Icons.keyboard_arrow_down_rounded),
      );
      expect(arrow, findsOneWidget);
      expect(
        tester.getRect(arrow).bottom,
        lessThan(tester.getRect(toolbar).top),
      );
      await tester.tap(
        find.descendant(of: toolbar, matching: find.byType(Checkbox)),
      );
      await tester.pumpAndSettle();
      await tapVisible(tester, find.text('DELETE'));
      expect(find.text('Delete 11 selected workouts?'), findsOneWidget);
      await tapVisible(tester, find.text('CANCEL'));
      await tapVisible(tester, find.byTooltip('Close').last);
      await backToRide(tester);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('FTP cancel discards edits and Apply returns the chosen value', (
    tester,
  ) async {
    for (final apply in [false, true]) {
      Object? result;
      await host(
        tester,
        dialog: const WorkoutFtpDialog(initialFtp: 200),
        onResult: (value) => result = value,
      );
      await tapVisible(tester, find.byType(Slider));
      await tapVisible(tester, find.text(apply ? 'Apply' : 'Cancel'));
      expect(result, apply ? 275.0 : null);
    }
  });

  testWidgets(
    'revocation closes open Intervals folders and updates Connected apps for that rider',
    (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => null,
      );
      final sam = (await RiderProfiles.create('Sam', 1)).active;
      await connectIntervals(accessToken: 'sam-token', athleteId: 'sam');
      await RiderProfiles.select(RiderProfiles.primary);
      await connectIntervals(accessToken: 'alex-token', athleteId: 'alex');
      await http.runWithClient(
        () async {
          await host(tester, browse: true);
          await tapVisible(tester, find.text('Intervals.icu Library'));
          await tapVisible(tester, find.text('Training plan'));
          expect(find.text('No workouts in this folder yet.'), findsOneWidget);
          await IntervalsService.handleAuthorizationResponse(
            http.Response('', 401),
            riderId: RiderProfiles.primary,
            accessToken: 'alex-token',
          );
          await tester.pumpAndSettle();
          expect(find.text('Training plan'), findsNothing);
          expect(find.text("Today's Intervals.icu Workout"), findsNothing);
          expect(find.text('Access ended · Tap to reconnect'), findsOneWidget);
          expect(find.text('Connected · Tap to disconnect'), findsNothing);
          expect(controller.loaded, isNull);

          await RiderProfiles.select(sam.id);
          await tester.pumpAndSettle();
          expect(find.text('Accounts for Sam'), findsOneWidget);
          expect(find.text('Connected · Tap to disconnect'), findsOneWidget);
          expect(find.text('Access ended · Tap to reconnect'), findsNothing);
          await RiderProfiles.select(RiderProfiles.primary);
          await tester.pumpAndSettle();
          await tapVisible(tester, find.byTooltip('Close'));
          await tapVisible(tester, find.text('Choose a workout'));
          expect(find.text('Reconnect Intervals.icu'), findsOneWidget);
          expect(find.text('Intervals.icu Library'), findsNothing);
        },
        () => MockClient(
          (_) async =>
              http.Response('[{"name":"Training plan","children":[]}]', 200),
        ),
      );
    },
  );

  testWidgets(
    'opening Connected apps checks the grant once and shows remote revocation',
    (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => null,
      );
      await connectIntervals(
        accessToken: 'old-token',
        athleteId: 'alex',
        scope: 'CALENDAR:READ',
      );
      final requests = <http.Request>[];
      await http.runWithClient(
        () async {
          await host(tester);
          await tapVisible(tester, find.text('Connected apps'));
          expect(find.text('Access ended · Tap to reconnect'), findsOneWidget);
          expect(find.text('Connected · Tap to disconnect'), findsNothing);
          expect(requests.single.headers['Authorization'], 'Bearer old-token');
          expect(requests.single.url.path, '/api/v1/athlete/0/events');
        },
        () => MockClient((request) async {
          requests.add(request);
          return http.Response('', 401);
        }),
      );
    },
  );

  testWidgets(
    'account disconnection requires confirmation and refreshes status',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('strava_access_token', 'test-token');
      await host(tester);
      await openGroup(tester, 'Connected apps');
      await tapVisible(tester, find.text('Connected apps'));
      await tapVisible(tester, find.text('Strava'));
      await tapVisible(tester, find.text('CANCEL'));
      expect(prefs.getString('strava_access_token'), 'test-token');
      await tapVisible(tester, find.text('Strava'));
      await tapVisible(tester, find.text('DISCONNECT'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(prefs.getString('strava_access_token'), isNull);
      expect(find.text('Connect with Strava'), findsOneWidget);
      await tapVisible(tester, find.byTooltip('Close').last);
    },
  );
}
