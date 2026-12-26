import 'package:flutter/material.dart';

import '../../../../core/models/frigate_config_models.dart';
import '../../../../l10n/app_localizations.dart';

/// Translucent frosted-glass PTZ directional pad + presets bar overlaid in
/// fullscreen playback whenever a camera exposes ONVIF PTZ capabilities.
///
/// Supports press-and-hold (`MOVE_*` on down, `STOP` on release/cancel),
/// optional zoom +/- buttons, and 1-tap preset recall (`preset_<name>`).
class PtzControlPad extends StatefulWidget {
  const PtzControlPad({
    super.key,
    required this.info,
    required this.onCommand,
  });

  final FrigateCameraPtzInfo info;
  final ValueChanged<String> onCommand;

  @override
  State<PtzControlPad> createState() => _PtzControlPadState();
}

class _PtzControlPadState extends State<PtzControlPad> {
  String? _activeDirection;

  void _startMove(String cmd) {
    setState(() => _activeDirection = cmd);
    widget.onCommand(cmd);
  }

  void _stopMove() {
    if (_activeDirection != null) {
      setState(() => _activeDirection = null);
    }
    widget.onCommand('STOP');
  }

  String _formatPresetLabel(String raw, bool isZh) {
    final m = RegExp(r'^preset[_\-\s]?(\d+)$', caseSensitive: false)
        .firstMatch(raw.trim());
    if (m != null) {
      return isZh ? '预设 ${m.group(1)}' : 'Preset ${m.group(1)}';
    }
    return raw;
  }

  @override
  Widget build(BuildContext context) {
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final info = widget.info;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        // Preset pills row (if camera exposes ONVIF presets)
        if (info.presets.isNotEmpty) ...[
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final preset in info.presets) ...[
                    Material(
                      color: const Color(0x990F141C),
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => widget.onCommand('preset_$preset'),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.22),
                            ),
                          ),
                          child: Text(
                            _formatPresetLabel(preset, isZh),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],

        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Optional Zoom +/- vertical pill
            if (info.supportsZoom) ...[
              Container(
                decoration: BoxDecoration(
                  color: const Color(0x990F141C),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.2),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _HoldButton(
                      icon: Icons.add_rounded,
                      active: _activeDirection == 'ZOOM_IN',
                      onDown: () => _startMove('ZOOM_IN'),
                      onUp: _stopMove,
                    ),
                    Container(
                      width: 24,
                      height: 1,
                      color: Colors.white.withValues(alpha: 0.14),
                    ),
                    _HoldButton(
                      icon: Icons.remove_rounded,
                      active: _activeDirection == 'ZOOM_OUT',
                      onDown: () => _startMove('ZOOM_OUT'),
                      onUp: _stopMove,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
            ],

            // Circular Pan/Tilt D-Pad
            if (info.supportsPanTilt)
              Container(
                width: 132,
                height: 132,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0x990F141C),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.22),
                  ),
                ),
                child: Stack(
                  children: [
                    Align(
                      alignment: Alignment.topCenter,
                      child: _HoldButton(
                        icon: Icons.keyboard_arrow_up_rounded,
                        active: _activeDirection == 'MOVE_UP',
                        onDown: () => _startMove('MOVE_UP'),
                        onUp: _stopMove,
                      ),
                    ),
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: _HoldButton(
                        icon: Icons.keyboard_arrow_down_rounded,
                        active: _activeDirection == 'MOVE_DOWN',
                        onDown: () => _startMove('MOVE_DOWN'),
                        onUp: _stopMove,
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: _HoldButton(
                        icon: Icons.keyboard_arrow_left_rounded,
                        active: _activeDirection == 'MOVE_LEFT',
                        onDown: () => _startMove('MOVE_LEFT'),
                        onUp: _stopMove,
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: _HoldButton(
                        icon: Icons.keyboard_arrow_right_rounded,
                        active: _activeDirection == 'MOVE_RIGHT',
                        onDown: () => _startMove('MOVE_RIGHT'),
                        onUp: _stopMove,
                      ),
                    ),
                    Center(
                      child: Tooltip(
                        message: context.l10n.ptzControlsTooltip,
                        child: GestureDetector(
                          onTap: _stopMove,
                          child: Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Colors.white.withValues(alpha: 0.14),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.28),
                              ),
                            ),
                            child: const Icon(
                              Icons.stop_rounded,
                              size: 16,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _HoldButton extends StatelessWidget {
  const _HoldButton({
    required this.icon,
    required this.active,
    required this.onDown,
    required this.onUp,
  });

  final IconData icon;
  final bool active;
  final VoidCallback onDown;
  final VoidCallback onUp;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => onDown(),
      onTapUp: (_) => onUp(),
      onTapCancel: onUp,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 100),
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: active
              ? const Color(0xCC3B82F6)
              : Colors.transparent,
        ),
        child: Icon(
          icon,
          color: Colors.white,
          size: 24,
        ),
      ),
    );
  }
}
