import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../theme.dart';
import '../widgets/common.dart';

class VisitsScreen extends StatefulWidget {
  const VisitsScreen({super.key});

  @override
  State<VisitsScreen> createState() => _VisitsScreenState();
}

class _VisitsScreenState extends State<VisitsScreen> {
  List<VisitSummary> _visits = [];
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
      final json =
          await api.get('/visits', query: {'limit': 50}) as Map<String, dynamic>;
      final res = Paginated.fromJson(json, VisitSummary.fromJson);
      if (!mounted) return;
      setState(() {
        _visits = res.items;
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
    final dateFmt = DateFormat('d MMM yyyy');

    return Scaffold(
      appBar: AppBar(title: const Text('My visits')),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.accent,
        foregroundColor: Colors.white,
        onPressed: () async {
          final saved = await Navigator.of(context).push<bool>(
            MaterialPageRoute(builder: (_) => const RecordVisitScreen()),
          );
          if (saved == true && mounted) _load();
        },
        icon: const Icon(Icons.add_location_alt_outlined),
        label: const Text('Record visit'),
      ),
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
                      child: ErrorNote(_error!, onRetry: _load),
                    ),
                  ])
                : _visits.isEmpty
                    ? ListView(children: const [
                        SizedBox(height: 60),
                        EmptyState(
                          icon: Icons.place_outlined,
                          title: 'No visits recorded yet',
                          hint:
                              'Record a visit after meeting a doctor or visiting a facility.',
                        ),
                      ])
                    : ListView.separated(
                        padding: const EdgeInsets.only(bottom: 96),
                        itemCount: _visits.length,
                        separatorBuilder: (_, _) =>
                            const Divider(height: 1, indent: 16),
                        itemBuilder: (context, i) {
                          final v = _visits[i];
                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 6),
                            title: Text(
                              v.doctorName ?? 'Visit',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600, fontSize: 15),
                            ),
                            subtitle: Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                '${v.facilityName ?? "No facility"} · '
                                '${dateFmt.format(v.visitedAt)}',
                                style: const TextStyle(
                                    color: AppColors.inkSoft, fontSize: 12),
                              ),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (v.imageCount > 0) ...[
                                  const Icon(Icons.photo_outlined,
                                      size: 14, color: AppColors.inkFaint),
                                  const SizedBox(width: 3),
                                  Text('${v.imageCount}',
                                      style: const TextStyle(
                                          fontSize: 12,
                                          color: AppColors.inkFaint)),
                                  const SizedBox(width: 8),
                                ],
                                StatusPill(
                                  v.isVisited ? 'Visited' : 'Not visited',
                                  tone: v.isVisited
                                      ? ChipTone.ok
                                      : ChipTone.warn,
                                ),
                              ],
                            ),
                          );
                        },
                      ),
      ),
    );
  }
}

class RecordVisitScreen extends StatefulWidget {
  const RecordVisitScreen({super.key});

  @override
  State<RecordVisitScreen> createState() => _RecordVisitScreenState();
}

class _RecordVisitScreenState extends State<RecordVisitScreen> {
  final _doctor = TextEditingController();
  final _reason = TextEditingController();
  final _nikshayIds = TextEditingController();
  final _facilitySearch = TextEditingController();

