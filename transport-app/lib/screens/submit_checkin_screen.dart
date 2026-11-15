import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/location.dart';
import '../core/submit_draft.dart';
import '../core/temperature_ocr.dart';
import '../core/photos.dart';
import '../theme.dart';
import '../widgets/collection_steps.dart';
import '../widgets/common.dart';
import 'photo_edit_screen.dart';
import 'submit_line_list_screen.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Step 1 — location + temperature
// ─────────────────────────────────────────────────────────────────────────────

class SubmitCheckinScreen extends StatefulWidget {
  const SubmitCheckinScreen({super.key});

  @override
  State<SubmitCheckinScreen> createState() => _SubmitCheckinScreenState();
}

class _SubmitCheckinScreenState extends State<SubmitCheckinScreen> {
  Fix? _fix;
  String? _fixError;
  bool _locating = true;

  List<IrlLab> _labs = [];
  IrlLab? _nearestLab;
  String? _city;

  /// The lab list is being fetched for the current fix.
  bool _labsLoading = false;

  /// The lab list could not be fetched (no signal, server error). Kept apart
  /// from an empty answer, which is the only case where "ask an admin" is true.
  String? _labsError;

  /// The rider has said they are at the lab although the fix puts them outside
  /// the radius. Indoors at a lab is exactly where GPS degrades, so a poor fix
  /// must not be a dead end; the leg records the override and the admin panel
  /// shows it. Cleared whenever the fix or the lab changes, because it was a
  /// statement about one distance to one lab.
  bool _overrideTaken = false;

  final _temperature = TextEditingController();
  UploadFile? _boxPhoto;
  bool _readingTemperature = false;

  @override
  void initState() {
    super.initState();
    _locate();
  }

  @override
  void dispose() {
    _temperature.dispose();
    super.dispose();
  }

