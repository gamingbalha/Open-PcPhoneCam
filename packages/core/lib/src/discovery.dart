const String serviceType = '_pcphonecam._tcp';

class PhoneEndpoint {
  const PhoneEndpoint({
    required this.name,
    required this.deviceId,
    required this.host,
    required this.port,
  });

  final String name;
  final String deviceId;
  final String host;
  final int port;

  @override
  bool operator ==(Object other) =>
      other is PhoneEndpoint &&
      other.deviceId == deviceId &&
      other.host == host &&
      other.port == port;

  @override
  int get hashCode => Object.hash(deviceId, host, port);
}

// Control and format characters (incl. bidi overrides) could spoof how a
// peer-supplied name is displayed.
final _unsafeNameChars = RegExp(r'[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]', unicode: true);

/// Makes a device name from the network or the OS safe to display and to
/// advertise: strips control/format characters, collapses whitespace and
/// caps it at [maxBytes] UTF-8 bytes (63 is the mDNS label limit) without
/// splitting a character. Returns '' if nothing is left.
String sanitizeDeviceName(String raw, {int maxBytes = 63}) {
  final cleaned = raw
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(_unsafeNameChars, '')
      .trim();
  final out = StringBuffer();
  var bytes = 0;
  for (final r in cleaned.runes) {
    final n = r < 0x80 ? 1 : r < 0x800 ? 2 : r < 0x10000 ? 3 : 4;
    if (bytes + n > maxBytes) break;
    bytes += n;
    out.writeCharCode(r);
  }
  return out.toString().trim();
}
