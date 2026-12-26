export 'webrtc_signaling_web.dart'
    if (dart.library.io) 'webrtc_signaling_io.dart';

abstract class Go2RtcSignalingSocket {
  Stream<String> get messages;
  Stream<Object> get errors;
  Future<void> get done;
  void send(String message);
  void close();
}
