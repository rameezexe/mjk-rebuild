import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/local_cache.dart';
import '../core/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/saved_data.dart';
import 'sample_detail_screen.dart';

/// Runs filtered by queue status — the list behind each home-screen tile.
class SamplesScreen extends StatefulWidget {
  const SamplesScreen({super.key, required this.status, required this.title});
  final String status;
  final String title;

  @override
  State<SamplesScreen> createState() => _SamplesScreenState();
}

class _SamplesScreenState extends State<SamplesScreen>
    with SavedDataRetry {
  List<Sample> _samples = [];
  bool _loading = true;
  String? _error;
  bool _fromCache = false;

  /// Why saved data is shown: true when the server was never reached.
  bool _noSignal = true;

  @override
  Future<void> retryLoad() => _load();

  String get _cacheKey => 'samples_${widget.status}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final api = context.read<ApiClient>();
      final json = await api.get('/transport/samples',
          query: {'status': widget.status, 'limit': 50}) as Map<String, dynamic>;
      if (!mounted) return;
      final res = Paginated.fromJson(json, Sample.fromJson);
      await LocalCache.instance.put(_cacheKey, json);
      setState(() {
        _samples = res.items;
        _loading = false;
        _fromCache = false;
      });
      showingSavedData(false);
    } on ApiException catch (e) {
      if (!mounted) return;
      final cached = await LocalCache.instance.get(_cacheKey);
      if (cached != null) {
        final res = Paginated.fromJson(
            cached as Map<String, dynamic>, Sample.fromJson);
        setState(() {
          _samples = res.items;
          _loading = false;
          _fromCache = true;
          _noSignal = e.statusCode == 0;
          _error = null;
        });
        showingSavedData(true);
      } else {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: RefreshIndicator(
        color: AppColors.accent,
        onRefresh: _load,
        child: _loading
            ? const Center(
                child: CircularProgressIndicator(color: AppColors.accent))
            : _error != null
                ? ListView(children: [
                    const SizedBox(height: 40),
                    Padding(
                        padding: const EdgeInsets.all(16),
                        child: ErrorNote(_error!, onRetry: _load)),
                  ])
                : CustomScrollView(
                    slivers: [
                      if (_fromCache)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                            child: SavedDataBanner(noSignal: _noSignal),
                          ),
                        ),
                      if (_samples.isEmpty)
                        const SliverFillRemaining(
                          child: EmptyState(
                            icon: Icons.inbox_outlined,
                            title: 'Nothing here',
                            hint: 'Samples appear here as runs progress.',
                          ),
                        )
                      else
                        // Cards with the patient, when, and how many tubes
                        // (C12), rather than bare rows of serials.
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                          sliver: SliverList.separated(
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 10),
                            itemCount: _samples.length,
                            itemBuilder: (context, i) => _SampleCard(
                              sample: _samples[i],
                              onTap: () async {
                                await Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => SampleDetailScreen(
                                        sampleId: _samples[i].id),
                                  ),
                                );
                                if (mounted) _load();
                              },
                            ),
                          ),
                        ),
                    ],
                  ),
      ),
    );
  }
}

class _SampleCard extends StatelessWidget {
  const _SampleCard({required this.sample, required this.onTap});
  final Sample sample;
  final VoidCallback onTap;

  /// When the latest step of this trip happened: collected, or handed over.
  DateTime? get _when {
    final legs = sample.currentLegs;
    if (legs.isEmpty) return null;
    return legs
        .map((l) => l.occurredAt)
        .reduce((a, b) => a.isAfter(b) ? a : b);
  }

  @override
  Widget build(BuildContext context) {
    final s = sample;
    final when = _when;
    final tubes = s.currentSpecimenKinds.length;
    final name = s.patientName?.isNotEmpty == true ? s.patientName! : null;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name ?? s.qrCode,
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                    if (name != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        s.qrCode,
                        style: const TextStyle(
                            fontSize: 12,
                            fontFamily: 'monospace',
                            color: AppColors.inkSoft),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        if (when != null)
                          StatusPill(
                            DateFormat('d MMM, HH:mm').format(when),
                            icon: Icons.schedule,
                          ),
                        if (tubes > 0)
                          StatusPill(
                            '$tubes ${tubes == 1 ? 'tube' : 'tubes'}',
                            tone: ChipTone.accent,
                          ),
                      ],
                    ),
                    if (s.collectionPoint?.name case final site?) ...[
                      const SizedBox(height: 6),
                      Text(
                        site,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12, color: AppColors.inkSoft),
                      ),
                    ],
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: AppColors.inkFaint),
            ],
          ),
        ),
      ),
    );
  }
}
