import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/auth.dart';
import '../core/draft_store.dart';
import '../core/label_pool.dart';
import '../core/local_cache.dart';
import '../core/location.dart';
import '../core/models.dart';
import '../core/qr_label.dart';
import '../core/reminders.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/saved_data.dart';
import 'collect_screen.dart';
import 'sample_detail_screen.dart';
import 'samples_screen.dart';
import 'submit_checkin_screen.dart';
import 'scan_screen.dart';
import 'sites_screen.dart';
import 'tutorial_screen.dart';
import '../core/time_format.dart';

/// Tells the home screen when it is back on top, however the rider got there.
///
/// Registered on the app's navigator in `main.dart`. Typed to [PageRoute] so a
/// dialog or menu closing over home does not count as coming back to it.
final homeRouteObserver = RouteObserver<PageRoute<dynamic>>();

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with RouteAware, SavedDataRetry {
  QueueCounts? _counts;

  /// Patients an admin wants a tube collected again from. Best-effort: an
  /// older server without the route, or no signal, just shows nothing.
  List<PatientRepeats> _repeats = const [];
  bool _loading = true;
  String? _error;
  bool _fromCache = false;

  /// Why saved data is shown: true when the server was never reached.
  bool _noSignal = true;

  @override
  Future<void> retryLoad() => _load();

  /// An unfinished collection, if one is on disk. Offered here because this is
  /// the screen a rider lands on after the app was killed, and the draft is
  /// worthless if nothing ever mentions it.
  CollectionDraftSnapshot? _draft;

  Future<void> _loadDraft() async {
    final api = context.read<ApiClient>();
    final snap = await DraftStore.instance.load();
    if (snap != null && await _alreadySaved(api, snap)) {
      await DraftStore.instance.clear();
      if (mounted) setState(() => _draft = null);
      return;
    }
    if (mounted) setState(() => _draft = snap);
  }

  /// A draft whose collection the server already holds.
  ///
  /// Before 1.0.12 a second visit never cleared its draft when it saved, so
  /// riders updating from 1.0.11 carry these cards -- some with the patient's
  /// id, and some without, because 1.0.11's Resume reopened them as a new
  /// patient and re-saved them that way. Resuming either would record the
  /// visit's evidence again on a visit that is finished. The server decides,
  /// by the draft's own tubes ([CollectionDraftSnapshot.isLeftoverOf]). What
  /// such a draft could still hold -- a box photo whose upload failed -- the
  /// record screen already offers to add again (BUG-5).
  ///
  /// Looked up by id when the draft has one, by serial when it does not; a
  /// patient not on file (404) is a genuine first collection. Unreachable
  /// means keep the card; it is checked again next time.
  Future<bool> _alreadySaved(ApiClient api, CollectionDraftSnapshot snap) async {
    final d = snap.draft;
    if (d.labelCodes.isEmpty && d.repeatIds.isEmpty) return false;
    try {
      final json = await api.get(d.sampleId != null
          ? '/transport/samples/${d.sampleId}'
          : '/transport/samples/by-qr/${Uri.encodeComponent(d.qrCode)}')
          as Map<String, dynamic>;
      return snap.isLeftoverOf(Sample.fromJson(json));
    } on ApiException {
      return false;
    }
  }

  /// Reopens the unfinished collection at the step it reached.
  ///
  /// Step one if the rider had not got past the box photo, step two if they
  /// were in the patient form — and step two needs step one underneath it, so
  /// the collect screen goes on the stack first and rehydrates itself from the
  /// same draft.
  Future<void> _resumeDraft(CollectionDraftSnapshot snap) async {
    final d = snap.draft;
    final navigator = Navigator.of(context);
    // No reload after this returns: see [didPopNext].
    await navigator.push(
      MaterialPageRoute(
        builder: (_) => CollectScreen(
          qrCode: d.qrCode,
          labelCodes: d.labelCodes,
          repeatIds: d.repeatIds,
          // A second visit resumes as one. Without these it reopened as a new
          // patient: the full patient form, for a child already on file.
          existingSampleId: d.sampleId,
          tubeNames: [
            for (final c in d.labelCodes)
              if (parseEtbic(c) case final t?) specimenName(t.specimenKind),
            if (d.repeatIds.isNotEmpty)
              d.repeatIds.length == 1
                  ? '1 repeat'
                  : '${d.repeatIds.length} repeats',
          ],
        ),
      ),
    );
  }

  Future<void> _discardDraft(CollectionDraftSnapshot snap) async {
    final gone = await showDiscardDialog(
      context,
      title: 'Discard this collection?',
      message: 'The scan, photos and everything typed for '
          '${snap.draft.qrCode} will be deleted. This cannot be undone.',
      discardLabel: 'Discard',
    );
    if (!gone) return;
    await DraftStore.instance.clear();
    if (mounted) setState(() => _draft = null);
  }

  /// Signing out deliberately, with an unfinished collection on disk.
  ///
  /// The draft survives a *401* sign-out untouched — the rider did not choose to
  /// leave and is mid-collection. Choosing to sign out is different: handsets
  /// are shared between couriers, so leaving a patient's details on the device
  /// for the next person is not something to do silently. Discarding them is the
  /// rider's call, never a side effect, so the question is asked plainly and
  /// signing out is still possible either way.
  Future<void> _signOut() async {
    final draft = await DraftStore.instance.load();
    if (!mounted) return;
    if (draft != null) {
      final discard = await showDiscardDialog(
        context,
        title: 'Sign out and discard the collection?',
        message: '${draft.draft.qrCode} was started and never saved. '
            'Signing out will delete it from this phone.',
        discardLabel: 'Sign out and discard',
      );
      if (!mounted || !discard) return;
      await DraftStore.instance.clear();
      if (!mounted) return;
    }
    // Handsets get shared between couriers; the next one should not inherit a
    // reminder about someone else's samples.
    unawaited(Reminders.cancelAll());
    if (mounted) context.read<AuthController>().signOut();
  }

  @override
  void initState() {
    super.initState();
    _load();
    // The guide opens by itself the first time anyone signs in on this phone.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) showTutorialIfFirstTime(context);
    });
    // Android 13+ shows this once. Asked here rather than at sign-in so the
    // courier sees it in the context of their own queue.
    unawaited(Reminders.requestPermission());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute) homeRouteObserver.subscribe(this, route);
  }

  @override
  void dispose() {
    homeRouteObserver.unsubscribe(this);
    super.dispose();
  }

  /// Reload whenever home is uncovered.
  ///
  /// Not done when the pushed route's future completes: the collection flow
  /// moves on with `pushReplacement` (scan → form → record), and a replaced
  /// route completes at the moment it is replaced -- before anything is saved.
  /// Home then showed the counts from before the collection until the rider
  /// pulled down (A2). This fires only when the screen above home is popped.
  @override
  void didPopNext() => _load();

  String get _bagDetail {
    final inBag = _counts?.samplesInBag;
    final today = _counts?.samplesCollectedToday;
    if (inBag == null || today == null) return 'Samples still with you';
    return '$inBag ${inBag == 1 ? 'sample' : 'samples'} with you · '
        '$today collected today';
  }

  Future<void> _load() async {
    setState(() => _error = null);
    unawaited(_loadDraft());
    unawaited(_loadRepeats());
    try {
      final api = context.read<ApiClient>();
      final json = await api.get('/transport/queue') as Map<String, dynamic>;
      if (!mounted) return;
      final counts = QueueCounts.fromJson(json);
      await LocalCache.instance.put('queue', json);
      setState(() {
        _counts = counts;
        _loading = false;
        _fromCache = false;
      });
      showingSavedData(false);
      unawaited(Reminders.syncPendingSamples(counts.toSubmitToLab));
      // Refresh the NGO label pools while there is clearly signal. Riders lose
      // it mid-round, and a pool is only useful if it arrived beforehand.
      // Best-effort and unawaited — nothing on this screen waits for it.
      unawaited(LabelPoolStore.instance.syncIssued(api));
    } on ApiException catch (e) {
      if (!mounted) return;
      // Serve cached counts so the home screen is never blank offline.
      final cached = await LocalCache.instance.get('queue');
      if (cached != null) {
        setState(() {
          _counts = QueueCounts.fromJson(cached as Map<String, dynamic>);
          _loading = false;
          _fromCache = true;
          _noSignal = e.statusCode == 0;
          _error = null;
        });
        showingSavedData(true);
      } else {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadRepeats() async {
    try {
      final api = context.read<ApiClient>();
      final rows = await api.get('/transport/repeats') as List<dynamic>;
      if (mounted) setState(() => _repeats = PatientRepeats.fromRows(rows));
    } on ApiException {
      // Keep whatever was shown; it is checked again on the next load.
    }
  }

  /// Opens [screen] over home. Home reloads when it is uncovered again; see
  /// [didPopNext].
  void _open(Widget screen) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    final tracking = context.watch<LocationService>().isTracking;
    final firstName = auth.user?.name?.split(' ').first ?? 'there';

    return Scaffold(
      appBar: AppBar(
        // Logo, per the NGO: the first thing on the screen should say whose
        // app this is.
        // The logo is wider than tall; squeezed into a square it showed as a
        // small white square on the teal bar (C14). Its own shape, with the
        // app's name beside it.
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const BrandMark(),
            const SizedBox(width: 10),
            const Text('MJK Transport'),
          ],
        ),
        actions: [
          // The NGO wanted the home screen to be the four boxes and nothing
          // else. These three still have to be reachable — a courier heading
          // out has no sample in hand to scan, so the report list is the only
          // way to know what is waiting — so they live one tap away instead.
          PopupMenuButton<VoidCallback>(
            tooltip: 'More',
            icon: const Icon(Icons.more_vert, size: 20),
            onSelected: (action) => action(),
            itemBuilder: (context) => [
              _menuItem(
                icon: Icons.place_outlined,
                label: 'Find a site',
                onTap: () => _open(const SitesScreen()),
              ),
              _menuItem(
                icon: Icons.help_outline,
                label: 'How it works',
                onTap: () => openTutorial(context),
              ),
              const PopupMenuDivider(),
              _menuItem(
                icon: Icons.logout,
                label: 'Sign out',
                onTap: _signOut,
              ),
            ],
          ),
        ],
      ),
      body: RefreshIndicator(
        color: AppColors.accent,
        onRefresh: _load,
        child: _loading
            ? const Center(
                child: CircularProgressIndicator(color: AppColors.accent))
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  // Greeting only: scanning is the "Collect Sample" box below.
                  // A second scan button here was a second way in to the same
                  // screen (C14).
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Hello $firstName,',
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                                color: AppColors.ink,
                              ),
                            ),
                            const SizedBox(height: 2),
                            const Text(
                              'Welcome to MJK',
                              style: TextStyle(
                                fontSize: 14,
                                color: AppColors.inkSoft,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),

                  // Above the tracking banner: an unfinished collection is the
                  // most urgent thing on this screen. A rider who does not see
                  // it starts the patient again and burns a second set of tubes.
                  if (_draft != null) ...[
                    _ResumeCard(
                      snapshot: _draft!,
                      onResume: () => _resumeDraft(_draft!),
                      onDiscard: () => _discardDraft(_draft!),
                    ),
                    const SizedBox(height: 14),
                  ],

                  if (tracking) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: AppColors.okSoft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: const [
                          Icon(Icons.my_location, size: 16, color: AppColors.ok),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Recording your route for the active run',
                              style:
                                  TextStyle(color: AppColors.ok, fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],

                  if (_fromCache) ...[
                    SavedDataBanner(noSignal: _noSignal),
                    const SizedBox(height: 14),
                  ],

                  if (_error != null) ...[
                    ErrorNote(_error!, onRetry: _load),
                    const SizedBox(height: 14),
                  ],

                  if (auth.sessionExpiringSoon) ...[
                    _SessionExpiryBanner(onReLogin: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const _ReLoginSheet()),
                      );
                    }),
                    const SizedBox(height: 14),
                  ],

                  // The four boxes, two per row: an action and its list, for
                  // collection and then for submission to the lab.
                  //
                  // Deliberately not a GridView: that fixes the box height
                  // from an aspect ratio, and the labels are long enough that
                  // a phone set to a large system font clips them. Each row
                  // takes the height of its taller box and grows with the
                  // text instead.
                  _BoxRow(
                    left: _ActionBox(
                      icon: Icons.qr_code_scanner,
                      label: 'Collect Sample',
                      detail: 'Scan a sample at the collection point',
                      onTap: () => _open(const ScanScreen()),
                    ),
                    right: _ActionBox(
                      icon: Icons.inventory_2_outlined,
                      label: 'Collected, not at lab',
                      // In samples -- tubes -- as the NGO counts them (A5),
                      // when the server sends them; patients otherwise.
                      detail: _bagDetail,
                      count: _counts?.samplesInBag ?? _counts?.toSubmitToLab,
                      onTap: () => _open(const SamplesScreen(
                        status: 'COLLECTED',
                        title: 'Collected, not at lab',
                      )),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _BoxRow(
                    left: _ActionBox(
                      icon: Icons.local_shipping_outlined,
                      label: 'Submit Sample to Lab',
                      detail: 'Pick a sample and hand it over',
                      onTap: () => _open(const SubmitCheckinScreen()),
                    ),
                    right: _ActionBox(
                      icon: Icons.science_outlined,
                      label: 'Submitted to lab',
                      detail: 'Submitted to the lab — done',
                      count: _counts?.completed,
                      onTap: () => _open(const SamplesScreen(
                        status: 'COMPLETED',
                        title: 'Submitted to lab',
                      )),
                    ),
                  ),

                  // What is still in the bag, and what the day adds up to.
                  // Both answer questions a courier is actually asked, rather
                  // than filling the empty half of the screen for its own sake.
                  if (_repeats.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    const SectionHeader('Repeat needed'),
                    for (final r in _repeats)
                      _RepeatRow(
                        patient: r,
                        onTap: () =>
                            _open(SampleDetailScreen(sampleId: r.sampleId)),
                      ),
                  ],

                  if (_counts?.pending.isNotEmpty ?? false) ...[
                    const SizedBox(height: 24),
                    const SectionHeader('Still with you'),
                    for (final p in _counts!.pending)
                      _PendingRow(
                        sample: p,
                        onTap: () => _open(SampleDetailScreen(sampleId: p.id)),
                      ),
                  ],

                  if (_counts?.today != null && !_counts!.today!.isEmpty) ...[
                    const SizedBox(height: 12),
                    const SectionHeader('Today'),
                    _TodayCard(run: _counts!.today!),
                  ],
                ],
              ),
      ),
    );
  }
}

