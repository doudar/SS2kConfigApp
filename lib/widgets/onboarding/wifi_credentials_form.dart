import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../../utils/device_data.dart';
import '../../utils/constants.dart';
import '../network_settings_save.dart';

/// Shared SSID + password form for network settings and the wizard WiFi step.
/// Saves WiFi credentials together and offers a reboot when they change.
class WifiCredentialsForm extends StatefulWidget {
  final BluetoothDevice device;

  const WifiCredentialsForm({Key? key, required this.device}) : super(key: key);

  @override
  State<WifiCredentialsForm> createState() => _WifiCredentialsFormState();
}

class _WifiCredentialsFormState extends State<WifiCredentialsForm> {
  late DeviceData _bleData;
  final TextEditingController _ssidController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  bool _passwordVisible = false;
  bool _saved = false;
  bool _saving = false;
  bool _passwordMissing = false;
  String? _savedSsid;
  String _savedPassword = '';
  StreamSubscription<CharacteristicChangeEvent>? _sub;

  @override
  void initState() {
    super.initState();
    _bleData = DeviceDataManager.forDevice(widget.device);

    // Pre-fill from any already-loaded BLE data.
    final ssidMap = _charFor(ssidVname);
    _ssidController.text = ssidMap?['value'] as String? ?? '';

    // Refresh the name if the device sends an updated value. The password is
    // never read back, so its field only holds what the user types here.
    _sub = _bleData.characteristicChanges
        .where((e) => e.vName == ssidVname)
        .listen((e) {
          if (!mounted || _saving) return;
          final v = _charFor(ssidVname)?['value'] as String? ?? '';
          if (_ssidController.text != v) {
            setState(() => _ssidController.text = v);
          }
        });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _ssidController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Map? _charFor(String vName) => _bleData.customCharacteristic
      .cast<Map?>()
      .firstWhere((c) => c?['vName'] == vName, orElse: () => null);

  /// Whether the form names a different network than the SmartSpin2k has. The
  /// name on record is fixed at the first save attempt, because the device can
  /// echo a new name even when the rest of that save fails.
  bool get _isNewNetwork {
    final ssid = _ssidController.text.trim();
    final current = _savedSsid ?? _charFor(ssidVname)?['value'] as String?;
    return ssid.isNotEmpty && ssid != current;
  }

  Future<void> _save() async {
    if (_saving) return;
    final ssidMap = _charFor(ssidVname);
    final pwMap = _charFor(passwordVname);
    if (ssidMap == null || pwMap == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'WiFi settings are not available yet. Please try again.',
          ),
        ),
      );
      return;
    }
    final ssid = _ssidController.text.trim();
    final password = _passwordController.text;
    // The stored password belongs to the current network, and a network that
    // needs none is not supported.
    if (_isNewNetwork && password.isEmpty) {
      setState(() => _passwordMissing = true);
      return;
    }
    _savedSsid ??= ssidMap['value'] as String? ?? '';
    setState(() => _saving = true);
    final saved = await saveNetworkSettings(
      context: context,
      deviceData: _bleData,
      device: widget.device,
      settings: [
        {...ssidMap, 'value': ssid},
        // Older firmware erases the stored password on an empty write.
        if (password.isNotEmpty) {...pwMap, 'value': password},
      ],
      changed:
          ssid != _savedSsid ||
          (password.isNotEmpty && password != _savedPassword),
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      _saved = saved;
      if (saved) {
        _savedSsid = ssid;
        if (password.isNotEmpty) _savedPassword = password;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _ssidController,
          enabled: !_saving,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(
            labelText: 'Network name (SSID)',
            border: OutlineInputBorder(),
          ),
          textInputAction: TextInputAction.next,
          onChanged: (_) => setState(() {
            _saved = false;
            _passwordMissing = false;
          }),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _passwordController,
          enabled: !_saving,
          autocorrect: false,
          enableSuggestions: false,
          obscureText: !_passwordVisible,
          decoration: InputDecoration(
            labelText: 'Password',
            helperText: _isNewNetwork
                ? 'Required for a new network. Open networks without a password are not supported.'
                : 'Leave blank to keep the password already saved.',
            helperMaxLines: 3,
            errorText: _passwordMissing
                ? 'Enter the password for this network. Open networks without a password are not supported.'
                : null,
            errorMaxLines: 3,
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              tooltip: _passwordVisible ? 'Hide password' : 'Show password',
              icon: Icon(
                _passwordVisible ? Icons.visibility : Icons.visibility_off,
              ),
              onPressed: () =>
                  setState(() => _passwordVisible = !_passwordVisible),
            ),
          ),
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _save(),
          onChanged: (_) => setState(() {
            _saved = false;
            _passwordMissing = false;
          }),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton(
              onPressed: _saving ? null : _save,
              child: const Text('Save to SmartSpin2k'),
            ),
            if (_saved) ...[
              const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.check_circle, color: Colors.green, size: 20),
                  SizedBox(width: 4),
                  Text('Saved', style: TextStyle(color: Colors.green)),
                ],
              ),
            ],
          ],
        ),
      ],
    );
  }
}
