import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../core/qr_label.dart';
import '../core/submit_draft.dart';
import '../theme.dart';
import '../widgets/collection_steps.dart';
import '../widgets/common.dart';
import 'submit_ack_screen.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Step 2 — tick off each sample
// ─────────────────────────────────────────────────────────────────────────────

class SubmitLineListScreen extends StatefulWidget {
  const SubmitLineListScreen({super.key, required this.draft});
  final SubmitDraft draft;

  @override
  State<SubmitLineListScreen> createState() => _SubmitLineListScreenState();
}

class _SubmitLineListScreenState extends State<SubmitLineListScreen> {
  List<Sample> _samples = [];
  // sampleId → set of specimen keys ticked
  final Map<String, Set<String>> _ticked = {};
  bool _loading = true;
  String? _error;

  /// Samples in the queue beyond the ones loaded, which this hand-over cannot
  /// show. Zero in practice; said out loud if not, rather than left out.
  int _notShown = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final api = context.read<ApiClient>();
      // The server pages at 25 by default, and a rider carrying more than
      // that could not see or hand over the rest (BUG-11). 200 is the
      // server's ceiling -- far more than a box holds.
      final resp = await api.get('/transport/samples',
          query: {'status': 'COLLECTED', 'limit': 200}) as Map<String, dynamic>;
      final list = resp['items'] as List;
      final total = (resp['total'] as num?)?.toInt() ?? list.length;
      if (!mounted) return;
      final samples = list
          .map((s) => Sample.fromJson(s as Map<String, dynamic>))
          // Only samples that went through the collection stage can be
          // submitted — the server enforces stage order and will reject any
          // that don't have COLLECT_FROM_POINT recorded first. `hasStage` asks
          // about the trip in progress, so a patient on their second collection
          // is judged on that trip's legs and not the finished one's.
          .where((s) => s.hasStage(Stage.collectFromPoint))
          .toList();
      setState(() {
        _notShown = total - list.length;
        _samples = samples;
        for (final s in samples) {
          _ticked[s.id] ??= {};
        }
        _loading = false;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() { _error = e.message; _loading = false; });
    }
  }

  bool get _anyTicked => _ticked.values.any((set) => set.isNotEmpty);

  bool _isSampleDone(Sample s) {
    final t = _ticked[s.id] ?? {};
    if (s.currentSpecimenKinds.isEmpty) return t.contains('__none__');
    return t.containsAll(s.currentSpecimenKinds);
  }

  int get _fullyTickedCount => _samples.where(_isSampleDone).length;

  Set<String> _allOf(Sample s) => s.currentSpecimenKinds.isEmpty
      ? {'__none__'}
      : Set.of(s.currentSpecimenKinds);

  void _markAll() {
    setState(() {
      for (final s in _samples) {
        _ticked[s.id] = _allOf(s);
      }
    });
  }

  /// A patient is handed over whole, so one tap on the patient ticks every
  /// tube, or unticks them all if they were all ticked (C10).
  void _togglePatient(Sample s) {
    setState(() {
      _ticked[s.id] = _isSampleDone(s) ? <String>{} : _allOf(s);
    });
  }

  void _continue() {
    if (!_anyTicked) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tick at least one specimen to submit.')),
      );
      return;
    }

    // All or nothing per patient. A hand-over is recorded per visit, not per
    // tube, so ticking one of three tubes used to submit all three -- the two
    // unticked ones were recorded as handed over and left the rider's list.
    // Until the lab can take part of a visit (backlog: partial hand-over),
    // a patient is handed over with every tube of this visit or not at all.
    final partial = _samples
        .where((s) => (_ticked[s.id]?.isNotEmpty ?? false) && !_isSampleDone(s))
        .toList();
    if (partial.isNotEmpty) {
      _explainPartial(partial);
      return;
    }

    final toSubmit = _samples
        .where((s) => (_ticked[s.id]?.isNotEmpty ?? false))
        .toList();
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => SubmitAckScreen(
        draft: widget.draft,
        samples: toSubmit,
        ticked: Map.of(_ticked),
      ),
    ));
  }

  /// Names the patients with only some tubes ticked, and the two ways on.
  void _explainPartial(List<Sample> partial) {
    String nameOf(Sample s) =>
        s.patientName?.isNotEmpty == true ? s.patientName! : s.qrCode;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.checklist, color: AppColors.warn, size: 30),
        title: const Text('Tick every sample'),
        content: Text(
          'Not every sample is ticked for: ${partial.map(nameOf).join(', ')}.\n\n'
          'A patient is submitted with all of their samples. Tick the rest, '
          'or untick all of this patient\'s samples to submit them later.',
          textAlign: TextAlign.center,
        ),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final total = _samples.length;
    final done = _fullyTickedCount;

    return Scaffold(
      appBar: AppBar(
        title: Text('Hand over — $done of $total'),
        actions: [
          if (_samples.isNotEmpty)
            // White, not the theme's teal: this is the only text button on the
            // teal header, and in teal it was invisible (A3).
            TextButton(
              onPressed: _markAll,
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                textStyle: const TextStyle(
                  fontFamily: 'DMSans',
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: const Text('Mark all'),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton(
            onPressed: _anyTicked ? _continue : null,
            child: const Text('Continue to sign-off'),
          ),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: ErrorNote(_error!, onRetry: _load))
              : _samples.isEmpty
                  ? const Center(
                      child: Text(
                        'No collected samples in your queue.',
                        style: TextStyle(color: AppColors.inkSoft),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        padding: const EdgeInsets.all(16),
                        // +1 for the step header, which scrolls with the list.
                        itemCount:
                            1 + _samples.length + (_notShown > 0 ? 1 : 0),
                        separatorBuilder: (_, i) =>
                            SizedBox(height: i == 0 ? 0 : 10),
                        itemBuilder: (context, i) {
                          if (i == 0) {
                            return const CollectionSteps(
                              current: 1,
                              labels: handOverStepLabels,
                              title: 'Sample selection',
                              subtitle: 'Tap a patient to tick all their '
                                  'samples for this submission.',
                            );
                          }
                          i -= 1;
                          if (_notShown > 0) {
                            if (i == 0) {
                              return Text(
                                '$_notShown more samples are not shown. Hand '
                                'these over, then open this screen again.',
                                style: const TextStyle(color: AppColors.warn),
                              );
                            }
                            i -= 1;
                          }
                          final s = _samples[i];
                          return _SampleCheckCard(
                            sample: s,
                            ticked: _ticked[s.id] ?? {},
                            onTogglePatient: () => _togglePatient(s),
                            onToggle: (key, on) => setState(() {
                              on
                                  ? _ticked[s.id]!.add(key)
                                  : _ticked[s.id]!.remove(key);
                            }),
                          );
                        },
                      ),
                    ),
    );
  }
}

class _SampleCheckCard extends StatelessWidget {
  const _SampleCheckCard({
    required this.sample,
    required this.ticked,
    required this.onToggle,
    required this.onTogglePatient,
  });

  final Sample sample;
  final Set<String> ticked;
  final void Function(String key, bool on) onToggle;
  final VoidCallback onTogglePatient;


  bool get _allDone => sample.currentSpecimenKinds.isEmpty
      ? ticked.contains('__none__')
      : ticked.containsAll(sample.currentSpecimenKinds);

  @override
  Widget build(BuildContext context) {
    final name = sample.patientName?.isNotEmpty == true
        ? sample.patientName!
        : sample.qrCode;

    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The patient row ticks or unticks every tube at once (C10); the
          // box is part-filled while only some are ticked.
          ListTile(
            onTap: onTogglePatient,
            leading: Checkbox(
              tristate: true,
              value: _allDone ? true : (ticked.isEmpty ? false : null),
              onChanged: (_) => onTogglePatient(),
            ),
            title: Text(name,
                style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(sample.qrCode,
                style: const TextStyle(
                    fontSize: 13,
                    fontFamily: 'monospace',
                    color: AppColors.inkSoft)),
          ),
          // No tubes listed: the patient row above is the only box needed.
          if (sample.currentSpecimenKinds.isNotEmpty)
            for (final key in sample.currentSpecimenKinds)
              CheckboxListTile(
                dense: true,
                title: Text(
                  key == 'OTHER' && (sample.specimenOther?.isNotEmpty == true)
                      ? 'Other — ${sample.specimenOther}'
                      : specimenName(key),
                  style: const TextStyle(fontSize: 13),
                ),
                value: ticked.contains(key),
                onChanged: (v) => onToggle(key, v ?? false),
                controlAffinity: ListTileControlAffinity.leading,
              ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}
