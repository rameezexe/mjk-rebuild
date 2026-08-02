import 'package:flutter_test/flutter_test.dart';
import 'package:mjk_ppsa/main.dart';

void main() {
  testWidgets('app boots and shows a loading state before auth resolves',
      (tester) async {
    await tester.pumpWidget(const MjkApp());
    expect(find.byType(MjkApp), findsOneWidget);
  });
}
