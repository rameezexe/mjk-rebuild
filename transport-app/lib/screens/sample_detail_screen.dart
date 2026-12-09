import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/local_cache.dart';
import '../core/models.dart';
import '../core/photos.dart';
import '../core/qr_label.dart';
import '../core/sample_saver.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/saved_data.dart';
import 'collect_screen.dart';
import 'scan_screen.dart';
import 'signature_capture_screen.dart';
import '../core/time_format.dart';

/// One run: what has been done, and the next stage to record.
class SampleDetailScreen extends StatefulWidget {
  const SampleDetailScreen({super.key, required this.sampleId});
  final String sampleId;

  @override
  State<SampleDetailScreen> createState() => _SampleDetailScreenState();
}

class _SampleDetailScreenState extends State<SampleDetailScreen>
    with SavedDataRetry {
  Sample? _sample;
  bool _loading = true;
  String? _error;
  bool _fromCache = false;

  /// Why saved data is shown: true when the server was never reached.
  bool _noSignal = true;

  @override
  Future<void> retryLoad() => _load();

  String get _cacheKey => 'sample_${widget.sampleId}';

  /// The document currently uploading, so its tile can show progress and the
  /// courier cannot start a second upload into the same slot.
  PhotoSlot? _uploading;

  /// The missing evidence being re-attached, as `box` or `signature`.
  String? _reattaching;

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
      showingSavedData(false);
    } on ApiException catch (e) {
      if (!mounted) return;
      final cached = await LocalCache.instance.get(_cacheKey);
      if (cached != null) {
        setState(() {
          _sample = Sample.fromJson(cached as Map<String, dynamic>);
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

  /// Photograph a document and file it. These can be added at any point — the
  /// annexure is often signed after the courier has already left. An annexure
  /// page goes to the most recent collection, and is added to its pages rather
  /// than replacing them.
  Future<void> _attach(PhotoSlot slot) async {
    final fromGallery = await askPhotoSource(context);
    if (fromGallery == null || !mounted) return;
    final file = await Photos.capture(slot, fromGallery: fromGallery);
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

  /// Puts back a box photo or signature whose upload failed after its stage
  /// was recorded (BUG-5). Filed with the stage, so the server attaches it to
  /// this trip's leg for that stage -- the one on screen.
  Future<void> _reattach(SampleLeg leg, String what) async {
    final UploadFile? file;
    if (what == 'box') {
      file = (await Photos.capture(PhotoSlot.box))?.file;
    } else {
      final bytes = await SignatureCaptureScreen.open(
          context, 'Signature — ${leg.stage.label}');
      file = bytes == null ? null : UploadFile('signature.png', bytes);
    }
    if (file == null || !mounted) return;

    final api = context.read<ApiClient>();
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _reattaching = what);
    try {
      await api.uploadBytes(
        '/transport/samples/${widget.sampleId}/photos/$what'
        '?stage=${leg.stage.wire}',
        files: [file],
      );
      if (mounted) await _load();
      messenger.showSnackBar(SnackBar(
          content: Text(what == 'box' ? 'Box photo saved' : 'Signature saved')));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _reattaching = null);
    }
  }

  /// Sends the rider to the scanner for another tube from this patient's sheet.
  ///
  /// Through the scanner rather than straight into the collection: the tube in
  /// the rider's hand is what decides which specimen this trip records, and
  /// scanning it is the only thing that can say so. A list of checkboxes here
  /// would let the record disagree with the label on the tube.
  Future<void> _collectAnotherTube(Sample s) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ScanScreen(repeatFor: s)),
    );
    // The trip may have been recorded while we were away.
    if (mounted) await _load();
  }

  /// Sends the rider to the scanner for tubes missed from the trip in their
  /// bag — saved after one tube, the rest forgotten. They join this trip; no
  /// new photo or signature is asked for.
  Future<void> _addTubeToTrip(Sample s) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ScanScreen(addTo: s)),
    );
    if (mounted) await _load();
  }

  /// Records the collection for a sample that never got one.
  ///
  /// Creating a sample and recording its collect leg are two calls, and until
  /// BUG-2 persists the saver's place between them, anything that interrupts a
  /// rider in that window leaves a sample that cannot be reached from either
  /// end: re-scanning finds it and lands here, and the submit flow refuses it
  /// because the server enforces stage order. This is the way back.
  ///
  /// Deliberately the same capture screens as a normal collection, so a rescued
  /// leg carries the same evidence — position, box photo, temperature, who
  /// handed it over, their signature. A quicker dialog with less than that would
  /// unstick the sample while quietly weakening the chain of custody this
  /// programme exists to produce.
  Future<void> _recordMissingCollection(Sample s) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CollectScreen(
          qrCode: s.qrCode,
          existingSampleId: s.id,
          patientName: s.patientName,
          rescue: true,
          // Nothing to claim: the tubes were claimed when the sample was
          // created. Passing any here would open a second round.
          tubeNames: s.currentSpecimenKinds
              .map((k) => specimenName(k))
              .toList(),
        ),
      ),
    );
    if (mounted) await _load();
  }


  /// Collects the admin's pending repeats on a new trip.
  ///
  /// No sticker is scanned (owner, 2026-12-09): the tube already carries this
  /// patient's label from the first time, so the rider picks the repeat here.
  /// With more than one waiting, the rider ticks the ones in hand.
  Future<void> _collectRepeat(Sample s) async {
    var chosen = s.pendingRepeats;
    if (chosen.length > 1) {
      final picked = await showDialog<List<TubeRepeat>>(
        context: context,
        builder: (_) => _PickRepeatsDialog(repeats: chosen),
      );
      if (picked == null || picked.isEmpty || !mounted) return;
      chosen = picked;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CollectScreen(
          qrCode: s.qrCode,
          existingSampleId: s.id,
          patientName: s.patientName,
          repeatIds: [for (final r in chosen) r.id],
          tubeNames: [
            for (final r in chosen) '${specimenName(r.specimenKind)} (repeat)',
          ],
        ),
      ),
    );
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = _sample;
    final next = s?.nextStage;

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
                        SavedDataBanner(noSignal: _noSignal),
                        const SizedBox(height: 14),
                      ],
                      // Its own width, not the screen's (C11).
                      Align(
                        alignment: Alignment.centerLeft,
                        child: StatusPill(s!.statusLabel,
                            tone: s.status == 'COMPLETED'
                                ? ChipTone.ok
                                : ChipTone.accent),
                      ),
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
                                  sortedSpecimens(s.specimenKinds)
                                      .map((k) => specimenName(k))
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
                            ],
                          ),
                        ),
                      ),

                      // What this patient has given, and who took each tube.
                      // The flat specimen list above says what; this is what
                      // tells the rider which tubes are left. No trip number:
                      // CHG-5 dropped "trip" from everything a reader sees.
                      if (s.tubes.isNotEmpty) ...[
                        const SizedBox(height: 22),
                        const SectionHeader('Samples collected'),
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              // Grouped by who collected them, in reading
                              // order, so a name is said once rather than on
                              // every tube (C11).
                              children: [
                                for (final (i, g)
                                    in _tubesByCollector(s).indexed) ...[
                                  if (i > 0) const Divider(height: 18),
                                  _row(g.$1, g.$2),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ],

                      if (s.pendingRepeats.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        _RepeatCard(
                          repeats: s.pendingRepeats,
                          ready: s.canCollectRepeat,
                          onTap: () => _collectRepeat(s),
                        ),
                      ],

                      if (s.canCollectAnotherTube) ...[
                        const SizedBox(height: 14),
                        _AnotherTubeCard(
                          remaining: s.remainingSpecimenKinds
                              .map((k) => specimenName(k))
                              .toList(),
                          onTap: () => _collectAnotherTube(s),
                        ),
                      ],

                      if (s.canAddTubeToCurrentTrip) ...[
                        const SizedBox(height: 14),
                        _AnotherTubeCard(
                          title: 'Add a sample to this collection',
                          remaining: s.remainingSpecimenKinds
                              .map((k) => specimenName(k))
                              .toList(),
                          onTap: () => _addTubeToTrip(s),
                        ),
                      ],

                      const SizedBox(height: 22),
                      const SectionHeader('Documents'),
                      _AnnexureCard(
                        pages: s.latestAnnexureKeys,
                        legacyKey: s.annexurePhotoKey,
                        earlier: s.earlierAnnexures,
                        // The server files a page on the latest collection;
                        // with none recorded there is nowhere for it to go.
                        canAdd: s.legs
                                .any((l) => l.stage == Stage.collectFromPoint) &&
                            s.latestAnnexureKeys.length < annexurePagesMax,
                        busy: _uploading == PhotoSlot.annexure,
                        onAdd: () => _attach(PhotoSlot.annexure),
                        onView: _viewPhoto,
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
                                      'Consent form — ${s.formPhotoKeys.length} '
                                      '${s.formPhotoKeys.length == 1 ? 'page' : 'pages'}',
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
                        // An older sample's single image opens to view, never
                        // the camera: a stray tap used to start a "replacement"
                        // that the server files as a new page, after which the
                        // app showed only that page and the original vanished
                        // from view (A7). With no form at all, there is
                        // nothing to lose, so a tap still adds one.
                        _DocumentTile(
                          slot: PhotoSlot.form,
                          attached: s.formPhotoKey != null,
                          busy: _uploading == PhotoSlot.form,
                          onTap: s.formPhotoKey != null
                              ? () => _viewPhoto(s.formPhotoKey!)
                              : () => _attach(PhotoSlot.form),
                        ),

                      const SizedBox(height: 22),
                      SectionHeader(
                        'Progress',
                        trailing: s.currentRound > 1
                            ? SectionNote('${s.currentRound} collections')
                            : null,
                      ),
                      // The trip in progress only. An earlier round's legs are
                      // finished history; showing them here would make a patient
                      // whose stool went to the lab a fortnight ago look as
                      // though today's swab had already been handed over.
                      ...Stage.values.map((stage) {
                        final leg = s.currentLegs
                            .where((l) => l.stage == stage)
                            .firstOrNull;
                        final done = leg != null;
                        final isNext = stage == next;
                        // Only the collection is recoverable from here. Handing
                        // over at the lab is a batch flow -- check in, line
                        // list, one acknowledgement for the whole delivery --
                        // and a single-sample shortcut would skip the lab
                        // choice that flow exists to make.
                        final recoverable = isNext &&
                            stage == Stage.collectFromPoint &&
                            s.needsCollectionRecorded;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Card(
                            child: ListTile(
                              onTap: recoverable
                                  ? () => _recordMissingCollection(s)
                                  : null,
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
                                // Bold only when tapping it does something; a
                                // bold "Submit to lab" looked like a button
                                // and did nothing (C11).
                                style: TextStyle(
                                  fontWeight: recoverable
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: done || isNext
                                      ? AppColors.ink
                                      : AppColors.inkFaint,
                                  fontSize: 14,
                                ),
                              ),
                              subtitle: leg == null
                                  ? (isNext && !recoverable
                                      ? const Text(
                                          'Next step. Done at the lab, with '
                                          'the other samples you submit.',
                                          style: TextStyle(
                                              fontSize: 13,
                                              color: AppColors.inkSoft),
                                        )
                                      : null)
                                  : Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            [
                                              dayAndTime(leg.occurredAt),
                                              if (leg.temperatureC != null)
                                                '${leg.temperatureC}°C',
                                            ].join(' · '),
                                            style: const TextStyle(fontSize: 13),
                                          ),
                                          if (leg.ackName != null)
                                            Text('Signed by ${leg.ackName}',
                                                style: const TextStyle(
                                                    fontSize: 13,
                                                    color: AppColors.inkFaint)),
                                          // What "Unverified" means (C11).
                                          if (!leg.verified)
                                            const Text(
                                                'Unverified: the phone could '
                                                'not confirm the place, so the '
                                                'MJK Staff confirmed it.',
                                                style: TextStyle(
                                                    fontSize: 13,
                                                    color: AppColors.warn)),
                                          for (final what
                                              in leg.missingEvidence)
                                            _MissingEvidence(
                                              label: what == 'box'
                                                  ? 'Box photo missing'
                                                  : 'Signature missing',
                                              busy: _reattaching == what,
                                              onAdd: _reattaching == null
                                                  ? () => _reattach(leg, what)
                                                  : null,
                                            ),
                                        ],
                                      ),
                                    ),
                              trailing: leg != null
                                  ? StatusPill(
                                      leg.locationLabel,
                                      tone: leg.verified
                                          ? ChipTone.ok
                                          : ChipTone.warn,
                                    )
                                  : recoverable
                                      ? const Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              'Record now',
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w700,
                                                color: AppColors.accent,
                                              ),
                                            ),
                                            Icon(Icons.chevron_right,
                                                color: AppColors.accent,
                                                size: 20),
                                          ],
                                        )
                                      : null,
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
                ),
    );
  }

  /// Label above value, not in a fixed 130 px column that clipped at a
  /// large font (C11).
  Widget _row(String label, String? value) => SizedBox(
        width: double.infinity,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label,
                style:
                    const TextStyle(color: AppColors.inkFaint, fontSize: 13)),
            const SizedBox(height: 2),
            Text(value ?? '—',
                style: TextStyle(
                    color: value == null ? AppColors.inkFaint : AppColors.ink,
                    fontSize: 14)),
          ],
        ),
      );

  /// (tube names, "Collected by …") per collector, tubes in reading order.
  List<(String, String?)> _tubesByCollector(Sample s) {
    final byName = <String?, List<String>>{};
    final tubes = [...s.tubes]
      ..sort((a, b) => compareSpecimens(a.specimenKind, b.specimenKind));
    for (final t in tubes) {
      (byName[t.collectedByName] ??= []).add(specimenName(t.specimenKind));
    }
    for (final r in s.repeats.where((r) => !r.pending)) {
      (byName[r.collectedByName] ??= [])
          .add('${specimenName(r.specimenKind)} (repeat)');
    }
    return [
      for (final e in byName.entries)
        (
          e.value.join(', '),
          e.key == null ? null : 'Collected by ${e.key}',
        ),
    ];
  }
}

