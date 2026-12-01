import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ss2kconfigapp/services/rider_profiles.dart';
import 'package:ss2kconfigapp/widgets/rider_profile_dialog.dart';

void main() {
  for (final size in [const Size(360, 720), const Size(1280, 672)]) {
    testWidgets('first rider, additional rider and one-tap switch at $size', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () async {
                  final h = await RiderProfiles.load();
                  if (context.mounted) await showRiderProfiles(context, h);
                },
                child: const Text('Choose rider'),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(String label) async {
        final target = find.text(label).last;
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap('Choose rider');
      expect(find.text('Set up your rider profile'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Alex');
      await tap('Save rider');
      expect((await RiderProfiles.load()).active.name, 'Alex');
      await tap('Choose rider');
      await tap('Add rider');
      await tester.enterText(find.byType(TextField), 'Sam');
      await tester.tap(find.byTooltip('Lightning'));
      await tap('Add and switch');
      final sam = (await RiderProfiles.load()).active;
      expect(sam.name, 'Sam');
      expect(sam.avatar, 2);
      await tap('Choose rider');
      await tap('Connected apps');
      expect(find.text('Accounts for Sam'), findsOneWidget);
      await tester.tap(find.byTooltip('Close').last);
      await tester.pumpAndSettle();
      await tap('Alex');
      final alex = await RiderProfiles.load();
      expect(alex.active.id, RiderProfiles.primary);
      expect(alex.needsSetup, isFalse);
      expect(tester.takeException(), isNull);
    });
  }
}
