# SmartSpin2K Configuration App

A Flutter-based mobile application for controlling and configuring SmartSpin2K devices, turning your regular spin bike into a smart trainer with automatic resistance control.

## Features

### 🚲 Device Control
- Bluetooth connectivity for seamless device discovery and control
- Real-time power, cadence, and heart rate monitoring
- Virtual shifting interface for gear position control
- Power-based resistance control with interactive power curves

### 🏋️ Workout Management
- Structured workout execution and tracking
- Real-time performance metrics
- Power-based training zones
- FIT file export for sharing with platforms like Strava
- Built-in workout library

### ⚙️ Device Configuration
- Easy-to-use settings interface
- Paired settings and firmware updates over Bluetooth or DirCon (Wi-Fi)
- Configuration presets for quick setup
- Customizable power curves and resistance settings

### 🔄 Integration
- Strava connectivity for workout uploads
- FIT file compatibility
- Demo mode for testing without hardware

## Pairing a SmartSpin2k

Connect to the trainer in the app. When prompted, press and hold both shifter buttons. The app saves the pairing in the operating system's secure storage and reuses it over Bluetooth or DirCon. Tap the trainer name at the top of the screen and choose **Unpair trainer** to remove this app’s pairing from both devices. The same action is available in **Settings**. If the connection drops during removal, reconnect and choose **Finish unpairing**. A trainer factory reset clears all of its pairings. Older firmware retains its existing connection and update methods.

The app detects older firmware when you connect. If this app previously saw secure firmware at the same trainer address, choose **Use older firmware** once to allow unencrypted settings and updates. The app remembers the choice across restarts, checks the firmware on each connection, and switches back to secure pairing when the trainer supports it again. On a Bluetooth connection, legacy updates use the trainer’s BLE update service when available. On a network connection they use HTTP.

Tap **App Version** four times on the device screen to unlock **Maintenance → Developer Options**. This preference persists across app restarts. The menu controls cadence, heart rate, power, and ERG target simulation.

