import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:signature/signature.dart';

import '../core/api_client.dart';
import '../core/location.dart';
import '../core/models.dart';
import '../core/name_rules.dart';
import '../core/submit_draft.dart';
import '../theme.dart';
import '../widgets/collection_steps.dart';
import '../widgets/common.dart';
import '../widgets/signature_board.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Step 3 — lab technician name + signature
// ─────────────────────────────────────────────────────────────────────────────

class SubmitAckScreen extends StatefulWidget {
  const SubmitAckScreen({
    super.key,
    required this.draft,
    required this.samples,
    required this.ticked,
  });

  final SubmitDraft draft;
  final List<Sample> samples;
  final Map<String, Set<String>> ticked;

  @override
  State<SubmitAckScreen> createState() => _SubmitAckScreenState();
}

class _SubmitAckScreenState extends State<SubmitAckScreen> {
  final _facultyName = TextEditingController();
  final _signature = SignatureController(
    penStrokeWidth: 2.8,
    penColor: Colors.white,
    exportBackgroundColor: Colors.black,
    exportPenColor: Colors.white,
  );

  Timer? _clock;
  DateTime _now = DateTime.now();
  bool _saving = false;

  /// The hand-over went through; the button says so while the confirmation
  /// is up.
  bool _saved = false;

  // Resume tracking: leg done and photos done tracked separately so a failed
  // photo upload on retry doesn't re-POST the leg (which would 409).
  final Set<String> _legDone = {};
  final Set<String> _submitted = {};

  /// Samples not yet handed over. After a failure partway through a batch,
  /// Submit sends only these (B6).
  int get _remaining => widget.samples.length - _submitted.length;

  /// The rider answered "Record anyway" when the server could not confirm
  /// their location. Held for the rest of this hand-over: every sample in it
  /// was handed over at the same place, from the same fix.
  bool _overrideTaken = false;

  /// How long a position is reused before the hand-over asks for a new one.
  /// Under the server's two-minute freshness rule with room for the save to
  /// travel: a fix that is 100 s old when sent is 125 s old when judged.
  static const _reuseFixFor = Duration(seconds: 90);

  /// The position hand-overs are being sent with. Starts as the check-in fix
  /// and is replaced only when it gets old -- see [_positionNow].
  late Fix _fix = widget.draft.fix;

