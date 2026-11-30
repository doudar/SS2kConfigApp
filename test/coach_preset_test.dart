import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ss2kconfigapp/utils/workout/workout_coach.dart';

void main() {
  test('new riders start in Basic with a matching balanced training plan', () {
    const initial = CoachConfiguration();
    expect(initial.editorMode, CoachEditorMode.basic);
    expect(initial.preset, CoachPreset.balanced);
    for (final preset in CoachPreset.values) {
      final plan = CoachConfiguration(
        principle: preset.principle,
        methodology: preset.methodology,
        ambition: preset.ambition,
      );
      expect(plan.preset, preset);
      expect(plan.principle, preset.principle);
      expect(plan.methodology, preset.methodology);
      expect(plan.ambition, preset.ambition);
      expect(CoachConfiguration.fromJson(plan.toJson()).preset, preset);
    }
  });

  test(
    'legacy custom prescriptions open in Advanced without changing training',
    () {
      for (final original in [
        const CoachConfiguration(
          methodology: CoachMethodology.reversePeriodization,
        ),
        const CoachConfiguration(execution: CoachExecution.tssDriven),
        CoachConfiguration(targetDate: DateTime(2027, 5, 1)),
        const CoachConfiguration(profile: CoachPrescriptionProfile(cp: 240)),
      ]) {
        final legacy = original.toJson()..remove('editorMode');
        final upgraded = CoachConfiguration.fromJson(legacy);
        expect(upgraded.editorMode, CoachEditorMode.advanced);
        expect(upgraded.toJson()..remove('editorMode'), legacy);
      }
      final ordinary = const CoachConfiguration().toJson()
        ..remove('editorMode');
      expect(
        CoachConfiguration.fromJson(ordinary).editorMode,
        CoachEditorMode.basic,
      );
      final custom = const CoachConfiguration(
        methodology: CoachMethodology.blockPeriodization,
      );
      expect(
        CoachConfiguration.fromJson({
          ...custom.toJson(),
          'editorMode': 'obsolete',
        }).editorMode,
        CoachEditorMode.advanced,
      );
    },
  );

  test(
    'the saved editor mode belongs to its rider and can keep a custom prescription in Basic',
    () {
      const first = CoachConfiguration(
        editorMode: CoachEditorMode.basic,
        methodology: CoachMethodology.blockPeriodization,
      );
      const second = CoachConfiguration(editorMode: CoachEditorMode.advanced);
      final stored = [
        for (final plan in [first, second]) jsonEncode(plan.toJson()),
      ];
      final riders = [
        for (final value in stored)
          CoachConfiguration.fromJson(jsonDecode(value) as Map),
      ];
      expect(riders.first.editorMode, CoachEditorMode.basic);
      expect(riders.first.preset, isNull);
      expect(riders.last.editorMode, CoachEditorMode.advanced);
      expect(riders.last.preset, CoachPreset.balanced);
    },
  );
}
