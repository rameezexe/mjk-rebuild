import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/collect_draft.dart';
import '../core/draft_store.dart';
import '../core/location.dart';
import '../core/photos.dart';
import '../core/sample_saver.dart';
import '../core/temperature_ocr.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/collection_steps.dart';
import '../widgets/page_strip.dart';
import 'photo_edit_screen.dart';
import 'repeat_collect_screen.dart';
import 'sample_form_screen.dart';

/// Pages of the paper consent form. The programme's form runs to four or five
/// sides. Photographing it is optional; up to [formPagesMax] pages are kept.
const formPagesMax = 5;

/// Step one of a collection: where the rider is, what kind of place it is, the
/// box photo and its temperature, who took consent, and the form pages.
///
/// Deliberately holds nothing about the patient or the sample — those come
/// next, on their own screen.
///
/// Serves a **repeat** collection too — the swab taken a fortnight after the
/// stool — because the evidence a trip needs is the same whichever visit it is.
/// What differs is only what comes before and after: [existingSampleId] is set,
/// the consent block and the form pages are gone (the first visit's paperwork
/// covers the whole episode), and the next screen asks for a signature instead
/// of the patient's details all over again.
class CollectScreen extends StatefulWidget {
  const CollectScreen({
    super.key,
    required this.qrCode,
    this.labelCodes = const [],
    this.repeatIds = const [],
    this.existingSampleId,
    this.patientName,
    this.tubeNames = const [],
    this.rescue = false,
  });

  /// The patient-level identity: an NGO serial, or a legacy MJK sticker code.
  final String qrCode;

  /// The NGO tubes scanned for this patient. Empty for a legacy collection.
  final List<String> labelCodes;

  /// Tubes collected again on this trip at an admin's request. No sticker is
  /// scanned for them, so a repeat-only trip has no [labelCodes].
  final List<String> repeatIds;

  /// Set when this is a later trip for a patient already on file.
  final String? existingSampleId;

  /// Shown in the header on a repeat visit, so the rider can see at a glance
  /// that they are adding to the right child's record.
  final String? patientName;

  /// "Swab 1", "Sputum" — what is being collected this trip, for the header.
  final List<String> tubeNames;

  /// Recording a collection that was never saved, rather than a new one.
  ///
  /// The sample exists but has no collect leg: creating it and recording the leg
  /// are two calls, and the rider was interrupted between them. Nothing new is
  /// claimed and no round is opened — the round is already there and is simply
  /// missing its evidence.
  final bool rescue;

  bool get isRepeat => existingSampleId != null;

  @override
  State<CollectScreen> createState() => _CollectScreenState();
}

