import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/utils/device_data.dart';
import 'package:ss2kconfigapp/utils/workout/workout_metric_row.dart';
import 'package:ss2kconfigapp/utils/workout/workout_metrics.dart';

void main() {
  late DeviceData deviceData;

  // The default test font draws square glyphs, far wider than a phone's font.
  setUpAll(() async {
    var folder = File(Platform.resolvedExecutable).parent;
    File font() => File('${folder.path}/material_fonts/Roboto-Regular.ttf');
    while (!font().existsSync() && folder.parent.path != folder.path) {
      folder = folder.parent;
    }
    final bytes = ByteData.sublistView(font().readAsBytesSync());
    await (FontLoader('MetricFont')..addFont(Future.value(bytes))).load();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    deviceData = DeviceData();
  });
  tearDown(() => deviceData.dispose());

  Future<void> show(
    WidgetTester tester,
    Size size, {
    double textScale = 1,
    EdgeInsets safeArea = EdgeInsets.zero,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(fontFamily: 'MetricFont'),
        builder: (context, child) => MediaQuery(
          data: MediaQueryData(
            size: size,
            padding: safeArea,
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: Scaffold(
          body: WorkoutMetrics(
            deviceData: deviceData,
            fadeAnimation: const AlwaysStoppedAnimation<double>(0),
            elapsedTime: 77,
            timeToNextSegment: 4,
            totalDuration: 803,
            workoutProgressSeconds: 77,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  double scrollExtent(WidgetTester tester) => tester
      .state<ScrollableState>(
        find.descendant(
          of: find.byType(WorkoutMetricRow),
          matching: find.byType(Scrollable),
        ),
      )
      .position
      .maxScrollExtent;

  int rowCount(WidgetTester tester) => {
    for (final tile in find.byType(ClassicMetricValue).evaluate())
      tester.getTopLeft(find.byWidget(tile.widget)).dy,
  }.length;

  for (final (width, textScale) in [
    (360.0, 1.0),
    (375.0, 1.0),
    (402.0, 1.0),
    (402.0, 1.12),
    (440.0, 1.0),
  ]) {
    testWidgets('all metrics fit a $width pt phone at $textScale text', (
      tester,
    ) async {
      await show(tester, Size(width, 874), textScale: textScale);
      expect(find.byType(ClassicMetricValue), findsNWidgets(9));
      expect(rowCount(tester), 3);
      expect(scrollExtent(tester), 0);
    });
  }

  for (final (height, rows) in [
    (667.0, 2),
    (839.0, 2),
    (840.0, 3),
    (844.0, 3),
  ]) {
    testWidgets('a $height pt tall phone uses $rows rows', (tester) async {
      await show(tester, Size(390, height));
      expect(rowCount(tester), rows);
      expect(scrollExtent(tester), rows == 3 ? 0 : greaterThan(0));
    });
  }

  testWidgets('tablets keep two rows', (tester) async {
    await show(tester, const Size(744, 1133));
    expect(rowCount(tester), 2);
    expect(scrollExtent(tester), 0);
  });

  for (final (name, size, textScale, safeArea) in [
    (
      'portrait',
      const Size(402, 874),
      2.0,
      const EdgeInsets.only(top: 62, bottom: 34),
    ),
    (
      'short portrait',
      const Size(375, 667),
      1.0,
      const EdgeInsets.only(top: 20, bottom: 34),
    ),
    (
      'landscape',
      const Size(874, 402),
      1.5,
      const EdgeInsets.fromLTRB(62, 0, 62, 21),
    ),
  ]) {
    testWidgets(
      'scrollbar stays below overflowing metrics in $name',
      (tester) async {
        await show(tester, size, textScale: textScale, safeArea: safeArea);
        expect(scrollExtent(tester), greaterThan(0));

        final scrollbar = find.byType(Scrollbar);
        Rect? thumb;
        expect(
          tester.renderObject(scrollbar),
          paints..something((method, arguments) {
            // iOS draws a rounded thumb, Android a square one after its
            // transparent track.
            if (method != #drawRRect && method != #drawRect) return false;
            if ((arguments[1] as Paint).color.a == 0) return false;
            final shape = arguments.first;
            thumb = shape is RRect ? shape.outerRect : shape as Rect;
            return true;
          }),
        );
        final bounds = tester.getRect(scrollbar);
        final tilesBottom = [
          for (final tile in find.byType(ClassicMetricValue).evaluate())
            tester.getRect(find.byWidget(tile.widget)).bottom,
        ].reduce((a, b) => a > b ? a : b);
        expect(bounds.top + thumb!.top, greaterThanOrEqualTo(tilesBottom));
        expect(bounds.top + thumb!.bottom, lessThanOrEqualTo(bounds.bottom));
        // Side insets must not push the bar inward either.
        expect(thumb!.left, lessThan(10));
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );
  }
}
