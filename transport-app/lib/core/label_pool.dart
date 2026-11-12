import 'api_client.dart';
import 'local_cache.dart';
import 'qr_label.dart';

/// The NGO label series a rider's device knows about, held per city.
///
/// An ETBIC code carries no checksum, so unlike an MJK sticker it cannot prove
/// itself: the only question that can be asked is "was this label issued?", and
/// the answer lives in the server's inventory. Caching a city's serials is what
/// lets that question be answered in a basement with no signal — otherwise a
/// wrong label is only caught at submit, long after the rider has left the
/// patient.
///
/// Serials, not codes: the nine tube suffixes are fixed, so every valid code can
/// be rebuilt from a serial and the payload stays a ninth of the size. Mumbai's
/// 850 serials are a few tens of kilobytes.
class LabelPool {
  const LabelPool({
    required this.cityCode,
    required this.serials,
    required this.usedSerials,
    this.takenCodes = const {},
    this.updatedAt,
  });

  final String cityCode;

  /// Every serial issued to this city.
  final Set<String> serials;

  /// Those already claimed by a sample, as of [updatedAt].
  final Set<String> usedSerials;

  /// The individual tubes already collected, by full printed code.
  ///
  /// Per tube, because a serial with one tube gone is a patient with eight
  /// still to give, not a used-up label. The server has sent this alongside
  /// [usedSerials] since rounds; empty from a cache written before this build
  /// read it, which leaves [isTaken] false and [isUsed] still answering.
  final Set<String> takenCodes;

  /// When this was last fetched — stale pools are still worth having, but the
  /// `used` flags drift as other riders collect.
  final DateTime? updatedAt;

  bool knows(String serial) => serials.contains(serial);

  /// Claimed at the time of the last sync. Advisory only: another rider may have
  /// claimed a serial since, and the server is the one that decides.
  bool isUsed(String serial) => usedSerials.contains(serial);

  /// This exact tube was collected, as of [updatedAt]. Advisory, like [isUsed].
  bool isTaken(String code) => takenCodes.contains(code);

  static LabelPool fromJson(Map<String, dynamic> j) {
    final serials = <String>{};
    final used = <String>{};
    final taken = <String>{};
    for (final raw in (j['serials'] as List? ?? const [])) {
      final row = raw as Map<String, dynamic>;
      final serial = row['serial'] as String;
      serials.add(serial);
      if (row['used'] == true) used.add(serial);
      for (final c in (row['takenCodes'] as List? ?? const [])) {
        taken.add(c as String);
      }
    }
    return LabelPool(
      cityCode: j['cityCode'] as String,
      serials: serials,
      usedSerials: used,
      takenCodes: taken,
      updatedAt: DateTime.tryParse(j['updatedAt'] as String? ?? ''),
    );
  }
}

/// Fetches and stores label pools, one cache entry per city.
class LabelPoolStore {
  LabelPoolStore._();
  static final LabelPoolStore instance = LabelPoolStore._();

  static String _key(String cityCode) => 'label_pool_$cityCode';

  /// Reads a cached pool. Null when this city has never been synced.
  Future<LabelPool?> load(String cityCode) async {
    final json = await LocalCache.instance.get(_key(cityCode));
    if (json is! Map<String, dynamic>) return null;
    try {
      return LabelPool.fromJson(json);
    } catch (_) {
      // A cache entry written by an older build. Treat as absent rather than
      // letting a scan fail on it.
      return null;
    }
  }

  /// Fetches this city's pool and caches it. Returns null if unreachable —
  /// syncing is always best-effort, never something a rider waits on.
  Future<LabelPool?> sync(ApiClient api, String cityCode) async {
    try {
      final json = await api.get(
        '/transport/labels/pool',
        query: {'city': cityCode},
      ) as Map<String, dynamic>;
      await LocalCache.instance.put(_key(cityCode), json);
      return LabelPool.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  /// Refreshes every city with an issued series, best-effort.
  ///
  /// Called where the app is already talking to the server and the rider is not
  /// waiting — the point is that the pool is present *before* it is needed,
  /// since a rider who first scans while offline has nothing to check against.
  Future<void> syncIssued(ApiClient api) async {
    for (final cityCode in issuedCityCodes) {
      await sync(api, cityCode);
    }
  }
}
