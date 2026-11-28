import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:provider/provider.dart';
import 'package:signature/signature.dart';

import '../core/api_client.dart';
import '../core/collect_draft.dart';
import '../core/draft_store.dart';
import '../core/location.dart';
import '../core/models.dart';
import '../core/name_rules.dart';
import '../core/photos.dart';
import '../core/qr_label.dart';
import '../core/sample_saver.dart';
import '../theme.dart';
import '../widgets/app_dropdown.dart';
import '../widgets/common.dart';
import '../widgets/collection_steps.dart';
import '../widgets/page_strip.dart';
import '../widgets/signature_board.dart';
import 'photo_edit_screen.dart';
import 'sample_detail_screen.dart';

/// The specimens this programme collects. Swabs are numbered because a child
/// gives several in one visit and the lab needs to tell them apart.
const _specimenOptions = <String, String>{
  'STOOL': 'Stool',
  'SWAB_1': 'Swab 1',
  'SWAB_2': 'Swab 2',
  'SWAB_3': 'Swab 3',
  'SWAB_4': 'Swab 4',
  'SPUTUM': 'Sputum',
  'OTHER': 'Other',
};

/// Step two: the child, the family, what was collected, and who signed for it.
///
/// Arrives holding everything step one gathered, and is the screen that finally
/// writes the sample, records the collection stage and uploads every photo.
class SampleFormScreen extends StatefulWidget {
  const SampleFormScreen({super.key, required this.draft});
  final CollectDraft draft;

  @override
  State<SampleFormScreen> createState() => _SampleFormScreenState();
}

