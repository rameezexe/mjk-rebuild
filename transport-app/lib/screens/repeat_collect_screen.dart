import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:signature/signature.dart';

import '../core/api_client.dart';
import '../core/collect_draft.dart';
import '../core/draft_store.dart';
import '../core/models.dart';
import '../core/photos.dart';
import '../core/sample_saver.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/collection_steps.dart';
import '../widgets/page_strip.dart';
import 'photo_edit_screen.dart';
import 'sample_detail_screen.dart';

/// Step two of a **repeat** collection: this visit's annexure, who handed the
/// tube over, and their signature.
///
/// Stands in for the 850-line patient form, which has nothing left to ask. The
/// child's details and the referral form were recorded on the first visit and
/// cover the whole episode. The annexure and the acknowledgement belong to
/// *this* visit and cannot be inherited from the last one.
class RepeatCollectScreen extends StatefulWidget {
  const RepeatCollectScreen({
    super.key,
    required this.draft,
    required this.sampleId,
    this.patientName,
    this.tubeNames = const [],
    this.rescue = false,
  });

  final CollectDraft draft;
  final String sampleId;
  final String? patientName;
  final List<String> tubeNames;

  /// Recording a collection that was never saved rather than a new one. Changes
  /// only the wording — the evidence captured is identical, deliberately, so a
  /// rescued leg is indistinguishable from one recorded on the day.
  final bool rescue;

  @override
  State<RepeatCollectScreen> createState() => _RepeatCollectScreenState();
}

class _RepeatCollectScreenState extends State<RepeatCollectScreen> {
  /// This visit's annexure, one to [annexurePagesMax] pages. Held in memory
  /// only, like the signature: a repeat collection has no saved draft.
  final List<UploadFile> _annexure = [];

  /// The relation of whoever signed. The name comes with it from the contacts
  /// already on the record, so there is nothing to mistype.
  String? _ackRelation;

  final _signature = SignatureController(
    penStrokeWidth: 2.8,
    penColor: Colors.white,
    exportBackgroundColor: Colors.black,
    exportPenColor: Colors.white,
  );

  Timer? _clock;
  DateTime _now = DateTime.now();

  Map<String, String> _signerOptions = const {};
  bool _loadingSigners = true;

  bool _saving = false;
  int _page = 0;
  final _scroll = ScrollController();
  late final SampleSaver _saver;

  @override
  void initState() {
    super.initState();
    _saver = SampleSaver(api: context.read<ApiClient>(), draft: widget.draft);
    _loadSigners();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    _scroll.dispose();
    _signature.dispose();
    super.dispose();
  }

  /// The family contacts recorded on the first visit, fetched rather than
  /// re-typed.
  ///
  /// A failure here is not fatal: the rider can still save, because the tube
  /// matters more than the dropdown. Falling back to "Guardian" keeps the leg
  /// recordable where refusing would strand the rider in front of the family.
  Future<void> _loadSigners() async {
    try {
      final json =
          await context.read<ApiClient>().get(
                '/transport/samples/${widget.sampleId}',
              )
              as Map<String, dynamic>;
      if (!mounted) return;
      final s = Sample.fromJson(json);
      setState(() {
        _signerOptions = s.signerOptions;
        _loadingSigners = false;
      });
    } on ApiException {
      if (!mounted) return;
      setState(() {
        _signerOptions = const {'Guardian': 'Guardian'};
        _loadingSigners = false;
      });
    }
  }

  Future<void> _captureAnnexure() async {
    if (_annexure.length >= annexurePagesMax) return;
    final d = widget.draft;
    final shot = await Photos.capture(
      PhotoSlot.annexure,
      latitude: d.fix?.latitude,
      longitude: d.fix?.longitude,
      accuracyM: d.fix?.accuracyM,
      place: d.pickupName,
      edit: (bytes) async => mounted
          ? PhotoEditScreen.open(context, bytes, 'Annexure photo')
          : null,
    );
    if (shot == null || !mounted) return;
    setState(() => _annexure.add(shot.file));
  }

