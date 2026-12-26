import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../../../core/models/frigate_config_models.dart';
import 'onvif_parser.dart';

/// Runs a real UDP Multicast ONVIF WS-Discovery scan on the local LAN
/// (`239.255.255.250:3702`) for [timeout].
Future<List<DiscoveredOnvifCamera>> discoverLanOnvifCameras({
  Duration timeout = const Duration(seconds: 3),
}) async {
  final foundByIp = <String, DiscoveredOnvifCamera>{};
  RawDatagramSocket? socket;
  try {
    socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    socket.broadcastEnabled = true;

    final rand = Random();
    String hex(int len) => List.generate(
          len,
          (_) => rand.nextInt(16).toRadixString(16),
        ).join();
    final uuid = '${hex(8)}-${hex(4)}-4${hex(3)}-a${hex(3)}-${hex(12)}';
    final probeBytes = utf8.encode(
      buildOnvifWsDiscoveryProbeXml(messageUuid: uuid),
    );

    final multicast = InternetAddress('239.255.255.250');
    final completer = Completer<void>();

    final sub = socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final dg = socket?.receive();
      if (dg == null) return;
      final xml = utf8.decode(dg.data, allowMalformed: true);
      final cam = parseOnvifProbeMatchXml(
        xml,
        fallbackIp: dg.address.address,
      );
      if (cam != null) {
        foundByIp[cam.ip] = cam;
      }
    });

    // Send 2 staggered probes to guard against UDP packet loss on Wi-Fi
    socket.send(probeBytes, multicast, 3702);
    Timer(const Duration(milliseconds: 700), () {
      try {
        socket?.send(probeBytes, multicast, 3702);
      } catch (_) {}
    });

    Timer(timeout, () {
      if (!completer.isCompleted) completer.complete();
    });

    await completer.future;
    await sub.cancel();
  } catch (_) {
    // Gracefully return any partial discoveries if multicast is restricted
  } finally {
    socket?.close();
  }

  final list = foundByIp.values.toList()
    ..sort((a, b) => a.ip.compareTo(b.ip));
  return list;
}