/// The admin has asked for tubes of this patient to be collected again.
///
/// Shown whenever one is waiting, so a rider who opens the record sees it even
/// while a trip is still in the bag -- then it only says to finish that first,
/// for the same reason [_AnotherTubeCard] waits.
class _RepeatCard extends StatelessWidget {
  const _RepeatCard({
    required this.repeats,
    required this.ready,
    required this.onTap,
  });

  final List<TubeRepeat> repeats;
  final bool ready;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final names = repeats.map((r) => specimenName(r.specimenKind)).join(', ');
    final notes = [
      for (final r in repeats)
        if (r.note?.trim().isNotEmpty == true) r.note!.trim(),
    ];
    return Card(
      color: AppColors.warnSoft,
      child: InkWell(
        onTap: ready ? onTap : null,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              const Icon(Icons.replay, color: AppColors.warn, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Repeat needed',
                      style:
                          TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Collect again: $names',
                      style: const TextStyle(
                          fontSize: 14, color: AppColors.ink),
                    ),
                    for (final n in notes)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          'Note: $n',
                          style: const TextStyle(
                              fontSize: 13, color: AppColors.inkSoft),
                        ),
                      ),
                    if (!ready)
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: Text(
                          'Finish the collection in progress first.',
                          style: TextStyle(
                              fontSize: 13, color: AppColors.inkSoft),
                        ),
                      ),
                  ],
                ),
              ),
              if (ready)
                const Icon(Icons.chevron_right, color: AppColors.inkFaint),
            ],
          ),
        ),
      ),
    );
  }
}

