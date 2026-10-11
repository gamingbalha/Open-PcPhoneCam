import 'dart:typed_data';

import '../crypto/srp.dart';
import '../models.dart';

String offerMac(Uint8List key, String sdp) => messageMac(key, 'offer', sdp);
String answerMac(Uint8List key, String sdp) => messageMac(key, 'answer', sdp);

/// Returns null if [requested] is supported, otherwise a rejection reason.
String? validateRequest(CameraCapabilities caps, StreamSettings requested) {
  if (!caps.supports(requested.camera, requested.width, requested.height,
      requested.fps)) {
    return 'unsupported_mode';
  }
  return null;
}
