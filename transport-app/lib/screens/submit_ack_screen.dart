import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:signature/signature.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../core/submit_draft.dart';
import '../theme.dart';
import '../widgets/common.dart';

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
  String? _error;

  // Resume tracking: leg done and photos done tracked separately so a failed
  // photo upload on retry doesn't re-POST the leg (which would 409).
  final Set<String> _legDone = {};
  final Set<String> _submitted = {};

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
      setState(() => _error = 'Enter the lab technician name.');
      return;
    }
    if (_signature.isEmpty) {
      setState(() => _error = 'Take the signature.');
      return;
    }

    setState(() { _saving = true; _error = null; });

    try {
      final api = context.read<ApiClient>();
      final d = widget.draft;

      // The signature is drawn on a white canvas and uploaded as-is: a GPS/time
      // stamp over the strokes only makes it unreadable, and the leg it belongs
      // to already records the location and time.
      final signedBytes = await _signature.toPngBytes();

      for (final sample in widget.samples) {
        if (_submitted.contains(sample.id)) continue;

        if (!_legDone.contains(sample.id)) {
          await api.post('/transport/samples/${sample.id}/legs', body: {
            'stage': 'SUBMIT_TO_LAB',
            if (d.temperatureC != null) 'temperatureC': d.temperatureC,
            'latitude': d.fix.latitude,
            'longitude': d.fix.longitude,
            'accuracyM': d.fix.accuracyM,
            'capturedAt': d.fix.capturedAt.toUtc().toIso8601String(),
            'isMocked': d.fix.isMocked,
            'ackName': _facultyName.text.trim(),
            'ackDesignation': 'Lab Technician',
            'geofenceOverridden': d.geofenceOverridden,
          });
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
      // Back to home so the counter refreshes.
      Navigator.of(context).popUntil((route) => route.isFirst);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${_submitted.length} sample'
            '${_submitted.length == 1 ? '' : 's'} submitted to ${d.lab.name}.',
          ),
        ),
      );
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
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
            child: _saving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white))
                : Text('Submit ${widget.samples.length} sample'
                    '${widget.samples.length == 1 ? '' : 's'}'),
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
            decoration: const InputDecoration(
              labelText: 'Full name *',
              helperText: 'The person at the lab receiving these samples.',
            ),
            onChanged: (_) => setState(() {}),
          ),

          const SizedBox(height: 22),
          const SectionHeader('Signature'),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Stack(
              children: [
                Signature(
                  controller: _signature,
                  height: 190,
                  backgroundColor: Colors.black,
                ),
                Positioned(
                  left: 12,
                  bottom: 10,
                  child: IgnorePointer(
                    child: Text(
                      DateFormat('d MMM yyyy, h:mm:ss a').format(_now),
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
              onPressed: () { _signature.clear(); setState(() {}); },
              child: const Text('Clear'),
            ),
          ),

          if (_error != null) ...[
            const SizedBox(height: 16),
            ErrorNote(_error!),
          ],
        ],
      ),
    );
  }
}