/// One row of the header menu. The count is shown only when there is work
/// waiting, so an empty queue does not read as a badge.
PopupMenuItem<VoidCallback> _menuItem({
  required IconData icon,
  required String label,
  required VoidCallback onTap,
  int? count,
}) {
  return PopupMenuItem<VoidCallback>(
    value: onTap,
    child: Row(
      children: [
        Icon(icon, size: 19, color: AppColors.inkSoft),
        const SizedBox(width: 12),
        Expanded(child: Text(label)),
        if (count != null && count > 0)
          Padding(
            padding: const EdgeInsets.only(left: 10),
            child: StatusPill('$count', tone: ChipTone.accent),
          ),
      ],
    ),
  );
}

/// A patient the admin wants a tube collected again from. Opens the record,
/// where the repeat is collected.
class _RepeatRow extends StatelessWidget {
  const _RepeatRow({required this.patient, required this.onTap});

  final PatientRepeats patient;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final who = [
      if (patient.patientName?.isNotEmpty == true) patient.patientName!,
      if (patient.city?.isNotEmpty == true) patient.city!,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        color: AppColors.warnSoft,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                const Icon(Icons.replay, color: AppColors.warn, size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        patient.qrCode,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                          color: AppColors.ink,
                        ),
                      ),
                      if (who.isNotEmpty)
                        Text(
                          who,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 13, color: AppColors.inkSoft),
                        ),
                      Text(
                        'Collect again: ${patient.specimenKinds.map(specimenName).join(', ')}',
                        style: const TextStyle(
                            fontSize: 13, color: AppColors.ink),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, color: AppColors.inkFaint),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One sample still in the courier's bag: code, where it came from, and how
