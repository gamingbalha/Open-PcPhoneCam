import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

import 'discovery_service.dart';
import 'pc_controller.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({
    super.key,
    required this.controller,
    required this.onConnected,
  });
  final PcController controller;
  final VoidCallback onConnected;

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  static const _pinLength = 6;

  final _pin = TextEditingController();
  final _manual = TextEditingController();
  bool _remember = true;
  bool _busy = false;
  PhoneEndpoint? _selected;
  String? _manualError;

  PcController get c => widget.controller;

  @override
  void dispose() {
    _pin.dispose();
    _manual.dispose();
    super.dispose();
  }

  Future<void> _connect(PhoneEndpoint e, {bool useRemembered = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (useRemembered) {
        await c.connectRemembered(e);
      } else {
        await c.connectWithPin(e, _pin.text.trim(),
            remember: _remember && !e.deviceId.startsWith('manual:'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted && _isLive(c.connection)) widget.onConnected();
  }

  static bool _isLive(TransportState s) =>
      s == TransportState.connecting ||
      s == TransportState.connected ||
      s == TransportState.reconnecting;

  void _submitManual(String v) {
    final e = parseManualAddress(v);
    setState(() {
      if (e == null) {
        _manualError = 'Enter an address like 192.168.1.20:4242';
      } else {
        _manualError = null;
        _selected = e;
      }
    });
  }

  bool get _pinValid => RegExp(r'^\d{6}$').hasMatch(_pin.text.trim());

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        final selected = _selected;
        final manualSelected = selected != null &&
            !c.phones.any((p) => p.deviceId == selected.deviceId);
        final manualEndpoint =
            selected != null && selected.deviceId.startsWith('manual:');
        return Scaffold(
          appBar: AppBar(title: const Text('PCPhoneCam')),
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: ListView(children: [
              Text('Phones on your network',
                  style: Theme.of(context).textTheme.titleMedium),
              if (c.phones.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('Searching… open the phone app and tap '
                      '"Start streaming".'),
                ),
              for (final p in c.phones)
                ListTile(
                  selected: _selected?.deviceId == p.deviceId,
                  leading: const Icon(Icons.phone_android),
                  title: Text(p.name),
                  subtitle: Text('${p.host}:${p.port}'),
                  trailing: c.isRemembered(p)
                      ? FilledButton(
                          onPressed: _busy
                              ? null
                              : () => _connect(p, useRemembered: true),
                          child: const Text('Connect'))
                      : null,
                  onTap: () => setState(() => _selected = p),
                ),
              if (manualSelected)
                ListTile(
                  selected: true,
                  leading: const Icon(Icons.edit_location_alt),
                  title: Text(selected.name),
                  subtitle: Text('${selected.host}:${selected.port} (manual)'),
                ),
              const Divider(),
              TextField(
                controller: _pin,
                keyboardType: TextInputType.number,
                maxLength: _pinLength,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(labelText: 'PIN from phone'),
                onChanged: (_) => setState(() {}),
              ),
              CheckboxListTile(
                value: _remember && !manualEndpoint,
                onChanged: manualEndpoint
                    ? null
                    : (v) => setState(() => _remember = v ?? false),
                title: const Text('Remember this PC'),
                subtitle: manualEndpoint
                    ? const Text('Remembering needs automatic discovery')
                    : null,
              ),
              FilledButton(
                onPressed: (_selected == null || !_pinValid || _busy)
                    ? null
                    : () => _connect(_selected!),
                child: Text(_busy ? 'Connecting…' : 'Connect with PIN'),
              ),
              const SizedBox(height: 24),
              TextField(
                controller: _manual,
                decoration: InputDecoration(
                  labelText: 'Or enter address (host:port)',
                  helperText:
                      'Use if automatic discovery does not find the phone',
                  errorText: _manualError,
                ),
                onSubmitted: _submitManual,
              ),
              if (c.error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(c.error!, style: TextStyle(color: scheme.error)),
                ),
              if (c.saveWarning != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(c.saveWarning!,
                      style: TextStyle(color: scheme.error)),
                ),
            ]),
          ),
        );
      },
    );
  }
}