  /// GPS failed once during this attempt. Not asked again until the next
  /// tap: indoors it will fail again, and each try costs the rider 15 s.
  bool _gpsGaveUp = false;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    _facultyName.dispose();
    _signature.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_facultyName.text.trim().isEmpty) {
      await showMissingDialog(context, 'Enter the lab technician name.');
      return;
    }
    if (nameHasDigits(_facultyName.text)) {
      await showMissingDialog(
        context,
        'The lab technician name cannot contain numbers.',
      );
      return;
    }
    if (_signature.isEmpty) {
      await showMissingDialog(context, 'Take the signature.');
      return;
    }

    setState(() => _saving = true);

    var retry = false;
    try {
      final api = context.read<ApiClient>();
      final gps = context.read<LocationService>();
      final d = widget.draft;
      _gpsGaveUp = false;

      // The signature is drawn on a white canvas and uploaded as-is: a GPS/time
      // stamp over the strokes only makes it unreadable, and the leg it belongs
      // to already records the location and time.
      final signedBytes = await _signature.toPngBytes();

      for (final sample in widget.samples) {
        if (_submitted.contains(sample.id)) continue;
        // Rebuilds the button's "Handing over 2 of 3…" (B6).
        if (!mounted) return;
        setState(() {});

        if (!_legDone.contains(sample.id)) {
          // Asked per sample, not once per batch: twenty samples on weak
          // signal can outlast the two-minute rule partway through.
          final fix = await _positionNow(gps);
          if (!mounted) return;
          try {
            await _postLabLeg(api, sample.id, d, fix);
          } on ApiException catch (e) {
            // BUG-9: the server recorded this hand-over but the reply was lost
            // to weak signal. Another rider cannot get here -- the server
            // answers them 403 before it looks at stages -- so "already
            // recorded" is this rider's own earlier tap. Without this one such
            // sample blocked every sample after it in the batch, for good.
            if (e.statusCode != 409) rethrow;
          }
          _legDone.add(sample.id);
        }

        if (d.boxPhoto != null) {
          await api.uploadBytes(
            '/transport/samples/${sample.id}/photos/box'
            '?stage=SUBMIT_TO_LAB',
            files: [d.boxPhoto!],
          );
        }

        if (signedBytes != null) {
          await api.uploadBytes(
            '/transport/samples/${sample.id}/photos/signature'
            '?stage=SUBMIT_TO_LAB',
            files: [UploadFile('signature.png', signedBytes)],
          );
        }

        _submitted.add(sample.id);
      }

      if (!mounted) return;
      // Acknowledge before popping: a snackbar on the home screen was too easy
      // to miss, and riders need to see that the handover actually went through.
      setState(() => _saved = true);
      final n = _submitted.length;
      await showThankYouDialog(
        context,
        '$n ${n == 1 ? 'sample' : 'samples'} handed over',
        'Handed over to ${d.lab.name}.',
      );
      if (!mounted) return;
      // Back to home so the counter refreshes.
      Navigator.of(context).popUntil((route) => route.isFirst);
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.code == 'LOCATION_UNVERIFIED' && !_overrideTaken) {
        // The server's own check failed -- a fix too vague, too old, or
        // jumping -- even though the check-in screen let the rider through.
        // They are standing at the lab with the box; give them the way on
        // that the message used to promise and the app never had.
        retry = await _askRecordAnyway(e.message);
      } else {
        // Say what did go through: Submit again sends only the rest, and the
        // rider should not think the whole batch has to be redone (B6).
        final done = _submitted.length;
        final total = widget.samples.length;
        await showErrorDialog(
          context,
          done == 0
              ? e.message
              : '${e.message}\n\n$done of $total ${done == 1 ? 'was' : 'were'} '
                  'handed over. Tap Submit to finish the rest.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (retry && mounted) {
      setState(() => _overrideTaken = true);
      await _submit();
    }
  }

  /// The position to send with the next hand-over (BUG-12).
  ///
  /// The check-in fix was taken before the rider ticked every tube and the
  /// technician signed, and the server refuses one older than two minutes, so
  /// on that fix alone almost every hand-over asked "Record anyway" and was
  /// stored as overridden -- which made the flag mean nothing to an admin.
  ///
  /// Reused while young, though, rather than replaced on every tap. A fresh
  /// reading taken deeper inside the lab can be far worse than the check-in
  /// one, and the server refuses anything wider than 150 m; always replacing
  /// it would flag a quick hand-over that the check-in fix would have passed.
  /// When GPS gives up, the last position is sent anyway: the server still
  /// judges it, and the rider can still record the hand-over.
  Future<Fix> _positionNow(LocationService gps) async {
    final age = DateTime.now().difference(_fix.capturedAt);
    if (age < _reuseFixFor || _gpsGaveUp) return _fix;
    try {
      _fix = await gps.currentFix(timeout: const Duration(seconds: 15));
    } catch (_) {
      _gpsGaveUp = true;
    }
    return _fix;
  }

  Future<void> _postLabLeg(
    ApiClient api,
    String sampleId,
    SubmitDraft d,
    Fix fix,
  ) =>
      api.post('/transport/samples/$sampleId/legs', body: {
        'stage': 'SUBMIT_TO_LAB',
        if (d.temperatureC != null) 'temperatureC': d.temperatureC,
        'latitude': fix.latitude,
        'longitude': fix.longitude,
        'accuracyM': fix.accuracyM,
        'capturedAt': fix.capturedAt.toUtc().toIso8601String(),
        'isMocked': fix.isMocked,
        'ackName': _facultyName.text.trim(),
        'ackDesignation': 'Lab Technician',
        'geofenceOverridden': d.geofenceOverridden || _overrideTaken,
      });

  Future<bool> _askRecordAnyway(String reason) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Location not confirmed'),
        content: Text(
          '$reason\n\nAre you at ${widget.draft.lab.name} now? If so, you can '
          'record the hand-over anyway. It will be marked as recorded without '
          'a location match.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Record anyway'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Sign-off — ${widget.samples.length} sample'
            '${widget.samples.length == 1 ? '' : 's'}'),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton(
            onPressed: _saving ? null : _submit,
            child: _saved
                ? const DoneButtonLabel('Handed over')
                : _saving
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white)),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          widget.samples.length == 1
                              ? 'Handing over…'
                              : 'Handing over '
                                  '${(_submitted.length + 1).clamp(1, widget.samples.length)}'
                                  ' of ${widget.samples.length}…',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  )
                : Text(_submitted.isEmpty
                    ? 'Submit ${widget.samples.length} sample'
                        '${widget.samples.length == 1 ? '' : 's'}'
                    : 'Submit the remaining $_remaining sample'
                        '${_remaining == 1 ? '' : 's'}'),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: ListTile(
              leading: const Icon(Icons.science_outlined, color: AppColors.accent),
              title: Text(widget.draft.lab.name),
              subtitle: Text(
                '${widget.samples.length} sample'
                '${widget.samples.length == 1 ? '' : 's'} being handed over',
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ),

          const SizedBox(height: 22),
          const SectionHeader('Lab Technician Name'),
          TextFormField(
            controller: _facultyName,
            textCapitalization: TextCapitalization.words,
            scrollPadding: fieldScrollPadding,
            decoration: const InputDecoration(
              labelText: 'Full name *',
              helperText: 'The person at the lab receiving these samples.',
            ),
            onChanged: (_) => setState(() {}),
          ),

          const SizedBox(height: 22),
          const SectionHeader('Signature'),
          SignatureBoard(
            controller: _signature,
            now: _now,
            label: null,
            onCleared: () => setState(() {}),
          ),
        ],
      ),
    );
  }
}
