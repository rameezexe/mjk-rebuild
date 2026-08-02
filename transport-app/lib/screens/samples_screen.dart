import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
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
      final res = Paginated.fromJson(json, Sample.fromJson);
      if (!mounted) return;
      setState(() {
        _samples = res.items;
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
                : _samples.isEmpty
                    ? ListView(children: const [
                        SizedBox(height: 60),
                        EmptyState(
                          icon: Icons.inbox_outlined,
                          title: 'Nothing here',
                          hint: 'Samples appear here as runs progress.',
                        ),
                      ])
                    : ListView.separated(
                        itemCount: _samples.length,
                        separatorBuilder: (_, _) =>
                            const Divider(height: 1, indent: 16),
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
      ),
    );
  }
}
