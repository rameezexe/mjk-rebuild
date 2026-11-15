import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mjk_transport/core/api_client.dart';
import 'package:mjk_transport/core/models.dart';
import 'package:mjk_transport/core/qr_label.dart';
import 'package:mjk_transport/screens/scan_screen.dart';
import 'package:mjk_transport/theme.dart';
import 'package:provider/provider.dart';

/// The scanner screen with no camera: the plugin's channel answers nothing,
/// which is enough to drive the list, the buttons and Back.
void main() {
  const channel = MethodChannel(
    'dev.steenbakker.mobile_scanner/scanner/method',
  );

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => null);
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  final patient = Sample.fromJson({
    'id': 'p1',
    'qrCode': '0001-ETBIC-TST/2026',
    'status': 'DELIVERED',
    'patientName': 'Test Child',
  });
  final tube = parseEtbic('0001-ETBIC-TST/ST-1/2026')!;

  /// Home with a button that opens [screen], so Back has somewhere to go.
  Future<void> open(WidgetTester t, Widget screen) async {
    final api = ApiClient(
      client: MockClient((_) async => http.Response('{}', 404)),
    );
    await t.pumpWidget(
      Provider<ApiClient>.value(
        value: api,
        child: MaterialApp(
          theme: buildTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(
                  context,
                ).push(MaterialPageRoute(builder: (_) => screen)),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
  }

  testWidgets('"Collect it" brings the tube it asked about (A8)', (t) async {
    await open(t, ScanScreen(repeatFor: patient, firstTube: tube));
    expect(find.text('1 tube scanned'), findsOneWidget);
    expect(find.text('Continue with 1 tube'), findsOneWidget);
  });

  testWidgets('Back with nothing scanned leaves at once (A9)', (t) async {
    await open(t, const ScanScreen());
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('Back with tubes scanned asks first (A9)', (t) async {
    await open(t, ScanScreen(repeatFor: patient, firstTube: tube));
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('Leave the scanner?'), findsOneWidget);
    expect(find.textContaining('The 1 scanned tube will be dropped'), findsOne);

    await t.tap(find.text('Keep scanning'));
    await t.pumpAndSettle();
    expect(find.text('1 tube scanned'), findsOneWidget);

    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.tap(find.text('Leave'));
    await t.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });
}