Flutter fetches the custom characteristic schema and Dart codecs from [SS2kProtocol](https://github.com/doudar/SS2kProtocol). To adopt a protocol change, update the commit pinned in `pubspec.yaml`, run `flutter pub get`, and commit the updated `pubspec.lock`.

## Updating trainer firmware

The app checks the SmartSpin2k signature on the GitHub release manifest before downloading firmware. It then verifies the downloaded archive and the image for your trainer before starting the transfer. Older GitHub releases without a signed manifest are unavailable through the in-app download.

For a manual update, select the official release ZIP to keep the firmware and its signature together. You can also select a local firmware binary. If the app cannot verify the SmartSpin2k signature, it asks whether you trust the author. Cancel to leave the trainer on its current firmware.

## Installation

1. Download the app from:
   - Google Play Store (coming soon)
   - Apple App Store (coming soon)
   - Or build from source (see Development section)

## Using the App

1. Enable Bluetooth on your device
2. Open the app and scan for nearby SmartSpin2K devices
3. Select your device from the list
4. Once connected, you can:
   - Configure device settings
   - Start a workout
   - Update firmware
   - Control resistance

## Development

### Opening screens

First-run setup and empty device discovery share `SmartSpinIntroduction`, which
explains the physical hardware, automatic resistance, ERG targets and virtual
shifting. It reuses the bundled `assets/ss2kv3.png` product render (no extra
download or video). Connection actions remain above the introduction on phones
and alongside it on wide screens; discovered devices take priority.

Run `flutter test test/hardware_introduction_test.dart` for phone, landscape,
large-text and setup-navigation checks. Add `--dart-define=INTRO_SCREENSHOTS=true`
to render the actual screens into `build/intro-*.png`. The test loads local Flutter
fonts for portable captures. Run the native demo walkthrough on Windows with
`flutter test integration_test/hardware_introduction_test.dart -d windows`.

### Crank Quest arcade workouts

Open a workout and tap the **gamepad** in the app bar to enter Arcade mode.
Your last mode is remembered, and you can switch views during a ride. Arcade
uses the same ERG controller, pause/stop/skip actions, FTP setting, audio coach,
and workout export as Classic.

- Workout segments generate floating isometric roads: recovery groves, coastal
  endurance routes, neon tempo climbs, and guardian battles at 105% FTP or above.
  Ramps use their average intensity to choose a biome.
- Before starting, Arcade opens a lobby with the selected workout profile, local
  workout choices, rider styling, and a six-world journey map. Tap **Explore six
  worlds** or the Crank Quest heading to see the destinations and their guardians.
- One story level is chosen for the entire ride, with a matching world and boss:
  **The Stolen Sun** (Gear Golem / Sunwheel Meadows), **The Last Lantern**
  (Storm Ray / Stormworks), **The Great Wheel Heist** (Dune Scorpion / Copper
  Dunes), **The Verdant Vault** (Bramble Titan / Overgrown Ruins), **Heart of
  Winter** (Frost Warden / Frostline), or **The Midnight Relay** (Void Regent /
  Eclipse Citadel). Each has its own crew, stolen treasure, and dialogue.
  New rides avoid the last started story, remembered between app sessions.
  Pausing, changing intervals, or switching Classic/Arcade preserves the cast.
- Enemy difficulty increases every eight minutes ridden, capped at six tiers.
  This changes motion and available small-enemy types, never the chosen story,
  world, workout targets or hit requirements. Skipped/paused time does not
  increase difficulty, and a resumed workout restores its elapsed-time tier.
- Floating roadside islands now have varied pines, broadleaf trees, birches,
  palms, reeds, mushrooms, ruins, crystals, coral, vents, and aerial technology.
  Deeper into a long interval, new landmark varieties appear. Positions are
  deterministic and remain attached to the road when power changes its forecast.
  Rare rabbits inhabit islands; occasional birds and cargo planes cross the sky.
  Ambient encounters are sparse and use the existing scene clock, with no extra
  timers or unbounded particle systems. Reduced motion suppresses flybys.
- The distant hills trace the full workout: interval duration sets their width
  and prescribed FTP intensity sets their height, with beveled interval shoulders
  and sloping ramps. A tiny gold cyclist and trail mark progress along the ridge.
- Each workout rolls one of six rescue stories with a different crew, stolen
  object and hometown. Pressing Play on a fresh Arcade ride shows a 16-second
  cutscene: the village, the selected villain's heist, the capture and the cyclist's
  pursuit. The ERG timer starts after the scene; **Skip & start ride** starts
  immediately, and **Back** cancels. Resuming does not replay it. The cast stays
  consistent through the ending, and the heist is not replayed in the riding view.
  The last minute brings the crew home. Short workouts shorten this chapter,
  and endless free rides have no automatic homecoming. Stories follow the
  workout clock, so pauses and skips stay in sync.
- Natural completion in Arcade plays a 12-second arrival, dismount and village
  celebration before the save/upload dialog. **Continue to save ride** skips it
  immediately. Recording has already stopped; the story adds no workout time.
  The ending reflects earned bosses/sectors without awarding extra points.
  Reduced motion shows a still celebration; backgrounding pauses the sequence
  and audio. Classic and manually stopped rides go straight to save as before.
- Terrain speed follows actual power as a percentage of FTP: 100% FTP travels
  two tiles per second (12× the original pace), 50% moves half as fast, and 150%
  moves 1.5× as fast. Zero power stops travel. The current sector's remaining road
  stretches or shrinks with output so its boundary meets the workout timer;
  completed road stays fixed and future sectors use their planned intensity.
  Trainer control, workout duration and exported distance are unchanged.
- The route strip previews the next target, interval duration and time until it
  starts; wide layouts show up to three upcoming intervals. Tap a preview or road
  block in the strip for the interval plan, including target watts and FTP
  percentages. Ramps show directional watt ranges and sloping silhouettes.
  The 3D road rises or falls through each ramp, with the rider's height anchored
  to the workout clock even as power changes the remaining road length.
- Stay within 10% of the current target (minimum tolerance 10 W) to earn energy.
  Every 15 seconds on target increases the combo, up to 4×. Three seconds of
  settling time protects a combo when power drifts. Extra power earns no bonus.
- During coastal and neon chase sectors, rotor drones arrive after random
  18–38 second gaps, with varied entry edges and hover positions. Six accumulated
  seconds on target charge the blaster. Tap the drone within the next eight
  seconds to shoot it; tapping elsewhere in the world fires along the missed
  direction. A miss, an unused charged shot, or 24 seconds hovering without a
  full charge lets the drone steal up to 50 points and fly away. Scores stop at
  zero, and each drone can steal only once. The quest bar shows blaster charge
  during encounters; a gold ring and countdown mark the shooting window.
  Pausing, stale telemetry, Classic, and modal screens freeze combat. A sector
  change or skip releases an unshot drone without theft; committed shots finish.
  Later difficulty tiers introduce Sprocket Beetles, Chain Wasps, and Pulse Orbs alongside
  the original wheel drones and sentinels. Each encounter captures its difficulty and
  motion pattern on arrival; a difficulty change never morphs a target mid-shot.
  Higher difficulty tiers move further and less predictably, capped at tier six, while
  charge time, aiming window, hitboxes, theft limits, and encounter gaps stay fair.
  Drone kills are counted at the finish without changing workout targets or
  awarding extra score. Effects respect the audio toggle, and reduced motion
  preserves the same tap targets without flybys or debris.
- Spend 65% of a non-boss interval on target to secure its sector (+150 points).
  Bosses share the drone blaster: six seconds on target charge a shot, then tap
  the guardian within eight seconds. Only hits damage its shield. Each started
  30 seconds of a hard interval adds an armor hit, capped at six; the final hit
  awards +500 once. A miss or expired shot triggers a counterattack costing up
  to 50 points, followed by another charge cycle. Bosses stay in the fight.
  Recovery earns energy too. Free rides reward pedaling with
  positive power. Missing/stale telemetry and skipped time earn no credit.
- Each world has its own hard-interval guardian: Gear Golem, Bramble Titan,
  Dune Scorpion, Frost Warden, Storm Ray, and Void Regent. They have distinct
  silhouettes, armor, and movement, and share the same charged-shot rules.
  Boss hit requirements depend on interval duration, not difficulty, so short
  hard intervals remain winnable. The opening, cage getaway, distant silhouette
  and battle all show the selected story villain.
- The Gear Golem shares its animated forge body across story scenes and boss
  battles: turning shoulder cogs, piston limbs, furnace core, exhaust stacks,
  and a moving jaw. Armor cracks and sheds sparks as charged shots land.
- Opening and ending scenes have character-anchored dialogue bubbles with
  story-specific taunts, cries for help, and a homecoming conversation. Eighteen
  prerecorded soundtracks cover every opening and both endings for all six
  stories. Refined 16-bit-style vocal chatter accompanies the full written
  script, with three layered retro timbres for the crew and a low boss laugh.
  Cage descent and impact, chains, villain steps, bike departure and braking,
  footsteps, and celebration accents are mixed alongside the dialogue.
  Soundtracks follow the effects toggle, stop on skip, and resume with the paused
  scene after backgrounding. Dialogue remains accessible in reduced motion.
  On the road, the fleeing boss has a separate footstep-and-cage-rattle loop
  that fades with distance and stops when the convoy leaves the road. It follows
  pause, mute and view visibility, and is absent for boss-first openings.
  The [voice generation workflow](tool/ARCADE_VOICES.md) uses procedural synthesis.
  No speech model or API key is required;
  the app bundles only the finished WAVs and plays them offline.
- The **audio menu** controls music and sound effects independently. Effects
  start enabled; music is opt-in. Earned energy pickups, bolts, combo upgrades,
  secured sectors, boss arrivals and boss defeats each have their own cue.
  Routine cues are limited to one per three seconds of earned energy; important
  rewards take priority so pickups cannot cut off a boss-defeat fanfare.
- Four original 32-bar scores follow the biomes: a gentle bell-and-flute waltz,
  a sunny coastal groove, syncopated neon electro, and a dark minor-key boss
  theme with heavy drums and a rising final refrain. Each has changing phrases,
  instrumentation and breakdowns over 56–69 seconds. Revisiting a biome or
  resuming after a pause continues its track instead of repeating the intro.
  Audio stops on pause, leaving Arcade or backgrounding the app. Animation
  respects reduced-motion settings.
- Scores and defeated bosses survive view switches within this workout screen.
  Loading/restarting a workout resets the quest; scores are not saved across
  closing the screen or restarting the app. The finish panel reports your rank,
  secured sectors, bosses, and best combo.
- While a workout is playing, Arcade expands over the device header. Pausing
  or stopping shrinks it back to reveal the header; Classic always keeps it.
  The header stays mounted to preserve connection monitoring, and expansion
  preserves the active Arcade state. Reduced motion switches layouts directly.
  The workout header has a mode switch and ride menu. On Android, tap
  **Overlay** during a ride to float the compact workout over other apps. On
  first use, allow SmartSpin2k to display over other apps and return to the ride.
  Drag the transparent overlay to move it, or tap it to reopen the full workout.
  Structured workouts include the target, interval countdown, and upcoming
  profile. Free Ride shows elapsed time, power, cadence, and available heart rate.
  Fullscreen Arcade has the same action in its toolbar.
  Phones put those actions on a separate row below the device name. While the
  header is hidden during an Arcade ride, labeled in-game mode/menu buttons appear;
  pausing removes those copies as the header returns. Landing screens use the
  header menu rather than repeating it in the workout content.

The world is drawn with Flutter `CustomPainter`; no game engine, network assets,
or additional dependencies are required. Original PCM music is checked in under
`assets/sounds/arcade_*.wav`. Regenerate it with
`dart run tool/generate_arcade_music.dart`.
The six formant-synthesized vocal assets are generated separately with
`python tool/generate_arcade_voices.py` using NumPy/SciPy; see
[the audio regeneration guide](tool/ARCADE_VOICES.md) for setup and full soundtracks.

Run arcade checks with
`flutter test test/arcade_session_test.dart test/arcade_workout_view_test.dart test/arcade_audio_test.dart test/arcade_road_test.dart test/arcade_pedaling_test.dart`.
The widget test can also write previews into `build/` with
`--dart-define=ARCADE_SCREENSHOTS=true` (Windows uses the local Segoe UI font).

### Workout suggestions

The regular workout lobby prescribes a session and searches the built-in, saved,
and connected Intervals.icu libraries for a varied workout within 10% of its
target TSS. When the library lacks a match, the coach builds a ride with a
warm-up, a structured main set, and a cooldown. Easy days use gentle changes
in power. Open **Coaching setup** and choose one preset in **Basic**, or switch
to **Advanced** to select the training principle, methodology and ambition
individually. The description explains the training and fatigue to expect and
estimates riding hours for the next seven days. Advanced options include a
target event, recovery-guided or TSS-driven adjustment, and power prescription.
In either mode, open **Time Commitment** to set a preferred daily riding time and a maximum
length for any coach-suggested session. The starting schedule reserves Monday for rest,
allows 45 minutes Tuesday through Friday and 90 minutes on Saturday and Sunday.
For any weekday, **Use daily plan** follows the usual preference and **Coach decides** lets the coach pick the duration for that day. A separate maximum can cap every suggested session. Completed riding counts toward that day’s
preference. A close library match may run up to 10% longer than the remaining
preferred time (at most five minutes), within the session maximum. Scheduled
Intervals.icu rides retain their original durations and show time conflicts. The card explains the suggestion
in plain language and can recommend a rest day. It shows Intervals.icu Fitness,
Fatigue and Form with a recent-history chart when multiple days are available;
tap or hover over the chart to inspect a day. Workout cards and the library show
estimated TSS from the prescribed power profile. Free rides and max efforts have
unknown planned TSS, displayed as a dash.
All workout profiles use `WorkoutPainter`: classic and arcade lobbies, the arcade
route strip and interval details, recommendation cards, library thumbnails, and
the live classic graph. Profiles share the arcade palette, translucent flat fills,
bright top edges, and ramp geometry. Live graphs retain power, heart rate, cadence,
target labels, and progress. Thumbnail caches regenerate once for the new style.
Profiles, time in zones, and arcade roads share a single palette: teal recovery
(through 55% FTP), blue endurance (75%), green tempo (87%), yellow sweet spot (94%),
orange threshold (105%), coral VO2 max (120%), and violet anaerobic (above 120%).
Ramps change color at zone boundaries; free rides and max efforts use neutral gray.
Arcade encounters and scenery categories remain independent of these display zones.

Classic uses Arcade's navy panels and interactive bottom interval preview, with
upcoming targets, countdowns, and tap-to-open interval details. The reorderable
metrics use equal-width tiles, centered tabular numbers, and separate unit rows.
Classic and Arcade share the same full-width playback and FTP control row,
positioned below the preview. Power traces and target blocks share a linear
scale capped at 0.75 logical pixels per watt, so small differences stay visually
small on tall screens. Trace colors match the metrics, with rounded lines and
subtle endpoint highlights. Cadence/heart-rate scaling and recorded samples are
unchanged.

The selected workout also shows planned time in each training zone,
with watt ranges based on the current FTP. On wide screens this sits below the
selected-workout card. A connected Intervals.icu account without current fitness
metrics gets a reconnect prompt explaining wellness access and its coaching benefits,
after the background fetch completes. Reconnecting bypasses the normal retry cooldown.
Suggestions only load a workout when tapped; starting it remains a separate action.

The coach compares the rolling week's accumulated TSS with the preceding four
weeks and limits progression relative to recent session loads. It uses recorded
training load when available, or estimates it from duration, normalized power, and
FTP for local rides. Ride count or consecutive riding days alone never trigger
rest: short recovery spins and long demanding rides contribute different loads.
Missing per-ride load stays unknown. Without a current Intervals.icu load model,
sparse or incomplete history produces gentle suggestions.
Uploaded local rides are deduplicated against Intervals.icu history. The coach
can recognize hard efforts in the local FIT power record even when long
recoveries bring down the ride's average intensity.

Expand **90-day cycling power** in the coach card to review best average watts
for 5 seconds, 1 minute, 5 minutes, and 20 minutes. When Intervals.icu supplies
a two-parameter power model, the card also shows estimated critical power (W)
and W′ (kJ). The app reads these with activity access and stores a compact
snapshot for the connected athlete on the device. It refreshes the profile
daily when the coach is opened and shows the last successful sync date offline
for up to 30 days. FTP is the default power basis. Riders can choose modeled
or tested critical power, a power-duration curve with optional W′ accounting,
measured maximal lactate steady-state power, or power zones from a metabolic
test. These settings change the loadable interval targets. Missing measurements
fall back to FTP and the recommendation explains the fallback.

**The week ahead** shows the next seven local dates. Open a date to inspect
the workout, duration and effort, then load it into the normal preview. The
forecast counts projected sessions toward fatigue and gives scheduled cycling
workouts on Intervals.icu precedence. It reads the calendar and keeps an
offline copy for up to two days.

On shared bikes, tap the rider icon and name in the workout header to switch,
edit, or add riders before starting. The first rider inherits existing rides,
FTP and connections. Each additional rider has their own local history,
coaching preferences, cache and connected accounts. Open **Connected apps**
in the rider picker to authorize Strava or Intervals.icu for the active rider.

With Intervals.icu wellness access, today's Fitness (CTL), Fatigue (ATL), and
Form (CTL minus ATL) take precedence over the fallback weekly-load cap.
Exceeding a previous weeks' average alone does not force rest when this current
model is available; session size remains limited by recent rides.
Missing individual ride summaries do not override a current CTL/ATL baseline.
If no individual loads are available, current CTL sizes the suggested session.
Goal-dependent relative form thresholds ease the effort; substantial fatigue suggests rest. Optional
sleep, resting HR, and HRV are compared with the rider's prior 28 days (at least
seven measurements). High reported fatigue or soreness also eases the effort.
These are conservative coaching heuristics, not a diagnosis or a reproduction of
Intervals.icu's customizable chart zones. Recent hard rides and recovery checks
still apply. Missing or stale readings are not treated as good
recovery, and readiness/sleep scores with provider-dependent scales are not used.

