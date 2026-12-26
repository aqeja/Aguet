import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/connection_state.dart';
import '../../../core/models/frigate_config_models.dart';
import '../../../core/network/connection_controller.dart';
import '../../../core/widgets/form_controls.dart';
import '../../../l10n/app_localizations.dart';
import '../../system/application/system_pulse_controller.dart';

class ConfigStudioScreen extends ConsumerStatefulWidget {
  const ConfigStudioScreen({super.key});

  @override
  ConsumerState<ConfigStudioScreen> createState() => _ConfigStudioScreenState();
}

class _ConfigStudioScreenState extends ConsumerState<ConfigStudioScreen>
    with SingleTickerProviderStateMixin {
  static const _knownLabels = [
    'person',
    'car',
    'dog',
    'cat',
    'package',
    'bicycle',
    'motorcycle',
  ];

  late final TabController _tabController;
  final TextEditingController _yamlCtrl = TextEditingController();

  bool _loading = true;
  bool _saving = false;
  String? _loadError;
  String? _statusMessage;
  bool _statusIsError = false;

  String _originalYaml = '';

  // Visual form state loaded from GET /api/config
  bool _detectEnabled = true;
  int _detectFps = 5;
  final Set<String> _trackLabels = {'person', 'car', 'dog'};

  bool _recordEnabled = true;
  int _alertsRetainDays = 14;
  int _detectionsRetainDays = 14;
  int _preCapture = 10;
  int _postCapture = 10;
  final Set<String> _reviewAlertLabels = {'dog'};
  final Set<String> _reviewDetectionLabels = {'dog', 'person', 'car'};

  bool _snapshotsEnabled = true;
  bool _snapshotsBbox = true;

  int _motionThreshold = 30;
  int _motionContourArea = 20;
  bool _motionImproveContrast = true;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadConfigs();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _yamlCtrl.dispose();
    super.dispose();
  }

  Map<String, dynamic> _asMap(dynamic v) =>
      v is Map ? v.map((k, val) => MapEntry(k.toString(), val)) : const {};

  int _asInt(dynamic v, int fallback) {
    if (v is int) return v;
    if (v is num) return v.round();
    if (v is String) return int.tryParse(v) ?? fallback;
    return fallback;
  }

  Set<String> _asStringSet(dynamic v, Set<String> fallback) {
    if (v is List) {
      final out = v
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toSet();
      if (out.isNotEmpty) return out;
    }
    return Set<String>.from(fallback);
  }

  Future<void> _loadConfigs() async {
    final connection = ref.read(connectionControllerProvider);
    final client = ref.read(connectionControllerProvider.notifier).activeClient;
    if (client == null) {
      if (connection.routeMode == ActiveRouteMode.probing ||
          connection.profile != null) {
        // Wait for ConnectionController to finish probing; ref.listen triggers reload
        setState(() {
          _loading = true;
          _loadError = null;
        });
        return;
      }
      setState(() {
        _loading = false;
        _loadError = 'Not connected to a Frigate server.';
      });
      return;
    }

    setState(() {
      _loading = true;
      _loadError = null;
      _statusMessage = null;
    });

    try {
      final parsed = await client.fetchParsedConfig();
      String rawYaml = '';
      try {
        rawYaml = await client.fetchRawConfig();
      } catch (_) {
        // Non-fatal if non-admin or endpoint unavailable; visual form still loads
      }

      if (!mounted) return;
      final detect = _asMap(parsed['detect']);
      final objects = _asMap(parsed['objects']);
      final record = _asMap(parsed['record']);
      final recAlerts = _asMap(record['alerts']);
      final recAlertsRetain = _asMap(recAlerts['retain']);
      final recDetections = _asMap(record['detections']);
      final recDetectionsRetain = _asMap(recDetections['retain']);
      final review = _asMap(parsed['review']);
      final revAlerts = _asMap(review['alerts']);
      final revDetections = _asMap(review['detections']);
      final snapshots = _asMap(parsed['snapshots']);
      final motion = _asMap(parsed['motion']);

      setState(() {
        _originalYaml = rawYaml;
        _yamlCtrl.text = rawYaml;

        _detectEnabled = detect['enabled'] != false;
        _detectFps = _asInt(detect['fps'], 5).clamp(1, 15);
        _trackLabels
          ..clear()
          ..addAll(_asStringSet(objects['track'], {'person', 'car', 'dog'}));

        _recordEnabled = record['enabled'] != false;
        _alertsRetainDays = _asInt(recAlertsRetain['days'], 14).clamp(1, 90);
        _detectionsRetainDays =
            _asInt(recDetectionsRetain['days'], 14).clamp(1, 90);
        _preCapture = _asInt(recAlerts['pre_capture'], 10).clamp(0, 30);
        _postCapture = _asInt(recAlerts['post_capture'], 10).clamp(0, 30);

        _reviewAlertLabels
          ..clear()
          ..addAll(_asStringSet(revAlerts['labels'], {'dog'}));
        _reviewDetectionLabels
          ..clear()
          ..addAll(
            _asStringSet(revDetections['labels'], {'dog', 'person', 'car'}),
          );

        _snapshotsEnabled = snapshots['enabled'] != false;
        _snapshotsBbox = snapshots['bounding_box'] != false;

        _motionThreshold = _asInt(motion['threshold'], 30).clamp(5, 80);
        _motionContourArea = _asInt(motion['contour_area'], 20).clamp(5, 100);
        _motionImproveContrast = motion['improve_contrast'] != false;

        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadError = e.toString();
        });
      }
    }
  }

  Map<String, dynamic> _buildVisualPatch() {
    return {
      'detect': {
        'enabled': _detectEnabled,
        'fps': _detectFps,
      },
      'objects': {
        'track': _trackLabels.toList(),
      },
      'record': {
        'enabled': _recordEnabled,
        'alerts': {
          'pre_capture': _preCapture,
          'post_capture': _postCapture,
          'retain': {'days': _alertsRetainDays},
        },
        'detections': {
          'pre_capture': _preCapture,
          'post_capture': _postCapture,
          'retain': {'days': _detectionsRetainDays},
        },
      },
      'review': {
        'alerts': {'labels': _reviewAlertLabels.toList()},
        'detections': {'labels': _reviewDetectionLabels.toList()},
      },
      'snapshots': {
        'enabled': _snapshotsEnabled,
        'bounding_box': _snapshotsBbox,
      },
      'motion': {
        'threshold': _motionThreshold,
        'contour_area': _motionContourArea,
        'improve_contrast': _motionImproveContrast,
      },
    };
  }

  Future<void> _confirmAndSaveVisual() async {
    final l10n = context.l10n;
    final patch = _buildVisualPatch();
    final prettyPatch = const JsonEncoder.withIndent('  ').convert(patch);

    final action = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.configDiffTitle,
              style: Theme.of(ctx)
                  .textTheme
                  .titleLarge
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 340),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    prettyPatch,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: Text(l10n.actionCancel),
                ),
                OutlinedButton(
                  onPressed: () => Navigator.of(ctx).pop('saveonly'),
                  child: Text(l10n.configSaveOnly),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop('restart'),
                  child: Text(l10n.configSaveAndRestart),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    if (action == null || !mounted) return;
    final client = ref.read(connectionControllerProvider.notifier).activeClient;
    if (client == null) return;

    setState(() {
      _saving = true;
      _statusMessage = null;
    });

    try {
      final res = await client.patchConfigStructured(
        patch,
        requiresRestart: true,
      );
      if (res.success && action == 'restart') {
        await client.restartFrigate();
      }
      if (!mounted) return;
      setState(() {
        _saving = false;
        _statusIsError = !res.success;
        _statusMessage = res.message;
      });
      if (res.success) {
        ref.invalidate(systemPulseProvider);
        await _loadConfigs();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _statusIsError = true;
          _statusMessage = e.toString();
        });
      }
    }
  }

  Future<void> _reviewYamlDiffAndSave() async {
    final l10n = context.l10n;
    final nextYaml = _yamlCtrl.text;
    final diffLines = computeConfigLineDiff(_originalYaml, nextYaml);
    final changedLines =
        diffLines.where((l) => l.kind != DiffLineKind.unchanged).toList();

    final action = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.configDiffTitle,
              style: Theme.of(ctx)
                  .textTheme
                  .titleLarge
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            if (changedLines.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Text(l10n.configNoChanges),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 360),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF14181F),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: changedLines.length,
                    itemBuilder: (_, idx) {
                      final line = changedLines[idx];
                      final isAdd = line.kind == DiffLineKind.added;
                      return Container(
                        color: isAdd
                            ? const Color(0x332ECC71)
                            : const Color(0x33E74C3C),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        child: Text(
                          '${isAdd ? "+" : "-"} ${line.text}',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                            color: isAdd
                                ? const Color(0xFF8FF0B3)
                                : const Color(0xFFFFA8A0),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: Text(l10n.actionCancel),
                ),
                OutlinedButton(
                  onPressed: () => Navigator.of(ctx).pop('saveonly'),
                  child: Text(l10n.configSaveOnly),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop('restart'),
                  child: Text(l10n.configSaveAndRestart),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    if (action == null || !mounted) return;
    final client = ref.read(connectionControllerProvider.notifier).activeClient;
    if (client == null) return;

    setState(() {
      _saving = true;
      _statusMessage = null;
    });

    try {
      final res = await client.saveRawConfig(
        nextYaml,
        restart: action == 'restart',
      );
      if (!mounted) return;
      setState(() {
        _saving = false;
        _statusIsError = !res.success;
        _statusMessage = res.message;
        if (res.success) {
          _originalYaml = nextYaml;
        }
      });
      if (res.success) {
        ref.invalidate(systemPulseProvider);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _statusIsError = true;
          _statusMessage = e.toString();
        });
      }
    }
  }

  Future<void> _confirmRestart() async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.configRestartConfirmTitle),
        content: Text(l10n.configRestartConfirmDesc),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.actionCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.configRestartAction),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final client = ref.read(connectionControllerProvider.notifier).activeClient;
    if (client == null) return;

    try {
      await client.restartFrigate();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.configRestartTriggered)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e')),
      );
    }
  }

  Widget _buildLabelSelector({
    required String title,
    required Set<String> selectedSet,
  }) {
    return ObjectLabelCheckboxGrid(
      title: title,
      labels: _knownLabels,
      selectedLabels: selectedSet,
      onToggle: (lbl, sel) {
        setState(() {
          if (sel) {
            selectedSet.add(lbl);
          } else {
            selectedSet.remove(lbl);
          }
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;

    ref.listen(connectionControllerProvider, (prev, next) {
      if (next.isConnected && prev?.isConnected != true) {
        _loadConfigs();
      } else if (!next.isConnected &&
          next.routeMode != ActiveRouteMode.probing &&
          _loading &&
          mounted) {
        setState(() {
          _loading = false;
          _loadError = next.errorMessage ?? 'Not connected to a Frigate server.';
        });
      }
    });

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.configStudioTitle),
        actions: [
          IconButton(
            tooltip: l10n.actionRefresh,
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loading ? null : _loadConfigs,
          ),
          IconButton(
            tooltip: l10n.configRestartAction,
            icon: const Icon(Icons.restart_alt_rounded),
            onPressed: _loading ? null : _confirmRestart,
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          tabs: [
            Tab(
              icon: const Icon(Icons.tune_rounded, size: 18),
              text: l10n.configTabVisual,
            ),
            Tab(
              icon: const Icon(Icons.code_rounded, size: 18),
              text: l10n.configTabYaml,
            ),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadError != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_loadError!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton.tonal(
                          onPressed: _loadConfigs,
                          child: Text(l10n.actionRetry),
                        ),
                      ],
                    ),
                  ),
                )
              : Column(
                  children: [
                    if (_statusMessage != null)
                      MaterialBanner(
                        backgroundColor: _statusIsError
                            ? colorScheme.errorContainer
                            : colorScheme.primaryContainer,
                        content: Text(
                          _statusMessage!,
                          style: TextStyle(
                            color: _statusIsError
                                ? colorScheme.onErrorContainer
                                : colorScheme.onPrimaryContainer,
                          ),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () =>
                                setState(() => _statusMessage = null),
                            child: Text(l10n.actionCancel),
                          ),
                        ],
                      ),
                    Expanded(
                      child: TabBarView(
                        controller: _tabController,
                        children: [
                          // Tab 1: Modular Visual Form
                          ListView(
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                            children: [
                              Card(
                                child: Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        l10n.configSectionDetect,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                      const SizedBox(height: 8),
                                      SwitchListTile(
                                        contentPadding: EdgeInsets.zero,
                                        title: Text(l10n.toggleDetect),
                                        value: _detectEnabled,
                                        onChanged: (v) =>
                                            setState(() => _detectEnabled = v),
                                      ),
                                      LabeledSliderField(
                                        label: l10n.cameraWizardDetectFps,
                                        value: _detectFps,
                                        min: 1,
                                        max: 15,
                                        suffix: 'fps',
                                        onChanged: (v) =>
                                            setState(() => _detectFps = v),
                                      ),
                                      const SizedBox(height: 10),
                                      _buildLabelSelector(
                                        title: l10n.cameraWizardTrackObjects,
                                        selectedSet: _trackLabels,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 14),
                              Card(
                                child: Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        l10n.configSectionRecord,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                      const SizedBox(height: 8),
                                      SwitchListTile(
                                        contentPadding: EdgeInsets.zero,
                                        title: Text(l10n.configRecordEnabled),
                                        value: _recordEnabled,
                                        onChanged: (v) =>
                                            setState(() => _recordEnabled = v),
                                      ),
                                      LabeledSliderField(
                                        label: l10n.configAlertsRetainDays,
                                        value: _alertsRetainDays,
                                        min: 1,
                                        max: 60,
                                        suffix: 'd',
                                        onChanged: (v) => setState(
                                          () => _alertsRetainDays = v,
                                        ),
                                      ),
                                      LabeledSliderField(
                                        label: l10n.configDetectionsRetainDays,
                                        value: _detectionsRetainDays,
                                        min: 1,
                                        max: 60,
                                        suffix: 'd',
                                        onChanged: (v) => setState(
                                          () => _detectionsRetainDays = v,
                                        ),
                                      ),
                                      LabeledSliderField(
                                        label: l10n.configPreCapture,
                                        value: _preCapture,
                                        min: 0,
                                        max: 30,
                                        suffix: 's',
                                        onChanged: (v) =>
                                            setState(() => _preCapture = v),
                                      ),
                                      LabeledSliderField(
                                        label: l10n.configPostCapture,
                                        value: _postCapture,
                                        min: 0,
                                        max: 30,
                                        suffix: 's',
                                        onChanged: (v) =>
                                            setState(() => _postCapture = v),
                                      ),
                                      const Divider(height: 22),
                                      _buildLabelSelector(
                                        title: l10n.configReviewAlertsLabels,
                                        selectedSet: _reviewAlertLabels,
                                      ),
                                      const SizedBox(height: 14),
                                      _buildLabelSelector(
                                        title:
                                            l10n.configReviewDetectionsLabels,
                                        selectedSet: _reviewDetectionLabels,
                                      ),
                                      const Divider(height: 22),
                                      SwitchListTile(
                                        contentPadding: EdgeInsets.zero,
                                        title:
                                            Text(l10n.configSnapshotsEnabled),
                                        value: _snapshotsEnabled,
                                        onChanged: (v) => setState(
                                          () => _snapshotsEnabled = v,
                                        ),
                                      ),
                                      SwitchListTile(
                                        contentPadding: EdgeInsets.zero,
                                        title: Text(l10n.configSnapshotsBbox),
                                        value: _snapshotsBbox,
                                        onChanged: (v) =>
                                            setState(() => _snapshotsBbox = v),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 14),
                              Card(
                                child: Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        l10n.configSectionMotion,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                      const SizedBox(height: 8),
                                      LabeledSliderField(
                                        label: l10n.configMotionThreshold,
                                        value: _motionThreshold,
                                        min: 5,
                                        max: 80,
                                        onChanged: (v) => setState(
                                          () => _motionThreshold = v,
                                        ),
                                      ),
                                      LabeledSliderField(
                                        label: l10n.configMotionContour,
                                        value: _motionContourArea,
                                        min: 5,
                                        max: 100,
                                        onChanged: (v) => setState(
                                          () => _motionContourArea = v,
                                        ),
                                      ),
                                      SwitchListTile(
                                        contentPadding: EdgeInsets.zero,
                                        title: Text(l10n.configMotionContrast),
                                        value: _motionImproveContrast,
                                        onChanged: (v) => setState(
                                          () => _motionImproveContrast = v,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 20),
                              FilledButton.icon(
                                onPressed:
                                    _saving ? null : _confirmAndSaveVisual,
                                icon: _saving
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.difference_outlined),
                                label: Text(l10n.configReviewDiff),
                              ),
                            ],
                          ),

                          // Tab 2: Raw YAML Editor with Pydantic Validation + Diff
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: colorScheme.secondaryContainer
                                        .withValues(alpha: 0.45),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.verified_outlined,
                                        size: 18,
                                        color: colorScheme.primary,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          l10n.configAdminHint,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Expanded(
                                  child: TextField(
                                    controller: _yamlCtrl,
                                    maxLines: null,
                                    expands: true,
                                    textAlignVertical: TextAlignVertical.top,
                                    style: const TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 12.5,
                                      height: 1.45,
                                    ),
                                    decoration: InputDecoration(
                                      filled: true,
                                      fillColor:
                                          colorScheme.surfaceContainerLowest,
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                      contentPadding: const EdgeInsets.all(14),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    OutlinedButton.icon(
                                      onPressed: _saving
                                          ? null
                                          : () => setState(
                                                () => _yamlCtrl.text =
                                                    _originalYaml,
                                              ),
                                      icon: const Icon(
                                        Icons.undo_rounded,
                                        size: 18,
                                      ),
                                      label: Text(l10n.configResetChanges),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: FilledButton.icon(
                                        onPressed: _saving
                                            ? null
                                            : _reviewYamlDiffAndSave,
                                        icon: const Icon(
                                          Icons.difference_outlined,
                                          size: 18,
                                        ),
                                        label: Text(l10n.configReviewDiff),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
    );
  }
}
