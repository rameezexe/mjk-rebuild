import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:signature/signature.dart';

import '../core/api_client.dart';
import '../core/collect_draft.dart';
import '../core/draft_store.dart';
import '../core/models.dart';
import '../core/photos.dart';
import '../core/qr_label.dart';
import '../core/sample_saver.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page_strip.dart';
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
  final _form = GlobalKey<FormState>();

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

  Timer? _clock;
  DateTime _now = DateTime.now();

  bool _saving = false;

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
    );
    _restore();
    _loadGeography();
    for (final c in _fields) {
      c.addListener(_checkpointSoon);
    }
    // The signature is the most tedious thing to redo, and the controller is a
    // ValueNotifier over its points, so watching it costs nothing.
    _signature.addListener(_checkpointSoon);
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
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
      _progress = snap.progress;
      _saver = SampleSaver.resume(
        api: context.read<ApiClient>(),
        draft: widget.draft,
        from: snap.progress,
        onProgress: _onSaverProgress,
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
      _projectId.text = f.projectId ?? '';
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
            : city.districts
                .where((d) => d.id == f.tbDistrict!.id)
                .firstOrNull;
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

  Future<void> _checkpoint() async {
    if (!_draftable) return;
    await DraftStore.instance.save(CollectionDraftSnapshot(
      startedAt: _startedAt,
      step: 2,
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
    ));
  }

  @override
  void dispose() {
    _clock?.cancel();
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
      setState(() {
        _cities = cities;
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
                : match.districts
                    .where((d) => d.id == district.id)
                    .firstOrNull;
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
    final shot = await Photos.capture(
      PhotoSlot.annexure,
      latitude: d.fix?.latitude,
      longitude: d.fix?.longitude,
      accuracyM: d.fix?.accuracyM,
      place: d.pickupName,
      edit: (bytes) async =>
          mounted ? PhotoEditScreen.open(context, bytes, 'Annexure photo') : null,
    );
    if (shot == null || !mounted) return;
    // To disk before anything else — see CollectScreen._captureBox. Named by
    // capture time, not position: after a page is removed, a position-based
    // name would land on a page that is still in the list.
    final saved = _draftable
        ? await DraftStore.instance.writePhoto(
            'annexure-${DateTime.now().millisecondsSinceEpoch}.jpg', shot.file)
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
        if (_fatherName.text.trim().isNotEmpty)
          'Father': _fatherName.text.trim(),
        if (_motherName.text.trim().isNotEmpty)
          'Mother': _motherName.text.trim(),
        if (_guardianName.text.trim().isNotEmpty)
          'Guardian': _guardianName.text.trim(),
      };

  String? get _ackName => _signerOptions[_ackRelation];

  /// Renaming or clearing a contact can leave the chosen signer pointing at
  /// nobody. Drop the choice rather than record a name that is no longer there.
  void _onContactsChanged() {
    setState(() {
      if (!_signerOptions.containsKey(_ackRelation)) _ackRelation = null;
    });
  }

  String? get _blocker {
    if (_annexure.isEmpty) return 'Photograph the annexure.';
    if (_sex == null) return "Choose the child's sex.";
    if (_ageYears.text.trim().isEmpty && _ageMonths.text.trim().isEmpty) {
      return "Enter the child's age.";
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

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final blocker = _blocker;
    if (blocker != null) {
      await showErrorDialog(context, blocker);
      return;
    }

    setState(() => _saving = true);

    try {
      final signatureBytes = await _buildSignatureImage();
      final sampleId = await _saver.save(SampleFormData(
        annexure: List.of(_annexure),
        name: _name.text.trim(),
        sex: _sex!,
        ageYears: int.tryParse(_ageYears.text.trim()),
        ageMonths: int.tryParse(_ageMonths.text.trim()),
        nikshayId: _nikshayId.text.trim().isEmpty ? null : _nikshayId.text.trim(),
        projectId: _projectId.text.trim().isEmpty ? null : _projectId.text.trim(),
        city: _city!,
        tbDistrict: _district!,
        treatmentUnit: _treatmentUnit,
        fatherName: _fatherName.text.trim().isEmpty ? null : _fatherName.text.trim(),
        fatherMobile: _fatherMobile.text.trim().isEmpty ? null : _fatherMobile.text.trim(),
        motherName: _motherName.text.trim().isEmpty ? null : _motherName.text.trim(),
        motherMobile: _motherMobile.text.trim().isEmpty ? null : _motherMobile.text.trim(),
        guardianName: _guardianName.text.trim().isEmpty ? null : _guardianName.text.trim(),
        guardianMobile: _guardianMobile.text.trim().isEmpty ? null : _guardianMobile.text.trim(),
        specimens: Set.of(_specimens),
        specimenOther: _specimens.contains('OTHER') ? _specimenOther.text.trim() : null,
        patientType: _patientType,
        irlLabId: _irlLabId!,
        ackName: _ackName!,
        ackRelation: _ackRelation!,
        signatureBytes: signatureBytes,
      ));

      // Saved. The draft has done its job and must go, or the home screen
      // offers a resume for a collection that is already in the system.
      _debounce?.cancel();
      if (_draftable) await DraftStore.instance.clear();

      if (!mounted) return;
      // Confirm before moving on. The courier is standing in front of a family
      // holding a specimen; "it saved" is the one thing they need to be sure of
      // before the screen changes under them.
      await showThankYouDialog(
        context,
        'The sample has been recorded and the run has started.',
      );

      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => SampleDetailScreen(sampleId: sampleId)),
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

  /// Whether anything has been entered on *this* screen.
  ///
  /// Step one is still on the stack behind this one, so going back returns to
  /// it with the scan, box photo, temperature and form pages intact. Only what
  /// is typed here is at stake, which is why this does not look at the draft.
  ///
  /// [_patientType] defaults to PUBLIC and the city and district are filled in
  /// by [_loadGeography], so none of the three means the rider did anything.
  bool get _hasWork =>
      _annexure.isNotEmpty ||
      _sex != null ||
      _treatmentUnit != null ||
      _irlLabId != null ||
      _ackRelation != null ||
      _specimens.isNotEmpty ||
      _signature.isNotEmpty ||
      [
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
      ].any((c) => c.text.trim().isNotEmpty);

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
    final leave = await showDiscardDialog(
      context,
      title: 'Go back to step one?',
      message: 'The details entered here will be lost. The scan, box photo '
          'and form pages are kept.',
      discardLabel: 'Go back',
    );
    if (leave && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_saving && !_hasWork,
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
    final signer = _signerOptions.containsKey(_ackRelation) ? _ackRelation : null;

    return Scaffold(
      appBar: AppBar(title: const Text('Sample details')),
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
                : const Text('Save and start run'),
          ),
        ),
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SectionHeader(
              'Annexure — ${_annexure.length} of $annexurePagesMax',
              trailing: Text(
                _annexure.isEmpty ? 'at least 1' : '${_annexure.length} added',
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
                "Start with the page carrying this sample's QR sticker.",
                style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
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

            const SizedBox(height: 22),
            const SectionHeader('Child'),
            TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Name *'),
              validator: (v) => (v?.trim().isEmpty ?? true) ? 'Required' : null,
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
              onChanged: (v) => setState(() => _sex = v),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _ageYears,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    maxLength: 2,
                    decoration: const InputDecoration(
                        labelText: 'Age — years *', counterText: ''),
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
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    maxLength: 2,
                    decoration: const InputDecoration(
                        labelText: 'Months', counterText: ''),
                    validator: (v) {
                      final value = v?.trim() ?? '';
                      if (value.isEmpty) return null;
                      final n = int.tryParse(value);
                      return (n == null || n > 11) ? '0–11' : null;
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            TextFormField(
              controller: _nikshayId,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Nikshay ID',
                helperText:
                    'Optional — links this sample to the patient record.',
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
              decoration: const InputDecoration(labelText: 'Project ID *'),
              validator: (v) => (v?.trim().isEmpty ?? true) ? 'Required' : null,
            ),

            const SizedBox(height: 22),
            const SectionHeader('Where the child is registered'),
            DropdownButtonFormField<ProgrammeCity>(
              initialValue: _city,
              decoration: const InputDecoration(labelText: 'City *'),
              items: _cities
                  .map((c) => DropdownMenuItem(value: c, child: Text(c.name)))
                  .toList(),
              // Changing city invalidates everything under it — a Mumbai
              // district on a Delhi sample would be nonsense, and the IRL
              // belongs to the city too.
              onChanged: (v) => setState(() {
                _city = v;
                _district = null;
                _treatmentUnit = null;
                _irlLabId = null;
              }),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<ProgrammeTbDistrict>(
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
                  .map((d) => DropdownMenuItem(value: d, child: Text(d.name)))
                  .toList(),
              onChanged: (v) => setState(() {
                _district = v;
                _treatmentUnit = null;
              }),
            ),
            if (units.isNotEmpty) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _treatmentUnit,
                decoration: const InputDecoration(labelText: 'Treatment unit'),
                items: units
                    .map((u) => DropdownMenuItem(value: u, child: Text(u)))
                    .toList(),
                onChanged: (v) => setState(() => _treatmentUnit = v),
              ),
            ],

            const SizedBox(height: 22),
            SectionHeader(
              'Parent or guardian',
              trailing: Text(
                _hasContact ? 'ok' : 'one required',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: _hasContact ? AppColors.ok : AppColors.warn,
                ),
              ),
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
            ),

            const SizedBox(height: 10),
            const SectionHeader('Specimen'),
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
                      onSelected: (on) => setState(() {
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
                  decoration:
                      const InputDecoration(labelText: 'Which other specimen?'),
                  onChanged: (_) => setState(() {}),
                ),
              ],
            ],

            const SizedBox(height: 18),
            _ChoiceRow(
              label: 'Type of patient *',
              value: _patientType,
              options: const {'PUBLIC': 'Public', 'PRIVATE': 'Private'},
              onChanged: (v) => setState(() => _patientType = v!),
            ),

            const SizedBox(height: 22),
            const SectionHeader('Lab'),
            DropdownButtonFormField<int>(
              initialValue: _irlLabId,
              decoration: InputDecoration(
                labelText: 'IRL *',
                helperText: _city == null ? 'Choose a city first.' : null,
              ),
              items: labs
                  .map((l) =>
                      DropdownMenuItem(value: l.id, child: Text(l.name)))
                  .toList(),
              onChanged: (v) => setState(() => _irlLabId = v),
            ),

            const SizedBox(height: 22),
            const SectionHeader('Acknowledgement'),
            // One field, not three. The person signing is always one of the
            // contacts recorded above, so picking them carries the name and the
            // relation across together and there is nothing left to mistype.
            DropdownButtonFormField<String>(
              initialValue: signer,
              decoration: InputDecoration(
                labelText: 'Who signed for the collection? *',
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
              onChanged: (v) => setState(() => _ackRelation = v),
            ),

            const SizedBox(height: 16),
            _SignaturePad(
              controller: _signature,
              now: _now,
              onCleared: () => setState(() {}),
            ),
          ],
        ),
      ),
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
        Text(label,
            style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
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
  });

  final String title;
  final TextEditingController name;
  final TextEditingController mobile;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 3,
            child: TextFormField(
              controller: name,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: '$title name'),
              onChanged: (_) => onChanged(),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: TextFormField(
              controller: mobile,
              keyboardType: TextInputType.phone,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              maxLength: 10,
              decoration:
                  const InputDecoration(labelText: 'Mobile', counterText: ''),
              onChanged: (_) => onChanged(),
              validator: (v) {
                final value = v?.trim() ?? '';
                if (value.isEmpty) return null;
                return value.length == 10 ? null : '10 digits';
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Black pad, white ink, with the live date and time under it.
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
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Signature *',
            style: TextStyle(fontSize: 13, color: AppColors.inkSoft)),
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
              // On the board itself, bottom left, ticking — so the person
              // signing can see the moment they are signing for. The exported
              // image carries the same stamp burned into its pixels.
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
                label: Text(_specimenOptions[n] ?? n),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          names.length == 1
              ? 'From the tube you scanned.'
              : 'From the ${names.length} tubes you scanned.',
          style: const TextStyle(fontSize: 12, color: AppColors.inkSoft),
        ),
      ],
    );
  }
}
