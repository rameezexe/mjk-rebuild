import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:signature/signature.dart';

import '../theme.dart';

/// A signature taken on its own, to replace one that never reached the server.
///
/// The collection and the lab hand-over both upload the signature after the
/// stage is recorded, so a drop in signal at that moment leaves the stage
/// saved and the signature lost. This is how it gets put back, when the signer
/// can be asked again.
///
/// Pops with the PNG bytes, or null if the rider backs out. The pad matches the
/// ones in the collection screens: white on black, stamped with the moment.
class SignatureCaptureScreen extends StatefulWidget {
  const SignatureCaptureScreen({super.key, required this.title});

  /// e.g. "Signature — Collect from point".
  final String title;

  static Future<Uint8List?> open(BuildContext context, String title) =>
      Navigator.of(context).push<Uint8List>(
        MaterialPageRoute(
          builder: (_) => SignatureCaptureScreen(title: title),
        ),
      );

  @override
  State<SignatureCaptureScreen> createState() => _SignatureCaptureScreenState();
}

class _SignatureCaptureScreenState extends State<SignatureCaptureScreen> {
  final _pad = SignatureController(
    penStrokeWidth: 2.8,
    penColor: Colors.white,
    exportBackgroundColor: Colors.black,
    exportPenColor: Colors.white,
  );
  final _openedAt = DateTime.now();

  @override
  void dispose() {
    _pad.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_pad.isEmpty) return;
    final bytes = await _pad.toPngBytes();
    if (mounted) Navigator.of(context).pop(bytes);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: ListenableBuilder(
              listenable: _pad,
              builder: (context, _) => FilledButton(
                onPressed: _pad.isEmpty ? null : _save,
                child: const Text('Save signature'),
              ),
            ),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Ask the same person who signed at the time to sign again.',
              style: TextStyle(fontSize: 13, color: AppColors.inkSoft),
            ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                children: [
                  Signature(
                    controller: _pad,
                    height: 220,
                    backgroundColor: Colors.black,
                  ),
                  Positioned(
                    left: 12,
                    bottom: 10,
                    child: IgnorePointer(
                      child: Text(
                        DateFormat('d MMM yyyy, h:mm a').format(_openedAt),
                        style: const TextStyle(
                          fontSize: 13,
                          color: Colors.white70,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _pad.clear,
                child: const Text('Clear'),
              ),
            ),
          ],
        ),
      );
}
