import 'dart:async';

import 'package:flutter/material.dart';

import '../theme.dart';

/// Keeps trying to replace saved data with fresh data (B7).
///
/// A screen that fell back to its saved copy used to stay on it until the
/// rider pulled down, long after signal came back. While saved data is shown,
/// this retries the load every [retryEvery] and whenever the app returns to
/// the foreground; the first success ends it. The screens' loads are quiet
/// (no spinner over data already shown), so a retry does not flicker.
///
/// The screen calls [showingSavedData] from its load, and implements
/// [retryLoad] as that same load.
mixin SavedDataRetry<T extends StatefulWidget> on State<T> {
  static const retryEvery = Duration(seconds: 20);

  Timer? _savedRetry;
  AppLifecycleListener? _savedLife;
  bool _retryInFlight = false;

  /// Loads the screen's data again; the screen's usual load.
  Future<void> retryLoad();

  void showingSavedData(bool on) {
    if (!on) {
      _stopRetrying();
      return;
    }
    _savedRetry ??= Timer.periodic(retryEvery, (_) => _retry());
    _savedLife ??= AppLifecycleListener(onResume: _retry);
  }

  Future<void> _retry() async {
    if (_retryInFlight || !mounted) return;
    _retryInFlight = true;
    try {
      await retryLoad();
    } finally {
      _retryInFlight = false;
    }
  }

  void _stopRetrying() {
    _savedRetry?.cancel();
    _savedRetry = null;
    _savedLife?.dispose();
    _savedLife = null;
  }

  @override
  void dispose() {
    _stopRetrying();
    super.dispose();
  }
}

/// Says the screen shows saved data, and why. "No signal" only when the server
/// was never reached; a server that answered with an error is not a signal
/// problem, and telling the rider to find signal would send them looking.
class SavedDataBanner extends StatelessWidget {
  const SavedDataBanner({super.key, required this.noSignal});

  final bool noSignal;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.muted,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(
            noSignal ? Icons.wifi_off : Icons.cloud_off,
            size: 16,
            color: AppColors.inkSoft,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              noSignal
                  ? 'No signal — showing saved data. It will update by itself.'
                  : 'Server not answering — showing saved data. It will update by itself.',
              style: const TextStyle(color: AppColors.inkSoft, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}
