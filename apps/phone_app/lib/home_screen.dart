import 'package:flutter/material.dart';

import 'phone_controller.dart';
import 'settings_panel.dart';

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
                    Text('Status: ${c.connection.name}'),
                  ]),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: c.streaming ? c.stopStreaming : c.startStreaming,
                child: Text(c.streaming ? 'Stop' : 'Start streaming'),
              ),
              const SizedBox(height: 16),
              if (c.caps.modes.isNotEmpty)
                SettingsPanel(
                  settings: c.settings,
                  caps: c.caps,
                  onChanged: c.update,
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