  List<Facility> _facilities = [];
  Facility? _facility;
  bool _isVisited = true;
  bool _isPresent = true;
  final List<File> _photos = [];
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _doctor.dispose();
    _reason.dispose();
    _nikshayIds.dispose();
    _facilitySearch.dispose();
    super.dispose();
  }

  Future<void> _searchFacilities(String term) async {
    if (term.trim().length < 2) return;
    try {
      final api = context.read<ApiClient>();
      final json = await api.get('/facilities',
          query: {'search': term.trim(), 'limit': 15}) as Map<String, dynamic>;
      final res = Paginated.fromJson(json, Facility.fromJson);
      if (mounted) setState(() => _facilities = res.items);
    } on ApiException {
      // Search is a convenience — a failure here shouldn't block the form.
    }
  }

  Future<void> _addPhoto() async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.camera,
      imageQuality: 80,
      maxWidth: 1600,
    );
    if (picked != null && mounted) {
      setState(() => _photos.add(File(picked.path)));
    }
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final api = context.read<ApiClient>();
      final ids = _nikshayIds.text
          .split(RegExp(r'[\s,]+'))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();

      final visit = await api.post('/visits', body: {
        if (_facility != null) 'facilityId': _facility!.hfid,
        if (_doctor.text.trim().isNotEmpty) 'doctorName': _doctor.text.trim(),
        if (_reason.text.trim().isNotEmpty) 'reason': _reason.text.trim(),
        'isVisited': _isVisited,
        'isPresent': _isPresent,
        if (ids.isNotEmpty) 'nikshayIds': ids,
      }) as Map<String, dynamic>;

      if (_photos.isNotEmpty) {
        await api.upload(
          '/visits/${visit['id']}/images',
          files: _photos,
          field: 'files',
        );
      }

      if (!mounted) return;
      Navigator.of(context).pop(true);
      await showMessage(context, 'Visit recorded');
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Record visit')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white))
                : const Text('Save visit'),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SectionHeader('Facility'),
          TextField(
            controller: _facilitySearch,
            onChanged: _searchFacilities,
            decoration: const InputDecoration(
              hintText: 'Search by name or HFID',
              prefixIcon: Icon(Icons.search, size: 20),
            ),
          ),
          if (_facility != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Card(
                child: ListTile(
                  title: Text(_facility!.name),
                  subtitle: Text('HFID ${_facility!.hfid}'),
                  trailing: IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => setState(() => _facility = null),
                  ),
                ),
              ),
            )
          else if (_facilities.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Card(
                child: Column(
                  children: _facilities
                      .take(6)
                      .map((f) => ListTile(
                            dense: true,
                            title: Text(f.name,
                                style: const TextStyle(fontSize: 14)),
                            subtitle: Text(
                              '${f.hfid}${f.district != null ? " · ${f.district}" : ""}',
                              style: const TextStyle(fontSize: 12),
                            ),
                            onTap: () => setState(() {
                              _facility = f;
                              _facilities = [];
                              _facilitySearch.clear();
                            }),
                          ))
                      .toList(),
                ),
              ),
            ),

          const SizedBox(height: 22),
          const SectionHeader('Visit details'),
          TextField(
            controller: _doctor,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Doctor name'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _reason,
            decoration: const InputDecoration(
              labelText: 'Reason',
              hintText: 'e.g. Regular referral visit',
            ),
          ),
          const SizedBox(height: 6),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            activeThumbColor: AppColors.accent,
            title: const Text('Visit completed'),
            value: _isVisited,
            onChanged: (v) => setState(() => _isVisited = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            activeThumbColor: AppColors.accent,
            title: const Text('Doctor was present'),
            value: _isPresent,
            onChanged: (v) => setState(() => _isPresent = v),
          ),

          const SizedBox(height: 16),
          const SectionHeader('Patients discussed'),
          TextField(
            controller: _nikshayIds,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Nikshay IDs',
              hintText: '29707588, 30254761',
              helperText: 'Separate with commas. Unknown IDs create a new record.',
              helperMaxLines: 2,
            ),
          ),

          const SizedBox(height: 22),
          SectionHeader(
            'Photos (${_photos.length})',
            trailing: TextButton.icon(
              onPressed: _photos.length >= 10 ? null : _addPhoto,
              icon: const Icon(Icons.add_a_photo_outlined, size: 18),
              label: const Text('Add'),
              style: TextButton.styleFrom(foregroundColor: AppColors.accent),
            ),
          ),
          if (_photos.isNotEmpty)
            SizedBox(
              height: 90,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _photos.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, i) => Stack(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.file(_photos[i],
                          width: 90, height: 90, fit: BoxFit.cover),
                    ),
                    Positioned(
                      top: 2,
                      right: 2,
                      child: GestureDetector(
                        onTap: () => setState(() => _photos.removeAt(i)),
                        child: Container(
                          decoration: const BoxDecoration(
                            color: Colors.black54,
                            shape: BoxShape.circle,
                          ),
                          padding: const EdgeInsets.all(3),
                          child: const Icon(Icons.close,
                              size: 14, color: Colors.white),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

          if (_error != null) ...[
            const SizedBox(height: 16),
            ErrorNote(_error!),
          ],
        ],
      ),
    );
  }
}