/// long they have been carrying it.
class _PendingRow extends StatelessWidget {
  const _PendingRow({required this.sample, required this.onTap});

  final PendingSample sample;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final held = sample.heldFor;
    // Past a working day in the bag the point is no longer informational.
    final late = (sample.collectedAt != null) &&
        DateTime.now().difference(sample.collectedAt!).inHours >= 8;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        sample.qrCode,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                          color: AppColors.ink,
                        ),
                      ),
                      if (sample.site != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          sample.site!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 13, color: AppColors.inkSoft),
                        ),
                      ],
                    ],
                  ),
                ),
                if (held != null)
                  StatusPill(
                    held,
                    tone: late ? ChipTone.warn : ChipTone.neutral,
                    icon: Icons.schedule,
                  ),
                const Icon(Icons.chevron_right, color: AppColors.inkFaint),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The day's totals — the numbers a courier reports at the end of a shift.
class _TodayCard extends StatelessWidget {
  const _TodayCard({required this.run});

  final TodaysRun run;

  @override
  Widget build(BuildContext context) {
    final span = [
      if (run.firstAt != null) clockTime(run.firstAt!),
      if (run.lastAt != null && run.lastAt != run.firstAt)
        clockTime(run.lastAt!),
    ].join(' — ');

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        child: Column(
          children: [
            Row(
              children: [
                _Stat(value: '${run.collected}', label: 'Collected'),
                _Stat(value: '${run.submitted}', label: 'Submitted'),
              ],
            ),
            if (span.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Divider(height: 1),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.schedule, size: 14, color: AppColors.inkFaint),
                  const SizedBox(width: 6),
                  Text(
                    span,
                    style: const TextStyle(
                        fontSize: 13, color: AppColors.inkSoft),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: AppColors.accent,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
          ),
        ],
      ),
    );
  }
}

