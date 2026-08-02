import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'patient_detail_screen.dart';

class PatientsScreen extends StatefulWidget {
  const PatientsScreen({super.key});

  @override
  State<PatientsScreen> createState() => _PatientsScreenState();
}

class _PatientsScreenState extends State<PatientsScreen> {
  final _controller = TextEditingController();
  final _scroll = ScrollController();

  Timer? _debounce;
  List<PatientSummary> _items = [];
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  int _page = 1;
  int _pages = 1;
  int _total = 0;

  @override
  void initState() {
    super.initState();
    _load(reset: true);
    _scroll.addListener(() {
      if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 300) {
        _loadMore();
      }
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load({bool reset = false}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _error = null;
        _page = 1;
      });
    }

    try {
      final api = context.read<ApiClient>();
      final json = await api.get('/patients', query: {
        'search': _controller.text.trim(),
        'page': _page,
        'limit': 25,
      }) as Map<String, dynamic>;

      final res = Paginated.fromJson(json, PatientSummary.fromJson);
      if (!mounted) return;
      setState(() {
        _items = reset ? res.items : [..._items, ...res.items];
        _pages = res.pages;
        _total = res.total;
        _loading = false;
        _loadingMore = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
        _loadingMore = false;
      });
    }
  }

  void _loadMore() {
    if (_loadingMore || _loading || _page >= _pages) return;
    setState(() {
      _loadingMore = true;
      _page++;
    });
    _load();
  }

  void _onSearchChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () => _load(reset: true));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Patients'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(64),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: TextField(
              controller: _controller,
              onChanged: _onSearchChanged,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Search Nikshay ID, name or phone',
                prefixIcon:
                    const Icon(Icons.search, color: AppColors.inkFaint, size: 20),
                suffixIcon: _controller.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close,
                            color: AppColors.inkFaint, size: 18),
                        onPressed: () {
                          _controller.clear();
                          _load(reset: true);
                        },
                      ),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              ),
            ),
          ),
        ),
      ),
      body: RefreshIndicator(
        color: AppColors.accent,
        onRefresh: () => _load(reset: true),
        child: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.accent),
      );
    }

    if (_error != null) {
      return ListView(
        children: [
          const SizedBox(height: 40),
          Padding(
            padding: const EdgeInsets.all(16),
            child: ErrorNote(_error!, onRetry: () => _load(reset: true)),
          ),
        ],
      );
    }

    if (_items.isEmpty) {
      return ListView(
        children: [
          const SizedBox(height: 60),
          EmptyState(
            icon: Icons.search_off,
            title: _controller.text.isEmpty
                ? 'No patients in your districts yet'
                : 'No patients found',
            hint: _controller.text.isEmpty
                ? 'You see patients from the districts assigned to you. '
                    'Ask an administrator if you expect to see records here.'
                : 'Try a different name or Nikshay ID.',
          ),
        ],
      );
    }

    return ListView.separated(
      controller: _scroll,
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: _items.length + 1,
      separatorBuilder: (_, _) => const Divider(height: 1, indent: 16),
      itemBuilder: (context, i) {
        if (i == 0) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
            child: Text(
              '$_total ${_total == 1 ? "record" : "records"}',
              style: const TextStyle(color: AppColors.inkSoft, fontSize: 13),
            ),
          );
        }

        final p = _items[i - 1];
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          title: Row(
            children: [
              Text(
                p.nikshayId,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12,
                  color: AppColors.inkSoft,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  p.name ?? 'Unnamed record',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                    fontSize: 15,
                  ),
                ),
              ),
            ],
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              children: [
                if (p.district != null)
                  Text(
                    p.district!,
                    style: const TextStyle(
                        color: AppColors.inkSoft, fontSize: 12),
                  ),
                if (p.documentCount > 0) ...[
                  const SizedBox(width: 10),
                  Icon(Icons.attach_file,
                      size: 12, color: AppColors.inkFaint),
                  const SizedBox(width: 2),
                  Text(
                    '${p.documentCount}',
                    style: const TextStyle(
                        color: AppColors.inkFaint, fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (p.status != null)
                StatusPill(
                  p.status!,
                  tone: p.isMissing ? ChipTone.danger : ChipTone.ok,
                ),
              const SizedBox(width: 4),
              const Icon(Icons.chevron_right, color: AppColors.inkFaint),
            ],
          ),
          onTap: () async {
            await Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => PatientDetailScreen(nikshayId: p.nikshayId),
              ),
            );
            if (mounted) _load(reset: true);
          },
        );
      },
    );
  }
}
