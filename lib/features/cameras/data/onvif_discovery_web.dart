import 'package:dio/dio.dart';

import '../../../core/models/frigate_config_models.dart';

/// Web Preview ONVIF discovery delegates to the local preview server's
/// `/__onvif_scan` endpoint (which runs UDP multicast WS-Discovery on the
/// developer's LAN since browsers forbid raw UDP sockets).
Future<List<DiscoveredOnvifCamera>> discoverLanOnvifCameras({
  Duration timeout = const Duration(seconds: 3),
}) async {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 4),
      receiveTimeout: timeout + const Duration(seconds: 3),
      validateStatus: (_) => true,
    ),
  );
  try {
    final origin = Uri.base.origin;
    final resp = await dio.get<dynamic>('$origin/__onvif_scan');
    if (resp.statusCode != 200 || resp.data is! List) return const [];
    return (resp.data as List).whereType<Map>().map((m) {
      return DiscoveredOnvifCamera(
        ip: m['ip']?.toString() ?? '',
        xAddr: m['xAddr']?.toString() ?? '',
        name: m['name']?.toString(),
        hardware: m['hardware']?.toString(),
        manufacturer: m['manufacturer']?.toString(),
        onvifPort: (m['onvifPort'] is num) ? (m['onvifPort'] as num).toInt() : 80,
      );
    }).where((c) => c.ip.isNotEmpty).toList();
  } catch (_) {
    return const [];
  } finally {
    dio.close(force: true);
  }
}