/// Which of several waiting repeats the rider is collecting now. All ticked
/// to start with: the usual case is every one at once.
class _PickRepeatsDialog extends StatefulWidget {
  const _PickRepeatsDialog({required this.repeats});

  final List<TubeRepeat> repeats;

  @override
  State<_PickRepeatsDialog> createState() => _PickRepeatsDialogState();
}

class _PickRepeatsDialogState extends State<_PickRepeatsDialog> {
  late final Set<String> _ticked = {for (final r in widget.repeats) r.id};

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Which are you collecting now?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final r in widget.repeats)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _ticked.contains(r.id),
                title: Text('${specimenName(r.specimenKind)} (repeat)'),
                onChanged: (v) => setState(() =>
                    v == true ? _ticked.add(r.id) : _ticked.remove(r.id)),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _ticked.isEmpty
                ? null
                : () => Navigator.of(context).pop([
                      for (final r in widget.repeats)
                        if (_ticked.contains(r.id)) r,
                    ]),
            child: const Text('Continue'),
          ),
        ],
      );
}

/// Offers the next collection from a patient's sheet.
///
/// Only shown when this trip is finished and tubes are left: a patient mid-trip
/// has a tube in a bag somewhere, and starting another collection before it
/// reaches the lab would leave two rounds both waiting on a handover.
class _AnotherTubeCard extends StatelessWidget {
  const _AnotherTubeCard({
    required this.remaining,
    required this.onTap,
    this.title = 'Collect another sample',
  });

