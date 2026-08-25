import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/local_cache.dart';
import '../core/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'sample_detail_screen.dart';

/// Runs filtered by queue status — the list behind each home-screen tile.
class SamplesScreen extends StatefulWidget {
  const SamplesScreen({super.key, required this.status, required this.title});
  final String status;
  final String title;

  @override
  State<SamplesScreen> createState() => _SamplesScreenState();
}

class _SamplesScreenState extends State<SamplesScreen> {
  List<Sample> _samples = [];
  bool _loading = true;
  String? _error;
  bool _fromCache = false;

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
          _error = null;
        });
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
                          child: Container(
                            margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: AppColors.muted,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              children: const [
                                Icon(Icons.wifi_off,
                                    size: 14, color: AppColors.inkSoft),
                                SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Showing cached data — pull to refresh',
                                    style: TextStyle(
                                        color: AppColors.inkSoft, fontSize: 12),
                                  ),
                                ),
                              ],
                            ),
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
                        SliverList.separated(
                          separatorBuilder: (_, _) =>
                              const Divider(height: 1, indent: 16),
                          itemCount: _samples.length,
                          itemBuilder: (context, i) {
                            final s = _samples[i];
                            return ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 6),
                              title: Text(s.qrCode,
                                  style: const TextStyle(
                                      fontFamily: 'monospace',
                                      fontWeight: FontWeight.w600,
                                      fontSize: 14)),
                              subtitle: Padding(
                                padding: const EdgeInsets.only(top: 3),
                                child: Text(
                                  [
                                    s.patientName ?? 'No patient name',
                                    s.collectionPoint?.name,
                                  ].where((v) => v != null).join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                              trailing: const Icon(Icons.chevron_right,
                                  color: AppColors.inkFaint),
                              onTap: () async {
                                await Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        SampleDetailScreen(sampleId: s.id),
                                  ),
                                );
                                if (mounted) _load();
                              },
                            );
                          },
                        ),
                    ],
                  ),
      ),
    );
  }
}