class _CollectScreenState extends State<CollectScreen>
    with WidgetsBindingObserver {
  final _form = GlobalKey<FormState>();

  /// Continue found a problem; boxes now re-check as they are edited.
  bool _checked = false;
  final _scroll = ScrollController();

  /// A repeat visit's annexure, signer and signature, kept here so going Back
  /// from the next screen to fix the pickup does not lose them (A10).
  final _repeatWork = RepeatVisitWork();
  int _page = 0;
  bool _childOpen = false;

  Fix? _fix;
  String? _fixError;
  bool _locating = true;

  String? _pickupKind;
  final _pickupName = TextEditingController();
  String? _pickupLocationId;
  List<_Suggestion> _suggestions = [];

  final _temperature = TextEditingController();
  UploadFile? _boxPhoto;
  bool _readingTemperature = false;

  String? _consentBy;
  final List<UploadFile> _formPages = [];

  /// When this collection began, kept so a resumed draft can say how old it is.
  late DateTime _startedAt;

  Timer? _debounce;

  /// Set once the rider confirms Discard, so no late checkpoint (a pending
  /// debounce, or the `inactive` that leaving the screen delivers) writes the
  /// draft back after it has been deleted.
  bool _discarded = false;

  /// A rescue records a leg on a sample that already exists, and the draft is
  /// here to protect the *creation* of one. Persisting a rescue would offer the
  /// rider a resume card for a sample that is already in the system.
  bool get _draftable => !widget.rescue;

  /// Set when Review sent the rider back here to change pickup or consent
  /// (C3): Continue reads "Back to review" and reopens the form at Review.
  bool _backToReview = false;

  @override
  void initState() {
    super.initState();
    _startedAt = DateTime.now();
    WidgetsBinding.instance.addObserver(this);
    _restore();
    // The position comes first: everything about the pickup — which hospital,
    // whether we already know it — hangs off where the rider is standing.
    _locate();
    // Typing is checkpointed on a debounce rather than per keystroke: only
    // `meta.json` is rewritten, but doing it on every character would still be
    // pointless churn.
    _pickupName.addListener(_checkpointSoon);
    _temperature.addListener(_checkpointSoon);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scroll.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _pickupName.dispose();
    _temperature.dispose();
    super.dispose();
  }

  /// The trigger that actually catches an OS kill.
  ///
  /// Android delivers `paused` before killing a backgrounded app, so this is the
  /// last chance to write anything. The capture and step checkpoints cover the
  /// rest; this one covers the rider who switches to WhatsApp for thirty seconds
  /// on a handset under memory pressure, which is how a collection was lost
  /// without anybody touching the app.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _checkpoint();
    }
  }

  /// Reopens an unfinished collection for this same patient.
  ///
  /// Only this patient: a draft for somebody else is left alone for the home
  /// screen's resume card to offer, because silently loading it here would put
  /// another child's details on the screen in front of this family.
  Future<void> _restore() async {
    if (!_draftable) return;
    final snap = await DraftStore.instance.load();
    if (!mounted || snap == null) return;
    if (snap.draft.qrCode != widget.qrCode) return;
    final d = snap.draft;
    setState(() {
      _startedAt = snap.startedAt;
      _page = widget.isRepeat
          ? 0
          : snap.step == 2
          ? 1
          : snap.uiPage.clamp(0, 1);
      _pickupKind = d.pickupKind;
      if (d.pickupName != null) _pickupName.text = d.pickupName!;
      _pickupLocationId = d.pickupLocationId;
      _boxPhoto = d.boxPhoto;
      if (d.temperatureC != null) {
        _temperature.text = d.temperatureC!.toStringAsFixed(1);
      }
      _consentBy = d.consentBy;
      _formPages
        ..clear()
        ..addAll(d.formPages);
    });

    // The rider was already past this screen. Put step two back on top so they
    // land where they left off rather than having to re-approve step one --
    // after the frame, because pushing a route from a restore is not something
    // to do mid-build. Only when step one is actually complete: if the draft is
    // missing something this screen requires, the rider stays here and fixes it.
    if (snap.step == 2 && _blocker == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _continue();
      });
    }
  }

  void _checkpointSoon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), _checkpoint);
  }

  /// A tapped choice is checkpointed like typed text, so a kill in the
  /// foreground does not lose it.
  void _choose(VoidCallback change) {
    setState(change);
    _checkpointSoon();
  }

  /// Rewrites `meta.json`. Photos are already on disk from their capture, so
  /// this stays a few kilobytes however many pages the rider has taken.
  Future<void> _checkpoint() async {
    if (!_draftable || !_hasWork || _childOpen || _discarded) return;
    final previous = await DraftStore.instance.load();
    if (!mounted || _childOpen) return;
    final own = previous?.draft.qrCode == widget.qrCode ? previous : null;
    await DraftStore.instance.save(
      CollectionDraftSnapshot(
        startedAt: _startedAt,
        step: 1,
        uiPage: _page,
        draft: _buildDraft(),
        form: own?.form,
        progress: own?.progress ?? const SaverProgress(),
      ),
    );
  }

  Future<void> _locate() async {
    setState(() {
      _locating = true;
      _fixError = null;
    });
    try {
      final fix = await context.read<LocationService>().currentFix();
      if (!mounted) return;
      setState(() {
        _fix = fix;
        _locating = false;
      });
      await _lookupPlace(fix);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _fixError = describeLocationError(e);
        _locating = false;
      });
    }
  }

  /// Asks the server what is at this spot: a place the team has named before,
  /// and facilities nearby to offer as suggestions.
  Future<void> _lookupPlace(Fix fix) async {
    try {
      final api = context.read<ApiClient>();
      final json =
          await api.get(
                '/transport/pickup-nearby',
                query: {'lat': fix.latitude, 'lng': fix.longitude},
              )
              as Map<String, dynamic>;
      if (!mounted) return;

      final match = json['match'] as Map<String, dynamic>?;
      setState(() {
        _suggestions = [
          for (final f in (json['facilities'] as List? ?? []))
            _Suggestion(
              name: f['name'] as String,
              distanceM: (f['distanceM'] as num).round(),
            ),
        ];
        // A remembered place fills itself in — this is the whole point of
        // asking the rider to name it the first time. Still changeable: the
        // van may be parked between two buildings.
        if (match != null && _pickupName.text.trim().isEmpty) {
          _pickupKind = match['kind'] as String;
          _pickupName.text = match['name'] as String;
          _pickupLocationId = match['id'] as String;
        }
      });
    } on ApiException {
      // Suggestions are a convenience; the rider can always type the name.
    }
  }

  Future<void> _captureBox() async {
    final shot = await Photos.capture(
      PhotoSlot.box,
      latitude: _fix?.latitude,
      longitude: _fix?.longitude,
      accuracyM: _fix?.accuracyM,
      place: _pickupName.text.trim().isEmpty ? null : _pickupName.text.trim(),
      edit: (bytes) async => mounted
          ? PhotoEditScreen.open(context, bytes, 'Sample box photo')
          : null,
    );
    if (shot == null || !mounted) return;
    // Straight to disk, before anything else: this is the biggest thing in the
    // draft and the moment it exists in memory is the moment it is at risk.
    final saved = _draftable
        ? await DraftStore.instance.writePhoto('box.jpg', shot.file)
        : shot.file;
    if (!mounted) return;
    setState(() {
      _boxPhoto = saved;
      _readingTemperature = true;
    });
    await _checkpoint();

    // Best effort. Seven-segment displays defeat text recognition often enough
    // that a blank field is the expected outcome, not a failure.
    final reading = await TemperatureOcr.read(shot.path);
    if (!mounted) return;
    setState(() {
      _readingTemperature = false;
      if (reading != null && _temperature.text.trim().isEmpty) {
        _temperature.text = reading.toStringAsFixed(1);
      }
    });
  }

  Future<void> _captureFormPage() async {
    if (_formPages.length >= formPagesMax) return;
    final fromGallery = await askPhotoSource(context);
    if (fromGallery == null || !mounted) return;
    final shot = await Photos.capture(
      PhotoSlot.form,
      fromGallery: fromGallery,
      latitude: _fix?.latitude,
      longitude: _fix?.longitude,
      accuracyM: _fix?.accuracyM,
      place: _pickupName.text.trim().isEmpty ? null : _pickupName.text.trim(),
    );
    if (shot == null || !mounted) return;
    // Named by position in the list, so a resumed draft keeps the pages in the
    // order the rider photographed them — which is the order the form reads in.
    final saved = _draftable
        ? await DraftStore.instance.writePhoto(
            'form-${_formPages.length}.jpg',
            shot.file,
          )
        : shot.file;
    if (!mounted) return;
    setState(() => _formPages.add(saved));
    await _checkpoint();
  }

  /// The first thing still missing, in the order the rider works down the
  /// screen — so the message points at where they are, not at the end.
  String? get _blocker {
    if (_pickupKind == null) return 'Choose where you collected this from.';
    if (_pickupKind == 'HOSPITAL' && _pickupName.text.trim().isEmpty) {
      return 'Name the hospital.';
    }
    if (_boxPhoto == null) return 'Photograph the sample box.';
    final temp = double.tryParse(_temperature.text.trim());
    if (temp == null) return 'Enter the box temperature.';
    if (temp < -30 || temp > 60) return 'Check the box temperature.';
    // Consent and the referral form belong to the episode, not the trip, and
    // were taken on the first visit. A repeat collection asks for neither.
    if (!widget.isRepeat && _consentBy == null) {
      return 'Record who took the consent form.';
    }
    return null;
  }

  /// Whether leaving now would throw away work the rider has already done.
  ///
  /// The scanned tubes count. They arrived with this screen rather than being
  /// entered on it, but the scan screen replaced itself on the way here, so
  /// backing out drops them and there is nothing to return to.
  ///
  /// [_pickupKind] and [_consentBy] start null, so either being set is a real
  /// choice the rider made rather than a default sitting there.
  bool get _hasWork =>
      widget.labelCodes.isNotEmpty ||
      widget.repeatIds.isNotEmpty ||
      _boxPhoto != null ||
      _formPages.isNotEmpty ||
      _pickupKind != null ||
      _consentBy != null ||
      _pickupLocationId != null ||
      _pickupName.text.trim().isNotEmpty ||
      _temperature.text.trim().isNotEmpty;

  /// The draft as it stands, for both the checkpoint and the handoff to step
  /// two, so the two can never disagree about what was captured.
  ///
  /// `pickupKind` is required downstream but null until the rider chooses, so a
  /// mid-collection checkpoint falls back to HOUSE. [_blocker] will not let the
  /// rider past step one without making the choice for real.
  CollectDraft _buildDraft() => CollectDraft(
    qrCode: widget.qrCode,
    sampleId: widget.existingSampleId,
    labelCodes: widget.labelCodes,
    repeatIds: widget.repeatIds,
    pickupKind: _pickupKind ?? 'HOUSE',
    pickupName: _pickupKind == 'HOSPITAL' ? _pickupName.text.trim() : null,
    pickupLocationId: _pickupLocationId,
    fix: _fix,
    boxPhoto: _boxPhoto,
    temperatureC: double.tryParse(_temperature.text.trim()),
    // Consent belongs to the episode and is already on the record; a repeat
    // trip has no column to write a second answer to.
    consentBy: _consentBy ?? 'SHARE_INDIA',
    formPages: List.of(_formPages),
  );

  /// Confirms a back gesture that would discard the collection.
  ///
  /// Android puts back on an edge swipe, this screen scrolls, and the next one
  /// holds a signature pad that captures drags — a stray trigger is routine
  /// rather than exotic, and until there is a draft on disk it costs the rider
  /// everything they have gathered.
  Future<void> _confirmLeave(bool didPop) async {
    if (didPop) return;
    if (_page > 0) {
      setState(() => _page = 0);
      if (_scroll.hasClients) _scroll.jumpTo(0);
      _checkpoint();
      return;
    }
    final leave = await showDiscardDialog(
      context,
      title: 'Discard this collection?',
      // Said in full: this deletes the whole draft, every step of it, and it
      // used to say only "this screen" (A11). Worded as the home screen's
      // discard says it.
      message:
          '${widget.labelCodes.isEmpty ? 'The scan' : 'The scanned samples'}, '
          'photos and everything typed for ${widget.qrCode} will be deleted. '
          'This cannot be undone.',
      discardLabel: 'Discard',
    );
    if (!leave || !mounted) return;
    // The dialog promises the work is gone, so delete the draft rather than
    // leave it for the home screen to offer back. Only this patient's: the
    // store holds one draft, and somebody else's is not ours to throw away.
    _discarded = true;
    _debounce?.cancel();
    final snap = await DraftStore.instance.load();
    if (snap?.draft.qrCode == widget.qrCode) {
      await DraftStore.instance.clear();
    }
    if (mounted) Navigator.of(context).pop();
  }

  /// Keeps the draft and goes home, where Resume reopens it (C3).
  Future<void> _finishLater() async {
    _debounce?.cancel();
    await _checkpoint();
    if (!mounted) return;
    final navigator = Navigator.of(context);
    navigator.popUntil((route) => route.isFirst);
    await showMessage(navigator.context, finishLaterNote);
  }

  Future<void> _continue() async {
    if (_childOpen) return;
    if (!_form.currentState!.validate()) {
      // From now on each box re-checks as it is edited, so a fixed one loses
      // its error at once.
      setState(() => _checked = true);
      return;
    }
    final pickupBlocker = _pickupKind == null
        ? 'Choose where you collected this from.'
        : _pickupKind == 'HOSPITAL' && _pickupName.text.trim().isEmpty
        ? 'Name the hospital.'
        : _boxPhoto == null
        ? 'Photograph the sample box.'
        : null;
    if (pickupBlocker != null) {
      await showMissingDialog(context, pickupBlocker);
      return;
    }
    if (!widget.isRepeat && _page == 0 && !_backToReview) {
      setState(() => _page = 1);
      if (_scroll.hasClients) _scroll.jumpTo(0);
      await _checkpoint();
      return;
    }
    final blocker = _blocker;
    if (blocker != null) {
      await showMissingDialog(context, blocker);
      return;
    }
    final draft = _buildDraft();
    _debounce?.cancel();
    setState(() => _childOpen = true);
    try {
      // Preserve the existing patient form and upload progress on resume and
      // when returning from an edit to pickup. Never replace them with a blank
      // step-two snapshot before SampleFormScreen can restore them.
      if (_draftable) {
        final previous = await DraftStore.instance.load();
        final own = previous?.draft.qrCode == widget.qrCode ? previous : null;
        await DraftStore.instance.save(
          CollectionDraftSnapshot(
            startedAt: _startedAt,
            step: 2,
            uiPage: _backToReview
                ? 3
                : own?.step == 2
                ? own!.uiPage
                : 0,
            draft: draft,
            form: own?.form,
            progress: own?.progress ?? const SaverProgress(),
          ),
        );
      }
      if (!mounted) return;
      _backToReview = false;
      final edit = await Navigator.of(context).push<CollectEdit>(
        MaterialPageRoute(
          builder: (_) => widget.isRepeat
              ? RepeatCollectScreen(
                  draft: draft,
                  sampleId: widget.existingSampleId!,
                  patientName: widget.patientName,
                  tubeNames: widget.tubeNames,
                  rescue: widget.rescue,
                  work: _repeatWork,
                )
              : SampleFormScreen(draft: draft),
        ),
      );
      if (edit != null && mounted) {
        setState(() {
          _backToReview = true;
          _page = edit == CollectEdit.consent ? 1 : 0;
        });
        if (_scroll.hasClients) _scroll.jumpTo(0);
      }
    } catch (_) {
      if (mounted) {
        await showErrorDialog(
          context,
          'Could not keep this draft on the phone. Please try Continue again.',
        );
      }
    } finally {
      if (mounted) setState(() => _childOpen = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_hasWork && _page == 0,
      onPopInvokedWithResult: (didPop, _) => _confirmLeave(didPop),
      child: _scaffold(context),
    );
  }

  /// Split out so [build] can wrap it without re-indenting the whole screen.
  Widget _scaffold(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Collect sample'),
        // A repeat visit keeps its annexure pages in memory only (A10), and a
        // rescue keeps no draft: leaving either would lose the work.
        actions: [
          if (_draftable && !widget.isRepeat)
            FinishLaterButton(onPressed: _childOpen ? null : _finishLater),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              if (_page > 0) ...[
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _confirmLeave(false),
                    child: const Text('Back'),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                flex: 2,
                child: FilledButton(
                  onPressed: _childOpen ? null : _continue,
                  child: Text(_backToReview ? 'Back to review' : 'Continue'),
                ),
              ),
            ],
          ),
        ),
      ),
      body: Form(
        key: _form,
        autovalidateMode: _checked
            ? AutovalidateMode.onUserInteraction
            : AutovalidateMode.disabled,
        child: ListView(
          controller: _scroll,
          padding: const EdgeInsets.all(16),
          children: [
            CollectionSteps(
              current: _page,
              labels: widget.isRepeat ? repeatStepLabels : collectionStepLabels,
              title: _page == 0 ? 'Sample Pick up and cold chain tracking' : 'Consent',
              subtitle: _page == 0
                  ? 'Confirm the pickup and photograph the sample box.'
                  : 'Record who took consent. Add the form pages if available.',
            ),
            Card(
              child: ListTile(
                leading: const Icon(Icons.qr_code_2, color: AppColors.accent),
                title: Text(
                  widget.qrCode,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontFamily: 'monospace',
                  ),
                ),
                subtitle: Text(
                  widget.repeatIds.isNotEmpty && widget.labelCodes.isEmpty
                      ? 'Repeat collection'
                      : widget.labelCodes.isEmpty
                      ? 'Scanned code'
                      : '${widget.labelCodes.length} '
                            '${widget.labelCodes.length == 1 ? "sample" : "samples"} '
                            'scanned',
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ),

            const SizedBox(height: 20),
            if (widget.isRepeat) ...[
              _RepeatBanner(
                patientName: widget.patientName,
                tubeNames: widget.tubeNames,
                rescue: widget.rescue,
              ),
              const SizedBox(height: 18),
            ],
            CollectionPage(
              visible: _page == 0,
              children: [
                const SectionHeader('Your location'),
                _FixCard(
                  fix: _fix,
                  locating: _locating,
                  error: _fixError,
                  onRetry: _locate,
                ),

                const SizedBox(height: 22),
                const SectionHeader('Collected from *'),
                Row(
                  children: [
                    Expanded(
                      child: _KindTile(
                        icon: Icons.home_outlined,
                        label: "Patient's house",
                        selected: _pickupKind == 'HOUSE',
                        onTap: () => _choose(() {
                          _pickupKind = 'HOUSE';
                          // A house is not a remembered place, so drop any match
                          // that filled itself in from a nearby hospital.
                          _pickupLocationId = null;
                          _pickupName.clear();
                        }),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _KindTile(
                        icon: Icons.local_hospital_outlined,
                        label: 'Hospital',
                        selected: _pickupKind == 'HOSPITAL',
                        onTap: () => _choose(() => _pickupKind = 'HOSPITAL'),
                      ),
                    ),
                  ],
                ),

                if (_pickupKind == 'HOSPITAL') ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _pickupName,
                    textCapitalization: TextCapitalization.words,
                    scrollPadding: fieldScrollPadding,
                    decoration: InputDecoration(
                      labelText: 'Hospital name *',
                      helperText: _pickupLocationId != null
                          ? 'Filled in from a previous visit here. Change it if this is somewhere else.'
                          : 'Type it once — the next visit here fills itself in.',
                      helperMaxLines: 3,
                      suffixIcon: _pickupLocationId != null
                          ? const Icon(
                              Icons.history,
                              color: AppColors.ok,
                              size: 20,
                            )
                          : null,
                    ),
                    // Typing over a matched name means this is a different place,
                    // so the link to the remembered one has to go with it.
                    onChanged: (_) {
                      if (_pickupLocationId != null) {
                        setState(() => _pickupLocationId = null);
                      }
                    },
                  ),
                  if (_suggestions.isNotEmpty && _pickupLocationId == null) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final s in _suggestions)
                          ActionChip(
                            label: Text('${s.name}  ·  ${s.distanceM} m'),
                            labelStyle: const TextStyle(fontSize: 13),
                            onPressed: () =>
                                setState(() => _pickupName.text = s.name),
                          ),
                      ],
                    ),
                  ],
                ],

                const SizedBox(height: 22),
                const SectionHeader('Sample box'),
                PhotoTile(
                  label: 'Photo of the sample box *',
                  hint: 'Date, time and position are stamped onto the photo.',
                  done: _boxPhoto != null,
                  photo: _boxPhoto?.bytes,
                  onTap: _captureBox,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _temperature,
                  scrollPadding: fieldScrollPadding,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Box temperature *',
                    suffixText: '°C',
                    helperText: _readingTemperature
                        ? 'Reading the photo…'
                        : 'Read from the photo where possible — check it, and type it if blank.',
                    helperMaxLines: 3,
                  ),
                  validator: (v) {
                    final value = v?.trim() ?? '';
                    // Required (owner, 28 Nov 2026): the cold chain is what
                    // the NGO tracks. [_blocker] says so on Continue.
                    if (value.isEmpty) return 'Enter the box temperature';
                    final parsed = double.tryParse(value);
                    if (parsed == null) return 'Numbers only, e.g. 4.2';
                    return parsed < -30 || parsed > 60
                        ? 'That is outside anything a sample box reads'
                        : null;
                  },
                ),
              ],
            ),
            // Consent and the referral form are filed once for the episode, on
            // the first visit. A repeat trip collects a tube, not paperwork.
            if (!widget.isRepeat)
              CollectionPage(
                visible: _page == 1,
                children: [
                  const SectionHeader('Consent *'),
                  _ConsentTile(
                    label: 'Consent form taken by Share India Team',
                    selected: _consentBy == 'SHARE_INDIA',
                    onTap: () => _choose(() => _consentBy = 'SHARE_INDIA'),
                  ),
                  const SizedBox(height: 8),
                  _ConsentTile(
                    label: 'Consent form taken by MJK NGO',
                    selected: _consentBy == 'MJK_NGO',
                    onTap: () => _choose(() => _consentBy = 'MJK_NGO'),
                  ),

                  const SizedBox(height: 22),
                  SectionHeader(
                    'Consent form — ${_formPages.length} of $formPagesMax',
                    trailing: SectionNote(
                      _formPages.isEmpty
                          ? '(optional)'
                          : '${_formPages.length} added',
                    ),
                  ),
                  PageStrip(
                    pages: _formPages,
                    max: formPagesMax,
                    onAdd: _captureFormPage,
                    onRemove: (i) {
                      setState(() => _formPages.removeAt(i));
                      // The file stays on disk until the draft is cleared --
                      // harmless, and `meta.json` no longer points at it. The
                      // checkpoint is what matters: without it a resume would
                      // bring back a page the rider deliberately removed.
                      _checkpoint();
                    },
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// Names the patient and the tube on a repeat visit.
///
/// The rider arrives here holding one tube for a child whose record was opened
/// weeks ago, possibly by someone else. Saying whose record this is, and which
/// tube is about to be attached to it, is the cheapest guard there is against
/// the one mistake that matters — a result filed under the wrong child.
class _RepeatBanner extends StatelessWidget {
  const _RepeatBanner({
    required this.patientName,
    required this.tubeNames,
    this.rescue = false,
  });

  final String? patientName;
  final List<String> tubeNames;
  final bool rescue;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: AppColors.muted,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: AppColors.accent, width: 1.2),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          rescue ? Icons.history : Icons.replay,
          size: 18,
          color: AppColors.accent,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                rescue
                    ? 'This collection was never recorded'
                    : 'Another collection for a patient already on file',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.inkSoft,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                patientName ?? 'This patient',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (tubeNames.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  'Collecting ${tubeNames.join(', ')}',
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.inkSoft,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    ),
  );
}

/// A nearby facility offered as a name, with how far away it is.
class _Suggestion {
  const _Suggestion({required this.name, required this.distanceM});
  final String name;
  final int distanceM;
}

/// The rider's position, or why we do not have it yet.
class _FixCard extends StatelessWidget {
  const _FixCard({
    required this.fix,
    required this.locating,
    required this.error,
    required this.onRetry,
  });

  final Fix? fix;
  final bool locating;
  final String? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    if (locating) {
      return const Card(
        child: ListTile(
          leading: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: AppColors.accent,
            ),
          ),
          title: Text('Finding you…'),
          subtitle: Text(
            'Waiting for an accurate fix',
            style: TextStyle(fontSize: 13),
          ),
        ),
      );
    }

    if (fix == null) {
      return Card(
        child: ListTile(
          leading: const Icon(
            Icons.location_off_outlined,
            color: AppColors.danger,
          ),
          title: const Text('No location'),
          subtitle: Text(
            error ?? 'Turn on location and try again.',
            style: const TextStyle(fontSize: 13),
          ),
          trailing: TextButton(onPressed: onRetry, child: const Text('Retry')),
        ),
      );
    }

    // Accuracy is shown plainly: a 200 m fix is not proof of standing anywhere
    // in particular, and the rider should see that before naming a hospital.
    final rough = fix!.accuracyM > 100;
    return Card(
      child: ListTile(
        leading: Icon(
          Icons.my_location,
          color: rough ? AppColors.warn : AppColors.ok,
        ),
        // Plain words first, coordinates last and small (C8).
        title: Text(
          'Location found · accurate to ${fix!.accuracyM.round()} m',
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          rough
              ? 'Rough — move outside for a better fix'
              : '${fix!.latitude.toStringAsFixed(5)}, ${fix!.longitude.toStringAsFixed(5)}',
          style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
        ),
        trailing: IconButton(
          tooltip: 'Check again',
          onPressed: onRetry,
          icon: const Icon(Icons.refresh, size: 20),
        ),
      ),
    );
  }
}

class _KindTile extends StatelessWidget {
  const _KindTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
        decoration: BoxDecoration(
          color: selected ? AppColors.accentSoft : AppColors.surface,
          border: Border.all(
            color: selected ? AppColors.accent : AppColors.line,
            width: selected ? 1.6 : 1,
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          children: [
            Icon(
              icon,
              size: 26,
              color: selected ? AppColors.accent : AppColors.inkSoft,
            ),
            const SizedBox(height: 8),
            Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: selected ? AppColors.accent : AppColors.ink,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConsentTile extends StatelessWidget {
  const _ConsentTile({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: selected ? AppColors.accentSoft : AppColors.surface,
          border: Border.all(
            color: selected ? AppColors.accent : AppColors.line,
            width: selected ? 1.6 : 1,
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(
              selected ? Icons.radio_button_checked : Icons.radio_button_off,
              size: 20,
              color: selected ? AppColors.accent : AppColors.inkFaint,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: AppColors.ink,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