  final List<String> remaining;
  final VoidCallback onTap;
  final String title;

  @override
  Widget build(BuildContext context) => Card(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                const Icon(Icons.add_circle_outline,
                    color: AppColors.accent, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Still on the sheet: ${remaining.join(', ')}',
                        style: const TextStyle(
                            fontSize: 13, color: AppColors.inkSoft),
                      ),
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

/// A sample-level document: tap to view it when attached, to photograph it
/// when not.
class _DocumentTile extends StatelessWidget {
  const _DocumentTile({
    required this.slot,
    required this.attached,
    required this.busy,
    required this.onTap,
  });

  final PhotoSlot slot;
  final bool attached;
  final bool busy;
  final VoidCallback onTap;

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
          attached ? 'Tap to view' : 'Not attached — tap to add',
          style: const TextStyle(fontSize: 13, color: AppColors.inkFaint),
        ),
        trailing: Icon(
          attached ? Icons.visibility_outlined : Icons.photo_camera_outlined,
          color: AppColors.accent,
        ),
      ),
    );
  }
}

/// The patient's Annexure for the most recent collection, page by page, with a
/// way to add a page signed after the rider left. A sample from before Nov 2026
/// shows its single annexure instead. Earlier visits' pages are listed below,
/// read-only, by visit date.
class _AnnexureCard extends StatelessWidget {
  const _AnnexureCard({
    required this.pages,
    required this.legacyKey,
    required this.earlier,
    required this.canAdd,
    required this.busy,
    required this.onAdd,
    required this.onView,
  });

