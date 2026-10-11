import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

import 'pc_controller.dart';
import 'settings_panel.dart';

/// Overlay text for the viewer; null when the stream is live.
String? viewerStatusText(TransportState s, String? error) => switch (s) {
      TransportState.connected => null,
      TransportState.reconnecting => 'Reconnecting…',
      TransportState.failed => error ?? 'Connection failed',
      TransportState.closed || TransportState.idle => 'Disconnected',
      TransportState.connecting ||
      TransportState.authenticating =>
        'Connecting…',
    };

class ViewerScreen extends StatelessWidget {
  const ViewerScreen({
    super.key,
    required this.controller,
    required this.onClosed,
  });
  final PcController controller;
  final VoidCallback onClosed;

  Future<void> _back() async {
    await controller.disconnect();
    onClosed();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final t = controller.transport;
        final eff = t.effectiveSettings;
        final caps = t.capabilities;
        // The receiver's video view applies the rotation itself.
        final turns = eff?.orientation.quarterTurns ?? 0;
        final failed = controller.connection == TransportState.failed;
        final ended = failed ||
            controller.connection == TransportState.closed ||
            controller.connection == TransportState.idle;
        final status =
            viewerStatusText(controller.connection, controller.error);
        final warning = controller.saveWarning;
        final scheme = Theme.of(context).colorScheme;
        return Scaffold(
          body: Row(children: [
            Expanded(
              child: Stack(fit: StackFit.expand, children: [
                ColoredBox(
                  color: Colors.black,
                  child: t.buildVideoView(quarterTurns: turns),
                ),
                if (status != null)
                  Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Chip(label: Text(status)),
                        if (ended) ...[
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed: _back,
                            child: const Text('Back'),
                          ),
                        ],
                      ],
                    ),
                  ),
                Positioned(
                  top: 8,
                  left: 8,
                  child: IconButton.filledTonal(
                    tooltip: 'Back',
                    icon: const Icon(Icons.arrow_back),
                    onPressed: _back,
                  ),
                ),
              ]),
            ),
            SizedBox(
              width: 280,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: ListView(children: [
                  if (caps == null)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 12),
                      child: Text('Waiting for the phone…'),
                    ),
                  IgnorePointer(
                    ignoring: caps == null,
                    child: ExcludeFocus(
                      excluding: caps == null,
                      child: Opacity(
                        opacity: caps == null ? 0.4 : 1,
                        child: SettingsPanel(
                          settings: eff ?? StreamSettings.defaults,
                          caps: caps ?? CameraCapabilities(const {}),
                          onChanged: caps == null
                              ? (_) {}
                              : (s) => unawaited(controller.requestSettings(s)),
                        ),
                      ),
                    ),
                  ),
                  if (controller.error != null && !failed)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(controller.error!,
                          style: TextStyle(color: scheme.error)),
                    ),
                  if (warning != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child:
                          Text(warning, style: TextStyle(color: scheme.error)),
                    ),
                ]),
              ),
            ),
          ]),
        );
      },
    );
  }
}
