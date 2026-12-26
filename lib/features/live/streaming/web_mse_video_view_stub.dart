import 'package:flutter/material.dart';

/// Native stub — Android/desktop builds use `MediaKitStreamView` (libmpv)
/// for RTSP and MSE streams instead of an HTML5 `<video>` platform view.
class WebMseVideoView extends StatelessWidget {
  const WebMseVideoView({
    super.key,
    required this.targetMp4Url,
    required this.streamName,
    required this.serverHost,
    required this.jwtToken,
    required this.isHevc,
    required this.muted,
    this.fit = BoxFit.contain,
    required this.onReady,
    required this.onFailed,
  });

  final String targetMp4Url;
  final String streamName;
  final String? serverHost;
  final String? jwtToken;
  final bool isHevc;
  final bool muted;
  final BoxFit fit;
  final VoidCallback onReady;
  final ValueChanged<String> onFailed;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