class _SampleFormScreenState extends State<SampleFormScreen>
    with WidgetsBindingObserver {
  final _pageForms = List.generate(4, (_) => GlobalKey<FormState>());

  /// Steps where Continue has found a problem; their boxes re-check as they
  /// are edited from then on.
  final _checkedPages = <int>{};
  final _scroll = ScrollController();
  int _page = 0;

  /// Set while the rider is changing one step from Review (C3): Continue
  /// becomes "Back to review" and returns there once that step's checks pass.
  /// The steps in between were already passed on the way to Review, and
  /// [_save] checks every step again before anything is sent.
  bool _fromReview = false;

  /// The signer was chosen by the app because only one contact was named
  /// (C6). Such a choice is dropped if a second contact appears later, so the
  /// app never quietly picks between two people.
  bool _autoSigner = false;

  /// The city this phone last registered a child in (C6). A rider works in
  /// one city, and choosing it on every collection was a wasted step. Only an
  /// id, nothing about the patient.
  static const _lastCityKey = 'mjk.lastCityId';
  static const _prefs = FlutterSecureStorage();

  /// True for an NGO collection, where the scanned tubes already say what was
  /// collected. Asking again would be a second, contradictable answer: a rider
  /// could tick Stool having scanned swab tubes, and the saved record would
  /// follow the labels while the rider believed their own entry.
  bool get _fromLabels => widget.draft.labelCodes.isNotEmpty;

  /// What the scanned tubes amount to, deduplicated and in scan order. Shown
  /// read-only; the server derives the same list from the labels.
  List<String> get _labelSpecimens => widget.draft.labelCodes
      .map(parseEtbic)
      .whereType<EtbicLabel>()
      .map((l) => l.specimenKind)
      .toSet()
      .toList();

  // The annexure carries the sticker, so it is the page that ties this bundle
  // of paper to this QR — captured first, before anything is typed. One to
  // [annexurePagesMax] pages.
  final List<UploadFile> _annexure = [];

  final _name = TextEditingController();
  String? _sex;
  final _ageYears = TextEditingController();
  final _ageMonths = TextEditingController();
  final _nikshayId = TextEditingController();
  final _projectId = TextEditingController();

  /// The Project ID is the serial without the year: `0002-ETBIC-MUM` for
  /// `0002-ETBIC-MUM/2026`. Filled in for the rider (A4) because 8 of the
  /// first 39 were typed wrong -- zeros dropped, "/TS1" left on. Still
  /// editable (owner, 28 Nov 2026). Empty for a legacy MJK sticker.
  String get _suggestedProjectId => isEtbicSerial(widget.draft.qrCode)
      ? widget.draft.qrCode.split('/').first
      : '';

  List<ProgrammeCity> _cities = [];
  ProgrammeCity? _city;
  ProgrammeTbDistrict? _district;
  String? _treatmentUnit;

  final _fatherName = TextEditingController();
  final _fatherMobile = TextEditingController();
  final _motherName = TextEditingController();
  final _motherMobile = TextEditingController();
  final _guardianName = TextEditingController();
  final _guardianMobile = TextEditingController();

  final Set<String> _specimens = {};
  final _specimenOther = TextEditingController();

  String _patientType = 'PUBLIC';
  int? _irlLabId;

  /// Which of the three contacts above signed. The name is never typed here —
  /// the signer is always one of the people already recorded as father, mother
  /// or guardian, so it is read back out of that block at save time and cannot
  /// drift out of step with it.
  String? _ackRelation;
  final _signature = SignatureController(
    penStrokeWidth: 2.8,
    // The NGO asked for a black pad signed in white. It also survives printing
    // better than dark-on-white, which greys out on a thermal printer.
    penColor: Colors.white,
    exportBackgroundColor: Colors.black,
    exportPenColor: Colors.white,
  );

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

  /// Set the moment a save has gone through and its draft is cleared. From
  /// then on nothing may write the draft back: pulling down the notification
  /// shade while "Sample saved" was showing paused the app, the pause
  /// checkpoint rewrote the draft, and home offered to resume a collection
  /// that was already in the system.
  bool _done = false;

  late SampleSaver _saver;

  /// When the collection began, carried through from step one so the resume card
  /// shows the age of the whole collection and not of this screen.
  late DateTime _startedAt;

  /// How far a save got, so an interrupted one is completed rather than started
  /// again. Rehydrated from the draft and kept current by the saver.
  SaverProgress _progress = const SaverProgress();

  Timer? _debounce;

  /// A rescue or a repeat records against a sample that already exists; the
  /// draft protects the creation of one. See `CollectScreen._draftable`.
  bool get _draftable => widget.draft.sampleId == null;

  /// Every text field, so one listener covers them all.
  List<TextEditingController> get _fields => [
    _name,
    _ageYears,
    _ageMonths,
    _nikshayId,
    _projectId,
    _fatherName,
    _fatherMobile,
    _motherName,
    _motherMobile,
    _guardianName,
    _guardianMobile,
    _specimenOther,
  ];

  @override
  void initState() {
    super.initState();
    _startedAt = DateTime.now();
    WidgetsBinding.instance.addObserver(this);
    _saver = SampleSaver(
      api: context.read<ApiClient>(),
      draft: widget.draft,
      onProgress: _onSaverProgress,
      locate: _freshFix,
    );
    _projectId.text = _suggestedProjectId;
    _restore();
    _loadGeography();
    for (final c in _fields) {
      c.addListener(_checkpointSoon);
    }
    // The signature is the most tedious thing to redo, and the controller is a
    // ValueNotifier over its points, so watching it costs nothing.
    _signature.addListener(_checkpointSoon);
  }

  /// Android delivers `paused` before killing a backgrounded app, so this is the
  /// last chance to write. See `CollectScreen.didChangeAppLifecycleState`.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _checkpoint();
    }
  }

  /// Fires after each irreversible server step, so the draft never lags the
  /// server by more than one. Written straight through rather than debounced:
  /// the whole point is that a kill right after a step resumes past it.
  void _onSaverProgress(SaverProgress p) {
    _progress = p;
    if (_draftable) _checkpoint();
  }

  /// Reopens an unfinished form for this same patient.
  ///
  /// The city and district are seeded into [_cities] from the draft itself
  /// *before* the network is asked. `_loadGeography` swallows its failure, so
  /// offline `_cities` stays empty — and handing `DropdownButtonFormField` a
  /// value it has no item for is an assertion failure. Restoring the subtree is
  /// what makes a resume with no signal open the form rather than crash it.
  Future<void> _restore() async {
    if (!_draftable) return;
    final snap = await DraftStore.instance.load();
    if (!mounted || snap == null) return;
    if (snap.draft.qrCode != widget.draft.qrCode) return;
    final f = snap.form;
    setState(() {
      _startedAt = snap.startedAt;
      _page = snap.uiPage.clamp(0, 3);
      _progress = snap.progress;
      _saver = SampleSaver.resume(
        api: context.read<ApiClient>(),
        draft: widget.draft,
        from: snap.progress,
        onProgress: _onSaverProgress,
        locate: _freshFix,
      );
      if (f == null) return;
      _annexure
        ..clear()
        ..addAll(f.annexure);
      _name.text = f.name ?? '';
      _sex = f.sex;
      _ageYears.text = f.ageYears ?? '';
      _ageMonths.text = f.ageMonths ?? '';
      _nikshayId.text = f.nikshayId ?? '';
      _projectId.text =
          (f.projectId?.isNotEmpty ?? false) ? f.projectId! : _suggestedProjectId;
      if (f.city != null) {
        // Both this and `_loadGeography` write the city list, and either can
        // land first. So: prefer the fetched list when it is already here, and
        // otherwise seed from the draft so the dropdown has an item for this
        // value with no network at all. Seeding unconditionally would throw
        // away a list that had just arrived and leave the rider one city.
        final fetched = _cities.where((c) => c.id == f.city!.id).firstOrNull;
        final city = fetched ?? f.city!;
        if (fetched == null) _cities = [city];
        _city = city;
        _district = f.tbDistrict == null
            ? null
            : city.districts.where((d) => d.id == f.tbDistrict!.id).firstOrNull;
      }
      _treatmentUnit = f.treatmentUnit;
      _fatherName.text = f.fatherName ?? '';
      _fatherMobile.text = f.fatherMobile ?? '';
      _motherName.text = f.motherName ?? '';
      _motherMobile.text = f.motherMobile ?? '';
      _guardianName.text = f.guardianName ?? '';
      _guardianMobile.text = f.guardianMobile ?? '';
      _specimens
        ..clear()
        ..addAll(f.specimens);
      _specimenOther.text = f.specimenOther ?? '';
      _patientType = f.patientType ?? 'PUBLIC';
      _irlLabId = f.irlLabId;
      _ackRelation = f.ackRelation;
      if (f.signaturePoints.isNotEmpty) {
        // Strokes, not a bitmap: the pad comes back live and the rider can
        // still correct it.
        _signature.points = f.signaturePoints;
      }
    });
  }

  void _checkpointSoon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), _checkpoint);
  }

  /// A tapped choice (dropdown, chip) changes state and is checkpointed like
  /// typed text. Without this a choice reached the draft only on a step
  /// change or app pause, so a kill in the foreground lost it.
  void _choose(VoidCallback change) {
    setState(change);
    _checkpointSoon();
  }

  Future<void> _checkpoint() async {
    if (!_draftable || _done) return;
    await DraftStore.instance.save(
      CollectionDraftSnapshot(
        startedAt: _startedAt,
        step: 2,
        uiPage: _page,
        draft: widget.draft,
        progress: _progress,
        form: FormDraft(
          annexure: List.of(_annexure),
          name: _name.text,
          sex: _sex,
          ageYears: _ageYears.text,
          ageMonths: _ageMonths.text,
          nikshayId: _nikshayId.text,
          projectId: _projectId.text,
          city: _city,
          tbDistrict: _district,
          treatmentUnit: _treatmentUnit,
          fatherName: _fatherName.text,
          fatherMobile: _fatherMobile.text,
          motherName: _motherName.text,
          motherMobile: _motherMobile.text,
          guardianName: _guardianName.text,
          guardianMobile: _guardianMobile.text,
          specimens: Set.of(_specimens),
          specimenOther: _specimenOther.text,
          patientType: _patientType,
          irlLabId: _irlLabId,
          ackRelation: _ackRelation,
          signaturePoints: List.of(_signature.points),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _scroll.dispose();
    _debounce?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    for (final c in [
      _name,
      _ageYears,
      _ageMonths,
      _nikshayId,
      _projectId,
      _fatherName,
      _fatherMobile,
      _motherName,
      _motherMobile,
      _guardianName,
      _guardianMobile,
      _specimenOther,
    ]) {
      c.dispose();
    }
    _signature.dispose();
    super.dispose();
  }

  Future<void> _loadGeography() async {
    try {
      final api = context.read<ApiClient>();
      final list = await api.get('/transport/programme-geography') as List;
      if (!mounted) return;
      final cities = list
          .map((c) => ProgrammeCity.fromJson(c as Map<String, dynamic>))
          .toList();
      final lastCity = _city == null
          ? await _prefs.read(key: _lastCityKey).catchError((_) => null)
          : null;
      if (!mounted) return;
      setState(() {
        _cities = cities;
        // Nothing restored: preselect the only city, or this phone's last one.
        _city ??= cities.length == 1
            ? cities.single
            : cities.where((c) => '${c.id}' == lastCity).firstOrNull;
        // A restored selection is a *different object* with the same id -- it
        // came out of the draft, not out of this list -- and the dropdown
        // compares by identity. Re-matching here is what keeps the restored
        // city selected once the real list arrives instead of silently
        // clearing it.
        final city = _city;
        if (city != null) {
          final match = cities.where((c) => c.id == city.id).firstOrNull;
          if (match != null) {
            _city = match;
            final district = _district;
            _district = district == null
                ? null
                : match.districts.where((d) => d.id == district.id).firstOrNull;
            if (_treatmentUnit != null &&
                !(_district?.units.contains(_treatmentUnit) ?? false)) {
              _treatmentUnit = null;
            }
          }
        }
      });
    } on ApiException {
      // The rider can still record everything else; a missing city list is not
      // worth blocking a collection over.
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
    // To disk before anything else — see CollectScreen._captureBox. Named by
    // capture time, not position: after a page is removed, a position-based
    // name would land on a page that is still in the list.
    final saved = _draftable
        ? await DraftStore.instance.writePhoto(
            'annexure-${DateTime.now().millisecondsSinceEpoch}.jpg',
            shot.file,
          )
        : shot.file;
    if (!mounted) return;
    setState(() => _annexure.add(saved));
    await _checkpoint();
  }

  /// Once a page has reached the server the list is fixed: the uploads are
  /// tracked by position, so removing one would make a retry skip a page that
  /// was never sent.
  bool get _annexureSent =>
      _progress.uploaded.any((t) => t.startsWith('annexure-'));

  /// One contact must be reachable. Which one is up to the family — plenty of
  /// these children arrive with an aunt or a grandmother.
  bool get _hasContact =>
      (_fatherName.text.trim().isNotEmpty &&
          _fatherMobile.text.trim().isNotEmpty) ||
      (_motherName.text.trim().isNotEmpty &&
          _motherMobile.text.trim().isNotEmpty) ||
      (_guardianName.text.trim().isNotEmpty &&
          _guardianMobile.text.trim().isNotEmpty);

  /// The people who could have signed: only the contacts above that actually
  /// have a name, so the list never offers a blank "Mother".
  Map<String, String> get _signerOptions => {
    if (_fatherName.text.trim().isNotEmpty) 'Father': _fatherName.text.trim(),
    if (_motherName.text.trim().isNotEmpty) 'Mother': _motherName.text.trim(),
    if (_guardianName.text.trim().isNotEmpty)
      'Guardian': _guardianName.text.trim(),
  };

  String? get _ackName => _signerOptions[_ackRelation];

  /// Renaming or clearing a contact can leave the chosen signer pointing at
  /// nobody. Drop the choice rather than record a name that is no longer there.
  void _onContactsChanged() {
    setState(() {
      if (!_signerOptions.containsKey(_ackRelation)) _ackRelation = null;
      if (_autoSigner && _signerOptions.length != 1) _ackRelation = null;
      if (_ackRelation == null) _autoSigner = false;
    });
  }

  /// One contact named: they are the only person who can sign, so choose them
  /// on reaching the signature (C6). The rider can still change it.
  void _preselectSigner() {
    final options = _signerOptions;
    if (_ackRelation == null && options.length == 1) {
      _ackRelation = options.keys.single;
      _autoSigner = true;
    }
  }

  String? get _blocker {
    if (_annexure.isEmpty) return 'Photograph the annexure.';
    if (_sex == null) return "Choose the participant's sex.";
    if (_ageYears.text.trim().isEmpty && _ageMonths.text.trim().isEmpty) {
      return "Enter the participant's age.";
    }
    if (_city == null) return 'Choose the city.';
    if (_district == null) return 'Choose the TB district.';
    if (!_hasContact) {
      return 'Enter a name and mobile for the father, mother or guardian.';
    }
    if (!_fromLabels && _specimens.isEmpty) {
      return 'Choose what was collected.';
    }
    if (_specimens.contains('OTHER') && _specimenOther.text.trim().isEmpty) {
      return 'Name the other specimen.';
    }
    if (_irlLabId == null) return 'Choose the lab.';
    if (_ackRelation == null) return 'Choose who signed for the collection.';
    if (_signature.isEmpty) return 'Take their signature.';
    return null;
  }

  String? _pageBlocker(int page) {
    if (page == 0 && _annexure.isEmpty) return 'Photograph the annexure.';
    if (page == 1) {
      if (_sex == null) return "Choose the participant's sex.";
      if (_ageYears.text.trim().isEmpty && _ageMonths.text.trim().isEmpty) {
        return "Enter the participant's age.";
      }
      if (_city == null) return 'Choose the city.';
      if (_district == null) return 'Choose the TB district.';
    }
    if (page == 2) {
      if (!_hasContact) {
        return 'Enter a name and mobile for the father, mother or guardian.';
      }
      if (!_fromLabels && _specimens.isEmpty) {
        return 'Choose what was collected.';
      }
      if (_specimens.contains('OTHER') && _specimenOther.text.trim().isEmpty) {
        return 'Name the other specimen.';
      }
      if (_irlLabId == null) return 'Choose the lab.';
    }
    if (page == 3) {
      if (_ackRelation == null) return 'Choose who signed for the collection.';
      if (_signature.isEmpty) return 'Take their signature.';
    }
    return null;
  }

  void _changePage(int page) {
    FocusManager.instance.primaryFocus?.unfocus();
    _debounce?.cancel();
    setState(() {
      _page = page;
      if (page == 3) _preselectSigner();
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _checkpoint();
  }

  Future<bool> _validatePage(int page) async {
    final valid = _pageForms[page].currentState?.validate() ?? false;
    if (!valid) setState(() => _checkedPages.add(page));
    final blocker = _pageBlocker(page);
    if (!valid || blocker != null) {
      _changePage(page);
      await showMissingDialog(
        context,
        blocker ?? 'Check the highlighted fields on this step.',
      );
      return false;
    }
    return true;
  }

  Future<void> _nextPage() async {
    if (!await _validatePage(_page) || !mounted) return;
    if (_fromReview) {
      _fromReview = false;
      _changePage(3);
    } else {
      _changePage(_page + 1);
    }
  }

  /// Keeps the draft and goes home, where Resume reopens it at this step (C3).
  Future<void> _finishLater() async {
    FocusManager.instance.primaryFocus?.unfocus();
    _debounce?.cancel();
    await _checkpoint();
    if (!mounted) return;
    final navigator = Navigator.of(context);
    navigator.popUntil((route) => route.isFirst);
    await showMessage(navigator.context, finishLaterNote);
  }

  /// Opens one step from Review. Pickup and consent live on the collection
  /// screen underneath: the form is checkpointed (at Review) and handed back
  /// with which step to open; that screen brings the rider back here.
  Future<void> _editFromReview(int page) async {
    if (page >= 0) {
      setState(() => _fromReview = true);
      _changePage(page);
      return;
    }
    _debounce?.cancel();
    await _checkpoint();
    if (mounted) {
      Navigator.of(
        context,
      ).pop(page == -2 ? CollectEdit.pickup : CollectEdit.consent);
    }
  }

  Future<void> _save() async {
    // All pages remain mounted. Validate every original field, including
    // hidden optional contact fields, before the unchanged save pipeline runs.
    for (var page = 0; page < _pageForms.length; page++) {
      if (!await _validatePage(page) || !mounted) return;
    }
    final blocker = _blocker;
    if (blocker != null) {
      await showMissingDialog(context, blocker);
      return;
    }

    setState(() => _saving = true);

    try {
      final signatureBytes = await _buildSignatureImage();
      final sampleId = await _saver.save(
        SampleFormData(
          annexure: List.of(_annexure),
          name: _name.text.trim(),
          sex: _sex!,
          ageYears: int.tryParse(_ageYears.text.trim()),
          ageMonths: int.tryParse(_ageMonths.text.trim()),
          nikshayId: _nikshayId.text.trim().isEmpty
              ? null
              : _nikshayId.text.trim(),
          projectId: _projectId.text.trim().isEmpty
              ? null
              : _projectId.text.trim(),
          city: _city!,
          tbDistrict: _district!,
          treatmentUnit: _treatmentUnit,
          fatherName: _fatherName.text.trim().isEmpty
              ? null
              : _fatherName.text.trim(),
          fatherMobile: _fatherMobile.text.trim().isEmpty
              ? null
              : _fatherMobile.text.trim(),
          motherName: _motherName.text.trim().isEmpty
              ? null
              : _motherName.text.trim(),
          motherMobile: _motherMobile.text.trim().isEmpty
              ? null
              : _motherMobile.text.trim(),
          guardianName: _guardianName.text.trim().isEmpty
              ? null
              : _guardianName.text.trim(),
          guardianMobile: _guardianMobile.text.trim().isEmpty
              ? null
              : _guardianMobile.text.trim(),
          specimens: Set.of(_specimens),
          specimenOther: _specimens.contains('OTHER')
              ? _specimenOther.text.trim()
              : null,
          patientType: _patientType,
          irlLabId: _irlLabId!,
          ackName: _ackName!,
          ackRelation: _ackRelation!,
          signatureBytes: signatureBytes,
        ),
      );

      // Saved. The draft has done its job and must go, or the home screen
      // offers a resume for a collection that is already in the system.
      _debounce?.cancel();
      _done = true;
      if (_draftable) await DraftStore.instance.clear();

      if (!mounted) return;
      // Confirm before moving on. The courier is standing in front of a family
      // holding a specimen; "it saved" is the one thing they need to be sure of
      // before the screen changes under them.
      setState(() => _saved = true);
      await showThankYouDialog(
        context,
        'Sample saved',
        'The collection for ${widget.draft.qrCode} is recorded.',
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

  Future<Uint8List?> _buildSignatureImage() async {
    // The signature is uploaded clean — a stamp burnt over the strokes made it
    // unreadable. The date, position and signer are already recorded alongside.
    return _signature.toPngBytes();
  }

  /// Confirms a back gesture, and refuses one outright mid-save.
  ///
  /// Leaving while [_saving] is what strands a sample with no collect leg:
  /// creating the sample and recording its leg are two calls, and the saver's
  /// place between them lives only in memory. That is how
  /// `9001-ETBIC-TST/2026` became unreachable from both ends, so the gesture is
  /// refused rather than confirmed — but it says so, because a back swipe that
  /// silently does nothing reads as a frozen app.
  Future<void> _confirmLeave(bool didPop) async {
    if (didPop) return;
    if (_saving) {
      await showMessage(context, 'Saving — please wait.');
      return;
    }
    if (_page > 0) {
      _changePage(_page - 1);
      return;
    }
    // Keep the complete form on disk when revisiting pickup/consent. The
    // collection screen preserves these fields when it hands back to us.
    _debounce?.cancel();
    await _checkpoint();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) => _confirmLeave(didPop),
      child: _scaffold(context),
    );
  }

  /// Split out so [build] can wrap it without re-indenting the whole screen.
  Widget _scaffold(BuildContext context) {
    final labs = _city?.labs ?? const <IrlLabOption>[];
    final units = _district?.units ?? const <String>[];
    // Never hand the dropdown a value it has no item for — that trips an
    // assertion. _onContactsChanged normally keeps these in step; this is the
    // belt to its braces.
    final signer = _signerOptions.containsKey(_ackRelation)
        ? _ackRelation
        : null;

    const titles = [
      'Annexure pages',
      'Participants details',
      'Contacts, specimens and lab',
      'Check and sign',
    ];
    const hints = [
      'Photograph every annexure page. Start with the QR sticker page.',
      'Enter the participant’s details and programme registration.',
      'Add at least one family contact, then confirm the specimens and lab.',
      'Review the collection and take the acknowledgement before saving.',
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Collect sample'),
        actions: [
          if (_draftable && !_saved)
            FinishLaterButton(onPressed: _saving ? null : _finishLater),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _saving ? null : () => _confirmLeave(false),
                  child: const Text('Back'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: FilledButton(
                  onPressed: _saving
                      ? null
                      : _page == 3
                      ? _save
                      : _nextPage,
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
                            const SizedBox(width: 10),
                            Text(_locating ? 'Getting location…' : 'Saving…'),
                          ],
                        )
                      : Text(
                          _page == 3
                              ? 'Save sample'
                              : _fromReview
                              ? 'Back to review'
                              : 'Continue',
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
      // Its own focus group, so the keyboard's Next key moves through the
      // form's boxes and never to Back or Continue. Without it, Next pressed
      // while the page was still scrolling a box into view could land on Back,
      // which sat between two boxes on screen at that moment (A5).
      body: FocusTraversalGroup(
        child: AbsorbPointer(
          absorbing: _saving,
          child: ListView(
            controller: _scroll,
            padding: const EdgeInsets.all(16),
            children: [
              CollectionSteps(
                current: _page + 2,
                labels: collectionStepLabels,
                title: titles[_page],
                subtitle: hints[_page],
              ),
              // Same patient card as steps 1–2, so the serial stays put across
              // the whole flow.
              Card(
                child: ListTile(
                  leading: const Icon(Icons.qr_code_2, color: AppColors.accent),
                  title: Text(
                    widget.draft.qrCode,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontFamily: 'monospace',
                    ),
                  ),
                  subtitle: Text(
                    widget.draft.labelCodes.isEmpty
                        ? 'Scanned code'
                        : '${widget.draft.labelCodes.length} '
                              '${widget.draft.labelCodes.length == 1 ? "sample" : "samples"} '
                              'scanned',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      CollectionPage(
                        visible: _page == 0,
                        formKey: _pageForms[0],
                        checked: _checkedPages.contains(0),
                        children: [
                          SectionHeader(
                            'Annexure — ${_annexure.length} of $annexurePagesMax',
                            trailing: SectionNote(
                              _annexure.isEmpty
                                  ? 'at least 1'
                                  : '${_annexure.length} added',
                            ),
                          ),
                          PageStrip(
                            pages: _annexure,
                            max: annexurePagesMax,
                            onAdd: _captureAnnexure,
                            onRemove: _annexureSent
                                ? null
                                : (i) {
                                    setState(() => _annexure.removeAt(i));
                                    _checkpoint();
                                  },
                          ),
                        ],
                      ),
                      CollectionPage(
                        visible: _page == 1,
                        formKey: _pageForms[1],
                        checked: _checkedPages.contains(1),
                        children: [
                          const SectionHeader('Participant'),
                          TextFormField(
                            controller: _name,
                            textCapitalization: TextCapitalization.words,
                            scrollPadding: fieldScrollPadding,
                            decoration: const InputDecoration(
                              labelText: 'Participant Name *',
                            ),
                            validator: (v) => (v?.trim().isEmpty ?? true)
                                ? 'Required'
                                : nameDigitsError(v),
                          ),
                          const SizedBox(height: 14),
                          _ChoiceRow(
                            label: 'Sex *',
                            value: _sex,
                            options: const {
                              'MALE': 'Male',
                              'FEMALE': 'Female',
                              'OTHER': 'Other',
                            },
                            onChanged: (v) => _choose(() => _sex = v),
                          ),
                          const SizedBox(height: 14),
                          // The caption carries "Age", so each half-width box
                          // needs only a one-word label that fits at large
                          // phone font sizes.
                          const Padding(
                            padding: EdgeInsets.only(bottom: 8),
                            child: Text(
                              'Age *',
                              style: TextStyle(
                                fontSize: 13,
                                color: AppColors.inkSoft,
                              ),
                            ),
                          ),
                          Row(
                            children: [
                              Expanded(
                                child: TextFormField(
                                  controller: _ageYears,
                                  keyboardType: TextInputType.number,
                                  textInputAction: TextInputAction.next,
                                  scrollPadding: fieldScrollPadding,
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly,
                                  ],
                                  maxLength: 2,
                                  decoration: const InputDecoration(
                                    labelText: 'Years',
                                    counterText: '',
                                  ),
                                  validator: (v) {
                                    final value = v?.trim() ?? '';
                                    if (value.isEmpty) return null;
                                    final n = int.tryParse(value);
                                    return (n == null || n > 18)
                                        ? 'This programme collects from children'
                                        : null;
                                  },
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TextFormField(
                                  controller: _ageMonths,
                                  keyboardType: TextInputType.number,
                                  textInputAction: TextInputAction.next,
                                  scrollPadding: fieldScrollPadding,
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly,
                                  ],
                                  maxLength: 2,
                                  decoration: const InputDecoration(
                                    labelText: 'Months',
                                    counterText: '',
                                  ),
                                  validator: (v) {
                                    final value = v?.trim() ?? '';
                                    if (value.isEmpty) return null;
                                    final n = int.tryParse(value);
                                    return (n == null || n > 11)
                                        ? '0–11'
                                        : null;
                                  },
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          TextFormField(
                            controller: _nikshayId,
                            keyboardType: TextInputType.number,
                            textInputAction: TextInputAction.next,
                            scrollPadding: fieldScrollPadding,
                            decoration: const InputDecoration(
                              labelText: 'Nikshay ID (optional)',
                              helperText:
                                  'Links this sample to the patient record.',
                              helperMaxLines: 2,
                            ),
                            validator: (v) {
                              final value = v?.trim() ?? '';
                              if (value.isEmpty) return null;
                              return RegExp(r'^\d{6,12}$').hasMatch(value)
                                  ? null
                                  : 'Must be 6-12 digits';
                            },
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _projectId,
                            textCapitalization: TextCapitalization.characters,
                            textInputAction: TextInputAction.done,
                            scrollPadding: fieldScrollPadding,
                            decoration: InputDecoration(
                              labelText: 'Project ID *',
                              helperText: _suggestedProjectId.isEmpty
                                  ? null
                                  : 'Filled in from the scanned QR code. '
                                        'Change it only if the form differs.',
                              helperMaxLines: 2,
                            ),
                            validator: (v) =>
                                (v?.trim().isEmpty ?? true) ? 'Required' : null,
                          ),

                          const SizedBox(height: 22),
                          const SectionHeader('Where the participant is registered'),
                          AppDropdown<ProgrammeCity>(
                            initialValue: _city,
                            decoration: const InputDecoration(
                              labelText: 'City *',
                            ),
                            items: _cities
                                .map(
                                  (c) => DropdownMenuItem(
                                    value: c,
                                    child: Text(c.name),
                                  ),
                                )
                                .toList(),
                            // Changing city invalidates everything under it — a Mumbai
                            // district on a Delhi sample would be nonsense, and the IRL
                            // belongs to the city too.
                            onChanged: (v) {
                              _choose(() {
                                _city = v;
                                _district = null;
                                _treatmentUnit = null;
                                _irlLabId = null;
                              });
                              if (v != null) {
                                _prefs
                                    .write(key: _lastCityKey, value: '${v.id}')
                                    .catchError((_) {});
                              }
                            },
                          ),
                          const SizedBox(height: 12),
                          AppDropdown<ProgrammeTbDistrict>(
                            initialValue: _district,
                            decoration: InputDecoration(
                              labelText: 'TB district *',
                              helperText: _city == null
                                  ? 'Choose a city first.'
                                  : (_city!.districts.isEmpty
                                        ? 'No districts on file for ${_city!.name} yet — an admin adds them.'
                                        : null),
                              helperMaxLines: 2,
                            ),
                            items: (_city?.districts ?? [])
                                .map(
                                  (d) => DropdownMenuItem(
                                    value: d,
                                    child: Text(d.name),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) => _choose(() {
                              _district = v;
                              _treatmentUnit = null;
                            }),
                          ),
                          if (units.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            AppDropdown<String>(
                              initialValue: _treatmentUnit,
                              decoration: const InputDecoration(
                                labelText: 'Treatment unit (optional)',
                              ),
                              items: units
                                  .map(
                                    (u) => DropdownMenuItem(
                                      value: u,
                                      child: Text(u),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) =>
                                  _choose(() => _treatmentUnit = v),
                            ),
                          ],
                        ],
                      ),
                      CollectionPage(
                        visible: _page == 2,
                        formKey: _pageForms[2],
                        checked: _checkedPages.contains(2),
                        children: [
                          SectionHeader(
                            'Parent or guardian',
                            trailing: _hasContact
                                ? null
                                : const SectionNote('at least 1'),
                          ),
                          _ContactPair(
                            title: 'Father',
                            name: _fatherName,
                            mobile: _fatherMobile,
                            onChanged: _onContactsChanged,
                          ),
                          _ContactPair(
                            title: 'Mother',
                            name: _motherName,
                            mobile: _motherMobile,
                            onChanged: _onContactsChanged,
                          ),
                          _ContactPair(
                            title: 'Guardian',
                            name: _guardianName,
                            mobile: _guardianMobile,
                            onChanged: _onContactsChanged,
                            last: true,
                          ),

                          const SizedBox(height: 10),
                          SectionHeader(
                            'Specimen',
                            trailing: !_fromLabels && _specimens.isEmpty
                                ? const SectionNote('at least 1')
                                : null,
                          ),
                          if (_fromLabels)
                            _ScannedSpecimens(names: _labelSpecimens)
                          else ...[
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final e in _specimenOptions.entries)
                                  FilterChip(
                                    label: Text(e.value),
                                    selected: _specimens.contains(e.key),
                                    onSelected: (on) => _choose(() {
                                      if (on) {
                                        _specimens.add(e.key);
                                      } else {
                                        _specimens.remove(e.key);
                                      }
                                    }),
                                  ),
                              ],
                            ),
                            if (_specimens.contains('OTHER')) ...[
                              const SizedBox(height: 12),
                              TextFormField(
                                controller: _specimenOther,
                                scrollPadding: fieldScrollPadding,
                                decoration: const InputDecoration(
                                  labelText: 'Which other specimen? *',
                                ),
                                onChanged: (_) => setState(() {}),
                              ),
                            ],
                          ],

                          const SizedBox(height: 18),
                          _ChoiceRow(
                            label: 'Referred From *',
                            value: _patientType,
                            options: const {
                              'PUBLIC': 'Public',
                              'PRIVATE': 'Private',
                            },
                            onChanged: (v) => _choose(() => _patientType = v!),
                          ),

                          const SizedBox(height: 22),
                          const SectionHeader('Lab'),
                          AppDropdown<int>(
                            initialValue: _irlLabId,
                            decoration: InputDecoration(
                              labelText: 'IRL lab *',
                              helperText: _city == null
                                  ? 'Choose a city first.'
                                  : null,
                            ),
                            items: labs
                                .map(
                                  (l) => DropdownMenuItem(
                                    value: l.id,
                                    child: Text(l.name),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) => _choose(() => _irlLabId = v),
                          ),
                        ],
                      ),
                      CollectionPage(
                        visible: _page == 3,
                        formKey: _pageForms[3],
                        checked: _checkedPages.contains(3),
                        children: [
                          _reviewSummary(),
                          const SizedBox(height: 24),
                          const SizedBox(height: 22),
                          const SectionHeader('Acknowledgement'),
                          // One field, not three. The person signing is always one of the
                          // contacts recorded above, so picking them carries the name and the
                          // relation across together and there is nothing left to mistype.
                          AppDropdown<String>(
                            initialValue: signer,
                            decoration: InputDecoration(
                              labelText: 'Signed by *',
                              helperText: _signerOptions.isEmpty
                                  ? 'Enter a parent or guardian above first.'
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
                            onChanged: (v) => _choose(() {
                              _ackRelation = v;
                              _autoSigner = false;
                            }),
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
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                'Your entries are kept when you move between steps.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: AppColors.inkSoft),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _editRow(String label, int page) => ListTile(
    title: Text(label),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => _editFromReview(page),
  );

  static String _pages(int n, String kind) =>
      '$n $kind ${n == 1 ? 'page' : 'pages'}';

  Widget _reviewSummary() {
    final labs = _city?.labs ?? const <IrlLabOption>[];
    final labName =
        labs.where((l) => l.id == _irlLabId).firstOrNull?.name ?? '—';
    final values = <String, String>{
      'Participant Name': _name.text,
      'Age':
          '${_ageYears.text.isEmpty ? "0" : _ageYears.text} years · ${_ageMonths.text.isEmpty ? "0" : _ageMonths.text} months',
      'Sex':
          const {'MALE': 'Male', 'FEMALE': 'Female', 'OTHER': 'Other'}[_sex] ??
          '—',
      'Nikshay ID': _nikshayId.text.isEmpty ? 'Not provided' : _nikshayId.text,
      'Project ID': _projectId.text,
      'Registration': [
        _city?.name,
        _district?.name,
        _treatmentUnit,
      ].whereType<String>().join(' · '),
      'Referred From': _patientType == 'PUBLIC' ? 'Public' : 'Private',
      'Lab': labName,
      'Specimens': (_fromLabels ? _labelSpecimens : _specimens)
          .map(specimenName)
          .join(', '),
      if (_specimens.contains('OTHER')) 'Other specimen': _specimenOther.text,
      if (_fatherName.text.isNotEmpty || _fatherMobile.text.isNotEmpty)
        'Father': '${_fatherName.text} · ${_fatherMobile.text}',
      if (_motherName.text.isNotEmpty || _motherMobile.text.isNotEmpty)
        'Mother': '${_motherName.text} · ${_motherMobile.text}',
      if (_guardianName.text.isNotEmpty || _guardianMobile.text.isNotEmpty)
        'Guardian': '${_guardianName.text} · ${_guardianMobile.text}',
      'Pickup': widget.draft.pickupKind == 'HOUSE'
          ? "Patient’s house"
          : widget.draft.pickupName ?? 'Hospital',
      'Box temperature': widget.draft.temperatureC == null
          ? 'Not provided'
          : '${widget.draft.temperatureC} °C',
      'Consent taken by': widget.draft.consentBy == 'SHARE_INDIA'
          ? 'Share India Team'
          : 'MJK NGO',
      'Documents':
          '${_pages(_annexure.length, 'annexure')} · ${_pages(widget.draft.formPages.length, 'consent')}',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader('Collection summary'),
        for (final entry in values.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.key,
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.inkSoft,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  entry.value,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 10),
        const SectionHeader('Change something'),
        Card(
          child: Column(
            children: [
              // Pickup and consent sit on the screen underneath, which keeps
              // its state only through the draft -- so only when there is one.
              if (_draftable) ...[
                _editRow('Sample Pick up and cold chain tracking', -2),
                _editRow('Consent', -1),
              ],
              _editRow('Annexure pages', 0),
              _editRow('Participants details', 1),
              _editRow('Contacts, specimens and lab', 2),
            ],
          ),
        ),
      ],
    );
  }
}

/// A labelled row of chips.
class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final String? value;
  final Map<String, String> options;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final e in options.entries)
              ChoiceChip(
                label: Text(e.value),
                selected: value == e.key,
                onSelected: (_) => onChanged(e.key),
              ),
          ],
        ),
      ],
    );
  }
}

/// Name and mobile for one of the three possible contacts.
class _ContactPair extends StatelessWidget {
  const _ContactPair({
    required this.title,
    required this.name,
    required this.mobile,
    required this.onChanged,
    this.last = false,
  });

  final String title;
  final TextEditingController name;
  final TextEditingController mobile;
  final VoidCallback onChanged;

  /// The last pair on the step: its mobile's keyboard says Done, not Next.
  final bool last;

  @override
  Widget build(BuildContext context) {
    // Stacked, not side by side: at a large phone font size two half-width
    // boxes clipped both the "… name" label and a 10-digit mobile.
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            controller: name,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            scrollPadding: fieldScrollPadding,
            decoration: InputDecoration(labelText: '$title name'),
            onChanged: (_) => onChanged(),
            validator: nameDigitsError,
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: mobile,
            keyboardType: TextInputType.phone,
            textInputAction: last ? TextInputAction.done : TextInputAction.next,
            scrollPadding: fieldScrollPadding,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            maxLength: 10,
            decoration: InputDecoration(
              labelText: '$title mobile',
              counterText: '',
            ),
            onChanged: (_) => onChanged(),
            validator: (v) {
              final value = v?.trim() ?? '';
              if (value.isEmpty) return null;
              return value.length == 10 ? null : '10 digits';
            },
          ),
        ],
      ),
    );
  }
}

/// What the scanned NGO tubes say was collected, shown rather than asked.
///
/// Read-only on purpose: the labels are the record, so offering an edit here
/// would invite an answer that contradicts them and silently loses.
class _ScannedSpecimens extends StatelessWidget {
  const _ScannedSpecimens({required this.names});

  final List<String> names;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final n in names)
              Chip(
                avatar: const Icon(Icons.qr_code_2, size: 16),
                label: Text(specimenName(n)),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          names.length == 1
              ? 'From the sample you scanned.'
              : 'From the ${names.length} samples you scanned.',
          style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
        ),
      ],
    );
  }
}
