import 'package:flutter/material.dart';

class WebClipVideoElement extends StatelessWidget {
  const WebClipVideoElement({
    super.key,
    required this.targetUrl,
    required this.jwtToken,
    required this.playbackSpeed,
    required this.muted,
    this.paused = false,
    this.onError,
  });

  final String targetUrl;
  final String? jwtToken;
  final double playbackSpeed;
  final bool muted;
  final bool paused;
  final ValueChanged<String>? onError;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
