import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:intl/intl.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:signature/signature.dart';

import '../core/api_client.dart';
import '../core/location.dart';
import '../core/models.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Records one stage of a run: verify location, capture the odometer, the box
/// temperature, and (at handover) the receiver's signature.
class RecordLegScreen extends StatefulWidget {
  const RecordLegScreen({
    super.key,
    required this.sample,
    required this.stage,
    required this.site,
  });

  final Sample sample;
  final Stage stage;
  final Site? site;

  @override
  State<RecordLegScreen> createState() => _RecordLegScreenState();
}

class _RecordLegScreenState extends State<RecordLegScreen>
    with WidgetsBindingObserver {
  final _odometer = TextEditingController();
  final _temperature = TextEditingController();
  final _ackName = TextEditingController();
  final _ackDesignation = TextEditingController();
  final _signature = SignatureController(
    penStrokeWidth: 2.5,
    penColor: AppColors.ink,
  );

  UploadFile? _boxPhoto;

  /// The signature is captured as a picture of the pad *including* the clock
  /// below it, so the time the person signed is part of the evidence rather
  /// than a separate field someone could edit later.
  final _signatureBoundary = GlobalKey();
  Timer? _clock;
  DateTime _now = DateTime.now();

  Fix? _fix;
  ArrivalResult? _arrival;
  bool _checking = false;
  bool _saving = false;
  String? _error;

  /// Handover stages need a signature from whoever receives the sample/report.
  bool get _needsSignature =>
      widget.stage == Stage.submitToLab ||
      widget.stage == Stage.submitReportToPoint;

  /// The cold chain matters where the box changes hands.
  bool get _needsTemperature =>
      widget.stage == Stage.collectFromPoint ||
      widget.stage == Stage.submitToLab;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _recoverLostPhoto();
    _checkLocation();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clock?.cancel();
    _odometer.dispose();
    _temperature.dispose();
    _ackName.dispose();
    _ackDesignation.dispose();
    _signature.dispose();
    super.dispose();
  }

  /// The device only supplies a reading — the server decides whether it counts.
  Future<void> _checkLocation() async {
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final location = context.read<LocationService>();
      final api = context.read<ApiClient>();
      final fix = await location.currentFix();
      _fix = fix;

      if (widget.site != null) {
        final json =
            await api.post(
                  '/transport/arrival-check',
                  body: {'facilityId': widget.site!.hfid, ...fix.toJson()},
                )
                as Map<String, dynamic>;
        if (!mounted) return;
        setState(() => _arrival = ArrivalResult.fromJson(json));
      }
    } on LocationDenied catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Could not get a location fix. Move into the open and retry.',
        );
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _recoverLostPhoto();
  }

  /// Android can destroy this activity while the camera app is in front — on a
  /// phone with little free memory it usually does. The photo is then taken but
  /// never handed back, and to the courier it looks like the app restarted and
  /// ate their work. image_picker keeps the result; this collects it on the way
  /// back in. There is only one photo on this screen, so there is no ambiguity
  /// about where it belongs.
  Future<void> _recoverLostPhoto() async {
    if (kIsWeb) return;
    try {
      final lost = await ImagePicker().retrieveLostData();
      final file = lost.file;
      if (lost.isEmpty || file == null) return;
      final recovered = UploadFile(
        file.path.split('/').last,
        await file.readAsBytes(),
      );
      if (mounted) {
        setState(() => _boxPhoto = recovered);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Recovered the photo you just took')),
        );
      }
    } catch (_) {
      // Nothing to recover, or the platform does not support it. Not worth
      // interrupting the courier over.
    }
  }

  Future<UploadFile?> _capture(String title) async {
    final picked = await ImagePicker().pickImage(
      // A browser has no camera intent, so it falls back to a file chooser —
      // which is what we want for the desktop demo.
      source: kIsWeb ? ImageSource.gallery : ImageSource.camera,
      imageQuality: 85,
      maxWidth: 1800,
    );
    if (picked == null) return null;

    // image_cropper needs platform views that the web build does not carry, so
    // on web the photo is used as taken.
    if (kIsWeb) {
      return UploadFile(
        '${title.toLowerCase().replaceAll(' ', '-')}.jpg',
        await picked.readAsBytes(),
      );
    }

    final cropped = await ImageCropper().cropImage(
      sourcePath: picked.path,
      uiSettings: [
        AndroidUiSettings(
          toolbarTitle: title,
          toolbarColor: AppColors.accent,
          toolbarWidgetColor: Colors.white,
        ),
        IOSUiSettings(title: title),
      ],
    );
    if (cropped == null) return null;
    return UploadFile(
      cropped.path.split('/').last,
      await cropped.readAsBytes(),
    );
  }

  Future<void> _save({bool override = false}) async {
    // Everything that needs a BuildContext is read first: the confirmation
    // dialog below is an async gap, and so is every request after it.
    final api = context.read<ApiClient>();
    final location = context.read<LocationService>();
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);

    final needsOverride = _arrival != null && !_arrival!.withinRange;
    if (needsOverride && !override) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Location not confirmed'),
          content: Text(
            '${_arrival!.message}\n\n'
            'You can still record this stage, but it will be flagged for review.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.warn,
                minimumSize: const Size(110, 42),
              ),
              child: const Text('Record anyway'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      // Re-read position at the moment of saving: the fix from screen-open may
      // be minutes old by now, and the server rejects stale readings.
      Fix? fix = _fix;
      try {
        fix = await location.currentFix(timeout: const Duration(seconds: 12));
      } catch (_) {
        // Fall back to the earlier fix; the server will judge its freshness.
      }

      await api.post(
        '/transport/samples/${widget.sample.id}/legs',
        body: {
          'stage': widget.stage.wire,
          if (widget.site != null) 'facilityId': widget.site!.hfid,
          if (_odometer.text.trim().isNotEmpty)
            'odometerKm': int.tryParse(_odometer.text.trim()),
          if (_needsTemperature && _temperature.text.trim().isNotEmpty)
            'temperatureC': double.tryParse(_temperature.text.trim()),
          if (_ackName.text.trim().isNotEmpty) 'ackName': _ackName.text.trim(),
          if (_ackDesignation.text.trim().isNotEmpty)
            'ackDesignation': _ackDesignation.text.trim(),
          if (fix != null) ...fix.toJson(),
          'geofenceOverridden': needsOverride,
        },
      );

      await _uploadPhotos(api);

      // Keep tracking the route while the run continues; stop once delivered.
      if (widget.stage == Stage.submitReportToPoint) {
        await location.stopTracking();
      } else {
        await location.startTracking(widget.sample.id);
      }

      if (!mounted) return;
      navigator.pop(true);
      messenger.showSnackBar(
        SnackBar(content: Text('${widget.stage.label} recorded')),
      );
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _uploadPhotos(ApiClient api) async {
    final stage = widget.stage.wire;
    final id = widget.sample.id;

    if (_boxPhoto != null) {
      await api.uploadBytes(
        '/transport/samples/$id/photos/box?stage=$stage',
        files: [_boxPhoto!],
      );
    }
    if (_needsSignature && _signature.isNotEmpty) {
      final bytes = await _signedPanelBytes();
      if (bytes != null) {
        await api.uploadBytes(
          '/transport/samples/$id/photos/signature?stage=$stage',
          files: [UploadFile('signature.png', bytes)],
        );
      }
    }
  }

  /// Snapshot of the signature pad and its timestamp, as one image.
  Future<Uint8List?> _signedPanelBytes() async {
    final boundary = _signatureBoundary.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary) {
      // Fall back to the plain signature rather than losing it entirely.
      return _signature.toPngBytes();
    }
    final image = await boundary.toImage(pixelRatio: 2.5);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  }

  @override
  Widget build(BuildContext context) {
    final a = _arrival;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.stage.label),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(18),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Text(
                widget.site?.name ?? widget.sample.qrCode,
                // Sits on the blue bar now, so it needs light ink.
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
            ),
          ),
        ),
      ),
      // The sheet is light; without a matching backdrop the action bar would
      // float on blue and stop reading as a button.
      bottomNavigationBar: Container(
        color: AppColors.canvas,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: FilledButton(
              onPressed: _saving ? null : () => _save(),
              child: _saving
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Text('Record ${widget.stage.label.toLowerCase()}'),
            ),
          ),
        ),
      ),
      backgroundColor: AppColors.accent,
      body: SheetBody(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Location verdict comes first: it is the evidence this stage rests on.
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    if (_checking)
                      const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      Icon(
                        a == null
                            ? Icons.my_location
                            : a.withinRange
                            ? Icons.verified
                            : Icons.error_outline,
                        color: a == null
                            ? AppColors.inkFaint
                            : a.withinRange
                            ? AppColors.ok
                            : AppColors.warn,
                      ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _checking
                                ? 'Checking your location…'
                                : a?.message ?? 'Location not checked',
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppColors.ink,
                            ),
                          ),
                          if (_fix != null && !_checking)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                'Accurate to ${_fix!.accuracyM.round()} m',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppColors.inkFaint,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: _checking ? null : _checkLocation,
                      icon: const Icon(Icons.refresh, size: 20),
                    ),
                  ],
                ),
              ),
            ),

            if (_error != null) ...[
              const SizedBox(height: 12),
              ErrorNote(_error!, onRetry: _checkLocation),
            ],

            const SizedBox(height: 22),
            const SectionHeader('Position'),
            // Replaces the old odometer photo. A photo of a dial proves a number
            // was displayed, not where the courier was; the fix below is what the
            // server actually checks and what the distance is billed from.
            _FixDetails(
              fix: _fix,
              arrival: a,
              onRecheck: _checking ? null : _checkLocation,
            ),

            const SizedBox(height: 22),
            const SectionHeader('Odometer'),
            TextField(
              controller: _odometer,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Reading',
                suffixText: 'KM',
                helperText: 'Cross-check only — distance is measured by GPS.',
                helperMaxLines: 2,
              ),
            ),

            if (_needsTemperature) ...[
              const SizedBox(height: 22),
              const SectionHeader('Sample box'),
              _PhotoTile(
                label: 'Photo of the sample box',
                file: _boxPhoto,
                onTap: () async {
                  final f = await _capture('Crop sample box');
                  if (f != null) setState(() => _boxPhoto = f);
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _temperature,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Temperature',
                  suffixText: '°C',
                  helperText: 'Cold-chain reading from the box.',
                ),
              ),
            ],

            if (_needsSignature) ...[
              const SizedBox(height: 22),
              SectionHeader(
                widget.stage == Stage.submitToLab
                    ? 'Lab technician acknowledgement'
                    : 'Receiver acknowledgement',
              ),
              TextField(
                controller: _ackName,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Name'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _ackDesignation,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Designation'),
              ),
              const SizedBox(height: 12),
              RepaintBoundary(
                key: _signatureBoundary,
                child: Container(
                  height: 190,
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border.all(color: AppColors.line),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: Signature(
                          controller: _signature,
                          backgroundColor: AppColors.surface,
                        ),
                      ),
                      // Bottom-right, inside the pad — where the old app printed
                      // it, and captured with the strokes so the two cannot be
                      // separated afterwards.
                      Positioned(
                        right: 10,
                        bottom: 8,
                        child: Text(
                          DateFormat('dd-MM-yyyy  hh:mm a').format(_now),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.inkSoft,
                            fontFeatures: [ui.FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => setState(() => _signature.clear()),
                  icon: const Icon(Icons.undo, size: 16),
                  label: const Text('Clear signature'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The live fix this stage will be recorded with: the numbers the server checks.
class _FixDetails extends StatelessWidget {
  const _FixDetails({required this.fix, required this.arrival, this.onRecheck});

  final Fix? fix;
  final ArrivalResult? arrival;
  final VoidCallback? onRecheck;

  @override
  Widget build(BuildContext context) {
    if (fix == null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  'Waiting for a location fix…',
                  style: TextStyle(color: AppColors.inkSoft, fontSize: 14),
                ),
              ),
              if (onRecheck != null)
                TextButton(onPressed: onRecheck, child: const Text('Retry')),
            ],
          ),
        ),
      );
    }

    final f = fix!;
    final rows = <List<String>>[
      [
        'Coordinates',
        '${f.latitude.toStringAsFixed(5)}, ${f.longitude.toStringAsFixed(5)}',
      ],
      ['Accuracy', '±${f.accuracyM.round()} m'],
      if (arrival?.distanceM != null)
        ['Distance to site', '${arrival!.distanceM} m'],
      if (arrival != null && arrival!.siteHasLocation == false)
        ['This site', 'No location on file — this fix will set it'],
      ['Taken', TimeOfDay.fromDateTime(f.capturedAt.toLocal()).format(context)],
    ];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final r in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 118,
                      child: Text(
                        r[0],
                        style: const TextStyle(
                          color: AppColors.inkFaint,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        r[1],
                        style: const TextStyle(
                          color: AppColors.ink,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: onRecheck,
                icon: const Icon(Icons.my_location, size: 16),
                label: const Text('Check my location again'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PhotoTile extends StatelessWidget {
  const _PhotoTile({
    required this.label,
    required this.file,
    required this.onTap,
  });

  final String label;
  final UploadFile? file;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: file == null ? 92 : 190,
        decoration: BoxDecoration(
          color: AppColors.muted,
          border: Border.all(
            color: file == null ? AppColors.line : AppColors.accent,
          ),
          borderRadius: BorderRadius.circular(10),
        ),
        clipBehavior: Clip.antiAlias,
        child: file == null
            ? Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.photo_camera_outlined,
                    color: AppColors.inkFaint,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.inkSoft,
                    ),
                  ),
                ],
              )
            : Image.memory(
                file!.bytes,
                fit: BoxFit.cover,
                width: double.infinity,
              ),
      ),
    );
  }
}
