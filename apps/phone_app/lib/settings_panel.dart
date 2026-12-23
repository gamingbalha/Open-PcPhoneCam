import 'package:flutter/material.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

List<int> _fpsOptionsFor(int maxFps) => <int>{
      for (final f in const [15, 24, 30, 60, 90, 120])
        if (f <= maxFps) f,
      maxFps,
    }.toList()
      ..sort();

/// Nearest option; ties go to the lower value.
int _nearest(List<int> options, int fps) {
  var best = options.first;
  for (final o in options) {
    if ((o - fps).abs() < (best - fps).abs()) best = o;
  }
  return best;
}

/// Shared by the phone UI. (The PC app has its own copy in `pc_app`; both are
/// small enough that sharing them would cost more than it saves.)
class SettingsPanel extends StatelessWidget {
  const SettingsPanel({
    super.key,
    required this.settings,
    required this.caps,
    required this.onChanged,
    this.audioAvailable = true,
  });

  /// False when the microphone permission is denied: the audio switch is
  /// disabled and a caption explains why.
  final bool audioAvailable;

  final StreamSettings settings;
  final CameraCapabilities caps;
  final ValueChanged<StreamSettings> onChanged;

  @override
  Widget build(BuildContext context) {
    final modes = caps.modesFor(settings.camera);
    final current = modes.where(
        (m) => m.width == settings.width && m.height == settings.height);
    final maxFps = current.isEmpty ? settings.fps : current.first.maxFps;
    final fpsOptions = _fpsOptionsFor(maxFps);
    final cameras = [
      for (final f in CameraFacing.values)
        if (caps.modesFor(f).isNotEmpty) f,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Labeled<CameraFacing>(
          key: const Key('camera'),
          label: 'Camera',
          value: cameras.contains(settings.camera) ? settings.camera : null,
          items: [
            for (final f in cameras)
              DropdownMenuItem(value: f, child: Text(f.name)),
          ],
          onChanged: (f) {
            if (f == null) return;
            final mode =
                caps.closestMode(f, settings.width, settings.height);
            onChanged(settings.copyWith(
              camera: f,
              width: mode.width,
              height: mode.height,
              fps: _nearest(_fpsOptionsFor(mode.maxFps),
                  settings.fps.clamp(1, mode.maxFps)),
            ));
          },
        ),
        _Labeled<(int, int)>(
          key: const Key('resolution'),
          label: 'Resolution',
          value: current.isEmpty ? null : (settings.width, settings.height),
          items: [
            for (final m in modes)
              DropdownMenuItem(
                value: (m.width, m.height),
                child: Text('${m.width}×${m.height}'),
              ),
          ],
          onChanged: (r) {
            if (r == null) return;
            final mode = modes
                .firstWhere((m) => m.width == r.$1 && m.height == r.$2);
            onChanged(settings.copyWith(
              width: r.$1,
              height: r.$2,
              fps: _nearest(_fpsOptionsFor(mode.maxFps),
                  settings.fps.clamp(1, mode.maxFps)),
            ));
          },
        ),
        _Labeled<int>(
          key: const Key('fps'),
          label: 'Frame rate',
          value: fpsOptions.contains(settings.fps) ? settings.fps : null,
          items: [
            for (final f in fpsOptions)
              DropdownMenuItem(value: f, child: Text('$f fps')),
          ],
          onChanged: (f) {
            if (f != null) onChanged(settings.copyWith(fps: f));
          },
        ),
        _Labeled<StreamOrientation>(
          label: 'Orientation',
          value: settings.orientation,
          items: const [
            DropdownMenuItem(
                value: StreamOrientation.landscape, child: Text('Landscape')),
            DropdownMenuItem(
                value: StreamOrientation.portrait, child: Text('Portrait')),
            DropdownMenuItem(
                value: StreamOrientation.landscapeReverse,
                child: Text('Landscape (reverse)')),
            DropdownMenuItem(
                value: StreamOrientation.portraitReverse,
                child: Text('Portrait (reverse)')),
          ],
          onChanged: (o) {
            if (o != null) onChanged(settings.copyWith(orientation: o));
          },
        ),
        SwitchListTile(
          key: const Key('audio'),
          title: const Text('Send audio'),
          subtitle: audioAvailable
              ? null
              : const Text(
                  'Microphone permission denied — allow it in Android '
                  'settings to send audio.',
                  key: Key('audio-caption')),
          value: audioAvailable && settings.audioEnabled,
          onChanged: audioAvailable
              ? (v) => onChanged(settings.copyWith(audioEnabled: v))
              : null,
        ),
      ],
    );
  }
}

/// A labelled dropdown. Uses [DropdownButton] (not the form field) because the
/// selected value must follow the `value` passed on every rebuild.
class _Labeled<T> extends StatelessWidget {
  const _Labeled({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final String label;
  final T? value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: InputDecorator(
        decoration: InputDecoration(labelText: label),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<T>(
            isExpanded: true,
            isDense: true,
            value: value,
            items: items,
            onChanged: onChanged,
          ),
        ),
      ),
    );
  }
}
