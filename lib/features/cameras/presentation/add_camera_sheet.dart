import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/frigate_config_models.dart';
import '../../../core/network/connection_controller.dart';
import '../../../core/widgets/form_controls.dart';
import '../../../l10n/app_localizations.dart';
import '../../system/application/system_pulse_controller.dart';

Future<bool?> showAddCameraWizardSheet(
  BuildContext context, {
  DiscoveredOnvifCamera? discovered,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => _AddCameraWizardSheet(discovered: discovered),
  );
}

class _AddCameraWizardSheet extends ConsumerStatefulWidget {
  const _AddCameraWizardSheet({this.discovered});

  final DiscoveredOnvifCamera? discovered;

  @override
  ConsumerState<_AddCameraWizardSheet> createState() =>
      _AddCameraWizardSheetState();
}

class _AddCameraWizardSheetState extends ConsumerState<_AddCameraWizardSheet> {
  static const _availableLabels = ['person', 'car', 'dog', 'cat', 'package'];

  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _ipCtrl;
  late final TextEditingController _userCtrl;
  late final TextEditingController _passCtrl;
  late final TextEditingController _mainRtspCtrl;
  late final TextEditingController _subRtspCtrl;
  late final TextEditingController _onvifPortCtrl;

  CameraBrandPreset _brand = CameraBrandPreset.tplinkTapo;
  bool _useGo2rtc = true;
  bool _recordEnabled = true;
  bool _snapshotsEnabled = true;
  bool _enableOnvifPtz = false;
  int _detectFps = 5;
  final Set<String> _trackLabels = {'person', 'car', 'dog'};

  bool _probing = false;
  FrigateFfprobeResult? _probeResult;
  bool _saving = false;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    final d = widget.discovered;
    _nameCtrl = TextEditingController(text: d?.suggestedCameraId ?? '');
    _ipCtrl = TextEditingController(text: d?.ip ?? '');
    _userCtrl = TextEditingController(text: 'admin');
    _passCtrl = TextEditingController();
    _onvifPortCtrl = TextEditingController(text: '${d?.onvifPort ?? 80}');

    if (d != null) {
      final combined =
          '${d.manufacturer ?? ''} ${d.hardware ?? ''} ${d.name ?? ''}'
              .toLowerCase();
      if (combined.contains('hikvision')) {
        _brand = CameraBrandPreset.hikvision;
      } else if (combined.contains('dahua') || combined.contains('imou')) {
        _brand = CameraBrandPreset.dahua;
      } else if (combined.contains('reolink')) {
        _brand = CameraBrandPreset.reolink;
      } else if (combined.contains('ezviz')) {
        _brand = CameraBrandPreset.ezviz;
      }
      _mainRtspCtrl = TextEditingController(
        text: _brand.mainPathTemplate(d.ip, 'admin', ''),
      );
      _subRtspCtrl = TextEditingController(
        text: _brand.subPathTemplate(d.ip, 'admin', ''),
      );
      _enableOnvifPtz = true;
    } else {
      _mainRtspCtrl = TextEditingController();
      _subRtspCtrl = TextEditingController();
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _ipCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _mainRtspCtrl.dispose();
    _subRtspCtrl.dispose();
    _onvifPortCtrl.dispose();
    super.dispose();
  }

  void _applyBrandPreset() {
    final ip = _ipCtrl.text.trim();
    if (ip.isEmpty) return;
    final user = _userCtrl.text.trim();
    final pass = _passCtrl.text;
    setState(() {
      _mainRtspCtrl.text = _brand.mainPathTemplate(ip, user, pass);
      _subRtspCtrl.text = _brand.subPathTemplate(ip, user, pass);
    });
  }

  Future<void> _probeMainStream() async {
    final rtsp = _mainRtspCtrl.text.trim();
    if (rtsp.isEmpty) return;
    final client = ref.read(connectionControllerProvider.notifier).activeClient;
    if (client == null) return;

    setState(() {
      _probing = true;
      _probeResult = null;
    });
    try {
      final res = await client.probeRtspStream(rtsp);
      if (mounted) {
        setState(() {
          _probing = false;
          _probeResult = res;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _probing = false;
          _probeResult = FrigateFfprobeResult(
            reachable: false,
            errorMessage: e.toString(),
          );
        });
      }
    }
  }

  Future<void> _submit({required bool restart}) async {
    if (!_formKey.currentState!.validate()) return;
    final client = ref.read(connectionControllerProvider.notifier).activeClient;
    if (client == null) return;

    setState(() {
      _saving = true;
      _saveError = null;
    });

    final draft = CameraProvisionDraft(
      cameraName: _nameCtrl.text.trim(),
      mainRtspUrl: _mainRtspCtrl.text.trim(),
      subRtspUrl:
          _subRtspCtrl.text.trim().isEmpty ? null : _subRtspCtrl.text.trim(),
      useGo2rtc: _useGo2rtc,
      detectFps: _detectFps,
      recordEnabled: _recordEnabled,
      snapshotsEnabled: _snapshotsEnabled,
      trackLabels: _trackLabels.toList(),
      enableOnvifPtz: _enableOnvifPtz,
      onvifHost: _ipCtrl.text.trim(),
      onvifPort: int.tryParse(_onvifPortCtrl.text.trim()) ?? 80,
      onvifUser: _userCtrl.text.trim(),
      onvifPassword: _passCtrl.text,
    );

    try {
      final result = await client.patchConfigStructured(
        draft.toFrigateConfigPatch(),
        requiresRestart: true,
      );
      if (!mounted) return;
      if (!result.success) {
        setState(() {
          _saving = false;
          _saveError = result.message;
        });
        return;
      }

      if (restart) {
        await client.restartFrigate();
      }
      ref.invalidate(systemPulseProvider);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _saveError = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, bottomInset + 20),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l10n.cameraWizardTitle,
                style: Theme.of(context)
                    .textTheme
                    .titleLarge
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 20),
              TextFormField(
                controller: _nameCtrl,
                decoration: InputDecoration(
                  labelText: l10n.cameraWizardNameLabel,
                  hintText: l10n.cameraWizardNameHint,
                ),
                validator: (v) {
                  final s = v?.trim() ?? '';
                  if (s.isEmpty) return l10n.fieldRequired;
                  if (!RegExp(r'^[a-zA-Z0-9_]+$').hasMatch(s)) {
                    return l10n.cameraInvalidId;
                  }
                  return null;
                },
              ),
              const SizedBox(height: 24),

