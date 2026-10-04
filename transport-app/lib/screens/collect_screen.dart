import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/collect_draft.dart';
import '../core/location.dart';
import '../core/photos.dart';
import '../core/temperature_ocr.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'photo_edit_screen.dart';
import 'sample_form_screen.dart';

/// Pages of the paper consent form. The programme's form runs to four or five
/// sides. Photographing it is optional; up to [formPagesMax] pages are kept.
const formPagesMax = 5;

/// Step one of a collection: where the rider is, what kind of place it is, the
/// box photo and its temperature, who took consent, and the form pages.
///
/// Deliberately holds nothing about the patient or the sample — those come
/// next, on their own screen.
class CollectScreen extends StatefulWidget {
  const CollectScreen({
    super.key,
    required this.qrCode,
    this.labelCodes = const [],
  });

  /// The patient-level identity: an NGO serial, or a legacy MJK sticker code.
  final String qrCode;

  /// The NGO tubes scanned for this patient. Empty for a legacy collection.
  final List<String> labelCodes;

  @override
  State<CollectScreen> createState() => _CollectScreenState();
}

class _CollectScreenState extends State<CollectScreen> {
  final _form = GlobalKey<FormState>();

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

  @override
  void initState() {
    super.initState();
    // The position comes first: everything about the pickup — which hospital,
    // whether we already know it — hangs off where the rider is standing.
    _locate();
  }

