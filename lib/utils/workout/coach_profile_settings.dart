import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../widgets/workout_dialog.dart';
import 'coach_prescription_profile.dart';

Future<CoachPrescriptionProfile?> showCoachProfileSettings(
  BuildContext context,
  CoachPrescriptionProfile initial,
) =>
    showDialog(context: context, builder: (context) => _PowerSettings(initial));

class _PowerSettings extends StatefulWidget {
  const _PowerSettings(this.initial);
  final CoachPrescriptionProfile initial;
  @override
  State<_PowerSettings> createState() => _PowerSettingsState();
}

class _PowerSettingsState extends State<_PowerSettings> {
  late CoachPowerBasis basis = widget.initial.basis;
  final form = GlobalKey<FormState>();
  late final fields = <String, TextEditingController>{
    for (final entry in {
      'Critical power': widget.initial.cp,
      'W′ capacity': widget.initial.wPrimeKj,
      'Lactate steady state': widget.initial.mlss,
      'FatMax power': widget.initial.fatMax,
      'Maximal aerobic power': widget.initial.map,
    }.entries)
      entry.key: TextEditingController(text: entry.value?.toString() ?? ''),
  };
  @override
  void dispose() {
    for (final field in fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  int? watts(String field) => int.tryParse(fields[field]!.text);
  Widget input(String label, {bool optional = false, bool kj = false}) =>
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: TextFormField(
          controller: fields[label],
          keyboardType: TextInputType.numberWithOptions(decimal: kj),
          inputFormatters: [
            FilteringTextInputFormatter.allow(
              kj ? RegExp(r'[0-9.]') : RegExp(r'[0-9]'),
            ),
          ],
          decoration: InputDecoration(
            labelText: '$label${optional ? " (optional)" : ""}',
            suffixText: kj ? 'kJ' : 'W',
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          validator: (value) {
            final n = double.tryParse(value ?? '');
            if (optional && value!.isEmpty) return null;
            if (n == null || n <= 0 || n > (kj ? 100 : 2500))
              return 'Enter a value above zero up to ${kj ? 100 : 2500}.';
            if (basis == CoachPowerBasis.metabolic &&
                label == 'Lactate steady state' &&
                n <= (watts('FatMax power') ?? 0))
              return 'Threshold must exceed FatMax power.';
            if (basis == CoachPowerBasis.metabolic &&
                label == 'Maximal aerobic power' &&
                n <= (watts('Lactate steady state') ?? 0))
              return 'Maximal aerobic power must exceed threshold.';
            return null;
          },
        ),
      );
  @override
  Widget build(BuildContext context) => WorkoutDialog(
    title: const Text('Power prescription'),
    icon: Icons.speed,
    showClose: true,
    content: Form(
      key: form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<CoachPowerBasis>(
            initialValue: basis,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Power model'),
            items: [
              for (final b in CoachPowerBasis.values)
                DropdownMenuItem(value: b, child: Text(b.label)),
            ],
            onChanged: (value) {
              if (value != null) setState(() => basis = value);
            },
          ),
          const SizedBox(height: 10),
          Text(switch (basis) {
            CoachPowerBasis.ftp =>
              'Intervals use the FTP set on your workout screen.',
            CoachPowerBasis.powerDuration =>
              'Recent best powers limit interval targets. With critical power and W′, repeated efforts also account for the remaining work capacity. Enter test results to override the Intervals.icu model.',
            CoachPowerBasis.criticalPower =>
              'Use your tested critical power or the model synced from Intervals.icu to set interval watts.',
            CoachPowerBasis.mlss =>
              'Use the power measured at maximal lactate steady state in your lactate test.',
            CoachPowerBasis.metabolic =>
              'Enter the cycling power targets from your metabolic test report. The coach uses them to set endurance, threshold and high-intensity efforts.',
          }),
          if (basis == CoachPowerBasis.criticalPower ||
              basis == CoachPowerBasis.powerDuration)
            input('Critical power', optional: true),
          if (basis == CoachPowerBasis.powerDuration)
            input('W′ capacity', optional: true, kj: true),
          if (basis == CoachPowerBasis.metabolic) input('FatMax power'),
          if (basis == CoachPowerBasis.mlss ||
              basis == CoachPowerBasis.metabolic)
            input('Lactate steady state'),
          if (basis == CoachPowerBasis.metabolic)
            input('Maximal aerobic power'),
        ],
      ),
    ),
    actions: [
      FilledButton(
        onPressed: () {
          if (!form.currentState!.validate()) return;
          Navigator.pop(
            context,
            CoachPrescriptionProfile(
              basis: basis,
              cp: watts('Critical power'),
              wPrimeKj: double.tryParse(fields['W′ capacity']!.text),
              mlss: watts('Lactate steady state'),
              fatMax: watts('FatMax power'),
              map: watts('Maximal aerobic power'),
            ),
          );
        },
        child: const Text('Use power model'),
      ),
    ],
  );
}