/// Two boxes side by side, both as tall as the taller one.
class _BoxRow extends StatelessWidget {
  const _BoxRow({required this.left, required this.right});

  final Widget left;
  final Widget right;

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: left),
          const SizedBox(width: 12),
          Expanded(child: right),
        ],
      ),
    );
  }
}

class _ActionBox extends StatelessWidget {
  const _ActionBox({
    required this.icon,
    required this.label,
    required this.detail,
    required this.onTap,
    this.count,
  });

  final IconData icon;
  final String label;
  final String detail;
  final VoidCallback onTap;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final active = (count ?? 0) > 0;

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(13),
          child: Stack(
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppColors.accentSoft,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child:
                        Icon(icon, color: AppColors.accent, size: 21),
                  ),
                  const SizedBox(height: 34),
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 14,
                      height: 1.2,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    detail,
                    style: const TextStyle(
                      fontSize: 13,
                      height: 1.25,
                      color: AppColors.inkSoft,
                    ),
                  ),
                ],
              ),
              if (count != null)
                Positioned(
                  top: 0,
                  right: 0,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 28),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 4),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: active ? AppColors.accent : AppColors.muted,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '$count',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: active ? Colors.white : AppColors.inkFaint,
                      ),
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

class _SessionExpiryBanner extends StatelessWidget {
  const _SessionExpiryBanner({required this.onReLogin});
  final VoidCallback onReLogin;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.warnSoft,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          const Icon(Icons.timer_outlined, size: 16, color: AppColors.warn),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Your session expires soon.',
              style: TextStyle(color: AppColors.warn, fontSize: 13),
            ),
          ),
          TextButton(
            onPressed: onReLogin,
            style: TextButton.styleFrom(
              foregroundColor: AppColors.warn,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: const Text('Sign in again', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}

/// A full-screen re-login overlay. Keeps the navigation stack intact so
/// whatever the courier was doing resumes the moment they authenticate.
class _ReLoginSheet extends StatefulWidget {
  const _ReLoginSheet();

  @override
  State<_ReLoginSheet> createState() => _ReLoginSheetState();
}

class _ReLoginSheetState extends State<_ReLoginSheet> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // Pre-fill email from the current user so they only type a password.
    final user = context.read<AuthController>().user;
    if (user != null) _email.text = user.email;
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() { _loading = true; _error = null; });
    try {
      await context.read<AuthController>().signIn(_email.text, _password.text);
      if (mounted) Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (mounted) setState(() { _error = e.message; _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Sign in again')),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Your session expired. Enter your password to continue.',
              style: TextStyle(color: AppColors.inkSoft, fontSize: 14),
            ),
            const SizedBox(height: 24),
            TextField(
              controller: _email,
              decoration: const InputDecoration(labelText: 'Email'),
              keyboardType: TextInputType.emailAddress,
              readOnly: true,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _password,
              decoration: const InputDecoration(labelText: 'Password'),
              obscureText: true,
              onSubmitted: (_) => _submit(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(_error!, style: const TextStyle(color: AppColors.warn, fontSize: 13)),
            ],
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _loading ? null : _submit,
              child: _loading
                  ? const SizedBox(width: 20, height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('Sign in'),
            ),
          ],
        ),
      ),
    );
  }
}