  @override
  void dispose() {
    _pickupName.dispose();
    _temperature.dispose();
    super.dispose();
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
        _fixError = 'Could not get your location. $e';
        _locating = false;
      });
    }
  }

  /// Asks the server what is at this spot: a place the team has named before,
  /// and facilities nearby to offer as suggestions.
  Future<void> _lookupPlace(Fix fix) async {
    try {
      final api = context.read<ApiClient>();
      final json = await api.get('/transport/pickup-nearby', query: {
        'lat': fix.latitude,
        'lng': fix.longitude,
      }) as Map<String, dynamic>;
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
    setState(() {
      _boxPhoto = shot.file;
      _readingTemperature = true;
    });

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
    final shot = await Photos.capture(
      PhotoSlot.form,
      latitude: _fix?.latitude,
      longitude: _fix?.longitude,
      accuracyM: _fix?.accuracyM,
      place: _pickupName.text.trim().isEmpty ? null : _pickupName.text.trim(),
    );
    if (shot == null || !mounted) return;
    setState(() => _formPages.add(shot.file));
  }

  /// The first thing still missing, in the order the rider works down the
  /// screen — so the message points at where they are, not at the end.
  String? get _blocker {
    if (_pickupKind == null) return 'Choose where you collected this from.';
    if (_pickupKind == 'HOSPITAL' && _pickupName.text.trim().isEmpty) {
      return 'Name the hospital.';
    }
    if (_boxPhoto == null) return 'Photograph the sample box.';
    if (_consentBy == null) return 'Record who took the consent form.';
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
      _boxPhoto != null ||
      _formPages.isNotEmpty ||
      _pickupKind != null ||
      _consentBy != null ||
      _pickupLocationId != null ||
      _pickupName.text.trim().isNotEmpty ||
      _temperature.text.trim().isNotEmpty;

  /// Confirms a back gesture that would discard the collection.
  ///
  /// Android puts back on an edge swipe, this screen scrolls, and the next one
  /// holds a signature pad that captures drags — a stray trigger is routine
  /// rather than exotic, and until there is a draft on disk it costs the rider
  /// everything they have gathered.
  Future<void> _confirmLeave(bool didPop) async {
    if (didPop) return;
    final leave = await showDiscardDialog(
      context,
      title: 'Discard this collection?',
      message: widget.labelCodes.isEmpty
          ? 'Everything on this screen will be lost.'
          : 'The tubes you scanned and everything on this screen will be lost.',
      discardLabel: 'Discard',
    );
    if (leave && mounted) Navigator.of(context).pop();
  }

  void _continue() {
    if (!_form.currentState!.validate()) return;
    final blocker = _blocker;
    if (blocker != null) {
      showErrorDialog(context, blocker);
      return;
    }

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SampleFormScreen(
          draft: CollectDraft(
            qrCode: widget.qrCode,
            labelCodes: widget.labelCodes,
            pickupKind: _pickupKind!,
            pickupName: _pickupKind == 'HOSPITAL'
                ? _pickupName.text.trim()
                : null,
            pickupLocationId: _pickupLocationId,
            fix: _fix,
            boxPhoto: _boxPhoto,
            temperatureC: double.tryParse(_temperature.text.trim()),
            consentBy: _consentBy!,
            formPages: List.of(_formPages),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_hasWork,
      onPopInvokedWithResult: (didPop, _) => _confirmLeave(didPop),
      child: _scaffold(context),
    );
  }

  /// Split out so [build] can wrap it without re-indenting the whole screen.
  Widget _scaffold(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Collect sample')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton(
            onPressed: _continue,
            child: const Text('Continue'),
          ),
        ),
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: ListTile(
                leading: const Icon(Icons.qr_code_2, color: AppColors.accent),
                title: Text(widget.qrCode,
                    style: const TextStyle(
                        fontWeight: FontWeight.w600, fontFamily: 'monospace')),
                subtitle: Text(
                  widget.labelCodes.isEmpty
                      ? 'Scanned code'
                      : '${widget.labelCodes.length} '
                          '${widget.labelCodes.length == 1 ? "tube" : "tubes"} '
                          'scanned',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),

            const SizedBox(height: 20),
            const SectionHeader('Your location'),
            _FixCard(
              fix: _fix,
              locating: _locating,
              error: _fixError,
              onRetry: _locate,
            ),

            const SizedBox(height: 22),
            const SectionHeader('Collected from'),
            Row(
              children: [
                Expanded(
                  child: _KindTile(
                    icon: Icons.home_outlined,
                    label: "Patient's house",
                    selected: _pickupKind == 'HOUSE',
                    onTap: () => setState(() {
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
                    onTap: () => setState(() => _pickupKind = 'HOSPITAL'),
                  ),
                ),
              ],
            ),

            if (_pickupKind == 'HOSPITAL') ...[
              const SizedBox(height: 12),
              TextFormField(
                controller: _pickupName,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  labelText: 'Hospital name',
                  helperText: _pickupLocationId != null
                      ? 'Filled in from a previous visit here. Change it if this is somewhere else.'
                      : 'Type it once — the next visit here fills itself in.',
                  helperMaxLines: 3,
                  suffixIcon: _pickupLocationId != null
                      ? const Icon(Icons.history, color: AppColors.ok, size: 20)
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
                        labelStyle: const TextStyle(fontSize: 12),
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
              label: 'Photo of the sample box',
              hint: 'Date, time and position are stamped onto the photo.',
              done: _boxPhoto != null,
              onTap: _captureBox,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _temperature,
              keyboardType: const TextInputType.numberWithOptions(
                  decimal: true, signed: true),
              decoration: InputDecoration(
                labelText: 'Box temperature',
                suffixText: '°C',
                helperText: _readingTemperature
                    ? 'Reading the photo…'
                    : 'Read from the photo where possible — check it, and type it if blank.',
                helperMaxLines: 3,
              ),
              validator: (v) {
                final value = v?.trim() ?? '';
                if (value.isEmpty) return null;
                final parsed = double.tryParse(value);
                if (parsed == null) return 'Numbers only, e.g. 4.2';
                return parsed < -30 || parsed > 60
                    ? 'That is outside anything a sample box reads'
                    : null;
              },
            ),

            const SizedBox(height: 22),
            const SectionHeader('Consent'),
            _ConsentTile(
              label: 'Consent form taken by Share India Team',
              selected: _consentBy == 'SHARE_INDIA',
              onTap: () => setState(() => _consentBy = 'SHARE_INDIA'),
            ),
            const SizedBox(height: 8),
            _ConsentTile(
              label: 'Consent form taken by MJK Ngo',
              selected: _consentBy == 'MJK_NGO',
              onTap: () => setState(() => _consentBy = 'MJK_NGO'),
            ),

            const SizedBox(height: 22),
            SectionHeader(
              'Consent form — ${_formPages.length} of $formPagesMax',
              trailing: Text(
                _formPages.isEmpty ? 'optional' : '${_formPages.length} added',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.inkFaint,
                ),
              ),
            ),
            SizedBox(
              height: 92,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount:
                    _formPages.length + (_formPages.length < formPagesMax ? 1 : 0),
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, i) {
                  if (i == _formPages.length) {
                    return _AddPageTile(page: i + 1, onTap: _captureFormPage);
                  }
                  return _PageThumb(
                    page: i + 1,
                    file: _formPages[i],
                    onRemove: () => setState(() => _formPages.removeAt(i)),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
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
                strokeWidth: 2, color: AppColors.accent),
          ),
          title: Text('Finding you…'),
          subtitle: Text('Waiting for an accurate fix',
              style: TextStyle(fontSize: 12)),
        ),
      );
    }

    if (fix == null) {
      return Card(
        child: ListTile(
          leading: const Icon(Icons.location_off_outlined,
              color: AppColors.danger),
          title: const Text('No location'),
          subtitle: Text(error ?? 'Turn on location and try again.',
              style: const TextStyle(fontSize: 12)),
          trailing: TextButton(onPressed: onRetry, child: const Text('Retry')),
        ),
      );
    }

    // Accuracy is shown plainly: a 200 m fix is not proof of standing anywhere
    // in particular, and the rider should see that before naming a hospital.
    final rough = fix!.accuracyM > 100;
    return Card(
      child: ListTile(
        leading: Icon(Icons.my_location,
            color: rough ? AppColors.warn : AppColors.ok),
        title: Text(
          '${fix!.latitude.toStringAsFixed(5)}, ${fix!.longitude.toStringAsFixed(5)}',
          style: const TextStyle(fontSize: 14, fontFamily: 'monospace'),
        ),
        subtitle: Text(
          rough
              ? 'Accurate to about ${fix!.accuracyM.round()} m — move outside for a better fix'
              : 'Accurate to about ${fix!.accuracyM.round()} m',
          style: const TextStyle(fontSize: 12),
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
            Icon(icon,
                size: 26,
                color: selected ? AppColors.accent : AppColors.inkSoft),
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

class _AddPageTile extends StatelessWidget {
  const _AddPageTile({required this.page, required this.onTap});
  final int page;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        width: 78,
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(color: AppColors.line),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.add_a_photo_outlined,
                color: AppColors.accent, size: 22),
            const SizedBox(height: 6),
            Text('Page $page',
                style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
          ],
        ),
      ),
    );
  }
}

