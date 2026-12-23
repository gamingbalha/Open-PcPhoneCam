enum CameraFacing { front, back }

/// How the phone is mounted. Landscape means on its side with the right side
/// (where the buttons usually are) up; portrait means upright.
enum StreamOrientation {
  landscape,
  portrait,
  landscapeReverse,
  portraitReverse,
}

class CameraMode {
  const CameraMode(this.width, this.height, this.maxFps);

  final int width;
  final int height;
  final int maxFps;

  Map<String, Object?> toJson() =>
      {'width': width, 'height': height, 'maxFps': maxFps};

  factory CameraMode.fromJson(Map<String, Object?> j) => CameraMode(
        j['width']! as int,
        j['height']! as int,
        j['maxFps']! as int,
      );

  @override
  bool operator ==(Object other) =>
      other is CameraMode &&
      other.width == width &&
      other.height == height &&
      other.maxFps == maxFps;

  @override
  int get hashCode => Object.hash(width, height, maxFps);
}

class StreamSettings {
  const StreamSettings({
    required this.width,
    required this.height,
    required this.fps,
    required this.camera,
    required this.orientation,
    required this.audioEnabled,
  });

  static const defaults = StreamSettings(
    width: 1920,
    height: 1080,
    fps: 30,
    camera: CameraFacing.back,
    orientation: StreamOrientation.landscape,
    audioEnabled: true,
  );

  final int width;
  final int height;
  final int fps;
  final CameraFacing camera;
  final StreamOrientation orientation;
  final bool audioEnabled;

  /// Clockwise quarter turns the viewer applies to the phone's unrotated
  /// sensor image so the picture is upright. The front camera looks the other
  /// way, so it turns the other way.
  /// shortcut: assumes sensors mounted at 90° (back) and 270° (front), as on
  /// most phones; send the phone's real SENSOR_ORIENTATION if one shows every
  /// orientation upside down.
  int get quarterTurns {
    final back = switch (orientation) {
      StreamOrientation.landscape => 0,
      StreamOrientation.portrait => 1,
      StreamOrientation.landscapeReverse => 2,
      StreamOrientation.portraitReverse => 3,
    };
    return camera == CameraFacing.front ? (4 - back) % 4 : back;
  }

  StreamSettings copyWith({
    int? width,
    int? height,
    int? fps,
    CameraFacing? camera,
    StreamOrientation? orientation,
    bool? audioEnabled,
  }) =>
      StreamSettings(
        width: width ?? this.width,
        height: height ?? this.height,
        fps: fps ?? this.fps,
        camera: camera ?? this.camera,
        orientation: orientation ?? this.orientation,
        audioEnabled: audioEnabled ?? this.audioEnabled,
      );

  Map<String, Object?> toJson() => {
        'width': width,
        'height': height,
        'fps': fps,
        'camera': camera.name,
        'orientation': orientation.name,
        'audioEnabled': audioEnabled,
      };

  factory StreamSettings.fromJson(Map<String, Object?> j) => StreamSettings(
        width: j['width']! as int,
        height: j['height']! as int,
        fps: j['fps']! as int,
        camera: CameraFacing.values.byName(j['camera']! as String),
        orientation:
            StreamOrientation.values.byName(j['orientation']! as String),
        audioEnabled: j['audioEnabled']! as bool,
      );

  @override
  bool operator ==(Object other) =>
      other is StreamSettings &&
      other.width == width &&
      other.height == height &&
      other.fps == fps &&
      other.camera == camera &&
      other.orientation == orientation &&
      other.audioEnabled == audioEnabled;

  @override
  int get hashCode =>
      Object.hash(width, height, fps, camera, orientation, audioEnabled);
}

class CameraCapabilities {
  CameraCapabilities(this.modes);

  final Map<CameraFacing, List<CameraMode>> modes;

  List<CameraMode> modesFor(CameraFacing f) => modes[f] ?? const [];

  bool supports(CameraFacing f, int width, int height, int fps) =>
      modesFor(f).any((m) =>
          m.width == width && m.height == height && fps > 0 && fps <= m.maxFps);

  Map<String, Object?> toJson() => {
        for (final e in modes.entries)
          e.key.name: [for (final m in e.value) m.toJson()],
      };

  factory CameraCapabilities.fromJson(Map<String, Object?> j) =>
      CameraCapabilities({
        for (final f in CameraFacing.values)
          if (j[f.name] != null)
            f: [
              for (final m in j[f.name]! as List)
                CameraMode.fromJson((m as Map).cast<String, Object?>()),
            ],
      });

  /// Builds capabilities from the Android platform channel payload and merges
  /// duplicate sizes (multiple physical cameras) keeping the highest fps.
  factory CameraCapabilities.fromPlatform(Map<Object?, Object?> raw) {
    final out = <CameraFacing, List<CameraMode>>{};
    for (final f in CameraFacing.values) {
      final list = raw[f.name];
      if (list == null) continue;
      final best = <(int, int), int>{};
      for (final m in list as List) {
        final mm = (m as Map).cast<String, Object?>();
        final key = (mm['width']! as int, mm['height']! as int);
        final fps = mm['maxFps']! as int;
        if (fps > (best[key] ?? 0)) best[key] = fps;
      }
      out[f] = [
        for (final e in best.entries) CameraMode(e.key.$1, e.key.$2, e.value),
      ]..sort((a, b) => (b.width * b.height).compareTo(a.width * a.height));
    }
    return CameraCapabilities(out);
  }
}