  final List<String> pages;
  final String? legacyKey;
  final List<SampleLeg> earlier;
  final bool canAdd;
  final bool busy;
  final VoidCallback onAdd;
  final void Function(String key) onView;

  @override
  Widget build(BuildContext context) {
    // "Attached" for the tick means the patient has an annexure on record at
    // all: an earlier visit's pages count, so a repeat visit is not shown as
    // "Not attached" before its own pages are added.
    final attached =
        pages.isNotEmpty || legacyKey != null || earlier.isNotEmpty;
    final thisVisitEmpty = pages.isEmpty && legacyKey == null;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  attached ? Icons.check_circle : Icons.photo_camera_outlined,
                  color: attached ? AppColors.ok : AppColors.inkFaint,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    pages.isEmpty
                        ? PhotoSlot.annexure.label
                        : '${PhotoSlot.annexure.label} — '
                            '${pages.length} of $annexurePagesMax pages',
                    style: const TextStyle(fontSize: 15),
                  ),
                ),
              ],
            ),
            if (!attached) ...[
              const SizedBox(height: 4),
              const Text('Not attached',
                  style: TextStyle(fontSize: 13, color: AppColors.inkFaint)),
            ] else if (thisVisitEmpty) ...[
              const SizedBox(height: 4),
              const Text('None yet for the latest collection',
                  style: TextStyle(fontSize: 13, color: AppColors.inkFaint)),
            ] else if (earlier.isNotEmpty) ...[
              // With history below, say which visit these pages belong to.
              const SizedBox(height: 4),
              const Text('Latest collection',
                  style: TextStyle(fontSize: 13, color: AppColors.inkFaint)),
            ],
            if (pages.isNotEmpty || legacyKey != null || canAdd) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (legacyKey != null && pages.isEmpty)
                    _PagePill(page: 1, onTap: () => onView(legacyKey!)),
                  for (var i = 0; i < pages.length; i++)
                    _PagePill(page: i + 1, onTap: () => onView(pages[i])),
                  if (canAdd)
                    busy
                        ? const Padding(
                            padding: EdgeInsets.all(8),
                            child: SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : TextButton.icon(
                            onPressed: onAdd,
                            icon: const Icon(Icons.add_a_photo_outlined,
                                size: 18),
                            label: const Text('Add a page'),
                          ),
                ],
              ),
            ],
            if (earlier.isNotEmpty) ...[
              const Divider(height: 24),
              const Text('Earlier collections',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.inkSoft)),
              for (final leg in earlier) ...[
                const SizedBox(height: 8),
                Text(
                  'Visit ${leg.round} · ${dayAndTime(leg.occurredAt)}',
                  style:
                      const TextStyle(fontSize: 13, color: AppColors.inkFaint),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (var i = 0; i < leg.annexurePhotoKeys.length; i++)
                      _PagePill(
                          page: i + 1,
                          onTap: () => onView(leg.annexurePhotoKeys[i])),
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

/// A tappable "Page N" chip that opens a document page full-screen.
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
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.accent)),
          ],
        ),
      ),
    );
  }
}

/// One piece of a stage's evidence that never reached the server, and the way
/// to put it back. Shown in the warning colour: a stage without its box photo
/// or signature is a gap in the chain of custody, not a detail.
class _MissingEvidence extends StatelessWidget {
  const _MissingEvidence({
    required this.label,
    required this.busy,
    required this.onAdd,
  });

  final String label;
  final bool busy;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(
          children: [
            const Icon(Icons.error_outline, size: 16, color: AppColors.warn),
            const SizedBox(width: 6),
            Expanded(
              child: Text(label,
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.warn)),
            ),
            busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: AppColors.accent))
                : TextButton(
                    onPressed: onAdd,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('Add now'),
                  ),
          ],
        ),
      );
}
