import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/label_pool.dart';
import '../core/models.dart';
import '../core/qr_label.dart';
import 'collect_screen.dart';
import 'sample_detail_screen.dart';

/// Scans sample labels. A label already in the system opens that run; a new one
/// starts the "add sample details" flow.
///
/// One patient can have several specimens, and the NGO's series prints a
/// separate label per tube — up to six sharing one serial. So the scanner
/// collects a list rather than acting on the first read: the rider scans every
/// tube they are about to collect, checks the list, then continues once.
///
/// The list is deliberately editable instead of a fixed "scan all six" gate.
/// Which tubes a patient gives is not known in advance, a scan can misfire, and
/// a rider who cannot undo one would have to abandon the collection.
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  /// Quiet beat after a tube is taken, during which nothing is read at all.
  ///
  /// This is what paces the rider. One sweep of the camera across a box of
  /// tubes used to stack several of them in under a second — faster than
  /// anyone can look up and see what landed — so now a tube is taken,
  /// announced, and the scanner deliberately goes deaf for a moment.
  ///
  /// Tunable on purpose: this is a feel, and the right number comes from a
  /// phone in a rider's hand, not from reasoning about it here.
  static const _acceptCooldown = Duration(seconds: 2);

  /// Deliberately `normal` and not `noDuplicates`.
  ///
  /// `noDuplicates` suppresses a code until a *different* one is seen, which
  /// breaks removing a tube and scanning it again — the camera would simply
  /// ignore the label and look broken. `normal` throttles by time instead, and
  /// duplicates are rejected here where the scan list knows what it holds.
  ///
  /// `detectionTimeoutMs` is **not** the knob for slowing scanning down, which
  /// its name rather invites you to believe. On Android it gates *frame
  /// analysis* and is re-armed on every analysed frame whether a barcode was in
  /// it or not (`MobileScanner.kt`, `scannerTimeout`), so raising it makes the
  /// camera *look* less often: a rider lining a small sticker up on a curved
  /// tube would hold still through a dead second per attempt. Acquisition stays
  /// quick here and [_acceptCooldown] does the pacing instead.
  final _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    detectionTimeoutMs: 400,
  );
  bool _handling = false;

  /// Tubes accepted so far, in scan order. All share one serial.
  final List<EtbicLabel> _scanned = [];

  /// Suppresses the repeat reads `normal` produces while a rider holds the
  /// camera over one label, so a rejection is said once rather than strobed.
  String? _lastSeen;
  DateTime? _lastSeenAt;

  bool _isRepeatRead(String code) {
    final at = _lastSeenAt;
    final repeat = code == _lastSeen &&
        at != null &&
        DateTime.now().difference(at) < const Duration(milliseconds: 1500);
    _lastSeen = code;
    _lastSeenAt = DateTime.now();
    return repeat;
  }

  /// When the last tube was taken, and the timer that ends the quiet beat.
  DateTime? _acceptedAt;
  Timer? _cooldownTimer;

  bool get _coolingDown {
    final at = _acceptedAt;
    return at != null && DateTime.now().difference(at) < _acceptCooldown;
  }

  /// Takes a tube into the list, tells the rider, and goes quiet for a beat.
  ///
  /// Every accepted scan comes through here. Success used to be the one outcome
  /// that said nothing at all — every rejection called [_say], while a tube
  /// that landed did so silently — so a rider had no way to tell a read from a
  /// miss without looking away from the tubes in their hand.
  void _accept(EtbicLabel tube, {String? note}) {
    // Felt, not just seen: the phone is held out over a box and the rider is
    // looking at the tube, not at the screen.
    HapticFeedback.mediumImpact();
    _acceptedAt = DateTime.now();
    _cooldownTimer?.cancel();
    // Rebuild when the beat ends, so the frame stops showing the hold.
    _cooldownTimer = Timer(_acceptCooldown, () {
      if (mounted) setState(() {});
    });
    setState(() => _scanned.add(tube));
    _say(note ?? 'Added — ${_tubeName(tube)}. ${_scanned.length} scanned.');
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _say(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _handle(String rawCode) async {
    if (_handling) return;
    // A tube was just taken and announced. Ignore the scene entirely for the
    // beat that follows, so one sweep across the box cannot stack a second tube
    // before the rider has registered the first.
    if (_coolingDown) return;

    // Reject anything that is not one of ours before going near the network.
    // The scanner reads whatever is in front of it — a parcel barcode, a UPI
    // code, a biscuit packet — and none of those should open a new sample.
    final code = normaliseLabel(rawCode);
    if (_isRepeatRead(code)) return;
    final tube = parseEtbic(code);

    if (tube == null) {
      if (!isMjkLabel(code)) {
        _say('That is not a sample label. Scan the label on the tube.');
        return;
      }
      // A legacy MJK sticker. It identifies the whole sample on its own, so it
      // cannot be mixed into a set of tubes.
      if (_scanned.isNotEmpty) {
        _say('That is an old MJK sticker. Finish these tubes first.');
        return;
      }
      await _openOrCollect(code, const []);
      return;
    }

    // Same tube twice is the normal consequence of a rider sweeping the camera
    // back over the box. Nothing is wrong, so say so quietly and move on.
    if (_scanned.any((l) => l.code == tube.code)) {
      _say('Already scanned — ${_tubeName(tube)}.');
      return;
    }

    // The serial is the patient. Two serials in one set would file one child's
    // results under another's name, which is the worst thing this screen could
    // be allowed to do.
    if (_scanned.isNotEmpty && tube.serial != _scanned.first.serial) {
      _say('That label belongs to a different patient '
          '(${tube.serial}). Check the serial numbers match.');
      return;
    }

    // Was this label ever issued? An ETBIC code has no checksum, so the cached
    // pool is the only thing that can answer, and answering here means a wrong
    // tube is caught while the rider is still standing with the patient.
    //
    // An absent pool is not a rejection. A device that has never synced, or a
    // city the NGO added after this build, must not stop a collection -- the
    // server checks again at submit.
    // Cache only, never a fetch: a scan must not wait on the network, and a
    // fetch here would let a second tube slip past the guard below while the
    // first was still in flight. The home screen keeps the pools current.
    final pool = await LabelPoolStore.instance.load(tube.cityCode);
    if (!mounted) return;
    if (pool != null && !pool.knows(tube.serial)) {
      _say('That label is not part of the issued series. '
          'Check you scanned an NGO tube label.');
      return;
    }

    if (_scanned.isEmpty) {
      // First tube decides whether this patient is already in the system. Only
      // worth asking once — the rest of the set shares the same serial.
      await _openOrCollect(tube.serial, [tube], pool: pool);
      return;
    }

    _accept(tube);
  }

  /// Opens the existing run for this identity, or starts a new collection.
  ///
  /// [first] is empty for a legacy MJK sticker; for the NGO series it is the
  /// tube that was just scanned, which is kept if the sample turns out to be new.
  Future<void> _openOrCollect(
    String identity,
    List<EtbicLabel> first, {
    LabelPool? pool,
  }) async {
    setState(() => _handling = true);

    // Capture navigation handles up front — everything below is asynchronous.
    final api = context.read<ApiClient>();
    final navigator = Navigator.of(context);
    await _controller.stop();

    try {
      // An existing identity means the run is already under way. Encoded, not
      // interpolated: an NGO serial contains slashes and raw they would split
      // into extra path segments and 404 instead of reaching the handler.
      final json = await api
              .get('/transport/samples/by-qr/${Uri.encodeComponent(identity)}')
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
        if (first.isEmpty) {
          // Legacy sticker: it is the whole sample, so go straight on.
          await navigator.pushReplacement(
            MaterialPageRoute(builder: (_) => CollectScreen(qrCode: identity)),
          );
          return;
        }
        // New patient. Keep the tube and stay here so the rider can scan the
        // rest of the set before filling anything in.
        setState(() => _handling = false);
        _accept(first.first);
        await _controller.start();
      } else if (e.statusCode == 0 && first.isNotEmpty) {
        // Unreachable, but the cached pool can stand in. If it issued this
        // serial and had not seen it claimed, let the rider collect -- the
        // server decides for real at submit, and refusing here would strand a
        // rider with a patient in front of them and no signal.
        await _continueOffline(first.first, pool, e.message);
      } else {
        _say(e.message);
        await _resumeScanning();
      }
    } on TimeoutException {
      // `_send` times out at 30s without translating it, so this would
      // otherwise escape and leave the spinner up for good.
      if (!mounted) return;
      if (first.isNotEmpty) {
        await _continueOffline(
            first.first, pool, 'The server is not responding.');
      } else {
        _say('The server is not responding. Try again.');
        await _resumeScanning();
      }
    }
  }

  /// Accepts a first tube without the server's verdict, when the cached pool
  /// vouches for it.
  Future<void> _continueOffline(
    EtbicLabel tube,
    LabelPool? pool,
    String reason,
  ) async {
    if (pool == null || !pool.knows(tube.serial)) {
      // Nothing local to go on: this device has never synced this city, so
      // there is no way to tell an issued label from an invented one.
      _say('$reason This label cannot be checked offline yet.');
      await _resumeScanning();
      return;
    }
    if (pool.isUsed(tube.serial)) {
      _say('That label was already used for another sample.');
      await _resumeScanning();
      return;
    }
    setState(() => _handling = false);
    _accept(
      tube,
      note: 'Added — ${_tubeName(tube)}. Working offline — this will be saved '
          'when you have signal.',
    );
    await _controller.start();
  }

  Future<void> _resumeScanning() async {
    if (!mounted) return;
    setState(() => _handling = false);
    await _controller.start();
  }

  /// `Stool`, `Tongue swab 2`, `Sputum / GA / GL` — what is printed on the tube,
  /// in words, so a rider checking the list is not reading codes.
  String _tubeName(EtbicLabel l) => switch (l.specimenKind) {
        'STOOL' => 'Stool',
        'SPUTUM' => 'Sputum / GA / GL',
        final k when k.startsWith('SWAB_') => 'Tongue swab ${k.substring(5)}',
        final k => k,
      };

  /// The sticker's group mark, or a plain tick for a tube that has no group.
  ///
  /// Nothing in the ETBIC series is ungrouped, so the fallback is for a kind the
  /// NGO adds later: a new suffix should show up as an unmarked row rather than
  /// crash a rider mid-collection.
  Widget _leadingFor(EtbicLabel label) {
    final group = groupForSpecimen(label.specimenKind);
    if (group == null) {
      return const Icon(Icons.check_circle,
          color: Colors.lightGreenAccent, size: 18);
    }
    return _GroupMark(group);
  }

  void _remove(EtbicLabel label) {
    // Clear the repeat-read guard and the quiet beat so the rider can scan this
    // same tube straight back in. Removing one is usually the prelude to
    // re-scanning it, and being held off afterwards would read as a fault.
    _lastSeen = null;
    _lastSeenAt = null;
    _acceptedAt = null;
    _cooldownTimer?.cancel();
    setState(() => _scanned.remove(label));
  }

  void _continue() {
    if (_scanned.isEmpty) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => CollectScreen(
          qrCode: _scanned.first.serial,
          labelCodes: _scanned.map((l) => l.code).toList(),
        ),
      ),
    );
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
          decoration: const InputDecoration(
            hintText: 'e.g. 0001-ETBIC-MUM/ST/2026',
          ),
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

  /// What has been scanned, with a way out of each.
  ///
  /// Capped in height and scrollable: six tubes plus the buttons must not push
  /// the camera preview off a short screen.
  Widget _scanList() {
    return Container(
      constraints: const BoxConstraints(maxHeight: 190),
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white24),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Row(
              children: [
                const Icon(Icons.person, size: 15, color: Colors.white54),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _scanned.first.serial,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
              ],
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              children: [
                for (final l in _scanned)
                  ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    leading: _leadingFor(l),
                    title: Text(
                      _tubeName(l),
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.close,
                          color: Colors.white54, size: 18),
                      tooltip: 'Remove',
                      onPressed: () => _remove(l),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(_scanned.isEmpty
            ? 'Scan sample'
            : 'Scan tubes (${_scanned.length})'),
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
          // Aiming frame. Goes green and shows a tick for the beat after a
          // tube is taken: the pause is deliberate, and with nothing on screen
          // to account for it a rider already aiming at the next tube would
          // read the silence as a scanner that had stopped working.
          Center(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                border: Border.all(
                  color:
                      _coolingDown ? Colors.lightGreenAccent : Colors.white70,
                  width: _coolingDown ? 4 : 2,
                ),
                borderRadius: BorderRadius.circular(16),
              ),
              child: _coolingDown
                  ? const Center(
                      child: Icon(
                        Icons.check_circle,
                        color: Colors.lightGreenAccent,
                        size: 64,
                      ),
                    )
                  : null,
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
                if (_scanned.isNotEmpty) _scanList(),
                Text(
                  _scanned.isEmpty
                      ? 'Point the camera at the label on the tube'
                      : 'Scan the next tube, or continue',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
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
                if (_scanned.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  FilledButton(
                    onPressed: _continue,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(46),
                    ),
                    child: Text('Continue with ${_scanned.length} '
                        '${_scanned.length == 1 ? "tube" : "tubes"}'),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The sticker's group mark, drawn to match the band the admin panel prints.
///
/// A `CustomPainter` rather than `●▲■◆` in a `Text`: the rider's whole job here
/// is to see that the shape on screen is the shape in their hand, and that only
/// holds if both are the same geometry — not whichever glyphs a cheap handset's
/// font happens to carry, or a tofu box if it carries none.
///
/// Black on white, like the paper, rather than themed to the app.
class _GroupMark extends StatelessWidget {
  const _GroupMark(this.group);

  /// Matches the scan list's row height; the tick it replaced was 18.
  static const _size = 22.0;

  final TubeGroup group;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: _size,
      height: _size,
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: Colors.white30),
      ),
      child: CustomPaint(painter: _GroupMarkPainter(group)),
    );
  }
}

class _GroupMarkPainter extends CustomPainter {
  const _GroupMarkPainter(this.group);

  final TubeGroup group;

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()..color = Colors.white;
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width * 0.29;

    switch (group) {
      case TubeGroup.stool:
        canvas.drawCircle(c, r, fill);
      case TubeGroup.swab12:
        // Sat slightly low so the triangle reads as centred rather than
        // top-heavy, which is how an exact bounding box makes one look.
        canvas.drawPath(
          Path()
            ..moveTo(c.dx, c.dy - r * 1.1)
            ..lineTo(c.dx + r * 1.1, c.dy + r * 0.82)
            ..lineTo(c.dx - r * 1.1, c.dy + r * 0.82)
            ..close(),
          fill,
        );
      case TubeGroup.swab34:
        canvas.drawRect(
          Rect.fromCenter(center: c, width: r * 1.85, height: r * 1.85),
          fill,
        );
      case TubeGroup.sputum:
        canvas.drawPath(
          Path()
            ..moveTo(c.dx, c.dy - r * 1.25)
            ..lineTo(c.dx + r * 1.25, c.dy)
            ..lineTo(c.dx, c.dy + r * 1.25)
            ..lineTo(c.dx - r * 1.25, c.dy)
            ..close(),
          fill,
        );
    }
  }

  @override
  bool shouldRepaint(_GroupMarkPainter old) => old.group != group;
}
