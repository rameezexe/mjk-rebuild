import 'package:flutter_test/flutter_test.dart';
import 'package:mjk_transport/main.dart';

void main() {
  testWidgets('app boots', (tester) async {
    await tester.pumpWidget(const MjkTransportApp());
    expect(find.byType(MjkTransportApp), findsOneWidget);
  });
}