Local/cache results appear first. FIT parsing and library load estimates run off
the UI isolate, with cached file summaries. Activity, wellness, and library requests run
concurrently in the background with seven-second timeouts and a ten-minute retry
cooldown; library refreshes are limited to once an hour. Recovery snapshots expire
after 15 minutes and only today's measurements affect the suggestion. Existing
Intervals.icu connections may need to reconnect to grant `WELLNESS:READ`.
The existing `ACTIVITY:WRITE` permission also grants activity read access; it
must not be requested alongside `ACTIVITY:READ`. Neither wellness nor activities
are modified by the coach.

For the prescription and workout matching rules, see the
[workout recommendation decision tree](docs/workout-recommendation-decision-tree.md).

### Building from source

To build the app from source:

1. Install Flutter on your development machine
2. Clone this repository
3. Install dependencies:
   ```bash
   flutter pub get
   ```
4. Run the app:
   ```bash
   flutter run
   ```

### iOS build requirements

The app supports iOS 15.0 and later. Build with Xcode 27 or later and the
iOS 27 SDK or later. In the iOS Xcode Cloud workflow, select Xcode 27 or
later under **Environment**. The post-clone script checks the selected Xcode
and device SDK before preparing the archive.

### Apple signing (iOS and macOS)

The Apple Developer **Team ID** is supplied through `APPLE_TEAM_ID`, rather than
stored in the Xcode projects. This is the 10-character membership Team ID, not an
App Group identifier. Debug, Profile, and Release use the same local config.
Without a local signing config or a CI secret, iOS and macOS default to unsigned
test builds. No Apple account or signing credentials are required for this mode.

