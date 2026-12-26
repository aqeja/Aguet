import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';

@JS('document.createElement')
external JSObject _createHtmlElement(String tagName);

int _nextViewId = 0;

/// Browser-native HTML5 `<video>` live player for Aguet Web Preview.
///
/// Streams full-FPS fragmented MP4 (both H.265/HEVC and H.264) through the
/// local preview server's `/__live_mp4` endpoint so Chrome/Safari hardware
/// decoders play high-bitrate main streams smoothly at native camera framerate.
class WebMseVideoView extends StatefulWidget {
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
  State<WebMseVideoView> createState() => _WebMseVideoViewState();
}

class _WebMseVideoViewState extends State<WebMseVideoView> {
  late final String _viewType;
  late final JSObject _video;
  Timer? _startupTimer;
  Timer? _liveEdgeTimer;
  bool _ready = false;
  bool _failed = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _viewType = 'aguet-live-mp4-${_nextViewId++}';
    _video = _createVideoElement();
    ui_web.platformViewRegistry.registerViewFactory(
      _viewType,
      (int viewId) => _video,
    );
    _startStream();
  }

  String _cssObjectFit(BoxFit fit) {
    return switch (fit) {
      BoxFit.cover => 'cover',
      BoxFit.fill => 'fill',
      _ => 'contain',
    };
  }

  JSObject _createVideoElement() {
    final video = _createHtmlElement('video');
    video.setProperty('autoplay'.toJS, true.toJS);
    video.setProperty('muted'.toJS, widget.muted.toJS);
    video.setProperty('playsInline'.toJS, true.toJS);
    video.setProperty('controls'.toJS, false.toJS);
    video.setProperty('preload'.toJS, 'auto'.toJS);
    video.callMethod<JSAny?>('setAttribute'.toJS, 'playsinline'.toJS, ''.toJS);
    video.callMethod<JSAny?>('setAttribute'.toJS, 'autoplay'.toJS, ''.toJS);
    if (widget.muted) {
      video.callMethod<JSAny?>('setAttribute'.toJS, 'muted'.toJS, ''.toJS);
    }

    final style = video.getProperty<JSObject>('style'.toJS);
    style.setProperty('width'.toJS, '100%'.toJS);
    style.setProperty('height'.toJS, '100%'.toJS);
    style.setProperty('objectFit'.toJS, _cssObjectFit(widget.fit).toJS);
    style.setProperty('backgroundColor'.toJS, 'transparent'.toJS);
    style.setProperty('display'.toJS, 'block'.toJS);
    style.setProperty('opacity'.toJS, '0'.toJS);
    style.setProperty('transition'.toJS, 'opacity 180ms ease-out'.toJS);
    // Let Flutter GestureDetector & InteractiveViewer handle all touches/zoom.
    style.setProperty('pointerEvents'.toJS, 'none'.toJS);

    final onFrame = ((JSAny? _) {
      _checkDecodedFrame();
    }).toJS;
    video.callMethod<JSAny?>(
      'addEventListener'.toJS,
      'loadeddata'.toJS,
      onFrame,
    );
    video.callMethod<JSAny?>(
      'addEventListener'.toJS,
      'playing'.toJS,
      onFrame,
    );
    video.callMethod<JSAny?>(
      'addEventListener'.toJS,
      'resize'.toJS,
      onFrame,
    );

    final onError = ((JSAny? _) {
      if (_disposed) return;
      String detail = 'HTML5 live stream error';
      try {
        final errObj = _video.getProperty<JSObject?>('error'.toJS);
        final rawCode = errObj?.getProperty<JSAny?>('code'.toJS);
        if (rawCode != null && rawCode.isA<JSNumber>()) {
          detail = 'HTML5 video error (code ${(rawCode as JSNumber).toDartInt})';
        }
      } catch (_) {}
      _fail(detail);
    }).toJS;
    video.callMethod<JSAny?>(
      'addEventListener'.toJS,
      'error'.toJS,
      onError,
    );

    return video;
  }

  String _buildProxyStreamUrl() {
    final origin = Uri.base.origin;
    final params = <String, String>{
      'target': widget.targetMp4Url,
      'src': widget.streamName,
      'hevc': widget.isHevc ? '1' : '0',
    };
    if (widget.serverHost != null && widget.serverHost!.isNotEmpty) {
      params['host'] = widget.serverHost!;
    }
    if (widget.jwtToken != null && widget.jwtToken!.isNotEmpty) {
      params['token'] = widget.jwtToken!;
    }
    return Uri.parse('$origin/__live_mp4')
        .replace(queryParameters: params)
        .toString();
  }

  void _startStream() {
    _ready = false;
    _failed = false;
    _startupTimer?.cancel();
    _liveEdgeTimer?.cancel();

    _startupTimer = Timer(const Duration(seconds: 10), () {
      if (!_ready && !_disposed) {
        _fail('MSE fMP4 stream timed out');
      }
    });

    _video.setProperty('muted'.toJS, widget.muted.toJS);
    final style = _video.getProperty<JSObject>('style'.toJS);
    style.setProperty('opacity'.toJS, '0'.toJS);
    _video.setProperty('src'.toJS, _buildProxyStreamUrl().toJS);
    try {
      final playResult = _video.callMethod<JSAny?>('play'.toJS);
      if (playResult != null && playResult.isA<JSPromise>()) {
        (playResult as JSPromise).toDart.catchError((Object _) => null);
      }
    } catch (_) {}

    _liveEdgeTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => _catchUpLiveEdge(),
    );
  }

  void _checkDecodedFrame() {
    if (_ready || _disposed) return;
    try {
      final rawWidth = _video.getProperty<JSAny?>('videoWidth'.toJS);
      final width =
          (rawWidth != null && rawWidth.isA<JSNumber>())
              ? (rawWidth as JSNumber).toDartInt
              : 0;
      if (width > 0) {
        _ready = true;
        _startupTimer?.cancel();
        final style = _video.getProperty<JSObject>('style'.toJS);
        style.setProperty('opacity'.toJS, '1'.toJS);
        if (mounted) setState(() {});
        widget.onReady();
      }
    } catch (_) {}
  }

  void _catchUpLiveEdge() {
    if (!_ready || _disposed) return;
    try {
      final buffered = _video.getProperty<JSObject?>('buffered'.toJS);
      if (buffered == null) return;
      final rawLen = buffered.getProperty<JSAny?>('length'.toJS);
      final len =
          (rawLen != null && rawLen.isA<JSNumber>())
              ? (rawLen as JSNumber).toDartInt
              : 0;
      if (len <= 0) return;

      final rawEnd = buffered.callMethod<JSAny?>('end'.toJS, (len - 1).toJS);
      final rawCur = _video.getProperty<JSAny?>('currentTime'.toJS);
      if (rawEnd != null &&
          rawEnd.isA<JSNumber>() &&
          rawCur != null &&
          rawCur.isA<JSNumber>()) {
        final endSec = (rawEnd as JSNumber).toDartDouble;
        final curSec = (rawCur as JSNumber).toDartDouble;
        if (endSec.isFinite && curSec.isFinite && (endSec - curSec) > 2.5) {
          _video.setProperty('currentTime'.toJS, (endSec - 0.35).toJS);
        }
      }
    } catch (_) {}
  }

  void _fail(String reason) {
    if (_failed || _disposed) return;
    _failed = true;
    _startupTimer?.cancel();
    _liveEdgeTimer?.cancel();
    widget.onFailed(reason);
  }

  @override
  void didUpdateWidget(covariant WebMseVideoView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.muted != widget.muted) {
      _video.setProperty('muted'.toJS, widget.muted.toJS);
      if (widget.muted) {
        _video.callMethod<JSAny?>('setAttribute'.toJS, 'muted'.toJS, ''.toJS);
      } else {
        _video.callMethod<JSAny?>('removeAttribute'.toJS, 'muted'.toJS);
      }
    }
    if (oldWidget.fit != widget.fit) {
      final style = _video.getProperty<JSObject>('style'.toJS);
      style.setProperty('objectFit'.toJS, _cssObjectFit(widget.fit).toJS);
    }
    if (oldWidget.targetMp4Url != widget.targetMp4Url ||
        oldWidget.streamName != widget.streamName ||
        oldWidget.isHevc != widget.isHevc) {
      _startStream();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _startupTimer?.cancel();
    _liveEdgeTimer?.cancel();
    try {
      _video.callMethod<JSAny?>('pause'.toJS);
      _video.callMethod<JSAny?>('removeAttribute'.toJS, 'src'.toJS);
      _video.callMethod<JSAny?>('load'.toJS);
    } catch (_) {}
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: HtmlElementView(viewType: _viewType),
    );
  }
}
