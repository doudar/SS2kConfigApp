# Adaptive ERG coach: draft fixture pilot

This PR is a reviewable prototype. **Live automatic adaptation and live baseline
collection are inert.** Enabling the per-rider Coach Setup checkbox does not
change commands in this build. The ordinary workout controller, scheduler,
recording, manual resistance, FTP and calendar coach are untouched. No importer
change is included. No hardware is required or was used.

## Entry point and local data

Workout header → household riders → Coach Setup. The checkbox defaults off and
is saved with RiderPreferences for the selected rider. It authorizes a bounded
reduction without another confirmation. Help text describes future hard reps,
unchanged FTP/plans, original-target controls, and current preview limitations.
Baseline records are device-local and rider-scoped; there are no new imports or
sync. The store accepts only verified, steady, settled warm-up windows, one
record per ride, retaining at most 30 recent records. Comparison requires at
least three distinct rides within 28 days, same explicitly verified source/setup,
comparable measured watts/cadence and a stable median HR history (latest seven).
No HRmax field is introduced: measured peaks are not treated as confirmed HRmax.

## Why live mode is blocked

DeviceData has lastMeasuredPower with a measurement timestamp and transport
connection epochs. FTMS HR/cadence values may be carried forward from adjacent
packets and have no independently recorded freshness. A connection or accepted
control-point write does not prove that the trainer is tracking correctly.
The app does not currently establish all of:

- Fresh, individually valid HR and cadence measurements without held values.
- Stable source/setup identity covering HR, power, cadence and trainer calibration.
- Positive evidence excluding trainer saturation, control/actuator faults,
  unsupported targets and tracking problems during a miss.
- Trusted scheduled-target provenance, explicit hard/recovery classification,
  recovery-week status and an independent rider-strain signal.

The pilot does not synthesize those signals from HR plus low watts, transport
status, displayed resistance, or guessed limits. No production adapter feeds its
engine or consumes its target results. This architectural gate also guarantees
opt-out and opt-in live command traces remain identical. Unresolved zone numbers,
ramp targets and unknown prescriptions must remain ineligible; importer repair
belongs to another change.

## Fixture behavior and UI

AdaptiveErgCoach is a pure engine with explicit fake telemetry windows. Elevated
warm-up HR alone produces a check-in, not a reduction. Lower/normal comparisons
use the agreed copy. Missing/uncertain data produces no readiness statement.
Repeated sustained misses must occur in two distinct settled, long hard reps,
with a recent elevated comparable baseline, reliable HR and rider-reported
strain, and explicit trainer-tracking verification. A fake trainer fixture supplies
that verification; no live source can currently do so.

During recovery, the engine can offer a five-second notice. The separate pilot
panel uses WorkoutTextEventOverlay and the configured WorkoutTTSSettings voice,
with Keep original targets and persistent Restore original targets controls.
It is intentionally not mounted in live workouts. The caller must show the full
notice before a natural eligible interval boundary. Targets are computed from
original watts, once, at 95%; never from an already-adjusted target. Easy/recovery,
ramps, short peaks and recovery weeks keep their targets. Pause, stop, skip,
manual override, loss/reconnect, opt-out, decline and restore cancel the pilot
for the ride. Cancellation itself issues no command or current-interval change.
The engine exposes a recap; no existing live summary or metrics badge is changed.

All numeric gates are conservative, testable beta engineering constants, not
medical or research claims: 5% one-time reduction; 30 seconds of consecutive
post-settling samples; 120-second minimum interval; 60-second steady warm-up
samples after 60 seconds settling; <=2-second sensor age; <=1.5-second gaps;
5%/5 W power comparison, 5 rpm cadence comparison; warm-up HR variability
<=5 bpm, history <=8 bpm from median; elevated comparison >10 bpm; recent
strain evidence <=10 minutes; notice must reach the next interval in <=30 seconds.
These require review before considering a live adapter.

## Required before promoting this draft

Implement and review actual trustworthy telemetry/provenance and strain adapters,
then wire engine cancellation into the complete controller lifecycle, natural
interval transitions and manual command ownership; persist exact effective-target
state across resume safely; mount notice/controls and current adjusted watts,
attach recap to a summary, and run fake end-to-end command tests for those paths.
This PR deliberately leaves those live behaviors unavailable rather than claiming
that missing trainer evidence exists. Physical trainer interaction, flashing,
merging, releasing and deploying are outside scope.

## Validation (Flutter 3.44.4 / Dart 3.12.2)

- `flutter test --no-pub --timeout 45s test/adaptive_erg_coach_test.dart test/adaptive_erg_setup_test.dart test/adaptive_erg_command_trace_test.dart test/adaptive_erg_pilot_panel_test.dart test/rider_profile_dialog_test.dart test/workout_transport_control_test.dart test/workout_control_lane_test.dart test/workout_control_release_test.dart test/erg_workout_test.dart`: **60 passed**.
- Targeted `dart analyze` of all four new implementation files, the changed rider dialog and all four new test files: **No issues found**.
- Household dialog → Coach Setup is exercised at 360×720 and 1280×672; default-off state, saving, reopening, opting out and rider-local baseline storage pass.
- Pilot notice uses the existing scrolling overlay and configured voice once, keeps controls interactive, switches Keep/Restore actions at five seconds, and labels fixture adjusted watts.
- Original/default, opt-out and opt-in controller command traces are identical through play, recovery, skip, pause/resume and stop, with FTP and original segments intact. Tests deliberately retain existing suspicious target behavior while proving the separate coach engine rejects unverified prescriptions.
- The existing ERG export test logs a caught audioplayers MissingPluginException in the headless runner; all 60 tests pass. Voice behavior is checked through a mocked TTS channel, not audible hardware.
- Local compilation uses ignored `env.local.dart` copied from the credential-free `env.fallback.dart`. No credentials or generated plugin files are included.
- No installed-app/device test, audible voice test, live adaptation, trainer connection or physical ride was performed. The real production entry point is exercised through Flutter widget tests; fixture-only adjustment presentation and pure target results do not establish live operation.