- **GitHub Actions:** add an Actions repository secret named `APPLE_TEAM_ID`
  under Settings > Secrets and variables > Actions. The Apple build job generates
  its signing config from that secret. GitHub release artifacts remain unsigned;
  the secret is optional for these unsigned builds.
- **Xcode Cloud:** add `APPLE_TEAM_ID` as a secret environment variable for both
  the iOS and macOS workflows (or as a shared variable for both). Enable **Keep
  value redacted**. GitHub secrets are not automatically available to Xcode Cloud.
  Both post-clone scripts generate the config before Xcode starts the build.
  If the variable is missing or empty, they select unsigned test builds instead
  of failing. Use build/test actions without distribution in this mode;
  TestFlight and App Store distribution still require signing.
- **Local Xcode/Flutter builds:** from the repository root on your Mac, run:

  ```sh
  printf 'Apple Developer Team ID: '
  read -r APPLE_TEAM_ID
  export APPLE_TEAM_ID
  /bin/sh tool/configure_apple_signing.sh
  unset APPLE_TEAM_ID
  ```

  Then open `ios/Runner.xcworkspace` or `macos/Runner.xcworkspace` and build as
  usual with your Apple account configured in Xcode. The generated
  `AppleSigning.local.xcconfig` is gitignored and persists for future builds,
  including launches of Xcode from Finder. Rerun the command to change teams.
  Avoid setting Team directly in the project's Signing & Capabilities pane,
  which can write the ID back into the tracked project file.

