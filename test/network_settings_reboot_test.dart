import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ss2kconfigapp/utils/constants.dart';
import 'package:ss2kconfigapp/utils/device_data.dart';
import 'package:ss2kconfigapp/utils/settings_snapshot_protocol.dart';
import 'package:ss2kconfigapp/widgets/bool_card.dart';
import 'package:ss2kconfigapp/widgets/onboarding/wifi_credentials_form.dart';
import 'package:ss2kconfigapp/widgets/plain_text_card.dart';
import 'package:ss2kconfigapp/widgets/setting_tile.dart';

class _DeviceData extends DeviceData {
  final writes = <List<int>>[];
  int? failReference;

  @override
  void startConnectionMonitor(
    BluetoothDevice device, {
    Future<void> Function()? onReconnected,
  }) {}

  @override
  Future<void> writeCustomCharacteristic(
    BluetoothDevice device,
    List<int> value, {
    TransportOpPriority priority = TransportOpPriority.background,
  }) async {
    writes.add(List.of(value));
    if (value[1] == failReference) throw StateError('Disconnected');
  }
}

void main() {
  final device = BluetoothDevice.fromId('network-settings-test');
  late _DeviceData data;
  Map setting(String name) =>
      data.customCharacteristic.firstWhere((c) => c['vName'] == name);
  int reference(String name) => int.parse(setting(name)['reference']);
  List<int> getCommands() => data.writes.map((w) => w[1]).toList();

  setUp(() {
    data = _DeviceData()..configAppCompatibleFirmware = true;
    setting(ssidVname)['value'] = 'Original network';
    setting(passwordVname)['value'] = '';
    setting(autoUpdateVname)['value'] = 'true';
    DeviceDataManager.updateDataForDevice(device, data);
  });

  tearDown(() {
    DeviceDataManager.clearDataForDevice(device);
    data.dispose();
  });

  Future<void> host(WidgetTester tester, Widget editor) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      Scaffold(body: SingleChildScrollView(child: editor)),
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  testWidgets('Basic room temperature saves a typed value before persisting', (
    tester,
  ) async {
    final room = setting('BLE_roomTemperatureF')..['value'] = '72';
    await host(tester, SettingEditor(device: device, c: room));
    await tester.enterText(find.byType(TextField), '65');
    await tap(tester, 'SAVE');
    expect(data.writes, [
      [2, 0x39, 65, 0],
      [2, 0x18, 1], // The paired transport canonicalizes this legacy action.
    ]);
    expect(find.text('Open'), findsOneWidget);
  });

  for (final name in [ssidVname, passwordVname]) {
    testWidgets('$name saves before prompting and Later does not reboot', (
      tester,
    ) async {
      await host(tester, plainTextCard(device: device, c: setting(name)));
      await tester.enterText(find.byType(TextField), 'Changed value');
      await tap(tester, 'SAVE');
      expect(find.text('Reboot SmartSpin2k?'), findsOneWidget);
      expect(getCommands(), [reference(name), reference(saveVname)]);
      await tap(tester, 'Later');
      expect(getCommands(), [reference(name), reference(saveVname)]);
      expect(find.text('Open'), findsOneWidget);
    });
  }

  testWidgets('Reboot now sends reboot only after saving', (tester) async {
    await host(tester, plainTextCard(device: device, c: setting(ssidVname)));
    await tester.enterText(find.byType(TextField), 'New network');
    await tap(tester, 'SAVE');
    await tap(tester, 'Reboot now');
    expect(getCommands(), [
      reference(ssidVname),
      reference(saveVname),
      reference(rebootVname),
    ]);
    expect(find.text('SmartSpin2k is rebooting'), findsOneWidget);
    expect(data.isUserDisconnect, isFalse);
  });

  testWidgets('unchanged network value saves without a prompt', (tester) async {
    await host(tester, plainTextCard(device: device, c: setting(ssidVname)));
    await tap(tester, 'SAVE');
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Open'), findsOneWidget);
  });

  testWidgets('keyboard submit saves and prompts', (tester) async {
    await host(tester, plainTextCard(device: device, c: setting(ssidVname)));
    await tester.enterText(find.byType(TextField), 'New network');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Reboot SmartSpin2k?'), findsOneWidget);
    expect(getCommands(), [reference(ssidVname), reference(saveVname)]);
    await tap(tester, 'Later');
  });

  for (final failingCommand in [ssidVname, saveVname]) {
    testWidgets('$failingCommand failure keeps editor open without a prompt', (
      tester,
    ) async {
      data.failReference = reference(failingCommand);
      await host(tester, plainTextCard(device: device, c: setting(ssidVname)));
      await tester.enterText(find.byType(TextField), 'New network');
      await tap(tester, 'SAVE');
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(plainTextCard), findsOneWidget);
      expect(
        find.textContaining('Could not save network settings.'),
        findsOneWidget,
      );
      expect(getCommands(), isNot(contains(reference(rebootVname))));

      // Firmware may echo a write even though persisting it failed.
      setting(ssidVname)['value'] = 'New network';
      data.failReference = null;
      await tap(tester, 'SAVE');
      expect(find.text('Reboot SmartSpin2k?'), findsOneWidget);
      await tap(tester, 'Later');
    });
  }

  testWidgets('reboot failure preserves saved settings and reports failure', (
    tester,
  ) async {
    data.failReference = reference(rebootVname);
    await host(tester, plainTextCard(device: device, c: setting(ssidVname)));
    await tester.enterText(find.byType(TextField), 'New network');
    await tap(tester, 'SAVE');
    await tap(tester, 'Reboot now');
    expect(setting(ssidVname)['value'], 'New network');
    expect(
      find.textContaining('Settings saved, but reboot failed.'),
      findsOneWidget,
    );
    expect(find.text('SmartSpin2k is rebooting'), findsNothing);
  });

  testWidgets('UDP logging shows the disclosure before enabling broadcast', (
    tester,
  ) async {
    const title = 'Broadcast diagnostic logs over WiFi';
    const disclosure =
        'Devices on your local network can receive ride metrics and connection details while this is on.';
    final logging = setting(udpLoggingVname);
    expect(logging['isSetting'], isTrue);
    expect(logging['settingType'], SettingType.advanced);
    logging['value'] = 'false';
    await host(tester, SettingTile(device: device, c: logging));
    expect(find.text(disclosure), findsOneWidget);
    expect(find.text('Off'), findsOneWidget);

    await tap(tester, title);
    expect(find.text(disclosure), findsOneWidget);
    expect(data.writes.where((w) => w[0] == 2), isEmpty);
    for (final value in [1, 0]) {
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(data.writes.last.take(3), [0x02, 0x2e, value]);
    }
    await tap(tester, 'SAVE');
    expect(data.writes.last[1], reference(saveVname));
    expect(find.text('Off'), findsOneWidget);
  });

  testWidgets('network toggle prompts after Save', (tester) async {
    await host(tester, boolCard(device: device, c: setting(autoUpdateVname)));
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.text('Off'), findsOneWidget);
    expect(data.writes, isEmpty);
    await tap(tester, 'SAVE');
    expect(find.text('Reboot SmartSpin2k?'), findsOneWidget);
    expect(getCommands(), [reference(autoUpdateVname), reference(saveVname)]);
    await tap(tester, 'Later');
  });

  testWidgets('reverting a network toggle does not prompt', (tester) async {
    await host(tester, boolCard(device: device, c: setting(autoUpdateVname)));
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tap(tester, 'SAVE');
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('wizard saves both credentials before a single reboot prompt', (
    tester,
  ) async {
    await host(tester, WifiCredentialsForm(device: device));
    await tester.enterText(find.byType(TextField).first, 'New network');
    await tester.enterText(find.byType(TextField).last, 'New password');
    await tap(tester, 'Save to SmartSpin2k');
    expect(getCommands(), [
      reference(ssidVname),
      reference(passwordVname),
      reference(saveVname),
    ]);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(setting(ssidVname)['value'], 'New network');
    expect(setting(passwordVname)['value'], isEmpty);
    await tap(tester, 'Later');
    expect(find.text('Saved'), findsOneWidget);
    await tap(tester, 'Save to SmartSpin2k');
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('a blank password keeps the saved one for the same network', (
    tester,
  ) async {
    await host(tester, WifiCredentialsForm(device: device));
    expect(find.textContaining('Leave blank to keep'), findsOneWidget);
    await tap(tester, 'Save to SmartSpin2k');
    expect(getCommands(), [reference(ssidVname), reference(saveVname)]);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Saved'), findsOneWidget);
  });

  testWidgets('a new network needs a password', (tester) async {
    await host(tester, WifiCredentialsForm(device: device));
    await tester.enterText(find.byType(TextField).first, 'New network');
    await tester.pump();
    expect(find.textContaining('Required for a new network.'), findsOneWidget);
    for (final submit in [
      () => tap(tester, 'Save to SmartSpin2k'),
      () => tester.testTextInput.receiveAction(TextInputAction.done),
    ]) {
      await tester.showKeyboard(find.byType(TextField).last);
      await submit();
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Enter the password for this network.'),
        findsOneWidget,
      );
      expect(data.writes, isEmpty);
      expect(find.text('Saved'), findsNothing);
      expect(setting(ssidVname)['value'], 'Original network');
    }

    await tester.enterText(find.byType(TextField).last, 'New password');
    await tester.pumpAndSettle();
    expect(find.textContaining('Enter the password'), findsNothing);
    await tap(tester, 'Save to SmartSpin2k');
    expect(getCommands(), [
      reference(ssidVname),
      reference(passwordVname),
      reference(saveVname),
    ]);
    await tap(tester, 'Later');
  });

  testWidgets('restoring the original name allows a blank password again', (
    tester,
  ) async {
    await host(tester, WifiCredentialsForm(device: device));
    await tester.enterText(find.byType(TextField).first, 'New network');
    await tap(tester, 'Save to SmartSpin2k');
    await tester.enterText(find.byType(TextField).first, ' Original network ');
    await tester.pumpAndSettle();
    expect(find.textContaining('Enter the password'), findsNothing);
    await tap(tester, 'Save to SmartSpin2k');
    expect(getCommands(), [reference(ssidVname), reference(saveVname)]);
  });

  testWidgets('clearing the network name needs no password', (tester) async {
    await host(tester, WifiCredentialsForm(device: device));
    await tester.enterText(find.byType(TextField).first, '');
    await tap(tester, 'Save to SmartSpin2k');
    expect(getCommands(), [reference(ssidVname), reference(saveVname)]);
    await tap(tester, 'Later');
  });

  testWidgets('a first network needs a password when none is on record', (
    tester,
  ) async {
    setting(ssidVname)['value'] = null;
    await host(tester, WifiCredentialsForm(device: device));
    await tester.enterText(find.byType(TextField).first, 'New network');
    await tap(tester, 'Save to SmartSpin2k');
    expect(data.writes, isEmpty);
  });

  testWidgets('a half-finished save still needs the password on retry', (
    tester,
  ) async {
    data.failReference = reference(passwordVname);
    await host(tester, WifiCredentialsForm(device: device));
    await tester.enterText(find.byType(TextField).first, 'New network');
    await tester.enterText(find.byType(TextField).last, 'New password');
    await tap(tester, 'Save to SmartSpin2k');
    // The device echoes the name although the password never arrived.
    setting(ssidVname)['value'] = 'New network';
    data.writes.clear();
    data.failReference = null;
    await tester.enterText(find.byType(TextField).last, '');
    await tap(tester, 'Save to SmartSpin2k');
    expect(data.writes, isEmpty);
  });

  testWidgets('a device update does not clear a password being typed', (
    tester,
  ) async {
    await host(tester, WifiCredentialsForm(device: device));
    await tester.enterText(find.byType(TextField).last, 'Half typed');
    data.debugDecodeCustomValue([0x80, reference(passwordVname)]);
    await tester.pumpAndSettle();
    expect(find.text('Half typed'), findsOneWidget);
  });

  test('a password returned by older firmware is not kept', () {
    data.debugDecodeCustomValue([
      0x80,
      reference(passwordVname),
      ...utf8.encode('device password'),
    ]);
    expect(setting(passwordVname)['value'], isEmpty);

    final snapshot = utf8.encode(
      jsonEncode({'ssid': 'Device network', 'password': 'device password'}),
    );
    data.debugDecodeCustomValue([
      0x80,
      settingsSnapshotReference,
      settingsSnapshotVersion,
      0,
      0,
      1,
      0,
      ...snapshot,
    ]);
    expect(setting(ssidVname)['value'], 'Device network');
    expect(setting(passwordVname)['value'], isEmpty);
  });

  test('loading settings onto the device never writes the password', () async {
    await data.saveAllSettings(device);
    expect(getCommands(), contains(reference(ssidVname)));
    expect(getCommands(), contains(reference(saveVname)));
    expect(getCommands(), isNot(contains(reference(passwordVname))));
  });

  testWidgets('wizard does not claim success when password write fails', (
    tester,
  ) async {
    data.failReference = reference(passwordVname);
    await host(tester, WifiCredentialsForm(device: device));
    await tester.enterText(find.byType(TextField).last, 'New password');
    await tap(tester, 'Save to SmartSpin2k');
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Saved'), findsNothing);
    expect(getCommands(), [reference(ssidVname), reference(passwordVname)]);
  });
}