  Future<void> _locate() async {
    setState(() {
      _locating = true;
      _fixError = null;
      _nearestLab = null;
      _city = null;
      _labsError = null;
      _overrideTaken = false;
    });
    try {
      final fix = await context.read<LocationService>().currentFix();
      if (!mounted) return;
      setState(() {
        _fix = fix;
        _locating = false;
      });
      await _loadLabs(fix);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _fixError = describeLocationError(e);
        _locating = false;
      });
    }
  }

  Future<void> _loadLabs(Fix fix) async {
    setState(() {
      _labsLoading = true;
      _labsError = null;
    });
    try {
      final api = context.read<ApiClient>();
      final list = await api.get('/transport/irl-labs', query: {
        'lat': fix.latitude,
        'lng': fix.longitude,
      }) as List;
      if (!mounted) return;
      final all = list
          .map((l) => IrlLab.fromJson(l as Map<String, dynamic>))
          .toList();
      // Only labs with a real location are droppable: the nearest one tells us
      // which city the rider is in, and we show that city's located labs only.
      // Labs an admin hasn't given coordinates yet are hidden entirely.
      final located = all.where((l) => l.distanceM != null).toList()
        ..sort((a, b) => a.distanceM!.compareTo(b.distanceM!));
      if (located.isEmpty) {
        setState(() {
          _labsLoading = false;
          _city = null;
          _labs = [];
          _nearestLab = null;
        });
        return;
      }
      final nearest = located.first;
      setState(() {
        _labsLoading = false;
        _city = nearest.city;
        _labs = located.where((l) => l.city == nearest.city).toList();
        _nearestLab = nearest;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _labsLoading = false;
        _labsError = e.statusCode == 0
            ? 'Could not load the labs. Check your signal, then tap Retry.'
            : 'Could not load the labs. Tap Retry.';
      });
    }
  }

  Future<void> _captureBox() async {
    final fix = _fix;
    final shot = await Photos.capture(
      PhotoSlot.box,
      latitude: fix?.latitude,
      longitude: fix?.longitude,
      accuracyM: fix?.accuracyM,
      place: _nearestLab?.name,
      edit: (bytes) async => mounted
          ? PhotoEditScreen.open(context, bytes, 'Sample box photo')
          : null,
    );
    if (shot == null || !mounted) return;
    setState(() {
      _boxPhoto = shot.file;
      _readingTemperature = true;
    });
    final reading = await TemperatureOcr.read(shot.path);
    if (!mounted) return;
    setState(() => _readingTemperature = false);
    if (reading != null) {
      final filled = reading.toStringAsFixed(1);
      if (_temperature.text.trim().isEmpty) {
        setState(() => _temperature.text = filled);
      }
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text('OCR read $filled°C — tap to correct if wrong'),
          duration: const Duration(seconds: 3),
        ));
    } else {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(
          content: Text('Could not read temperature — enter it manually'),
          duration: Duration(seconds: 3),
        ));
    }
  }

  bool get _withinGeofence {
    final lab = _nearestLab;
    if (lab == null) return false;
    if (lab.distanceM == null) return true; // no coords — skip check
    return lab.distanceM! <= submitGeofenceM;
  }

  bool get _geofenceOverridden =>
      _nearestLab?.distanceM == null || (_overrideTaken && !_withinGeofence);

  String? get _blocker {
    if (_locating) return 'Getting your location…';
    if (_fix == null) return 'Your location is needed. Tap Retry.';
    if (_labsLoading) return 'Loading the labs…';
    if (_labsError != null) return 'The labs could not be loaded. Tap Retry.';
    if (_nearestLab == null) {
      return 'No labs with a set location are available. Ask an admin to add '
          'the lab locations.';
    }
    if (!_withinGeofence && !_overrideTaken) {
      return 'You are ${formatDistanceM(_nearestLab!.distanceM!)} from '
          '${_nearestLab!.name}. Move within ${submitGeofenceM.round()} m, or '
          'tap "I am at the lab" if you are already there.';
    }
    return null;
  }

  /// Asked rather than a plain toggle: the rider is vouching for their
  /// location against the GPS, and should see the distance they are vouching
  /// against.
  Future<void> _confirmOverride() async {
    final lab = _nearestLab;
    if (lab == null || lab.distanceM == null) return;
    final ok = await showConfirmDialog(
      context,
      icon: Icons.location_searching,
      title: 'Are you at the lab?',
      message:
          'Your phone places you ${formatDistanceM(lab.distanceM!)} from '
          '${lab.name}. GPS is often poor inside buildings.\n\n'
          'Only continue if you are at the lab now. The hand-over will be '
          'marked as recorded without a location match.',
      confirmLabel: 'I am at the lab',
    );
    if (ok && mounted) setState(() => _overrideTaken = true);
  }

  /// Lists the labs near the rider, nearest first as loaded, to choose
  /// another than the one found.
  Future<void> _pickLab() async {
    final chosen = await showModalBottomSheet<IrlLab>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Choose the lab',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
            for (final l in _labs)
              ListTile(
                title: Text(l.name),
                subtitle: l.distanceM == null
                    ? null
                    : Text('${formatDistanceM(l.distanceM!)} away',
                        style: const TextStyle(fontSize: 12)),
                trailing: identical(l, _nearestLab)
                    ? const Icon(Icons.check, color: AppColors.accent)
                    : null,
                onTap: () => Navigator.of(ctx).pop(l),
              ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      _nearestLab = chosen;
      _overrideTaken = false;
    });
  }

  void _continue() {
    // Continue is disabled while there is a blocker, and the reason is shown
    // above it; this only guards against a tap racing a state change.
    if (_blocker != null) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => SubmitLineListScreen(
        draft: SubmitDraft(
          lab: _nearestLab!,
          fix: _fix!,
          boxPhoto: _boxPhoto,
          temperatureC: double.tryParse(_temperature.text.trim()),
          geofenceOverridden: _geofenceOverridden,
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final lab = _nearestLab;
    final dist = lab?.distanceM;
    final hasCoords = dist != null;
    final inside = hasCoords && dist <= submitGeofenceM;
    final blocker = _blocker;

    return Scaffold(
      appBar: AppBar(title: const Text('Submit to lab')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Why Continue is grey. Without this the rider sees a dead button
              // and no reason.
              if (blocker != null) ...[
                Text(
                  blocker,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
                ),
                const SizedBox(height: 8),
              ],
              FilledButton(
                onPressed: blocker == null ? _continue : null,
                child: const Text('Continue'),
              ),
            ],
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const CollectionSteps(
            current: 0,
            labels: handOverStepLabels,
            title: 'Check in at the lab',
            subtitle:
                'Confirm your location and the lab you are handing over to.',
          ),
          const SectionHeader('Your location'),
          _FixCard(fix: _fix, locating: _locating, error: _fixError, onRetry: _locate),

          const SizedBox(height: 22),
          SectionHeader(_city == null ? 'Lab' : 'Lab · $_city'),
          if (_locating || _labsLoading)
            const SizedBox.shrink()
          else if (_fix == null)
            const Card(
              child: ListTile(
                leading: Icon(Icons.science_outlined, color: AppColors.inkSoft),
                title: Text('Waiting for your location'),
                subtitle: Text(
                    'The lab is found from your location. Get your location '
                    'first.',
                    style: TextStyle(fontSize: 12)),
              ),
            )
          else if (_labsError != null)
            Card(
              child: ListTile(
                leading: const Icon(Icons.signal_cellular_connected_no_internet_0_bar,
                    color: AppColors.danger),
                title: const Text('Labs not loaded'),
                subtitle: Text(_labsError!, style: const TextStyle(fontSize: 12)),
                trailing: TextButton(
                    onPressed: () => _loadLabs(_fix!),
                    child: const Text('Retry')),
              ),
            )
          else if (lab == null)
            const Card(
              child: ListTile(
                leading: Icon(Icons.science_outlined, color: AppColors.warn),
                title: Text('No labs with a location'),
                subtitle: Text(
                    'No IRL labs near you have a location set yet. '
                    'Ask an admin to add them.',
                    style: TextStyle(fontSize: 12)),
              ),
            )
          else
            Card(
              child: ListTile(
                leading: Icon(
                  Icons.science_outlined,
                  color: !hasCoords
                      ? AppColors.warn
                      : inside
                          ? AppColors.ok
                          : AppColors.danger,
                ),
                title: Text(lab.name),
                subtitle: Text(
                  !hasCoords
                      ? 'Location not set for this lab — submitting without geofence check.'
                      : inside
                          ? 'Within range · ${formatDistanceM(dist)} away'
                          : '${formatDistanceM(dist)} away — must be within ${submitGeofenceM.round()} m',
                  style: const TextStyle(fontSize: 12),
                ),
                // The lab is named once, on this card (C9); "Change" opens
                // the list instead of a second box repeating the same name.
                trailing: _labs.length > 1
                    ? TextButton(
                        onPressed: _pickLab,
                        child: const Text('Change'),
                      )
                    : null,
              ),
            ),
          if (lab != null && hasCoords && !inside) ...[
            const SizedBox(height: 8),
            if (_overrideTaken)
              const Card(
                child: ListTile(
                  leading: Icon(Icons.check_circle_outline, color: AppColors.warn),
                  title: Text('Recording as at the lab'),
                  subtitle: Text(
                    'Your location could not confirm it, so this hand-over will '
                    'be marked as overridden.',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              )
            else
              OutlinedButton.icon(
                onPressed: _confirmOverride,
                icon: const Icon(Icons.where_to_vote_outlined),
                label: const Text('I am at the lab — record anyway'),
              ),
          ],

          const SizedBox(height: 22),
          // Called the sample box here too, as at collection; both are
          // optional at the lab, and now say so (C9).
          const SectionHeader(
            'Sample box',
            trailing: Text(
              'optional',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: AppColors.inkFaint,
              ),
            ),
          ),
          PhotoTile(
            label: 'Photo of the sample box',
            hint: 'Optional. Date, time and position are stamped onto the photo.',
            done: _boxPhoto != null,
            photo: _boxPhoto?.bytes,
            onTap: _captureBox,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _temperature,
            scrollPadding: fieldScrollPadding,
            keyboardType:
                const TextInputType.numberWithOptions(decimal: true, signed: true),
            decoration: InputDecoration(
              labelText: 'Box temperature (optional)',
              suffixText: '°C',
              helperText: _readingTemperature
                  ? 'Reading the photo…'
                  : 'Read from the photo — check it, type it if blank.',
              helperMaxLines: 2,
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Local widget — GPS fix display card
// ─────────────────────────────────────────────────────────────────────────────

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
          leading: const Icon(Icons.location_off_outlined, color: AppColors.danger),
          title: const Text('No location'),
          subtitle: Text(error ?? 'Turn on location and try again.',
              style: const TextStyle(fontSize: 12)),
          trailing: TextButton(onPressed: onRetry, child: const Text('Retry')),
        ),
      );
    }
    final rough = fix!.accuracyM > 100;
    return Card(
      child: ListTile(
        leading: Icon(Icons.my_location,
            color: rough ? AppColors.warn : AppColors.ok),
        // Plain words first, coordinates last and small (C8).
        title: Text(
          'Location found · accurate to ${fix!.accuracyM.round()} m',
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          rough
              ? 'Rough — move outside for a better fix'
              : '${fix!.latitude.toStringAsFixed(5)}, ${fix!.longitude.toStringAsFixed(5)}',
          style: const TextStyle(fontSize: 12, color: AppColors.inkSoft),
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