To switch a configured checkout back to unsigned test builds, run
`APPLE_TEAM_ID= /bin/sh tool/configure_apple_signing.sh`. This clears any previously
saved team overrides. A fresh checkout already defaults to unsigned builds.
Malformed nonempty Team IDs still produce an error to catch configuration typos.
Unsigned iOS builds cannot be installed on physical devices without signing.
Signed device builds and distribution require a team, signing credentials, and
appropriate provisioning profiles. The Team ID remains part of signed app
metadata and existing Git history; this change removes it from tracked build
configuration, not from previously published artifacts or commits.

Before opening the macOS workspace on a fresh checkout (or after `flutter clean`),
run `flutter pub get` and `flutter build macos --release --config-only` on your Mac.
This prepares the generated Xcode configuration, CocoaPods dependencies, and
`FlutterInputs.xcfilelist` / `FlutterOutputs.xcfilelist` needed by Flutter Assemble.
The macOS Xcode Cloud post-clone script runs this preparation automatically before
the archive; the generated files remain gitignored.

## Contributing

This project is part of the SmartSpin2K ecosystem. Contributions are welcome! Please read our contributing guidelines and submit pull requests for any enhancements.

## License

Copyright (C) 2020 Anthony Doud. This project is licensed under the GPL-2.0 License.

## Links

- [SmartSpin2K Project](https://github.com/doudar/SmartSpin2k)
- [Documentation](https://github.com/doudar/SmartSpin2k/wiki)
- [Support Forum](https://github.com/doudar/SmartSpin2k/discussions)

## Acknowledgments

- Anthony Doud (@doudar) for creating the SmartSpin2K project
- All contributors to the SmartSpin2K ecosystem
