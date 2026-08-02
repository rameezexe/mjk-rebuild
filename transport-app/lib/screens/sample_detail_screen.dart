import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'record_leg_screen.dart';

/// One run: what has been done, and the next stage to record.
class SampleDetailScreen extends StatefulWidget {
  const SampleDetailScreen({super.key, required this.sampleId});
  final String sampleId;

  @override
  State<SampleDetailScreen> createState() => _SampleDetailScreenState();
}

class _SampleDetailScreenState extends State<SampleDetailScreen> {
  Sample? _sample;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final api = context.read<ApiClient>();
      final json = await api.get('/transport/samples/${widget.sampleId}')
          as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _sample = Sample.fromJson(json);
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  /// Each stage happens at either the collection point or the lab.
  Site? _siteFor(Stage stage, Sample s) => switch (stage) {
        Stage.collectFromPoint => s.collectionPoint,
        Stage.submitToLab => s.lab,
        Stage.collectReportFromLab => s.lab,
        Stage.submitReportToPoint => s.collectionPoint,
      };

  @override
  Widget build(BuildContext context) {
    final s = _sample;
    final next = s?.nextStage;
    final fmt = DateFormat('d MMM, HH:mm');

    return Scaffold(
      appBar: AppBar(title: Text(s?.qrCode ?? 'Run')),
      bottomNavigationBar: next == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: FilledButton.icon(
                  onPressed: () async {
                    final done = await Navigator.of(context).push<bool>(
                      MaterialPageRoute(
                        builder: (_) => RecordLegScreen(
                          sample: s!,
                          stage: next,
                          site: _siteFor(next, s),
                        ),
                      ),
                    );
                    if (done == true && mounted) _load();
                  },
                  icon: const Icon(Icons.play_arrow),
                  label: Text(next.label),
                ),
              ),
            ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: AppColors.accent))
          : _error != null
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: ErrorNote(_error!, onRetry: _load))
              : RefreshIndicator(
                  color: AppColors.accent,
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      StatusPill(s!.statusLabel,
                          tone: s.status == 'COMPLETED'
                              ? ChipTone.ok
                              : ChipTone.accent),
                      const SizedBox(height: 18),

                      const SectionHeader('Details'),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            children: [
                              _row('Patient', s.patientName),
                              const Divider(height: 18),
                              _row('Nikshay ID', s.nikshayId),
                              const Divider(height: 18),
                              _row('From', s.collectionPoint?.name),
                              const Divider(height: 18),
                              _row('To lab', s.lab?.name),
                              if (s.specimenName != null) ...[
                                const Divider(height: 18),
                                _row('Specimen', s.specimenName),
                              ],
                              if (s.testTypeName != null) ...[
                                const Divider(height: 18),
                                _row('Test', s.testTypeName),
                              ],
                              if (s.gpsDistanceM != null) ...[
                                const Divider(height: 18),
                                _row('Distance travelled',
                                    '${(s.gpsDistanceM! / 1000).toStringAsFixed(1)} km (GPS)'),
                              ],
                            ],
                          ),
                        ),
                      ),

                      const SizedBox(height: 22),
                      const SectionHeader('Progress'),
                      ...Stage.values.map((stage) {
                        final leg = s.legs
                            .where((l) => l.stage == stage)
                            .firstOrNull;
                        final done = leg != null;
                        final isNext = stage == next;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Card(
                            child: ListTile(
                              leading: Icon(
                                done
                                    ? Icons.check_circle
                                    : isNext
                                        ? Icons.radio_button_unchecked
                                        : Icons.circle_outlined,
                                color: done
                                    ? AppColors.ok
                                    : isNext
                                        ? AppColors.accent
                                        : AppColors.inkFaint,
                              ),
                              title: Text(
                                stage.label,
                                style: TextStyle(
                                  fontWeight:
                                      isNext ? FontWeight.w700 : FontWeight.w500,
                                  color: done || isNext
                                      ? AppColors.ink
                                      : AppColors.inkFaint,
                                  fontSize: 14,
                                ),
                              ),
                              subtitle: leg == null
                                  ? null
                                  : Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            [
                                              fmt.format(leg.occurredAt),
                                              if (leg.odometerKm != null)
                                                '${leg.odometerKm} km',
                                              if (leg.temperatureC != null)
                                                '${leg.temperatureC}°C',
                                            ].join(' · '),
                                            style: const TextStyle(fontSize: 12),
                                          ),
                                          if (leg.ackName != null)
                                            Text('Signed by ${leg.ackName}',
                                                style: const TextStyle(
                                                    fontSize: 11,
                                                    color: AppColors.inkFaint)),
                                        ],
                                      ),
                                    ),
                              trailing: leg == null
                                  ? null
                                  : StatusPill(
                                      leg.geofenceOverridden
                                          ? 'Unverified'
                                          : 'Verified',
                                      tone: leg.geofenceOverridden
                                          ? ChipTone.warn
                                          : ChipTone.ok,
                                    ),
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
                ),
    );
  }

  Widget _row(String label, String? value) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(label,
                style: const TextStyle(
                    color: AppColors.inkFaint, fontSize: 13)),
          ),
          Expanded(
            child: Text(value ?? '—',
                style: TextStyle(
                    color: value == null ? AppColors.inkFaint : AppColors.ink,
                    fontSize: 14)),
          ),
        ],
      );
}
