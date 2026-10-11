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
