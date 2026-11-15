import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api_client.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Sideloaded APKs do not auto-update. On launch the app reads a small
/// `version.json` served next to the APK (`/app/version.json`) and, if a newer
/// release exists, nudges the courier to download it. A `min` version forces the
/// update for critical fixes. Any network/parse failure is swallowed — an update
/// check must never stop someone from working.
///
/// To announce a release: bump the APK, then edit `version.json` (no app rebuild
/// needed for the notice itself).

enum UpdateLevel { none, optional, forced }

class Release {
  const Release({required this.latest, required this.url, this.notes});
  final String latest;
  final String url;
  final String? notes;
}

class UpdateStatus {
  const UpdateStatus(this.level, this.current, [this.release]);
  final UpdateLevel level;
  final String current;
  final Release? release;
}

/// The site origin, derived from the API base (`https://host/api` → `https://host`).
String _origin() {
  const base = ApiClient.baseUrl;
  return base.endsWith('/api') ? base.substring(0, base.length - 4) : base;
}

/// Compare dotted versions; the `+build` suffix is ignored. >0 means a is newer.
int _cmp(String a, String b) {
  List<int> parts(String v) =>
      v.split('+').first.split('.').map((x) => int.tryParse(x) ?? 0).toList();
  final pa = parts(a), pb = parts(b);
  for (var i = 0; i < 3; i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x - y;
  }
  return 0;
}

Future<UpdateStatus> checkForUpdate({http.Client? client}) async {
  try {
    final pkg = await PackageInfo.fromPlatform();
    final current = pkg.version;
    final c = client ?? http.Client();
    final res = await c
        .get(Uri.parse('${_origin()}/app/version.json'))
        .timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) return UpdateStatus(UpdateLevel.none, current);

    final j = jsonDecode(res.body) as Map<String, dynamic>;
    final latest = (j['latest'] ?? '').toString();
    if (latest.isEmpty || _cmp(latest, current) <= 0) {
      return UpdateStatus(UpdateLevel.none, current);
    }

    final rawUrl = (j['url'] ?? '/app/MJK-Transport.apk').toString();
    final url = rawUrl.startsWith('http') ? rawUrl : '${_origin()}$rawUrl';
    final min = j['min']?.toString();
    final forced = min != null && min.isNotEmpty && _cmp(min, current) > 0;

    return UpdateStatus(
      forced ? UpdateLevel.forced : UpdateLevel.optional,
      current,
      Release(latest: latest, url: url, notes: j['notes'] as String?),
    );
  } catch (_) {
    // Offline, bad JSON, whatever — never block the app on an update check.
    return const UpdateStatus(UpdateLevel.none, '');
  }
}

/// Runs the check and, if a newer release exists, shows the prompt. Safe to call
/// once on launch; does nothing when up to date or offline.
Future<void> promptUpdateIfAvailable(BuildContext context) async {
  final status = await checkForUpdate();
  if (status.level == UpdateLevel.none || status.release == null) return;
  if (!context.mounted) return;
  await showUpdateDialog(context, status);
}

/// The prompt itself, apart from the check so a test can open it.
Future<void> showUpdateDialog(BuildContext context, UpdateStatus status) async {
  final forced = status.level == UpdateLevel.forced;
  final rel = status.release!;

  await showDialog<void>(
    context: context,
    barrierDismissible: !forced,
    builder: (ctx) => PopScope(
      canPop: !forced,
      child: AlertDialog(
        title: Text(forced ? 'Update required' : 'Update available'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(forced
                ? 'This version is no longer supported. Please update to continue.'
                : 'A newer version of MJK Transport is available.'),
            const SizedBox(height: 8),
            Text('You have ${status.current} · latest is ${rel.latest}',
                style: const TextStyle(fontSize: 12, color: AppColors.inkFaint)),
            if (rel.notes != null && rel.notes!.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(rel.notes!.trim(), style: const TextStyle(fontSize: 13)),
            ],
          ],
        ),
        actions: [
          DialogButtons(
            primaryLabel: 'Update',
            onPrimary: () async {
              await launchUrl(Uri.parse(rel.url),
                  mode: LaunchMode.externalApplication);
              if (!forced && ctx.mounted) Navigator.of(ctx).pop();
            },
            secondaryLabel: forced ? null : 'Later',
            onSecondary: () => Navigator.of(ctx).pop(),
          ),
        ],
      ),
    ),
  );
}
