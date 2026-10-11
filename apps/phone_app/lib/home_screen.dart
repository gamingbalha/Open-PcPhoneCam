import 'package:flutter/material.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

import 'phone_controller.dart';
import 'settings_panel.dart';

/// Human-readable connection status for the home screen.
String connectionStatusText(TransportState s) => switch (s) {
      TransportState.idle => 'Waiting for a PC',
      TransportState.authenticating => 'Checking PIN…',
      TransportState.connecting => 'Connecting…',
      TransportState.connected => 'Streaming to PC',
      TransportState.reconnecting => 'Reconnecting…',
      TransportState.failed => 'Connection failed',
      TransportState.closed => 'Disconnected',
    };

/// `ip:port` as shown to the user for manual entry on the PC.
String formatAddress(String ip, int port) => '$ip:$port';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.controller});
  final PhoneController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final c = controller;
        return Scaffold(
          appBar: AppBar(title: const Text('PCPhoneCam')),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(children: [
                    const Text('PIN'),
                    Text(c.pin,
                        key: const Key('pin'),
                        style: Theme.of(context)
                            .textTheme
                            .displayMedium
                            ?.copyWith(letterSpacing: 8)),
                    const SizedBox(height: 8),
                    Text('Status: ${connectionStatusText(c.connection)}',
                        key: const Key('status')),
                  ]),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                key: const Key('toggle'),
                onPressed: c.busy ? null : c.toggle,
                child: Text(c.streaming ? 'Stop' : 'Start streaming'),
              ),
              if (c.streaming && c.port != null && c.addresses.isNotEmpty) ...[
                const SizedBox(height: 12),
                for (final ip in c.addresses)
                  SelectableText('Address: ${formatAddress(ip, c.port!)}',
                      key: const Key('address')),
                Text(
                  'Use this if your PC does not find the phone automatically.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              if (c.lastError != null) ...[
                const SizedBox(height: 12),
                Card(
                  color: Theme.of(context).colorScheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(c.lastError!, key: const Key('error')),
                  ),
                ),
              ],
              if (c.notice != null) ...[
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(c.notice!, key: const Key('notice')),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              if (c.caps.modes.isNotEmpty)
                SettingsPanel(
                  settings: c.settings,
                  caps: c.caps,
                  onChanged: c.update,
                  audioAvailable: c.microphoneAllowed,
                ),
              const SizedBox(height: 16),
              Text('Trusted PCs', style: Theme.of(context).textTheme.titleMedium),
              for (final e in c.trustedPcs)
                ListTile(
                  title: Text(e.label),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete),
                    onPressed: () => c.revoke(e.id),
                  ),
                ),
              if (c.trustedPcs.isEmpty) const Text('None yet'),
            ],
          ),
        );
      },
    );
  }
}
