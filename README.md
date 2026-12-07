# SmartSpin2k Companion App

Use the companion app to set up a SmartSpin2k, shift from your phone, or ride a workout. If you ride in Zwift or TrainerRoad, you can close the companion app after setup. If you ride here, the app runs the intervals, shows what’s coming next, and records the session.

[Download for iPhone or iPad](https://apps.apple.com/us/app/smartspin2k-companion-app/id6477836948) · [Get it on Google Play](https://play.google.com/store/apps/details?id=com.smartspin2k.app) · [Desktop releases and Android APK](https://github.com/doudar/SS2kConfigApp/releases) · [Rider guides](https://docs.smartspin2k.com)

| Your trainer | Your handlebars | Your workout |
| --- | --- | --- |
| ![Device dashboard with tiles for Virtual Shifter, Settings, Power Table, and Workout](docs/readme-images/device.png) | ![Virtual Shifter showing gear 12, 247 watts, 88 rpm, and the two shift buttons](docs/readme-images/shifter.png) | ![Crank Quest on a phone with the rider on a floating road and the interval countdown above](docs/readme-images/arcade-phone.png) |

## Connect your bike

On a new installation, the setup guide walks through the mount and wiring, button direction, motor movement, and where your watts come from. Pedal during the bike-data check so you can see whether cadence and power are coming through. If your SmartSpin2k is already set up, choose **Exit Setup** to go straight to the scan. The scan also finds compatible Bluetooth FTMS trainers for workouts.

1. **Find the trainer.** Power it up and scan over Bluetooth. On firmware that supports secure pairing, wait for the prompt, release both shifters, then hold them together for two seconds. Each phone or computer pairs separately.
2. **Connect your sensors.** Open **Settings → Bluetooth** to select the bike or power meter, heart-rate monitor, and remote you use. Open **Virtual Shifter** to see the readings as you pedal and try the shift buttons.
3. **Add Wi-Fi if you want it.** Enter the trainer’s Wi-Fi details in **Settings → Network**. On the same network, the app can discover it using Direct Connect (DirCon). Your saved pairing works over either connection.

To remove a pairing, tap the trainer name and choose **Unpair trainer**. If the connection drops during removal, reconnect and choose **Finish unpairing**. To explore without a trainer, tap the bottom-left corner of the welcome screen five times, then tap **Demo Mode**.

## Set up the trainer

| Adjust a shift | Select a sensor | Back up your setup |
| --- | --- | --- |
| ![Basic settings for shift size, button direction, incline multiplier, and ERG sensitivity](docs/readme-images/basic-settings.png) | ![Saved Power Meter screen with scan and save controls](docs/readme-images/sensors.png) | ![Settings backup menu offering saved copies and file import and export](docs/readme-images/settings-backups.png) |

**Gearing and resistance.** Use the Virtual Shifter on the bike or at the workbench. It shows watts, cadence, heart rate, and the current gear together. Adjust shift size, swap the buttons, or change how much the trainer responds to hills. On firmware with virtual gearing, choose a road, mountain, gravel, or mixed-terrain groupset. **Save & restore settings** keeps named copies of your setup and lets you exchange presets as files.

**Calibration.** Open **Maintenance → Calibrate Trainer** and follow the pedaling prompts. You can watch the trainer find the ends of the knob’s travel and, on supported bikes, build its resistance map. If the knob stops early or the motor keeps pushing at the end, the troubleshooting screen helps you adjust homing force.

**Power Table.** The trainer learns how knob position, cadence, and watts relate on your bike. Compare the cadence curves, swap the chart axes, or watch where the current ERG target falls. **Table tools** lets you read and write the trainer’s table, keep a local copy, import or export a file, generate a table, or clear it.

| A power curve at each cadence | Power table files and trainer controls |
| --- | --- |
| ![Power Table with live ride metrics and colored curves for different cadences](docs/readme-images/power-table.png) | ![Power Table Management showing save, load, manage, import, export, clear, and generate](docs/readme-images/table-tools.png) |

## Ride a workout

Open **Workout** for a free ride, a built-in session, a saved workout, or a Zwift workout file (`.zwo`). With Intervals.icu connected, you can also load a planned ride or browse your workout library. Set your functional threshold power (FTP) and the preview shows the target watts, time in each zone, duration, and estimated training load.

| Pick a session | Follow the intervals |
| --- | --- |
| ![Workout lobby with Sweet Spot Builder selected and time in zones beneath the workout profile](docs/readme-images/workout-lobby.webp) | ![Classic workout screen showing measured power against the interval targets](docs/readme-images/classic.png) |

In **Classic**, the power trace shows how closely you’re riding the target. Tap an upcoming interval to inspect it, reorder the metrics, or turn on spoken cues and on-screen workout messages. You can pause, skip a segment, and adjust FTP during the ride. On Android, **Overlay** keeps watts, cadence, and the interval countdown visible over another app.

In **Crank Quest**, the road follows the same intervals. Stay close to the target to charge the blaster, tap drones as they pass, and take on a guardian during the hard efforts. Recovery intervals count toward your score too. There are six stories and worlds, a rider customizer, and separate music and effects controls. Switch between Arcade and Classic mid-ride without losing your place.

![Crank Quest boss encounter with live power, a target, and the route profile under the road](docs/readme-images/crank-quest.webp)

## Plan the week

Pick your rider profile before opening the coach, especially on a shared bike. Each rider has their own FTP, local history, coaching preferences, and connected accounts. The coach works from completed rides on the device. An Intervals.icu connection adds planned workouts, training load, power records, and available recovery data.

Start with a goal in **Coaching setup → Basic**. Set how much time you have on each day and the longest ride you want suggested. **Advanced** lets you plan around an event, choose a training method, and set how the coach prescribes power. FTP is the default. If you have test results, you can also use critical power, a power-duration curve, lactate steady-state power, or measured zones.

![The week ahead showing suggested rides and rest days on a seven-day calendar](docs/readme-images/training-week.png)

Tap a day to see the intervals and why the coach picked them. It can suggest a library workout, build a session for your available time, or leave the day open for recovery. The 90-day power view shows your best efforts from five seconds to twenty minutes when those records are available. [How workout recommendations are made](docs/workout-recommendation-decision-tree.md)

## Save the ride

At the finish, review the session and save or share its FIT file. Connect Strava or Intervals.icu under the active rider’s **Connected apps** to upload there. For an indoor ride with a map, choose an outline or a skyline drawn from your power over the ride. You can also record just the workout metrics. [Intervals.icu integration](INTERVALS_ICU_INTEGRATION.md)

| Saving from the app | An exported power skyline |
| --- | --- |
| ![Virtual Shifter beside the Save your ride dialog with sharing and upload choices](docs/readme-images/save-ride.webp) | ![Example ride-map skyline tracing efforts over the ride with average watts and training load below](docs/readme-images/skyline.png) |

## Firmware updates and troubleshooting

- **Update Firmware** checks the signed release manifest and verifies the downloaded image for your trainer. You can also choose an official release ZIP or a local binary. For a file without a valid official signature, the app asks whether you trust the author.
- Paired firmware accepts updates over Bluetooth or DirCon. The app also recognizes older firmware and its BLE or HTTP update methods. If a previously paired trainer is running older firmware, **Use older firmware** confirms the change.
- **Maintenance → View Logs** lets you inspect and share a trainer log. For bench testing, tap **App Version** four times to unlock **Developer Options** for simulated power, cadence, heart rate, and ERG targets. [Firmware repository](https://github.com/doudar/SmartSpin2k) · [Rider support](https://github.com/doudar/SmartSpin2k/discussions)

## Run from source

This is a Flutter app. Check [pubspec.yaml](pubspec.yaml) for the Flutter and Dart versions supported by this checkout. Select an emulator or device and run the following from the repository root.

```sh
flutter pub get
flutter run
```

Run the tests with `flutter test`. The app gets its settings schema and codecs from the commit of [SS2kProtocol](https://github.com/doudar/SS2kProtocol) pinned in the pubspec. [Device dashboard preview tests](docs/device-screen-previews.md)

<details>
<summary>Apple builds and signing</summary>

iOS supports deployment to iOS 15 and later. This project’s archive workflow requires Xcode 27 or later and the iOS 27 SDK or later. Select that toolchain in Xcode Cloud as well.

For a signed local build, set `APPLE_TEAM_ID` to your 10-character Apple Developer Team ID and run `/bin/sh tool/configure_apple_signing.sh` on your Mac. It writes the ignored local signing configuration. For unsigned test builds, run `APPLE_TEAM_ID= /bin/sh tool/configure_apple_signing.sh`. Physical iOS devices, TestFlight, and distribution require signing and appropriate provisioning.

GitHub Actions reads the optional `APPLE_TEAM_ID` repository secret. Release artifacts from that workflow are unsigned. Set the secret separately in Xcode Cloud for each Apple workflow that needs signing. Before opening the macOS workspace on a fresh checkout, run `flutter pub get` and `flutter build macos --release --config-only`. Then open `macos/Runner.xcworkspace` or, for iOS, `ios/Runner.xcworkspace`.

</details>

SmartSpin2k Companion App is licensed under GPL-2.0. Copyright © 2020 Anthony Doud and contributors.