/// An unfinished collection, offered back to the rider.
///
/// Two buttons, and which one leads depends on age. A draft from this shift is
/// work to pick up; one from two days ago is usually a rider who moved on, and
/// leading with Resume there invites them to file today's tube under a visit
/// from Tuesday. So past [DraftStore.staleAfter] the emphasis flips and the age
/// is stated outright.
class _ResumeCard extends StatelessWidget {
  const _ResumeCard({
    required this.snapshot,
    required this.onResume,
    required this.onDiscard,
  });

  final CollectionDraftSnapshot snapshot;
  final VoidCallback onResume;
  final VoidCallback onDiscard;

  String get _age {
    final d = DateTime.now().difference(snapshot.startedAt);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return '${d.inHours} h ago';
    return '${d.inDays} days ago';
  }

  @override
  Widget build(BuildContext context) {
    final stale = snapshot.isStale;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: stale ? AppColors.muted : AppColors.accentSoft,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: stale ? AppColors.line : AppColors.accent,
          width: 1.2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(stale ? Icons.history_toggle_off : Icons.edit_note,
                  size: 18,
                  color: stale ? AppColors.inkSoft : AppColors.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  stale
                      ? 'Unfinished collection from $_age'
                      : 'Unfinished collection',
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${snapshot.draft.qrCode} · started ${dayAndTime(snapshot.startedAt)}',
            style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
          ),
          const SizedBox(height: 12),
          Row(
            children: stale
                ? [
                    Expanded(
                      child: FilledButton(
                        onPressed: onDiscard,
                        child: const Text('Discard'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: onResume,
                        child: const Text('Resume anyway'),
                      ),
                    ),
                  ]
                : [
                    Expanded(
                      child: FilledButton(
                        onPressed: onResume,
                        child: const Text('Resume'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: onDiscard,
                        child: const Text('Discard'),
                      ),
                    ),
                  ],
          ),
        ],
      ),
    );
  }
}