  /// Uploads are tracked by position, so once one page has reached the server
  /// removing another would make a retry skip a page that was never sent.
  bool get _annexureSent =>
      _saver.progress.uploaded.any((t) => t.startsWith('annexure-'));

  String? get _blocker {
    if (_annexure.isEmpty) return 'Photograph the annexure.';
    if (_ackRelation == null) return 'Choose who handed the tube over.';
    if (_signature.isEmpty) return 'Take their signature.';
    return null;
  }

  Future<void> _save() async {
    final blocker = _blocker;
    if (blocker != null) {
      await showMissingDialog(context, blocker);
      return;
    }

    setState(() => _saving = true);
    try {
      final sampleId = await _saver.saveRound(
        annexure: List.of(_annexure),
        ackName: _signerOptions[_ackRelation] ?? _ackRelation!,
        ackRelation: _ackRelation!,
        signatureBytes: await _signature.toPngBytes(),
      );

      // The visit is on the server; its draft is done. The first collection's
      // screen always did this and this one never did, so every second visit
      // left an "Unfinished collection" card behind -- and resuming it reopened
      // the visit as a new patient. A rescue keeps no draft to clear.
      if (!widget.rescue) await _clearOwnDraft();

      if (!mounted) return;
      // The same confirmation a first collection gets, for the same reason: the
      // rider is standing in front of a family and "it saved" is the one thing
      // they need to be certain of before the screen changes.
      await showThankYouDialog(
        context,
        widget.rescue
            ? 'The collection has been recorded. This sample is no longer stuck.'
            : 'The collection has been added to this patient and the run has started.',
      );

      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => SampleDetailScreen(sampleId: sampleId),
        ),
      );
    } on ApiException catch (e) {
      if (mounted) await showErrorDialog(context, e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Clears the draft on disk, but only if it is this visit's. Another
  /// patient's unfinished collection is not ours to throw away.
  Future<void> _clearOwnDraft() async {
    final snap = await DraftStore.instance.load();
    if (snap != null && snap.draft.qrCode == widget.draft.qrCode) {
      await DraftStore.instance.clear();
    }
  }

  /// Refused outright mid-save, confirmed otherwise.
  ///
  /// Leaving while saving is what strands work here: opening the round claims
  /// the tubes, and the saver's place between that and the leg lives only in
  /// memory. Walking out in between leaves tubes claimed against a round with
  /// no journey — the same shape as the orphan BUG-3 exists to rescue.
  Future<void> _confirmLeave(bool didPop) async {
    if (didPop) return;
    if (_saving) {
      await showMessage(context, 'Saving — please wait.');
      return;
    }
    if (_page > 0) {
      setState(() => _page = 0);
      if (_scroll.hasClients) _scroll.jumpTo(0);
      return;
    }
    final leave = await showDiscardDialog(
      context,
      title: 'Go back to step one?',
      message:
          'The annexure and signature taken here will be lost. The '
          'scan, box photo and location are kept.',
      discardLabel: 'Go back',
    );
    if (leave && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop:
        _page == 0 &&
        !_saving &&
        _annexure.isEmpty &&
        _ackRelation == null &&
        _signature.isEmpty,
    onPopInvokedWithResult: (didPop, _) => _confirmLeave(didPop),
    child: _scaffold(),
  );

  Widget _scaffold() {
    // Never hand the dropdown a value it has no item for — that trips an
    // assertion if the contacts arrive after a choice was somehow made.
    final signer = _signerOptions.containsKey(_ackRelation)
        ? _ackRelation
        : null;

    return Scaffold(
      appBar: AppBar(title: const Text('Collect sample')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton(
            onPressed: _saving
                ? null
                : _page == 1
                ? _save
                : () async {
                    if (_annexure.isEmpty) {
                      await showMissingDialog(
                        context,
                        'Photograph the annexure.',
                      );
                      return;
                    }
                    setState(() => _page = 1);
                    if (_scroll.hasClients) _scroll.jumpTo(0);
                  },
            child: _saving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Text(_page == 1 ? 'Save this collection' : 'Continue'),
          ),
        ),
      ),
      body: ListView(
        controller: _scroll,
        padding: const EdgeInsets.all(16),
        children: [
          CollectionSteps(
            current: _page + 1,
            labels: repeatStepLabels,
            title: _page == 0
                ? 'The paperwork for this visit'
                : 'Confirm this collection',
            subtitle: _page == 0
                ? 'Add this visit’s annexure pages, starting with the QR sticker.'
                : 'Choose who handed over the tubes and take their signature.',
          ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.patientName ?? 'This patient',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    widget.draft.qrCode,
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.inkSoft,
                    ),
                  ),
                  if (widget.tubeNames.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final t in widget.tubeNames)
                          StatusPill(t, tone: ChipTone.accent),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),

          const SizedBox(height: 22),
          CollectionPage(
            visible: _page == 0,
            children: [
              SectionHeader(
                'Annexure — ${_annexure.length} of $annexurePagesMax',
                trailing: Text(
                  _annexure.isEmpty
                      ? 'at least 1'
                      : '${_annexure.length} added',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppColors.inkFaint,
                  ),
                ),
              ),
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  'Signed for this visit. Start with the page carrying the QR '
                  'sticker.',
                  style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
                ),
              ),
              PageStrip(
                pages: _annexure,
                max: annexurePagesMax,
                onAdd: _captureAnnexure,
                onRemove: _annexureSent
                    ? null
                    : (i) => setState(() => _annexure.removeAt(i)),
              ),

              const SizedBox(height: 22),
            ],
          ),
          CollectionPage(
            visible: _page == 1,
            children: [
              const SectionHeader('Acknowledgement'),
              // One field, not three: the signer is one of the contacts already on
              // this patient's record, so picking them carries name and relation
              // across together.
              DropdownButtonFormField<String>(
                initialValue: signer,
                decoration: InputDecoration(
                  labelText: 'Who handed the tube over? *',
                  helperText: _loadingSigners
                      ? 'Loading this patient’s contacts…'
                      : _signerOptions.isEmpty
                      ? 'No contacts on record for this patient.'
                      : null,
                  helperMaxLines: 2,
                ),
                items: [
                  for (final e in _signerOptions.entries)
                    DropdownMenuItem(
                      value: e.key,
                      child: Text('${e.key} — ${e.value}'),
                    ),
                ],
                onChanged: (v) => setState(() => _ackRelation = v),
              ),

              const SizedBox(height: 16),
              _SignaturePad(
                controller: _signature,
                now: _now,
                onCleared: () => setState(() {}),
              ),
              TextButton(
                onPressed: _saving ? null : () => _confirmLeave(false),
                child: const Text('Back to annexure'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A black pad signed in white, stamped with the moment of signing.
///
/// A copy of the first-visit form's pad rather than a shared widget: that one is
/// private to its screen, and lifting it out is BUG-3's extraction, not this
/// feature's. Kept identical so the two look the same in the rider's hand.
class _SignaturePad extends StatelessWidget {
  const _SignaturePad({
    required this.controller,
    required this.now,
    required this.onCleared,
  });

  final SignatureController controller;
  final DateTime now;
  final VoidCallback onCleared;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'Signature *',
        style: TextStyle(fontSize: 13, color: AppColors.inkSoft),
      ),
      const SizedBox(height: 8),
      ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Stack(
          children: [
            Signature(
              controller: controller,
              height: 190,
              backgroundColor: Colors.black,
            ),
            Positioned(
              left: 12,
              bottom: 10,
              child: IgnorePointer(
                child: Text(
                  DateFormat('d MMM yyyy, h:mm:ss a').format(now),
                  style: const TextStyle(
                    fontSize: 12,
                    color: Colors.white70,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 6),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton(
          onPressed: () {
            controller.clear();
            onCleared();
          },
          child: const Text('Clear'),
        ),
      ),
    ],
  );
}
