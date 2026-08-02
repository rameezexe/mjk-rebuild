import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/auth.dart';
import '../core/location.dart';
import '../core/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'samples_screen.dart';
import 'scan_screen.dart';
import 'sites_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  QueueCounts? _counts;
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
      final json = await api.get('/transport/queue') as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _counts = QueueCounts.fromJson(json);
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

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    final tracking = context.watch<LocationService>().isTracking;

    return Scaffold(
      appBar: AppBar(
        title: Text('Hello ${auth.user?.name?.split(' ').first ?? 'there'}'),
        actions: [
          IconButton(
            tooltip: 'Sign out',
            icon: const Icon(Icons.logout, size: 20),
            onPressed: () => context.read<AuthController>().signOut(),
          ),
        ],
      ),
      body: RefreshIndicator(
        color: AppColors.accent,
        onRefresh: _load,
        child: _loading
            ? const Center(
                child: CircularProgressIndicator(color: AppColors.accent))
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (tracking)
                    Container(
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: AppColors.okSoft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: const [
                          Icon(Icons.my_location, size: 16, color: AppColors.ok),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Recording your route for the active run',
                              style: TextStyle(
                                  color: AppColors.ok, fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ),

                  if (_error != null) ...[
                    ErrorNote(_error!, onRetry: _load),
                    const SizedBox(height: 14),
                  ],

                  // The run always begins by scanning a sample at a collection point.
                  FilledButton.icon(
                    onPressed: () => _open(const ScanScreen()),
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('Scan a sample'),
                  ),
                  const SizedBox(height: 20),

                  const SectionHeader('Your queue'),
                  _Tile(
                    icon: Icons.local_shipping_outlined,
                    label: 'Take to lab',
                    detail: 'Collected samples waiting to be delivered',
                    count: _counts?.toSubmitToLab ?? 0,
                    onTap: () => _open(
                      const SamplesScreen(status: 'COLLECTED', title: 'Take to lab'),
                    ),
                  ),
                  _Tile(
                    icon: Icons.hourglass_bottom,
                    label: 'Awaiting report',
                    detail: 'At the lab — collect the report when ready',
                    count: _counts?.awaitingReport ?? 0,
                    onTap: () => _open(
                      const SamplesScreen(
                          status: 'AT_LAB', title: 'Awaiting report'),
                    ),
                  ),
                  _Tile(
                    icon: Icons.assignment_return_outlined,
                    label: 'Deliver reports',
                    detail: 'Reports collected — return them to the point',
                    count: _counts?.reportsToDeliver ?? 0,
                    onTap: () => _open(
                      const SamplesScreen(
                          status: 'REPORT_COLLECTED', title: 'Deliver reports'),
                    ),
                  ),
                  _Tile(
                    icon: Icons.check_circle_outline,
                    label: 'Completed',
                    detail: 'Finished runs',
                    count: _counts?.completed ?? 0,
                    muted: true,
                    onTap: () => _open(
                      const SamplesScreen(
                          status: 'COMPLETED', title: 'Completed'),
                    ),
                  ),

                  const SizedBox(height: 20),
                  const SectionHeader('Sites'),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.place_outlined,
                          color: AppColors.accent),
                      title: const Text('Find a site'),
                      subtitle: const Text(
                        'Collection points and labs, with arrival check',
                        style: TextStyle(fontSize: 12),
                      ),
                      trailing: const Icon(Icons.chevron_right,
                          color: AppColors.inkFaint),
                      onTap: () => _open(const SitesScreen()),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.icon,
    required this.label,
    required this.detail,
    required this.count,
    required this.onTap,
    this.muted = false,
  });

  final IconData icon;
  final String label;
  final String detail;
  final int count;
  final VoidCallback onTap;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final active = count > 0 && !muted;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: active ? AppColors.accentSoft : AppColors.muted,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon,
                      color: active ? AppColors.accent : AppColors.inkFaint,
                      size: 20),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label,
                          style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 15,
                              color: AppColors.ink)),
                      const SizedBox(height: 2),
                      Text(detail,
                          style: const TextStyle(
                              fontSize: 12, color: AppColors.inkSoft)),
                    ],
                  ),
                ),
                Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: active ? AppColors.accent : AppColors.inkFaint,
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right, color: AppColors.inkFaint),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
