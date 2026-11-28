import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/draft_store.dart';
import '../core/label_pool.dart';
import '../core/models.dart';
import '../core/qr_label.dart';
import '../theme.dart';
import '../widgets/common.dart';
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
  const ScanScreen({super.key, this.repeatFor, this.addTo, this.firstTube})
    : assert(repeatFor == null || addTo == null);

  /// A tube already checked and accepted before this screen opened, so the
  /// rider does not have to scan it twice. Set when "Collect it" switches the
  /// scanner into a repeat visit: that tube was the reason for the question,
  /// and it was dropped on the way over (A8).
  final EtbicLabel? firstTube;

  /// Set when the rider came here from a patient already on file, to collect
  /// another tube from the same sheet — stool on the first visit, a swab now.
  ///
  /// With it, the scanner stops asking the server who this patient is: the
  /// answer is already in hand. It also refuses any tube from another serial
  /// outright instead of offering to open that patient, because the rider came
  /// here for *this* child.
  final Sample? repeatFor;

  /// Set when the rider came here from a patient whose collection is in their
  /// bag right now, to add tubes they forgot to scan before saving.
  ///
  /// Unlike [repeatFor] nothing new is recorded about the trip: the tubes are
  /// attached to it (`POST samples/:id/tubes`) and the rider goes straight back
  /// to the record. The same mode is entered mid-scan when a tube's patient
  /// turns out to be in that state; see `_addTo` in the state.
  final Sample? addTo;

  bool get isRepeat => repeatFor != null;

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
  late final List<EtbicLabel> _scanned = [?widget.firstTube];

  /// The patient whose trip in progress these tubes are being added to, or
  /// null for any other scan. Held in state rather than read from the widget
  /// because a scan from the home screen can switch into this mode once the
  /// first tube's patient is looked up.
  late Sample? _addTo = widget.addTo;

  bool get _adding => _addTo != null;

  /// The patient this scan is for, when that is already known: a repeat visit
  /// or adding to a trip. Named from the start, not only once a wrong tube is
  /// refused (C4), and the new-patient wording is not used for either (C5).
  Sample? get _knownPatient => widget.repeatFor ?? _addTo;

  String get _kicker => _adding
      ? 'ADDING SAMPLES'
      : widget.isRepeat
      ? 'ANOTHER VISIT'
      : 'ONE QR FOR ONE SAMPLE';

  String get _emptyTitle => switch (_knownPatient) {
    final p? => p.patientName?.isNotEmpty == true ? p.patientName! : p.qrCode,
    null => 'Let’s start with the labels.',
  };

  String get _hint {
    final p = _knownPatient;
    if (p == null) {
      return 'Scan each sample for this patient. Check the list, then continue.';
    }
    final who = p.patientName?.isNotEmpty == true
        ? '${p.patientName} (${p.qrCode})'
        : p.qrCode;
    return _adding
        ? 'Scan the samples to add to $who.'
        : 'Scan this visit’s samples for $who.';
  }

  /// Suppresses the repeat reads `normal` produces while a rider holds the
  /// camera over one label, so a rejection is said once rather than strobed.
  String? _lastSeen;
  DateTime? _lastSeenAt;

  bool _isRepeatRead(String code) {
    final at = _lastSeenAt;
    final repeat =
        code == _lastSeen &&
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
    _show(
      note ?? 'Added — ${_tubeName(tube)}. ${_scanned.length} scanned.',
      _Tone.added,
    );
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _messageTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  /// What the scanner last said, shown on the camera picture (B3). It used to
  /// be one dark bar at the bottom for every outcome, so "belongs to a
  /// different patient" looked like "Added", and it covered Continue.
  _ScanMessage? _message;
  Timer? _messageTimer;

  void _show(String text, _Tone tone) {
    _messageTimer?.cancel();
    setState(() => _message = _ScanMessage(text, tone));
    // A refusal is the one the rider must read, so it stays longer. The next
    // scan replaces either.
    _messageTimer = Timer(
      tone == _Tone.refused
          ? const Duration(seconds: 6)
          : const Duration(seconds: 3),
      () {
        if (mounted) setState(() => _message = null);
      },
    );
  }

  /// Nothing was added. Felt as a long buzz, unlike the short tap of an add,
  /// because the rider is looking at the tube, not the screen.
  void _refuse(String message) {
    HapticFeedback.vibrate();
    _show(message, _Tone.refused);
  }

  /// Takes one camera frame's worth of barcodes, already limited to the white
  /// frame by the scan window (see [_scanWindowFor]).
  ///
  /// More than one of our labels in the frame is refused outright rather than
  /// resolved by taking the first. Held over a sticker sheet, "the first" is
  /// whichever label the decoder happened to finish first — on the walkthrough
  /// that recorded two other patients' rows and then added four tubes for a
  /// third, none of which the rider chose. Barcodes that are not ours (a
  /// parcel code on the box) do not count towards the limit.
  void _onDetect(BarcodeCapture capture) {
    if (_handling || _coolingDown) return;
    final codes = <String>{
      for (final b in capture.barcodes)
        if (b.rawValue case final raw? when raw.isNotEmpty) normaliseLabel(raw),
    };
    if (codes.isEmpty) return;
    final ours = codes
        .where((c) => parseEtbic(c) != null || isMjkLabel(c))
        .toList();
    if (ours.length > 1) {
      // Keyed on a sentinel so it is said once while the sheet stays in view,
      // not strobed on every frame.
      if (!_isRepeatRead(_multipleLabels)) {
        _refuse(
          'More than one label in the frame. '
          'Point at one sample at a time.',
        );
      }
      return;
    }
    _handle(ours.isNotEmpty ? ours.single : codes.first);
  }

  /// [_isRepeatRead] key for "several labels in view"; not a valid label.
  static const _multipleLabels = '\u0000multiple';

  /// The white frame, in the camera preview's own coordinates.
  ///
  /// Must match the frame drawn in [build] exactly: the scanner reads a label
  /// only when all four of its corners are inside this rectangle, so the frame
  /// on screen is a promise about what will be read.
  static const _frameWidth = 0.62;
  static const _frameHeight = 0.65;

  static Rect _scanWindowFor(Size preview) => Rect.fromCenter(
    center: preview.center(Offset.zero),
    width: preview.width * _frameWidth,
    height: preview.height * _frameHeight,
  );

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
        _refuse('That is not a sample label. Scan the QR code on the sample.');
        return;
      }
      // A legacy MJK sticker. It identifies the whole sample on its own, so it
      // cannot be mixed into a set of tubes.
      if (_adding) {
        _refuse(
          'That is an old MJK sticker, not a sample from this patient\'s sheet.',
        );
        return;
      }
      if (_scanned.isNotEmpty) {
        _refuse('That is an old MJK sticker. Finish these samples first.');
        return;
      }
      await _openOrCollect(code, const []);
      return;
    }

    // Same tube twice is the normal consequence of a rider sweeping the camera
    // back over the box. Nothing is wrong, so say so quietly and move on.
    if (_scanned.any((l) => l.code == tube.code)) {
      _show('Already scanned — ${_tubeName(tube)}.', _Tone.quiet);
      return;
    }

    // The serial is the patient. Two serials in one set would file one child's
    // results under another's name, which is the worst thing this screen could
    // be allowed to do.
    if (_scanned.isNotEmpty && tube.serial != _scanned.first.serial) {
      _refuse(
        'That label belongs to a different patient '
        '(${tube.serial}). Check the serial numbers match.',
      );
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
      _refuse(
        'That label is not part of the issued series. '
        'Check you scanned an NGO sample label.',
      );
      return;
    }

    // Collecting another tube for a known patient: the identity question is
    // already answered, so the only thing left to check is that the rider has
    // not picked up a different child's tube.
    final known = widget.repeatFor ?? _addTo;

    // An old `ST` sticker joining a set is always being collected, and the
    // server would refuse it only after the whole form (BUG-10). A first scan
    // is let through to the lookup below: it may be a tube already on file,
    // scanned to open the record, which is still a fine thing to do.
    if (isRetiredTube(tube) && (_scanned.isNotEmpty || known != null)) {
      _refuse(retiredTubeMessage);
      return;
    }

    if (known != null) {
      final patient = known;
      if (tube.serial != patient.qrCode) {
        _refuse(
          'That sample belongs to a different patient (${tube.serial}). '
          'This is ${patient.qrCode}.',
        );
        return;
      }
      if (patient.tubes.any((t) => t.code == tube.code)) {
        _refuse('${_tubeName(tube)} was already collected for this patient.');
        return;
      }
      _accept(tube);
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

    // An old `ST` sticker is only ever looked up here, never collected: one
    // already on this patient opens the record, and anything else is refused
    // before the form rather than by the server after it (BUG-10).
    final retired = first.isNotEmpty && isRetiredTube(first.first);

    // Capture navigation handles up front — everything below is asynchronous.
    final api = context.read<ApiClient>();
    final navigator = Navigator.of(context);
    await _controller.stop();

    try {
      // An existing identity means the run is already under way. Encoded, not
      // interpolated: an NGO serial contains slashes and raw they would split
      // into extra path segments and 404 instead of reaching the handler.
      final json =
          await api.get(
                '/transport/samples/by-qr/${Uri.encodeComponent(identity)}',
              )
              as Map<String, dynamic>;
      if (!mounted) return;
      final patient = Sample.fromJson(json);

      // The patient's collection is in a bag right now and this tube is not on
      // it: almost certainly the rest of the set, scanned after the first tube
      // was saved. Offered as an addition to that trip, not a new visit -- it
      // was handed over at the same door. Asked, because the rider may only be
      // looking the record up.
      final missed =
          first.isNotEmpty &&
          !retired &&
          patient.canAddTubeToCurrentTrip &&
          !patient.tubes.any((t) => t.code == first.first.code);
      if (missed) {
        final add = await _askAddToTrip(patient, first.first);
        if (!mounted) return;
        if (add) {
          setState(() {
            _addTo = patient;
            _handling = false;
          });
          _accept(first.first);
          await _controller.start();
          return;
        }
      }

      // The patient is on file and this tube has not been collected. That is a
      // repeat collection — stool last time, this tube now — and it is the
      // likeliest reason a rider is scanning a fresh tube from a sheet we have
      // seen before. Asked rather than assumed: they may equally have scanned
      // it to look the record up.
      final fresh =
          first.isNotEmpty &&
          !retired &&
          patient.canCollectAnotherTube &&
          !patient.tubes.any((t) => t.code == first.first.code);
      if (fresh) {
        final collect = await _askCollectAnother(patient, first.first);
        if (!mounted) return;
        if (collect) {
          setState(() => _handling = false);
          await navigator.pushReplacement(
            MaterialPageRoute(
              builder: (_) =>
                  ScanScreen(repeatFor: patient, firstTube: first.first),
            ),
          );
          return;
        }
      }

      if (!mounted) return;
      if (retired && !patient.tubes.any((t) => t.code == first.first.code)) {
        // Not this patient's tube, and not one that can be collected now.
        _refuse(retiredTubeMessage);
        await _resumeScanning();
        return;
      }
      await navigator.pushReplacement(
        MaterialPageRoute(
          builder: (_) => SampleDetailScreen(sampleId: patient.id),
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      if (retired && (e.statusCode == 404 || e.statusCode == 0)) {
        // No patient behind it, or no signal to find one: either way it would
        // be collected, and it cannot be.
        _refuse(retiredTubeMessage);
        await _resumeScanning();
      } else if (e.statusCode == 404) {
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
        _refuse(e.message);
        await _resumeScanning();
      }
    }
  }

  /// Asks whether a fresh tube on a known patient's sheet is being collected.
  ///
  /// Both answers are ordinary: a rider may be holding the tube, or may have
  /// scanned it to find the record. Defaulting either way would be wrong often
  /// enough to matter, and the question costs one tap.
  Future<bool> _askCollectAnother(Sample patient, EtbicLabel tube) async {
    final answer = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.replay, color: AppColors.accent, size: 30),
        title: Text(patient.patientName ?? 'Patient already on file'),
        content: Text(
          'This patient has already given '
          '${patient.tubes.length == 1 ? 'one sample' : '${patient.tubes.length} samples'}. '
          'Are you collecting ${_tubeName(tube)} now?',
          textAlign: TextAlign.center,
        ),
        actions: [
          _DialogChoices(
            no: 'Just open the record',
            yes: 'Collect it',
            onChoose: (v) => Navigator.of(ctx).pop(v),
          ),
        ],
      ),
    );
    return answer ?? false;
  }

  /// Asks a rider continuing with a single tube whether there are others.
  /// True means stay and scan more; dismissing the dialog counts as that too,
  /// since going back to the camera loses nothing.
  Future<bool> _askScanMore() async {
    final answer = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.help_outline, color: AppColors.accent, size: 30),
        title: const Text('Only 1 sample scanned'),
        content: Text(
          'Does this patient have more samples? Scan all of them before '
          'continuing.\n\nScanned: ${_tubeName(_scanned.first)}',
          textAlign: TextAlign.center,
        ),
        actions: [
          _DialogChoices(
            no: 'Only this one',
            yes: 'Scan more',
            onChoose: (v) => Navigator.of(ctx).pop(v),
          ),
        ],
      ),
    );
    return answer ?? true;
  }

  /// Asks whether a tube missing from a trip still in progress belongs to it.
  Future<bool> _askAddToTrip(Sample patient, EtbicLabel tube) async {
    final answer = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(
          Icons.add_box_outlined,
          color: AppColors.accent,
          size: 30,
        ),
        title: Text(patient.patientName ?? 'Patient already on file'),
        content: Text(
          'This patient\'s collection is saved but not yet at the lab. '
          'Add ${_tubeName(tube)} to it?',
          textAlign: TextAlign.center,
        ),
        actions: [
          _DialogChoices(
            no: 'Just open the record',
            yes: 'Add it',
            onChoose: (v) => Navigator.of(ctx).pop(v),
          ),
        ],
      ),
    );
    return answer ?? false;
  }

  /// Attaches the scanned tubes to the trip in progress, then shows the record.
  ///
  /// Online only. Queuing this would mean a rider believes a tube is recorded
  /// when it is not, and that is exactly the failure this screen exists to
  /// fix. The list stays on screen after a failure, so retrying is one tap.
  /// A retry after a lost response is safe: the server skips tubes that are
  /// already on this patient.
  Future<void> _addToTrip() async {
    final patient = _addTo!;
    final api = context.read<ApiClient>();
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final codes = _scanned.map((l) => l.code).toList();
    final names = _scanned.map(_tubeName).join(', ');
    setState(() => _handling = true);
    await _controller.stop();
    try {
      await api.post(
        '/transport/samples/${patient.id}/tubes',
        body: {'labelCodes': codes},
      );
      if (!mounted) return;
      final added = SnackBar(content: Text('Added to the collection: $names'));
      if (widget.addTo != null) {
        // Came from the record; it reloads when we return. Popped before the
        // message is shown: leaving clears this screen's messages ([_onBack]),
        // and this one is meant for the record.
        navigator.pop(true);
        messenger.showSnackBar(added);
      } else {
        messenger.showSnackBar(added);
        await navigator.pushReplacement(
          MaterialPageRoute(
            builder: (_) => SampleDetailScreen(sampleId: patient.id),
          ),
        );
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      _refuse(
        e.statusCode == 0
            ? 'No signal — nothing was added. Try again when you have signal.'
            : e.message,
      );
      await _resumeScanning();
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
      _refuse('$reason This label cannot be checked offline yet.');
      await _resumeScanning();
      return;
    }
    // Two different answers, which the old message ran together (BUG-10). A
    // patient with one tube gone still has a sheet of tubes to give; what they
    // need is the record, which only the server has.
    if (pool.isTaken(tube.code)) {
      _refuse('${_tubeName(tube)} was already collected for this patient.');
      await _resumeScanning();
      return;
    }
    if (pool.isUsed(tube.serial)) {
      _refuse(
        'This patient is already on file. You need signal to add a sample '
        'or record a new visit.',
      );
      await _resumeScanning();
      return;
    }
    setState(() => _handling = false);
    _accept(
      tube,
      note:
          'Added — ${_tubeName(tube)}. Working offline — this will be saved '
          'when you have signal.',
    );
    await _controller.start();
  }

  Future<void> _resumeScanning() async {
    if (!mounted) return;
    setState(() => _handling = false);
    await _controller.start();
  }

  /// `Stool 1`, `Swab 2`, `Sputum / GA / GL` — what is printed on the tube,
  /// in words, so a rider checking the list is not reading codes. "Swab", as
  /// on the sample record (D4).
  String _tubeName(EtbicLabel l) => switch (l.specimenKind) {
    'STOOL' => 'Stool',
    final k when k.startsWith('STOOL_') => 'Stool ${k.substring(6)}',
    'SPUTUM' => 'Sputum / GA / GL',
    final k when k.startsWith('SWAB_') => 'Swab ${k.substring(5)}',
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
      return const Icon(
        Icons.check_circle,
        color: Colors.lightGreenAccent,
        size: 18,
      );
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

  Future<void> _continue() async {
    if (_scanned.isEmpty || _handling) return;

    // No draft, no new trip: these tubes join one already recorded.
    if (_adding) {
      await _addToTrip();
      return;
    }

    // Launch day: riders scanned one tube, filled in the patient and only then
    // reached for the rest. One tube is a real answer -- some patients give
    // one -- so this asks rather than blocks, and only at exactly one.
    if (_scanned.length == 1) {
      final more = await _askScanMore();
      if (!mounted || more) return;
    }

    // One draft at a time. Walking into a new collection with an unfinished one
    // on disk would overwrite it, and the overwritten one is a patient whose
    // tubes are already claimed -- so the rider is asked rather than told.
    final existing = await DraftStore.instance.load();
    if (!mounted) return;
    if (existing != null && existing.draft.qrCode != _scanned.first.serial) {
      final discard = await showDiscardDialog(
        context,
        title: 'Another collection is unfinished',
        message:
            '${existing.draft.qrCode} was started and never saved. '
            'Starting this one will discard it.',
        discardLabel: 'Discard it and continue',
      );
      if (!mounted || !discard) return;
      await DraftStore.instance.clear();
      if (!mounted) return;
    }

    final patient = widget.repeatFor;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => CollectScreen(
          qrCode: _scanned.first.serial,
          labelCodes: _scanned.map((l) => l.code).toList(),
          existingSampleId: patient?.id,
          patientName: patient?.patientName,
          tubeNames: _scanned.map(_tubeName).toList(),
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
        // Wraps rather than scrolling sideways: on one line a full code pushed
        // its start -- the serial, the part a rider must check -- out of view
        // (A12). The keyboard stays a one-line one, so its key submits.
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          autocorrect: false,
          minLines: 1,
          maxLines: 3,
          keyboardType: TextInputType.text,
          textInputAction: TextInputAction.done,
          inputFormatters: [FilteringTextInputFormatter.deny('\n')],
          onSubmitted: (v) => Navigator.pop(context, v.trim()),
          decoration: const InputDecoration(
            hintText: 'e.g. 0001-ETBIC-MUM/ST-1/2026',
          ),
        ),
        actions: [
          _DialogChoices(
            no: 'Cancel',
            yes: 'Continue',
            onChoose: (go) =>
                Navigator.pop(context, go ? controller.text.trim() : null),
          ),
        ],
      ),
    );
    if (code != null && code.isNotEmpty) await _handle(code);
  }

  /// What has been scanned, with a way out of each.
  ///
  /// Capped in height and scrollable: nine tubes plus the buttons must not push
  /// the camera preview off a short screen.
  Widget _scanList() {
    return Container(
      constraints: const BoxConstraints(maxHeight: 190),
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Row(
              children: [
                const Icon(Icons.person, size: 15, color: AppColors.inkSoft),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _scanned.first.serial,
                    style: const TextStyle(
                      color: AppColors.ink,
                      fontSize: 13,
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
                      style: const TextStyle(
                        color: AppColors.ink,
                        fontSize: 13,
                      ),
                    ),
                    trailing: IconButton(
                      icon: const Icon(
                        Icons.close,
                        color: AppColors.inkSoft,
                        size: 18,
                      ),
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

  /// Back with tubes in the list asks first; they were dropped silently (A9).
  ///
  /// Either way out also clears this screen's messages. They go to the app-wide
  /// messenger, so a rejection said here ("belongs to a different patient")
  /// used to carry on showing over the home screen.
  Future<void> _onBack(bool didPop) async {
    final messenger = ScaffoldMessenger.of(context);
    if (didPop) {
      messenger.clearSnackBars();
      return;
    }
    if (_handling) return;
    final n = _scanned.length;
    final leave = await showDiscardDialog(
      context,
      title: 'Leave the scanner?',
      message:
          'The $n scanned ${n == 1 ? 'sample' : 'samples'} will be dropped. '
          'You can scan ${n == 1 ? 'it' : 'them'} again later.',
      discardLabel: 'Leave',
      keepLabel: 'Keep scanning',
    );
    if (!leave || !mounted) return;
    messenger.clearSnackBars();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _scanned.isEmpty,
    onPopInvokedWithResult: (didPop, _) => _onBack(didPop),
    child: _scaffold(context),
  );

  Widget _scaffold(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_adding ? 'Add samples' : 'Scan Sample QR code'),
        actions: [
          // Shows whether the torch is on (C5): a lit icon on a white disc
          // when on, a struck-through one when off. Hidden while the camera
          // has not said whether it has a torch at all.
          ValueListenableBuilder<MobileScannerState>(
            valueListenable: _controller,
            builder: (context, state, _) => _TorchButton(
              state: state.torchState,
              onPressed: () => _controller.toggleTorch(),
            ),
          ),
        ],
      ),
      // Pinned under the list rather than at the end of it: with four tubes
      // the list pushed Continue off the screen (C5).
      bottomNavigationBar: _scanned.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: FilledButton.icon(
                  onPressed: _handling ? null : _continue,
                  icon: const Icon(Icons.arrow_forward, size: 20),
                  label: Text(
                    _adding
                        ? 'Add ${_scanned.length} ${_scanned.length == 1 ? "sample" : "samples"}'
                        : 'Continue with ${_scanned.length} ${_scanned.length == 1 ? "sample" : "samples"}',
                  ),
                ),
              ),
            ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              flex: 5,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: LayoutBuilder(
                    builder: (context, box) => Stack(
                      fit: StackFit.expand,
                      children: [
                        MobileScanner(
                          controller: _controller,
                          // Only labels wholly inside the white frame are read.
                          // Without it the camera took any label in the picture,
                          // which over a sticker sheet means other patients'.
                          scanWindow: _scanWindowFor(box.biggest),
                          onDetect: _onDetect,
                        ),
                        ColoredBox(color: Colors.black.withValues(alpha: 0.18)),
                        Center(
                          child: FractionallySizedBox(
                            widthFactor: _frameWidth,
                            heightFactor: _frameHeight,
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              decoration: BoxDecoration(
                                border: Border.all(
                                  color: _coolingDown
                                      ? const Color(0xFF9FE0BE)
                                      : Colors.white,
                                  width: 3,
                                ),
                                borderRadius: BorderRadius.circular(18),
                              ),
                              child: _coolingDown
                                  ? const Icon(
                                      Icons.check_circle,
                                      color: Color(0xFF9FE0BE),
                                      size: 56,
                                    )
                                  : null,
                            ),
                          ),
                        ),
                        Positioned(
                          left: 12,
                          right: 12,
                          bottom: 12,
                          // On a dark pill: a shadow alone was unreadable over
                          // a bright picture such as a white sticker sheet (C5).
                          child: Center(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.62),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                child: Text(
                                  _coolingDown
                                      ? 'Sample added. Ready for the next one.'
                                      : 'Keep the QR label inside the frame',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (_handling)
                          const ColoredBox(
                            color: Colors.black54,
                            child: Center(
                              child: CircularProgressIndicator(
                                color: Colors.white,
                              ),
                            ),
                          ),
                        if (_message case final m?)
                          Positioned(
                            left: 10,
                            right: 10,
                            top: 10,
                            child: _ScanMessageBar(m),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              flex: 6,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _kicker,
                      style: TextStyle(
                        color: AppColors.accent,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _scanned.isEmpty
                          ? _emptyTitle
                          : '${_scanned.length} ${_scanned.length == 1 ? "sample" : "samples"} scanned',
                      style: const TextStyle(
                        fontFamily: 'Manrope',
                        fontSize: 24,
                        height: 1.25,
                        fontWeight: FontWeight.w800,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _hint,
                      style: const TextStyle(
                        fontSize: 14,
                        height: 1.5,
                        color: AppColors.inkSoft,
                      ),
                    ),
                    const SizedBox(height: 18),
                    if (_scanned.isNotEmpty) _scanList(),
                    OutlinedButton.icon(
                      onPressed: _enterManually,
                      icon: const Icon(Icons.keyboard_outlined, size: 20),
                      label: const Text('Enter code manually'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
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

/// The two answers of a scan-screen question, stacked full width: the main
/// action on top, the other answer outlined beneath it ([DialogButtons]).
/// Side-by-side halves wrapped every label at a large phone font size.
class _DialogChoices extends StatelessWidget {
  const _DialogChoices({
    required this.no,
    required this.yes,
    required this.onChoose,
  });

  final String no;
  final String yes;
  final ValueChanged<bool> onChoose;

  @override
  Widget build(BuildContext context) => DialogButtons(
    primaryLabel: yes,
    onPrimary: () => onChoose(true),
    secondaryLabel: no,
    onSecondary: () => onChoose(false),
  );
}

/// The torch toggle, showing its state.
class _TorchButton extends StatelessWidget {
  const _TorchButton({required this.state, required this.onPressed});
  final TorchState state;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    if (state == TorchState.unavailable) return const SizedBox.shrink();
    final on = state == TorchState.on;
    return IconButton(
      tooltip: on ? 'Turn the torch off' : 'Turn the torch on',
      onPressed: onPressed,
      style: on
          ? IconButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: AppColors.accent,
            )
          : null,
      icon: Icon(on ? Icons.flash_on : Icons.flash_off),
    );
  }
}

enum _Tone { added, refused, quiet }

class _ScanMessage {
  const _ScanMessage(this.text, this.tone);
  final String text;
  final _Tone tone;
}

/// The scanner's message, on the camera picture where the rider is looking.
/// Green with a tick for an add, red with a stop sign for a refusal.
class _ScanMessageBar extends StatelessWidget {
  const _ScanMessageBar(this.message);
  final _ScanMessage message;

  @override
  Widget build(BuildContext context) {
    final (Color colour, IconData icon) = switch (message.tone) {
      _Tone.added => (AppColors.ok, Icons.check_circle),
      _Tone.refused => (AppColors.danger, Icons.block),
      _Tone.quiet => (AppColors.ink, Icons.info_outline),
    };
    return Semantics(
      liveRegion: true,
      child: Material(
        key: ValueKey('scan-message-${message.tone.name}'),
        color: colour,
        elevation: 3,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(icon, color: Colors.white, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  message.text,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    height: 1.3,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
