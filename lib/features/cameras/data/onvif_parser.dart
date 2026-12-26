import '../../../core/models/frigate_config_models.dart';

/// Builds a standard ONVIF WS-Discovery SOAP `Probe` XML message targeting
/// `dn:NetworkVideoTransmitter` devices on UDP multicast `239.255.255.250:3702`.
String buildOnvifWsDiscoveryProbeXml({required String messageUuid}) {
  return '<?xml version="1.0" encoding="UTF-8"?>'
      '<e:Envelope xmlns:e="http://www.w3.org/2003/05/soap-envelope" '
      'xmlns:w="http://schemas.xmlsoap.org/ws/2004/08/addressing" '
      'xmlns:d="http://schemas.xmlsoap.org/ws/2005/04/discovery" '
      'xmlns:dn="http://www.onvif.org/ver10/network/wsdl">'
      '<e:Header>'
      '<w:MessageID>uuid:$messageUuid</w:MessageID>'
      '<w:To e:mustUnderstand="true">urn:schemas-xmlsoap-org:ws:2005:04:discovery</w:To>'
      '<w:Action a:mustUnderstand="true" xmlns:a="http://www.w3.org/2003/05/soap-envelope">'
      'http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe'
      '</w:Action>'
      '</e:Header>'
      '<e:Body>'
      '<d:Probe><d:Types>dn:NetworkVideoTransmitter</d:Types></d:Probe>'
      '</e:Body>'
      '</e:Envelope>';
}

/// Parses an ONVIF WS-Discovery `ProbeMatches` XML packet into a
/// [DiscoveredOnvifCamera], extracting `XAddrs`, IP, ONVIF port, hardware,
/// and device name from `Scopes`.
DiscoveredOnvifCamera? parseOnvifProbeMatchXml(
  String xml, {
  String? fallbackIp,
}) {
  final xAddrsMatch = RegExp(
    r'<[^:>]*:?XAddrs[^>]*>([^<]+)</[^:>]*:?XAddrs>',
    caseSensitive: false,
  ).firstMatch(xml);
  final rawXAddrs = xAddrsMatch?.group(1)?.trim();
  if (rawXAddrs == null || rawXAddrs.isEmpty) {
    return null;
  }

  // Pick first IPv4 http(s) XAddr if multiple exist
  final candidates = rawXAddrs.split(RegExp(r'\s+')).where((s) => s.isNotEmpty);
  String chosenXAddr = candidates.first;
  for (final c in candidates) {
    final uri = Uri.tryParse(c);
    if (uri != null &&
        uri.host.isNotEmpty &&
        !uri.host.contains(':') &&
        (uri.scheme == 'http' || uri.scheme == 'https')) {
      chosenXAddr = c;
      break;
    }
  }

  final uri = Uri.tryParse(chosenXAddr);
  final ip = (uri != null && uri.host.isNotEmpty && !uri.host.contains(':'))
      ? uri.host
      : (fallbackIp ?? '');
  if (ip.isEmpty) return null;

  final port = (uri != null && uri.hasPort) ? uri.port : 80;

  final scopesMatch = RegExp(
    r'<[^:>]*:?Scopes[^>]*>([^<]+)</[^:>]*:?Scopes>',
    caseSensitive: false,
  ).firstMatch(xml);
  final scopes = scopesMatch?.group(1)?.split(RegExp(r'\s+')) ?? const [];

  String? hardware;
  String? name;
  String? manufacturer;

  for (final scope in scopes) {
    final decoded = Uri.decodeFull(scope);
    final lower = decoded.toLowerCase();
    if (lower.startsWith('onvif://www.onvif.org/hardware/')) {
      hardware ??= decoded.substring('onvif://www.onvif.org/hardware/'.length);
    } else if (lower.startsWith('onvif://www.onvif.org/name/')) {
      name ??= decoded.substring('onvif://www.onvif.org/name/'.length);
    } else if (lower.startsWith('onvif://www.onvif.org/manufacturer/')) {
      manufacturer ??=
          decoded.substring('onvif://www.onvif.org/manufacturer/'.length);
    }
  }

  return DiscoveredOnvifCamera(
    ip: ip,
    xAddr: chosenXAddr,
    name: name,
    hardware: hardware,
    manufacturer: manufacturer,
    onvifPort: port,
  );
}
