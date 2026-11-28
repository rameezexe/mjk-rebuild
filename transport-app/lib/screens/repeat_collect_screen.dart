import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:signature/signature.dart';

import '../core/api_client.dart';
import '../core/collect_draft.dart';
import '../core/draft_store.dart';
import '../core/location.dart';
import '../core/models.dart';
import '../core/photos.dart';
import '../core/sample_saver.dart';
import '../theme.dart';
import '../widgets/app_dropdown.dart';
import '../widgets/common.dart';
import '../widgets/collection_steps.dart';
import '../widgets/page_strip.dart';
import '../widgets/signature_board.dart';
import 'photo_edit_screen.dart';
import 'sample_detail_screen.dart';

/// What a repeat visit's last steps have gathered, kept by the pickup screen
/// underneath so Back does not throw it away.
///
/// [RepeatCollectScreen] is closed by Back and built afresh by Continue, and it
/// used to hold the annexure, signer and signature itself -- so a rider going
/// back to fix the pickup lost all three (A10). The first visit's form keeps
/// its work in the draft on disk; this is held in memory only, so it survives
/// Back but not the app being killed.
class RepeatVisitWork {
  final List<UploadFile> annexure = [];
  String? ackRelation;
  List<Point> signaturePoints = const [];
}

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
    this.work,
  });

  /// Kept by the screen underneath across Back; see [RepeatVisitWork].
  final RepeatVisitWork? work;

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
  late final RepeatVisitWork _work = widget.work ?? RepeatVisitWork();

  /// This visit's annexure, one to [annexurePagesMax] pages. Held in memory
  /// only, like the signature: a repeat collection has no saved draft.
  List<UploadFile> get _annexure => _work.annexure;

  /// The relation of whoever signed. The name comes with it from the contacts
  /// already on the record, so there is nothing to mistype.
  String? get _ackRelation => _work.ackRelation;
  set _ackRelation(String? v) => _work.ackRelation = v;

  final _signature = SignatureController(
    penStrokeWidth: 2.8,
    penColor: Colors.white,
    exportBackgroundColor: Colors.black,
    exportPenColor: Colors.white,
  );

  Map<String, String> _signerOptions = const {};
  bool _loadingSigners = true;

  bool _saving = false;

  /// Shows "Getting location…" on the Save button while [SampleSaver] takes
  /// the collection leg's reading. 15 s at most: it falls back to the reading
  /// from step one rather than keep the rider waiting.
  bool _locating = false;

  Future<Fix> _freshFix() async {
    final gps = context.read<LocationService>();
    setState(() => _locating = true);
    try {
      return await gps.currentFix(timeout: const Duration(seconds: 15));
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  /// The save went through; the button says so while the confirmation is up.
  bool _saved = false;
  int _page = 0;
  final _scroll = ScrollController();
  late final SampleSaver _saver;

  @override
  void initState() {
    super.initState();
    _saver = SampleSaver(
      api: context.read<ApiClient>(),
      draft: widget.draft,
      locate: _freshFix,
    );
    _signature.points = List.of(_work.signaturePoints);
    _loadSigners();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _work.signaturePoints = List.of(_signature.points);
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
    final fromGallery = await askPhotoSource(context);
    if (fromGallery == null || !mounted) return;
    final shot = await Photos.capture(
      PhotoSlot.annexure,
      fromGallery: fromGallery,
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
    if (_ackRelation == null) return 'Choose who signed for the collection.';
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
      setState(() => _saved = true);
      await showThankYouDialog(
        context,
        'Collection saved',
        widget.rescue
            ? 'This sample is no longer stuck.'
            : "Added to this patient's record.",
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

  /// Refused outright mid-save; otherwise Back steps back, losing nothing.
  ///
  /// Leaving while saving is what strands work here: opening the round claims
  /// the tubes, and the saver's place between that and the leg lives only in
  /// memory. Walking out in between leaves tubes claimed against a round with
  /// no journey — the same shape as the orphan BUG-3 exists to rescue.
  ///
  /// Leaving otherwise needs no question: the annexure, signer and signature
  /// stay with the pickup screen underneath ([RepeatVisitWork]) and come back
  /// on Continue. This used to warn that they would be lost (A10).
  Future<void> _confirmLeave(bool didPop) async {
    if (didPop) return;
    if (_saving) {
      await showMessage(context, 'Saving — please wait.');
      return;
    }
    if (_page > 0) {
      setState(() => _page = 0);
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
  }

  /// The bottom Back button: a step back here, or to pickup from the first
  /// page -- the same as the first visit's form (C4).
  Future<void> _back() async {
    if (_page > 0) return _confirmLeave(false);
    await Navigator.of(context).maybePop();
  }

  Future<void> _next() async {
    if (_annexure.isEmpty) {
      await showMissingDialog(context, 'Photograph the annexure.');
      return;
    }
    setState(() => _page = 1);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  /// What the rider is signing off, so Review has something to review (C4).
  Widget _summary() {
    final d = widget.draft;
    final n = _annexure.length;
    final rows = <String, String>{
      'Samples': widget.tubeNames.isEmpty ? '—' : widget.tubeNames.join(', '),
      'Pickup': d.pickupKind == 'HOUSE'
          ? 'Patient’s house'
          : d.pickupName ?? 'Hospital',
      'Box temperature': d.temperatureC == null
          ? 'Not provided'
          : '${d.temperatureC} °C',
      'Annexure': '$n ${n == 1 ? 'page' : 'pages'}',
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionHeader('Collection summary'),
          for (final e in rows.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    e.key,
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.inkSoft,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    e.value,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _page == 0 && !_saving,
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
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _saving ? null : _back,
                  child: const Text('Back'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: FilledButton(
                  onPressed: _saving
                      ? null
                      : _page == 1
                      ? _save
                      : _next,
                  child: _saved
                      ? const DoneButtonLabel('Saved')
                      : _saving
                      ? Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            ),
                            if (_locating) ...[
                              const SizedBox(width: 10),
                              const Text('Getting location…'),
                            ],
                          ],
                        )
                      : Text(_page == 1 ? 'Save sample' : 'Continue'),
                ),
              ),
            ],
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
            title: _page == 0 ? 'Annexure pages' : 'Check and sign',
            subtitle: _page == 0
                ? 'Add this visit’s annexure pages, starting with the QR sticker.'
                : 'Check this visit, then take the signature of whoever handed over the samples.',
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
                trailing: SectionNote(
                  _annexure.isEmpty
                      ? 'at least 1'
                      : '${_annexure.length} added',
                ),
              ),
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  'Signed for this visit.',
                  style: TextStyle(fontSize: 13, color: AppColors.inkSoft),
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
              _summary(),
              const SectionHeader('Acknowledgement'),
              // One field, not three: the signer is one of the contacts already on
              // this patient's record, so picking them carries name and relation
              // across together.
              AppDropdown<String>(
                initialValue: signer,
                decoration: InputDecoration(
                  labelText: 'Signed by *',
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
              SignatureBoard(
                controller: _signature,
                onCleared: () => setState(() {}),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
