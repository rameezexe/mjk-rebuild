import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mjk_transport/widgets/saved_data.dart';

/// Stands in for a screen: each load "fails" (shows saved data) until
/// [online] is set, as a screen's load falls back to its saved copy.
class _Probe extends StatefulWidget {
  const _Probe(this.state);
  final _Loads state;
  @override
  State<_Probe> createState() => _ProbeState();
}

class _Loads {
  int calls = 0;
  bool online = false;
}

class _ProbeState extends State<_Probe> with SavedDataRetry {
  bool _saved = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    widget.state.calls++;
    setState(() => _saved = !widget.state.online);
    showingSavedData(_saved);
  }

  @override
  Future<void> retryLoad() => _load();

  @override
  Widget build(BuildContext context) =>
      _saved ? const SavedDataBanner(noSignal: true) : const Text('fresh');
}

void main() {
  testWidgets('B7: saved data retries by itself and stops once fresh', (
    t,
  ) async {
    final loads = _Loads();
    await t.pumpWidget(MaterialApp(home: _Probe(loads)));
    expect(loads.calls, 1);
    expect(find.textContaining('No signal — showing saved data'), findsOne);

    await t.pump(SavedDataRetry.retryEvery);
    expect(loads.calls, 2, reason: 'still offline, tried again');

    loads.online = true;
    await t.pump(SavedDataRetry.retryEvery);
    await t.pump();
    expect(loads.calls, 3);
    expect(find.text('fresh'), findsOneWidget);
    expect(find.byType(SavedDataBanner), findsNothing);

    await t.pump(SavedDataRetry.retryEvery * 3);
    expect(loads.calls, 3, reason: 'no retries once fresh');
  });

  testWidgets('B7: coming back to the app retries at once', (t) async {
    final loads = _Loads();
    await t.pumpWidget(MaterialApp(home: _Probe(loads)));
    loads.online = true;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    expect(loads.calls, 2);
    expect(find.text('fresh'), findsOneWidget);
  });

  testWidgets('B7: a server error is not blamed on the signal', (t) async {
    await t.pumpWidget(
      const MaterialApp(home: SavedDataBanner(noSignal: false)),
    );
    expect(find.textContaining('Server not answering'), findsOne);
    expect(find.textContaining('No signal'), findsNothing);
  });
}
