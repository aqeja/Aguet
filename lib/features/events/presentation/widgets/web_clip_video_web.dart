import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';

@JS('document.createElement')
external JSObject _createClipElement(String tagName);

int _nextClipViewId = 0;

/// Browser HTML5 `<video controls>` player for Frigate event clips & recording
/// segments, routed through the local preview server's Range-capable `/__media`
/// proxy so scrubbing, audio, and playback speed work seamlessly.
class WebClipVideoElement extends StatefulWidget {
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
  State<WebClipVideoElement> createState() => _WebClipVideoElementState();
}

class _WebClipVideoElementState extends State<WebClipVideoElement> {
  late final String _viewType;
  late final JSObject _video;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _viewType = 'aguet-clip-mp4-${_nextClipViewId++}';
    _video = _createVideo();
    ui_web.platformViewRegistry.registerViewFactory(
      _viewType,
      (int viewId) => _video,
    );
    _loadSource();
  }

  JSObject _createVideo() {
    final video = _createClipElement('video');
    video.setProperty('controls'.toJS, true.toJS);
    video.setProperty('autoplay'.toJS, true.toJS);
    video.setProperty('playsInline'.toJS, true.toJS);
    video.setProperty('muted'.toJS, widget.muted.toJS);
    video.setProperty('playbackRate'.toJS, widget.playbackSpeed.toJS);
    video.callMethod<JSAny?>('setAttribute'.toJS, 'playsinline'.toJS, ''.toJS);

    final style = video.getProperty<JSObject>('style'.toJS);
    style.setProperty('width'.toJS, '100%'.toJS);
    style.setProperty('height'.toJS, '100%'.toJS);
    style.setProperty('objectFit'.toJS, 'contain'.toJS);
    style.setProperty('backgroundColor'.toJS, '#000'.toJS);
    style.setProperty('display'.toJS, 'block'.toJS);

    final onErrorJs = ((JSAny? _) {
      if (_disposed) return;
      widget.onError?.call('Clip playback failed in browser');
    }).toJS;
    video.callMethod<JSAny?>(
      'addEventListener'.toJS,
      'error'.toJS,
      onErrorJs,
    );

    final onLoadedJs = ((JSAny? _) {
      if (_disposed) return;
      try {
        _video.setProperty('playbackRate'.toJS, widget.playbackSpeed.toJS);
      } catch (_) {}
    }).toJS;
    video.callMethod<JSAny?>(
      'addEventListener'.toJS,
      'loadedmetadata'.toJS,
      onLoadedJs,
    );

    return video;
  }

  String _proxyUrl() {
    final origin = Uri.base.origin;
    final params = <String, String>{'target': widget.targetUrl};
    if (widget.jwtToken != null && widget.jwtToken!.isNotEmpty) {
      params['token'] = widget.jwtToken!;
    }
    return Uri.parse('$origin/__media')
        .replace(queryParameters: params)
        .toString();
  }

  void _loadSource() {
    _video.setProperty('muted'.toJS, widget.muted.toJS);
    _video.setProperty('src'.toJS, _proxyUrl().toJS);
    _video.setProperty('playbackRate'.toJS, widget.playbackSpeed.toJS);
    if (widget.paused) return;
    try {
      final result = _video.callMethod<JSAny?>('play'.toJS);
      if (result != null && result.isA<JSPromise>()) {
        (result as JSPromise).toDart.catchError((Object _) => null);
      }
    } catch (_) {}
  }

  @override
  void didUpdateWidget(covariant WebClipVideoElement oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.muted != widget.muted) {
      _video.setProperty('muted'.toJS, widget.muted.toJS);
    }
    if (oldWidget.playbackSpeed != widget.playbackSpeed) {
      _video.setProperty('playbackRate'.toJS, widget.playbackSpeed.toJS);
    }
    if (!oldWidget.paused && widget.paused) {
      try {
        _video.callMethod<JSAny?>('pause'.toJS);
      } catch (_) {}
    }
    if (oldWidget.targetUrl != widget.targetUrl ||
        oldWidget.jwtToken != widget.jwtToken) {
      _loadSource();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    try {
      _video.callMethod<JSAny?>('pause'.toJS);
      _video.callMethod<JSAny?>('removeAttribute'.toJS, 'src'.toJS);
      _video.callMethod<JSAny?>('load'.toJS);
    } catch (_) {}
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return HtmlElementView(viewType: _viewType);
  }
}
