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
    expect(find.text('1 sample scanned'), findsOneWidget);
    expect(find.text('Continue with 1 sample'), findsOneWidget);
  });

  testWidgets('a swab tube is "Swab 1", as on the sample record (D4)', (
    t,
  ) async {
    final swab = parseEtbic('0001-ETBIC-TST/TS1/2026')!;
    await open(t, ScanScreen(repeatFor: patient, firstTube: swab));
    expect(find.textContaining('Swab 1'), findsWidgets);
    expect(find.textContaining('Tongue swab'), findsNothing);
  });

  testWidgets('a repeat visit names the patient before any scan (C4)', (
    t,
  ) async {
    await open(t, ScanScreen(repeatFor: patient));
    expect(find.text('ANOTHER VISIT'), findsOneWidget);
    expect(find.text('Test Child'), findsOneWidget);
    expect(
      find.text(
        'Scan this visit’s samples for Test Child (0001-ETBIC-TST/2026).',
      ),
      findsOneWidget,
    );
    expect(find.text('ONE QR FOR ONE SAMPLE'), findsNothing);
    expect(find.text('Let’s start with the labels.'), findsNothing);
  });

  testWidgets('adding tubes keeps none of the new-patient wording (C5)', (
    t,
  ) async {
    await open(t, ScanScreen(addTo: patient));
    expect(find.text('ADDING SAMPLES'), findsOneWidget);
    expect(find.text('Test Child'), findsOneWidget);
    expect(find.text('ONE QR FOR ONE SAMPLE'), findsNothing);
    expect(find.text('Let’s start with the labels.'), findsNothing);
  });

  testWidgets('Continue is pinned, not at the end of the scroll (C5)', (
    t,
  ) async {
    await open(t, ScanScreen(repeatFor: patient, firstTube: tube));
    final cont = find.text('Continue with 1 sample');
    expect(cont, findsOneWidget);
    expect(
      find.ancestor(of: cont, matching: find.byType(SingleChildScrollView)),
      findsNothing,
    );
  });

  testWidgets('the frame hint sits on a dark pill (C5)', (t) async {
    await open(t, const ScanScreen());
    final pill = find.ancestor(
      of: find.text('Keep the QR label inside the frame'),
      matching: find.byType(DecoratedBox),
    );
    expect(pill, findsWidgets);
    final box = t.widget<DecoratedBox>(pill.first).decoration as BoxDecoration;
    expect(box.color!.a, greaterThan(0.5));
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
    expect(find.textContaining('The 1 scanned sample will be dropped'), findsOne);
    expect(find.textContaining('scan it again'), findsOne);

    await t.tap(find.text('Keep scanning'));
    await t.pumpAndSettle();
    expect(find.text('1 sample scanned'), findsOneWidget);

    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.tap(find.text('Leave'));
    await t.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });

  /// Types [code] into "Enter code manually", as a scan would deliver it.
  Future<void> enter(WidgetTester t, String code) async {
    // The panel scrolls; on the short test screen the button can sit under
    // the pinned Continue bar until it is scrolled up, as a rider would.
    await t.ensureVisible(find.text('Enter code manually'));
    await t.pumpAndSettle();
    await t.tap(find.text('Enter code manually'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), code);
    await t.tap(find.text('Continue').last);
    await t.pump();
  }

  testWidgets('a refused scan is red, buzzes, and leaves Continue clear (B3)', (
    t,
  ) async {
    final haptics = <String?>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          haptics.add(call.arguments as String?);
        }
        return null;
      },
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await open(t, ScanScreen(firstTube: tube));
    await enter(t, '0002-ETBIC-TST/ST-1/2026');

    expect(find.byKey(const ValueKey('scan-message-refused')), findsOneWidget);
    expect(find.textContaining('belongs to a different patient'), findsOne);
    expect(haptics, isNotEmpty);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('1 sample scanned'), findsOneWidget);
    final cont = find.text('Continue with 1 sample');
    await t.ensureVisible(cont);
    await t.pump();
    expect(cont.hitTestable(), findsOneWidget);

    // A refusal stays long enough to read, then goes.
    await t.pump(const Duration(seconds: 5));
    expect(find.byKey(const ValueKey('scan-message-refused')), findsOneWidget);
    await t.pump(const Duration(seconds: 2));
    expect(find.byKey(const ValueKey('scan-message-refused')), findsNothing);
  });

  testWidgets(
    'scanning the same tube again is said quietly, not refused (B3)',
    (t) async {
      await open(t, ScanScreen(firstTube: tube));
      await enter(t, tube.code);
      expect(find.byKey(const ValueKey('scan-message-quiet')), findsOneWidget);
      expect(find.textContaining('Already scanned'), findsOne);
      await t.pump(const Duration(seconds: 4));
    },
  );
}
