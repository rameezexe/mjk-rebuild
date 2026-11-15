import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api_client.dart';
import '../core/location.dart';
import '../core/models.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Searchable list of collection points and labs, with a live arrival check.
class SitesScreen extends StatefulWidget {
  const SitesScreen({super.key, this.onPick, this.labsOnly = false});

  /// When provided the screen acts as a picker and returns the chosen site.
  final void Function(Site site)? onPick;
  final bool labsOnly;

  @override
  State<SitesScreen> createState() => _SitesScreenState();
}

class _SitesScreenState extends State<SitesScreen> {
  final _search = TextEditingController();
  Timer? _debounce;
  List<Site> _sites = [];
  bool _loading = true;
  String? _error;

  /// One city at a time (C13): Mumbai, Delhi and Chennai sites used to share
  /// one A–Z list. The server's `state` holds the city. Null shows all.
  List<String> _cities = const [];
  String? _city;
  static const _cityKey = 'mjk.siteCity';
  static const _prefs = FlutterSecureStorage();

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    _city = await _prefs.read(key: _cityKey).catchError((_) => null);
    await Future.wait([_load(), _loadCities()]);
  }

  /// The cities on file, for the chips. Without them the list still works,
  /// unfiltered.
  Future<void> _loadCities() async {
    try {
      final json = await context.read<ApiClient>().get(
            '/facilities/filter-options',
          ) as Map<String, dynamic>;
      if (!mounted) return;
      final cities = (json['states'] as List? ?? const []).cast<String>();
      setState(() {
        _cities = cities;
        if (_city != null && !cities.contains(_city)) _city = null;
      });
    } on ApiException {
      // Chips are a convenience; the search works without them.
    }
  }

  void _chooseCity(String? city) {
    setState(() {
      _city = city;
      _loading = true;
    });
    final write = city == null
        ? _prefs.delete(key: _cityKey)
        : _prefs.write(key: _cityKey, value: city);
    write.catchError((_) {});
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final api = context.read<ApiClient>();
      final json = await api.get('/facilities', query: {
        'search': _search.text.trim(),
        'type': widget.labsOnly ? 'PVTLAB' : '',
        'state': ?_city,
        'limit': 30,
      }) as Map<String, dynamic>;
      final res = Paginated.fromJson(json, Site.fromJson);
      if (!mounted) return;
      setState(() {
        _sites = res.items;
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

  void _onChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _load);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.labsOnly ? 'Choose a lab' : 'Sites'),
        bottom: PreferredSize(
          preferredSize: Size.fromHeight(_cities.length > 1 ? 112 : 64),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              children: [
                TextField(
                  controller: _search,
                  onChanged: _onChanged,
                  decoration: const InputDecoration(
                    hintText: 'Search name, address or HFID',
                    prefixIcon: Icon(Icons.search, size: 20),
                  ),
                ),
                if (_cities.length > 1) ...[
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 40,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final c in [null, ..._cities])
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(c ?? 'All cities'),
                              selected: _city == c,
                              onSelected: (_) => _chooseCity(c),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: AppColors.accent))
          : _error != null
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: ErrorNote(_error!, onRetry: _load))
              : _sites.isEmpty
                  ? const EmptyState(
                      icon: Icons.location_off_outlined,
                      title: 'No sites found',
                      hint: 'Try a different search term.',
                    )
                  : ListView.separated(
                      itemCount: _sites.length,
                      separatorBuilder: (_, _) =>
                          const Divider(height: 1, indent: 16),
                      itemBuilder: (context, i) {
                        final s = _sites[i];
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 6),
                          title: Text(s.name,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600, fontSize: 15)),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Text(
                              [s.geography, s.address ?? '']
                                  .where((v) => v.isNotEmpty)
                                  .join(' · '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 12, color: AppColors.inkSoft),
                            ),
                          ),
                          trailing: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              if (s.isLab)
                                const StatusPill('Lab', tone: ChipTone.accent),
                              if (!s.hasLocation)
                                const Padding(
                                  padding: EdgeInsets.only(top: 4),
                                  child: StatusPill('No GPS yet',
                                      tone: ChipTone.warn),
                                ),
                            ],
                          ),
                          onTap: () {
                            if (widget.onPick != null) {
                              widget.onPick!(s);
                              Navigator.pop(context);
                            } else {
                              showModalBottomSheet(
                                context: context,
                                backgroundColor: AppColors.surface,
                                shape: const RoundedRectangleBorder(
                                  borderRadius: BorderRadius.vertical(
                                      top: Radius.circular(18)),
                                ),
                                builder: (_) => _SiteSheet(site: s),
                              );
                            }
                          },
                        );
                      },
                    ),
    );
  }
}

/// Arrival check and navigation for one site.
class _SiteSheet extends StatefulWidget {
  const _SiteSheet({required this.site});
  final Site site;

  @override
  State<_SiteSheet> createState() => _SiteSheetState();
}

class _SiteSheetState extends State<_SiteSheet> {
  ArrivalResult? _result;
  bool _checking = false;
  String? _error;

  /// The verdict comes from the server: the device supplies a fix, nothing more.
  Future<void> _check() async {
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final location = context.read<LocationService>();
      final api = context.read<ApiClient>();
      final fix = await location.currentFix();
      final json = await api.post('/transport/arrival-check', body: {
        'facilityId': widget.site.hfid,
        ...fix.toJson(),
      }) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() => _result = ArrivalResult.fromJson(json));
    } on LocationDenied catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not get a location fix. Try again outdoors.');
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _navigate() async {
    final s = widget.site;
    final query = s.hasLocation
        ? '${s.latitude},${s.longitude}'
        : Uri.encodeComponent('${s.name} ${s.address ?? ''}');
    final uri = Uri.parse('https://www.google.com/maps/search/?api=1&query=$query');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.site;
    final r = _result;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(s.name,
                style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink)),
            const SizedBox(height: 4),
            Text(
              [s.geography, s.address ?? '']
                  .where((v) => v.isNotEmpty)
                  .join(' · '),
              style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
            ),
            const SizedBox(height: 18),

            if (r != null)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: r.withinRange ? AppColors.okSoft : AppColors.warnSoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(
                      r.withinRange ? Icons.check_circle : Icons.error_outline,
                      size: 18,
                      color: r.withinRange ? AppColors.ok : AppColors.warn,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        r.message,
                        style: TextStyle(
                          fontSize: 13,
                          color: r.withinRange ? AppColors.ok : AppColors.warn,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            if (_error != null) ...[
              const SizedBox(height: 10),
              ErrorNote(_error!),
            ],

            const SizedBox(height: 16),
            // Stacked full width: side by side, "I have arrived" wrapped onto
            // two lines and the buttons came out uneven (C13).
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
              onPressed: _checking ? null : _check,
              icon: _checking
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.my_location, size: 18),
              label: Text(_checking ? 'Checking…' : 'I have arrived'),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _navigate,
                icon: const Icon(Icons.directions, size: 18),
                label: const Text('Navigate'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