              // Brand preset + IP quick-fill helper
              DropdownButtonFormField<CameraBrandPreset>(
                initialValue: _brand,
                decoration: InputDecoration(
                  labelText: l10n.cameraWizardBrandLabel,
                ),
                items: [
                  for (final preset in CameraBrandPreset.values)
                    DropdownMenuItem(
                      value: preset,
                      child: Text(preset.label),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) {
                    setState(() => _brand = v);
                    _applyBrandPreset();
                  }
                },
              ),
              const SizedBox(height: 24),
              TextFormField(
                controller: _ipCtrl,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: l10n.cameraWizardIpLabel,
                  hintText: '192.168.1.120',
                ),
              ),
              const SizedBox(height: 24),
              TextFormField(
                controller: _userCtrl,
                decoration: InputDecoration(
                  labelText: l10n.cameraWizardUserLabel,
                ),
              ),
              const SizedBox(height: 24),
              TextFormField(
                controller: _passCtrl,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: l10n.cameraWizardPassLabel,
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonalIcon(
                  onPressed: _applyBrandPreset,
                  icon: const Icon(Icons.auto_fix_high_rounded, size: 17),
                  label: Text(l10n.cameraWizardApplyPreset),
                ),
              ),
              const SizedBox(height: 20),

              TextFormField(
                controller: _mainRtspCtrl,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: l10n.cameraWizardMainRtspLabel,
                  hintText: 'rtsp://admin:pass@192.168.1.120:554/stream1',
                ),
                validator: (v) {
                  final s = v?.trim() ?? '';
                  if (!s.startsWith('rtsp://') && !s.startsWith('rtsps://')) {
                    return l10n.cameraInvalidRtsp;
                  }
                  return null;
                },
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: _probing ? null : _probeMainStream,
                    icon: _probing
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.sensors_rounded, size: 17),
                    label: Text(
                      _probing
                          ? l10n.cameraWizardProbing
                          : l10n.cameraWizardProbeAction,
                    ),
                  ),
                  if (_probeResult != null) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _probeResult!.summaryText,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: _probeResult!.reachable
                                  ? Colors.green.shade700
                                  : colorScheme.error,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 24),
              TextFormField(
                controller: _subRtspCtrl,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: l10n.cameraWizardSubRtspLabel,
                  hintText: 'rtsp://admin:pass@192.168.1.120:554/stream2',
                ),
              ),
              const SizedBox(height: 16),

              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.cameraWizardUseGo2rtc),
                subtitle: Text(l10n.cameraWizardUseGo2rtcDesc),
                value: _useGo2rtc,
                onChanged: (v) => setState(() => _useGo2rtc = v),
              ),

              LabeledSliderField(
                label: l10n.cameraWizardDetectFps,
                value: _detectFps,
                min: 1,
                max: 10,
                divisions: 9,
                suffix: 'fps',
                onChanged: (v) => setState(() => _detectFps = v),
              ),
              const SizedBox(height: 8),

              ObjectLabelCheckboxGrid(
                title: l10n.cameraWizardTrackObjects,
                labels: _availableLabels,
                selectedLabels: _trackLabels,
                onToggle: (lbl, sel) {
                  setState(() {
                    if (sel) {
                      _trackLabels.add(lbl);
                    } else {
                      _trackLabels.remove(lbl);
                    }
                  });
                },
              ),
              const SizedBox(height: 12),

              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.configRecordEnabled),
                value: _recordEnabled,
                onChanged: (v) => setState(() => _recordEnabled = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.configSnapshotsEnabled),
                value: _snapshotsEnabled,
                onChanged: (v) => setState(() => _snapshotsEnabled = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.cameraWizardOnvifPtz),
                value: _enableOnvifPtz,
                onChanged: (v) => setState(() => _enableOnvifPtz = v),
              ),
              if (_enableOnvifPtz) ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: _onvifPortCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'ONVIF Port'),
                ),
              ],

              if (_saveError != null) ...[
                const SizedBox(height: 12),
                Text(
                  _saveError!,
                  style: TextStyle(color: colorScheme.error),
                ),
              ],

              const SizedBox(height: 22),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.end,
                children: [
                  TextButton(
                    onPressed: _saving ? null : () => Navigator.of(context).pop(),
                    child: Text(l10n.actionCancel),
                  ),
                  OutlinedButton(
                    onPressed: _saving ? null : () => _submit(restart: false),
                    child: Text(l10n.cameraWizardSaveOnly),
                  ),
                  FilledButton(
                    onPressed: _saving ? null : () => _submit(restart: true),
                    child: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(l10n.cameraWizardSaveRestart),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
