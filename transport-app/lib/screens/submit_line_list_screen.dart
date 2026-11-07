import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../core/submit_draft.dart';
import '../theme.dart';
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

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final api = context.read<ApiClient>();
      final resp = await api.get('/transport/samples',
          query: {'status': 'COLLECTED'}) as Map<String, dynamic>;
      final list = resp['items'] as List;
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

  void _markAll() {
    setState(() {
      for (final s in _samples) {
        _ticked[s.id] = s.currentSpecimenKinds.isEmpty
            ? {'__none__'}
            : Set.of(s.currentSpecimenKinds);
      }
    });
  }

  void _continue() {
    if (!_anyTicked) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tick at least one specimen to submit.')),
      );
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

  @override
  Widget build(BuildContext context) {
    final total = _samples.length;
    final done = _fullyTickedCount;

    return Scaffold(
      appBar: AppBar(
        title: Text('Hand over — $done of $total'),
        actions: [
          if (_samples.isNotEmpty)
            TextButton(
              onPressed: _markAll,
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
                        itemCount: _samples.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, i) {
                          final s = _samples[i];
                          return _SampleCheckCard(
                            sample: s,
                            ticked: _ticked[s.id] ?? {},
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
  });

  final Sample sample;
  final Set<String> ticked;
  final void Function(String key, bool on) onToggle;

  static const _labels = <String, String>{
    'STOOL': 'Stool',
    'SWAB_1': 'Swab 1',
    'SWAB_2': 'Swab 2',
    'SWAB_3': 'Swab 3',
    'SWAB_4': 'Swab 4',
    'SPUTUM': 'Sputum',
    'OTHER': 'Other',
  };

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
          ListTile(
            leading: Icon(
              _allDone ? Icons.check_circle : Icons.pending_outlined,
              color: _allDone ? AppColors.ok : AppColors.inkFaint,
            ),
            title: Text(name,
                style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(sample.qrCode,
                style: const TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                    color: AppColors.inkSoft)),
          ),
          if (sample.currentSpecimenKinds.isEmpty)
            CheckboxListTile(
              dense: true,
              value: ticked.contains('__none__'),
              onChanged: (on) => onToggle('__none__', on ?? false),
              title: const Text('Hand over',
                  style: TextStyle(fontSize: 13, color: AppColors.inkSoft)),
            )
          else
            for (final key in sample.currentSpecimenKinds)
              CheckboxListTile(
                dense: true,
                title: Text(
                  key == 'OTHER' && (sample.specimenOther?.isNotEmpty == true)
                      ? 'Other — ${sample.specimenOther}'
                      : (_labels[key] ?? key),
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
