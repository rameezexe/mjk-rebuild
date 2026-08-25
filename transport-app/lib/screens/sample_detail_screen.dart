import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/local_cache.dart';
import '../core/models.dart';
import '../core/photos.dart';
import '../theme.dart';
import '../widgets/common.dart';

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
  bool _fromCache = false;

  String get _cacheKey => 'sample_${widget.sampleId}';

  /// The document currently uploading, so its tile can show progress and the
  /// courier cannot start a second upload into the same slot.
  PhotoSlot? _uploading;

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
      await LocalCache.instance.put(_cacheKey, json);
      setState(() {
        _sample = Sample.fromJson(json);
        _loading = false;
        _fromCache = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      final cached = await LocalCache.instance.get(_cacheKey);
      if (cached != null) {
        setState(() {
          _sample = Sample.fromJson(cached as Map<String, dynamic>);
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


  /// Fetch a signed URL for the given storage key and display it full-screen.
  Future<void> _viewPhoto(String key) async {
    final api = context.read<ApiClient>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      final res = await api.get('/transport/photo-url',
          query: {'key': key}) as Map<String, dynamic>;
      final url = res['url'] as String;
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => Dialog.fullscreen(
          child: Stack(
            children: [
              InteractiveViewer(
                child: Center(
                  child: Image.network(
                    url,
                    fit: BoxFit.contain,
                    loadingBuilder: (_, child, progress) => progress == null
                        ? child
                        : const Center(
                            child: CircularProgressIndicator(
                                color: AppColors.accent)),
                    errorBuilder: (context2, err, stack) => const Center(
                      child: Text('Could not load image',
                          style: TextStyle(color: AppColors.inkSoft)),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 0,
                right: 0,
                child: SafeArea(
                  child: IconButton(
                    icon: const Icon(Icons.close, color: Colors.white),
                    style: IconButton.styleFrom(
                        backgroundColor: Colors.black45),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  /// Photograph a document and file it against the sample. These belong to the
  /// run as a whole rather than a stage, so they can be added at any point —
  /// the annexure is often signed after the courier has already left.
  Future<void> _attach(PhotoSlot slot) async {
    final file = await Photos.capture(slot);
    if (file == null || !mounted) return;

    final api = context.read<ApiClient>();
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _uploading = slot);
    try {
      await api.uploadBytes(
        '/transport/samples/${widget.sampleId}/photos/${slot.wire}',
        files: [file.file],
      );
      if (mounted) await _load();
      messenger.showSnackBar(SnackBar(content: Text('${slot.label} saved')));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _uploading = null);
    }
  }

  static const _specimenLabels = <String, String>{
    'STOOL': 'Stool',
    'SWAB_1': 'Swab 1',
    'SWAB_2': 'Swab 2',
    'SWAB_3': 'Swab 3',
    'SWAB_4': 'Swab 4',
    'SPUTUM': 'Sputum',
    'OTHER': 'Other',
  };

  @override
  Widget build(BuildContext context) {
    final s = _sample;
    final next = s?.nextStage;
    final fmt = DateFormat('d MMM, HH:mm');

    return Scaffold(
      appBar: AppBar(title: Text(s?.qrCode ?? 'Sample')),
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
                      if (_fromCache) ...[
                        Container(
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
                        const SizedBox(height: 14),
                      ],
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
                              _row('Collection point', s.collectionPoint?.name),
                              const Divider(height: 18),
                              _row('IRL lab', s.irlLabName ?? s.lab?.name),
                              if (s.specimenKinds.isNotEmpty) ...[
                                const Divider(height: 18),
                                _row(
                                  'Specimens',
                                  s.specimenKinds
                                      .map((k) => _specimenLabels[k] ?? k)
                                      .join(', '),
                                ),
                              ],
                              if (s.specimenOther != null) ...[
                                const Divider(height: 18),
                                _row('Other specimen', s.specimenOther),
                              ],
                              if (s.district != null) ...[
                                const Divider(height: 18),
                                _row('District', s.district),
                              ],
                              if (s.gpsDistanceM != null) ...[
                                const Divider(height: 18),
                                _row('Distance travelled',
                                    '${(s.gpsDistanceM! / 1000).toStringAsFixed(1)} km'),
                              ],
                            ],
                          ),
                        ),
                      ),

                      const SizedBox(height: 22),
                      const SectionHeader('Documents'),
                      _DocumentTile(
                        slot: PhotoSlot.annexure,
                        attached: s.annexurePhotoKey != null,
                        busy: _uploading == PhotoSlot.annexure,
                        onTap: () => _attach(PhotoSlot.annexure),
                        onView: s.annexurePhotoKey != null
                            ? () => _viewPhoto(s.annexurePhotoKey!)
                            : null,
                      ),
                      const SizedBox(height: 8),
                      // The referral form, photographed page by page during
                      // collection. Newer samples carry the pages; older ones a
                      // single legacy image.
                      if (s.formPhotoKeys.isNotEmpty)
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(Icons.check_circle,
                                        color: AppColors.ok, size: 20),
                                    const SizedBox(width: 10),
                                    Text(
                                      'Referral form — ${s.formPhotoKeys.length} pages',
                                      style: const TextStyle(fontSize: 15),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    for (var i = 0;
                                        i < s.formPhotoKeys.length;
                                        i++)
                                      _PagePill(
                                        page: i + 1,
                                        onTap: () =>
                                            _viewPhoto(s.formPhotoKeys[i]),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        _DocumentTile(
                          slot: PhotoSlot.form,
                          attached: s.formPhotoKey != null,
                          busy: _uploading == PhotoSlot.form,
                          onTap: () => _attach(PhotoSlot.form),
                          onView: s.formPhotoKey != null
                              ? () => _viewPhoto(s.formPhotoKey!)
                              : null,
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

/// A sample-level document: photographed once, replaceable if it came out
/// unreadable.
class _DocumentTile extends StatelessWidget {
  const _DocumentTile({
    required this.slot,
    required this.attached,
    required this.busy,
    required this.onTap,
    this.onView,
  });

  final PhotoSlot slot;
  final bool attached;
  final bool busy;
  final VoidCallback onTap;
  final VoidCallback? onView;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        onTap: busy ? null : onTap,
        leading: busy
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(
                attached ? Icons.check_circle : Icons.photo_camera_outlined,
                color: attached ? AppColors.ok : AppColors.inkFaint,
              ),
        title: Text(slot.label, style: const TextStyle(fontSize: 15)),
        subtitle: Text(
          attached ? 'Tap to replace' : 'Not attached',
          style: const TextStyle(fontSize: 12, color: AppColors.inkFaint),
        ),
        trailing: onView != null
            ? IconButton(
                icon: const Icon(Icons.visibility_outlined,
                    color: AppColors.accent),
                tooltip: 'View',
                onPressed: onView,
              )
            : null,
      ),
    );
  }
}

/// A tappable "Page N" chip that opens the referral-form page full-screen.
class _PagePill extends StatelessWidget {
  const _PagePill({required this.page, required this.onTap});
  final int page;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.accentSoft,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.accent),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.visibility_outlined,
                size: 15, color: AppColors.accent),
            const SizedBox(width: 6),
            Text('Page $page',
                style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.accent)),
          ],
        ),
      ),
    );
  }
}
