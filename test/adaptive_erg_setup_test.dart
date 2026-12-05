import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/services/rider_profiles.dart';
import 'package:ss2kconfigapp/utils/workout/adaptive_erg_store.dart';
import 'package:ss2kconfigapp/widgets/rider_profile_dialog.dart';
import 'adaptive_erg_coach_test.dart' as fixture;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('local baseline store validates samples and isolates riders', () async {
    final one = AdaptiveErgStore(
      await RiderPreferences.open(riderId: 'primary'),
    );
    final two = AdaptiveErgStore(await RiderPreferences.open(riderId: 'other'));
    expect(one.enabled, isFalse);
    expect(await one.record(fixture.window(), fixture.now), isFalse);
    await one.setEnabled(true);
    expect(await one.record(fixture.window(), fixture.now), isTrue);
    expect(await one.record(fixture.window(), fixture.now), isTrue);
    expect(one.load(), hasLength(1), reason: 'One entry per ride');
    expect(await one.record(fixture.window(stale: true), fixture.now), isFalse);
    expect(one.load().single.hr, 120);
    expect(two.enabled, isFalse);
    expect(two.load(), isEmpty);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('adaptive_erg_baseline_v1', 'malformed');
    expect(one.load(), isEmpty);
  });
  for (final size in [const Size(360, 720), const Size(1280, 672)]) {
    testWidgets(
      'household entry opens per-rider default-off Coach Setup at $size',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await RiderProfiles.completeSetup();
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    final h = await RiderProfiles.load();
                    if (context.mounted) await showRiderProfiles(context, h);
                  },
                  child: const Text('Riders'),
                ),
              ),
            ),
          ),
        );
        Future<void> tap(String text) async {
          await tester.ensureVisible(find.text(text).last);
          await tester.tap(find.text(text).last);
          await tester.pumpAndSettle();
        }

        await tap('Riders');
        await tap('Coach Setup');
        expect(
          tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
          isFalse,
        );
        expect(
          find.textContaining(
            'automatic adjustment and baseline collection are inactive',
          ),
          findsOneWidget,
        );
        await tester.tap(find.byType(CheckboxListTile));
        await tester.pumpAndSettle();
        final owner = await RiderPreferences.open();
        expect(AdaptiveErgStore(owner).enabled, isTrue);
        await tester.tap(find.byTooltip('Close').last);
        await tester.pumpAndSettle();
        await tap('Coach Setup');
        expect(
          tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
          isTrue,
        );
        await tester.tap(find.byType(CheckboxListTile));
        await tester.pumpAndSettle();
        expect(AdaptiveErgStore(owner).enabled, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
