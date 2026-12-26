/// Web stub — Flutter Web plays clips through [WebClipVideoElement] (`/__media`).
class FrigateVodHlsProxy {
  FrigateVodHlsProxy({
    required this.vodBaseUrl,
    required this.trustedSha256,
    required this.jwtToken,
    this.onRefreshJwtToken,
    this.requestTimeout = const Duration(seconds: 12),
  });

  final String vodBaseUrl;
  final String? trustedSha256;
  final String? jwtToken;
  final Future<String?> Function()? onRefreshJwtToken;
  final Duration requestTimeout;

  String? get lastUpstreamError => null;
  int? get lastUpstreamStatusCode => null;

  Future<String> start() async {
    throw UnsupportedError('FrigateVodHlsProxy is only supported on native');
  }

  Future<String> startDirectStream(String upstreamUrl) async {
    throw UnsupportedError('FrigateVodHlsProxy is only supported on native');
  }

  Future<void> close() async {}
}
