import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../core/qr_label.dart';
import 'collect_screen.dart';
import 'sample_detail_screen.dart';

/// Scans a sample QR. A code already in the system opens that run; a new one
/// starts the "add sample details" flow.
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _handling = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _handle(String rawCode) async {
    if (_handling) return;

    // Reject anything that is not an MJK label before going near the network.
    // The scanner reads whatever is in front of it — a parcel barcode, a UPI
    // code, a biscuit packet — and none of those should open a new sample.
    final code = normaliseLabel(rawCode);
    if (!isMjkLabel(code)) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('That is not an MJK sample label. Scan the sticker '
                'on the sample box.'),
          ),
        );
      return;
    }

    setState(() => _handling = true);

    // Capture navigation handles up front — everything below is asynchronous.
    final api = context.read<ApiClient>();
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    await _controller.stop();

    try {
      // An existing code means the run is already under way.
      final json = await api.get('/transport/samples/by-qr/$code')
          as Map<String, dynamic>;
      if (!mounted) return;
      await navigator.pushReplacement(
        MaterialPageRoute(
          builder: (_) => SampleDetailScreen(sampleId: Sample.fromJson(json).id),
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.statusCode == 404) {
        // Unknown code: this is a new sample, so collect its details.
        await navigator.pushReplacement(
          MaterialPageRoute(builder: (_) => CollectScreen(qrCode: code)),
        );
      } else {
        messenger.showSnackBar(SnackBar(content: Text(e.message)));
        if (mounted) {
          setState(() => _handling = false);
          await _controller.start();
        }
      }
    }
  }

  Future<void> _enterManually() async {
    final controller = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Enter the sample code'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          autocorrect: false,
          decoration: const InputDecoration(hintText: 'e.g. MJK0009Jul23'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            style: FilledButton.styleFrom(minimumSize: const Size(90, 42)),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (code != null && code.isNotEmpty) await _handle(code);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Scan sample'),
        actions: [
          IconButton(
            icon: const Icon(Icons.flash_on),
            onPressed: () => _controller.toggleTorch(),
          ),
        ],
      ),
      body: Stack(
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: (capture) {
              final code = capture.barcodes.firstOrNull?.rawValue;
              if (code != null && code.isNotEmpty) _handle(code);
            },
          ),
          // Aiming frame
          Center(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white70, width: 2),
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
          if (_handling)
            const ColoredBox(
              color: Colors.black54,
              child: Center(
                child: CircularProgressIndicator(color: Colors.white),
              ),
            ),
          Positioned(
            left: 20,
            right: 20,
            bottom: 32,
            child: Column(
              children: [
                const Text(
                  'Point the camera at the sample QR code',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white70, fontSize: 13),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _enterManually,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white38),
                  ),
                  icon: const Icon(Icons.keyboard, size: 18),
                  label: const Text('Enter code manually'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
