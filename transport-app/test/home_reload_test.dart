import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mjk_transport/screens/home_screen.dart';

/// A2: home must reload when the collection flow finishes, not when it starts.
///
/// The flow moves on by `pushReplacement` (scan -> form -> record). This pins
/// the behaviour [HomeScreen] relies on from [homeRouteObserver]: uncovering
/// home fires once, at the final pop, and a dialog closing over home does not.
class _Probe extends StatefulWidget {
  const _Probe(this.onUncovered);
  final VoidCallback onUncovered;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> with RouteAware {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    homeRouteObserver.subscribe(this, ModalRoute.of(context)! as PageRoute);
  }

  @override
  void dispose() {
    homeRouteObserver.unsubscribe(this);
    super.dispose();
  }

  @override
  void didPopNext() => widget.onUncovered();

  @override
  Widget build(BuildContext context) => const Text('home');
}

void main() {
  testWidgets('a replaced chain uncovers home once, at the final pop', (
    tester,
  ) async {
    var uncovered = 0;
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        navigatorObservers: [homeRouteObserver],
        home: _Probe(() => uncovered++),
      ),
    );

    nav.currentState!.push(
      MaterialPageRoute(builder: (_) => const Text('scan')),
    );
    await tester.pumpAndSettle();
    nav.currentState!.pushReplacement(
      MaterialPageRoute(builder: (_) => const Text('form')),
    );
    await tester.pumpAndSettle();
    nav.currentState!.pushReplacement(
      MaterialPageRoute(builder: (_) => const Text('record')),
    );
    await tester.pumpAndSettle();
    expect(uncovered, 0, reason: 'nothing is saved yet');

    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(uncovered, 1);

    showDialog<void>(
      context: nav.currentContext!,
      builder: (_) => const AlertDialog(content: Text('popup')),
    );
    await tester.pumpAndSettle();
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(uncovered, 1, reason: 'a dialog closing is not a return to home');
  });
}
