import 'webrtc_signaling.dart';

Future<Go2RtcSignalingSocket> openGo2RtcSignalingSocket({
  required String wsUrl,
  required String? trustedSha256,
  required String? jwtToken,
}) async {
  throw UnsupportedError('go2rtc TOFU WebRTC signaling requires native runtime');
}