class _PageThumb extends StatelessWidget {
  const _PageThumb({
    required this.page,
    required this.file,
    required this.onRemove,
  });
  final int page;
  final UploadFile file;
  final VoidCallback onRemove;

  /// Shows the captured page full-screen so the rider can check it is readable
  /// before moving on — pinch to zoom, tap the corner to close.
  void _preview(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: Stack(
          children: [
            InteractiveViewer(
              child: Center(child: Image.memory(file.bytes, fit: BoxFit.contain)),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: SafeArea(
                child: Column(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white),
                      style: IconButton.styleFrom(
                          backgroundColor: Colors.black45),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(height: 8),
                    IconButton(
                      tooltip: 'Retake this page',
                      icon: const Icon(Icons.delete_outline, color: Colors.white),
                      style: IconButton.styleFrom(
                          backgroundColor: Colors.black45),
                      onPressed: () {
                        Navigator.of(context).pop();
                        onRemove();
                      },
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 24,
              child: Text('Page $page',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, fontSize: 13)),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => _preview(context),
      child: SizedBox(
        width: 78,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: AppColors.accent),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Image.memory(
                  file.bytes,
                  width: 78,
                  height: 92,
                  fit: BoxFit.cover,
                ),
              ),
            ),
            // Page number badge, bottom-left.
            Positioned(
              left: 4,
              bottom: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text('$page',
                    style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Colors.white)),
              ),
            ),
            Positioned(
              top: -6,
              right: -6,
              child: IconButton(
                tooltip: 'Remove page $page',
                iconSize: 16,
                onPressed: onRemove,
                icon: const Icon(Icons.close, color: AppColors.inkSoft),
                style: IconButton.styleFrom(
                  backgroundColor: AppColors.surface,
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(24, 24),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

