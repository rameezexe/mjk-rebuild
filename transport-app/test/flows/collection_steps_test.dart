import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:signature/signature.dart';

import 'package:mjk_transport/core/api_client.dart';
import 'package:mjk_transport/core/collect_draft.dart';
import 'package:mjk_transport/core/draft_store.dart';
import 'package:mjk_transport/core/location.dart';
import 'package:mjk_transport/core/models.dart';
import 'package:mjk_transport/core/sample_saver.dart';
import 'package:mjk_transport/screens/collect_screen.dart';
import 'package:mjk_transport/screens/repeat_collect_screen.dart';
import 'package:mjk_transport/screens/sample_form_screen.dart';
import 'package:mjk_transport/theme.dart';
import 'package:mjk_transport/widgets/collection_steps.dart';

class TestLocation extends LocationService {
  TestLocation(super.api);
  @override
  Future<Fix> currentFix({
    Duration timeout = const Duration(seconds: 25),
  }) async => Fix(
    latitude: 19,
    longitude: 72,
    accuracyM: 10,
    capturedAt: DateTime.now(),
    isMocked: false,
  );
}

const geography = [
  {
    'id': 1,
    'name': 'Test city',
    'districts': [
      {
        'id': 11,
        'name': 'Test district',
        'units': [
          {'name': 'TU-1'},
        ],
      },
    ],
    'labs': [
      {'id': 5, 'name': 'Test lab'},
    ],
  },
];

Future<void> settle(WidgetTester t) async {
  await t.runAsync(() async {
    for (var i = 0; i < 8; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 70));
      await t.pump(const Duration(milliseconds: 100));
    }
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late ApiClient api;
  late CollectDraft draft;
  late List<http.Request> posts;
  final boundaryKey = GlobalKey();

  setUpAll(() async {
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
    for (final family in ['DMSans', 'Manrope']) {
      final loader = FontLoader(family)
        ..addFont(rootBundle.load('assets/fonts/$family.ttf'));
      await loader.load();
    }
  });

  setUp(() async {
    temp = Directory.systemTemp.createTempSync('mjk-ui-test-');
    FlutterSecureStorage.setMockInitialValues({'mjk.token': 'test'});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => temp.path,
        );
    posts = [];
    api = ApiClient(
      client: MockClient((req) async {
        if (req.method == 'POST') posts.add(req);
        final path = req.url.path;
        dynamic result = <String, dynamic>{};
        if (path.endsWith('programme-geography')) result = geography;
        if (path.endsWith('pickup-nearby')) {
          result = {'match': null, 'facilities': [], 'remembered': []};
        }
        if (path.endsWith('/samples') && req.method == 'POST') {
          result = {
            'id': 'sample-test',
            'qrCode': '9005-ETBIC-TST/2026',
            'status': 'COLLECTED',
          };
        }
        return http.Response(
          jsonEncode(result),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    final image = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    final photo = await DraftStore.instance.writePhoto(
      'test.png',
      UploadFile('test.png', image),
    );
    draft = CollectDraft(
      qrCode: '9005-ETBIC-TST/2026',
      labelCodes: ['9005-ETBIC-TST/ST-1/2026'],
      pickupKind: 'HOUSE',
      boxPhoto: photo,
      temperatureC: 4.2,
      consentBy: 'MJK_NGO',
      formPages: [photo],
    );
  });
  tearDown(() async {
    await DraftStore.instance.clear();
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  Future<void> seed({
    int page = 0,
    SaverProgress progress = const SaverProgress(),
    String? projectId = 'TST-5',
  }) async {
    final city = ProgrammeCity.fromJson(geography.single);
    await DraftStore.instance.save(
      CollectionDraftSnapshot(
        startedAt: DateTime.now(),
        step: 2,
        uiPage: page,
        draft: draft,
        progress: progress,
        form: FormDraft(
          annexure: [draft.boxPhoto!, draft.boxPhoto!],
          name: 'Test Child',
          sex: 'FEMALE',
          ageYears: '1',
          ageMonths: '4',
          nikshayId: '12345678',
          projectId: projectId,
          city: city,
          tbDistrict: city.districts.single,
          treatmentUnit: 'TU-1',
          fatherName: 'Father Test',
          fatherMobile: '9000000001',
          motherName: 'Mother Test',
          motherMobile: '9000000002',
          guardianName: 'Guardian Test',
          guardianMobile: '9000000003',
          patientType: 'PRIVATE',
          irlLabId: 5,
          ackRelation: 'Mother',
          signaturePoints: [
            Point(const Offset(10, 10), PointType.tap, 1),
            Point(const Offset(40, 30), PointType.move, 1),
          ],
        ),
      ),
    );
  }

  Widget host(Widget child) => MultiProvider(
    providers: [
      Provider<ApiClient>.value(value: api),
      ChangeNotifierProvider<LocationService>(create: (_) => TestLocation(api)),
    ],
    child: MaterialApp(
      theme: buildTheme(),
      home: RepaintBoundary(key: boundaryKey, child: child),
    ),
  );

  Finder input(String label) => find.byWidgetPredicate(
    (w) => w is TextField && w.decoration?.labelText == label,
  );

  test(
    'rapid checkpoints retain the latest page and clear waits for pending writes',
    () async {
      await Future.wait(
        List.generate(
          12,
          (i) => DraftStore.instance.save(
            CollectionDraftSnapshot(
              startedAt: DateTime.now(),
              step: 2,
              uiPage: i,
              draft: draft,
              form: FormDraft(name: 'Draft $i'),
            ),
          ),
        ),
      );
      final latest = await DraftStore.instance.load();
      expect(latest!.uiPage, 11);
      expect(latest.form!.name, 'Draft 11');
      final pending = DraftStore.instance.save(latest);
      await DraftStore.instance.clear();
      await pending;
      expect(await DraftStore.instance.exists(), isFalse);
      final oldJson = latest.toJson()..remove('uiPage');
      expect((await CollectionDraftSnapshot.fromJson(oldJson)).uiPage, 0);
    },
  );

  // A4: 8 of the first 39 Project IDs were typed wrong. The form fills it in
  // from the scanned serial; a value the rider typed is kept.
  testWidgets('Project ID is filled in from the scanned serial', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.runAsync(() => seed(page: 1, projectId: null));
    await t.runAsync(
      () => t.pumpWidget(host(SampleFormScreen(draft: draft))),
    );
    await settle(t);
    final field = t.widget<TextField>(input('Project ID *'));
    expect(field.controller!.text, '9005-ETBIC-TST');
    expect(field.readOnly, isFalse);
  });

  testWidgets(
    'all original values survive step navigation and reach the save payload',
    (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.runAsync(() => seed());
      expect(
        (await t.runAsync(() => DraftStore.instance.load()))?.form?.name,
        'Test Child',
      );
      await t.runAsync(
        () => t.pumpWidget(host(SampleFormScreen(draft: draft))),
      );
      await settle(t);
      expect(find.text('Annexure pages'), findsOneWidget);
      await t.runAsync(() => t.tap(find.text('Continue')));
      await settle(t);
      expect(input('Participant Name *'), findsOneWidget);
      await t.enterText(input('Participant Name *'), 'Edited Child');
      expect(t.widget<TextField>(input('Months')).controller!.text, '4');
      expect(
        t.widget<TextField>(input('Nikshay ID (optional)')).controller!.text,
        '12345678',
      );
      expect(
        t.widget<TextField>(input('Project ID *')).controller!.text,
        'TST-5',
      );
      await t.runAsync(() => t.tap(find.text('Continue')));
      await settle(t);
      for (final relation in ['Father', 'Mother', 'Guardian']) {
        expect(input('$relation name'), findsOneWidget);
      }
      await t.runAsync(() => t.tap(find.text('Continue')));
      await settle(t);
      expect(find.text('Check and sign'), findsOneWidget);
      expect(find.text('Edited Child'), findsOneWidget);
      await t.runAsync(() => t.tap(find.text('Back')));
      await settle(t);
      expect(
        t.widget<TextField>(input('Mother name')).controller!.text,
        'Mother Test',
      );
      await t.runAsync(() => t.tap(find.text('Back')));
      await settle(t);
      expect(
        t.widget<TextField>(input('Participant Name *')).controller!.text,
        'Edited Child',
      );
      // Save a render for visual inspection of the phone-size native form.
      await t.runAsync(() async {
        final b =
            boundaryKey.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        final png = await (await b.toImage(
          pixelRatio: 2,
        )).toByteData(format: ui.ImageByteFormat.png);
        await File(
          '/private/tmp/mjk-native-child.png',
        ).writeAsBytes(png!.buffer.asUint8List());
      });
      await t.runAsync(() => t.tap(find.text('Continue')));
      await settle(t);
      await t.runAsync(() => t.tap(find.text('Continue')));
      await settle(t);
      await t.runAsync(() => t.tap(find.text('Save sample')));
      await settle(t);
      expect(find.text('Sample saved'), findsOneWidget);
      expect(find.textContaining('is recorded.'), findsOneWidget);
      expect(find.textContaining('run'), findsNothing);
      // B4: behind the popup the button says it is done, not still spinning.
      expect(find.text('Saved'), findsOneWidget);
      expect(find.text('Saving…'), findsNothing);
      // Phone check: pulling down the notification shade over "Sample saved"
      // paused the app, and the pause checkpoint wrote the cleared draft back.
      await t.runAsync(() async {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      });
      expect(
        await t.runAsync(() => DraftStore.instance.exists()),
        isFalse,
        reason: 'a saved collection must not come back as a draft',
      );
      final payload = jsonDecode(
        posts.firstWhere((r) => r.url.path.endsWith('/samples')).body,
      );
      expect(payload['patientName'], 'Edited Child');
      expect(payload['ageYears'], 1);
      expect(payload['ageMonths'], 4);
      expect(payload['nikshayId'], '12345678');
      expect(payload['projectId'], 'TST-5');
      expect(payload['treatmentUnit'], 'TU-1');
      expect(payload['patientType'], 'PRIVATE');
      expect(payload['fatherMobile'], '9000000001');
      expect(payload['motherMobile'], '9000000002');
      expect(payload['guardianMobile'], '9000000003');
      final leg = jsonDecode(
        posts.firstWhere((r) => r.url.path.endsWith('/legs')).body,
      );
      expect(leg['ackName'], 'Mother Test');
      expect(leg['ackDesignation'], 'Mother');
      expect(
        posts.where((r) => r.url.path.endsWith('/photos/annexure')).length,
        2,
      );
      await t.pumpWidget(const SizedBox.shrink());
      await settle(t);
    },
  );

  /// A home page with one button that pushes [screen], so the screen has a
  /// route beneath it to pop back to.
  Widget launcher(Widget screen) => Builder(
    builder: (ctx) => Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () => Navigator.of(
            ctx,
          ).push(MaterialPageRoute<void>(builder: (_) => screen)),
          child: const Text('open'),
        ),
      ),
    ),
  );

  Future<void> discardFromPickup(WidgetTester t) async {
    await t.runAsync(
      () => t.pumpWidget(
        host(
          launcher(
            CollectScreen(qrCode: draft.qrCode, labelCodes: draft.labelCodes),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await settle(t);
    expect(find.text('Sample Pick up and cold chain tracking'), findsOneWidget);
    // Android back: PopScope blocks it and asks first.
    await t.runAsync(() => t.binding.handlePopRoute());
    await settle(t);
    expect(find.text('Discard this collection?'), findsOneWidget);
    await t.tap(find.text('Discard'));
    await settle(t);
    expect(find.text('open'), findsOneWidget);
  }

  testWidgets('Discard on the pickup step deletes this patient\'s draft', (
    t,
  ) async {
    await t.runAsync(
      () => DraftStore.instance.save(
        CollectionDraftSnapshot(
          startedAt: DateTime.now(),
          step: 1,
          draft: draft,
        ),
      ),
    );
    await discardFromPickup(t);
    expect(await t.runAsync(() => DraftStore.instance.exists()), isFalse);
    await t.pumpWidget(const SizedBox.shrink());
    await settle(t);
  });

  testWidgets('Discard on the pickup step leaves another patient\'s draft', (
    t,
  ) async {
    final other = CollectDraft(
      qrCode: '9006-ETBIC-TST/2026',
      labelCodes: ['9006-ETBIC-TST/ST-1/2026'],
      pickupKind: 'HOUSE',
      consentBy: 'MJK_NGO',
      formPages: [],
    );
    await t.runAsync(
      () => DraftStore.instance.save(
        CollectionDraftSnapshot(
          startedAt: DateTime.now(),
          step: 1,
          draft: other,
        ),
      ),
    );
    await discardFromPickup(t);
    final kept = await t.runAsync(() => DraftStore.instance.load());
    expect(kept?.draft.qrCode, '9006-ETBIC-TST/2026');
    await t.pumpWidget(const SizedBox.shrink());
    await settle(t);
  });

  testWidgets(
    'resuming through pickup retains the patient form, page and upload progress',
    (t) async {
      await t.runAsync(
        () => seed(
          page: 3,
          progress: const SaverProgress(
            sampleId: 'sample-test',
            legDone: true,
            uploaded: {'annexure-0'},
          ),
        ),
      );
      await t.runAsync(
        () => t.pumpWidget(
          host(
            CollectScreen(qrCode: draft.qrCode, labelCodes: draft.labelCodes),
          ),
        ),
      );
      await settle(t);
      await settle(t);
      expect(find.text('Check and sign'), findsOneWidget);
      expect(find.text('Test Child'), findsOneWidget);
      final saved = await t.runAsync(() => DraftStore.instance.load());
      expect(saved!.uiPage, 3);
      expect(saved.form!.ageMonths, '4');
      expect(saved.progress.sampleId, 'sample-test');
      expect(saved.progress.uploaded, {'annexure-0'});
      await t.pumpWidget(const SizedBox.shrink());
      await settle(t);
    },
  );

  testWidgets(
    'the keyboard\'s Next key walks the child and contacts steps (A5)',
    (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.runAsync(() => seed(page: 1));
      await t.runAsync(
        () => t.pumpWidget(host(SampleFormScreen(draft: draft))),
      );
      await settle(t);

      bool focused(String label) => t
          .widget<EditableText>(
            find.descendant(
              of: input(label),
              matching: find.byType(EditableText),
            ),
          )
          .focusNode
          .hasFocus;

      Future<void> walk(List<String> labels) async {
        await t.tap(input(labels.first));
        await t.pump();
        for (final next in labels.skip(1)) {
          await t.testTextInput.receiveAction(TextInputAction.next);
          await t.pump();
          expect(
            focused(next),
            isTrue,
            // One pump, not a settle: Next pressed while the page is still
            // scrolling must not land on the Back button (it did, before the
            // form had its own focus group).
            reason:
                'Next should land on $next, not '
                '${FocusManager.instance.primaryFocus?.rect}',
          );
        }
      }

      await walk(['Years', 'Months', 'Nikshay ID (optional)', 'Project ID *']);
      expect(
        t.widget<TextField>(input('Project ID *')).textInputAction,
        TextInputAction.done,
      );

      await t.runAsync(() => t.tap(find.text('Continue')));
      await settle(t);
      await walk([
        for (final r in ['Father', 'Mother', 'Guardian']) ...[
          '$r name',
          '$r mobile',
        ],
      ]);
      expect(
        t.widget<TextField>(input('Guardian mobile')).textInputAction,
        TextInputAction.done,
      );

      await t.pumpWidget(const SizedBox.shrink());
      await settle(t);
    },
  );

  testWidgets('Back from a repeat visit keeps its annexure and signature (A10)', (
    t,
  ) async {
    final repeatApi = ApiClient(
      client: MockClient(
        (req) async => http.Response(
          jsonEncode({
            'id': 'p1',
            'qrCode': '9005-ETBIC-TST/2026',
            'status': 'DELIVERED',
            'motherName': 'Mother Test',
          }),
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
    final work = RepeatVisitWork()
      ..annexure.add(
        UploadFile(
          'a.png',
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
          ),
        ),
      )
      ..signaturePoints = [
        Point(const Offset(10, 10), PointType.tap, 1),
        Point(const Offset(20, 20), PointType.move, 1),
        Point(const Offset(30, 30), PointType.tap, 1),
      ];
    await t.pumpWidget(
      MultiProvider(
        providers: [Provider<ApiClient>.value(value: repeatApi)],
        child: MaterialApp(
          theme: buildTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => RepeatCollectScreen(
                      draft: draft,
                      sampleId: 'p1',
                      work: work,
                    ),
                  ),
                ),
                child: const Text('pickup'),
              ),
            ),
          ),
        ),
      ),
    );

    for (var visit = 0; visit < 2; visit++) {
      await t.tap(find.text('pickup'));
      await settle(t);
      expect(find.text('1 added'), findsOneWidget, reason: 'visit $visit');
      expect(find.text('Sign here'), findsNothing, reason: 'signature kept');
      await t.runAsync(() => t.binding.handlePopRoute());
      await settle(t);
      expect(find.text('Go back to step one?'), findsNothing);
      expect(find.text('pickup'), findsOneWidget);
    }
    expect(work.annexure, hasLength(1));
    expect(work.signaturePoints, hasLength(3));
  });

  testWidgets(
    'a repeat visit has Back on every step and something to review (C4)',
    (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final repeatApi = ApiClient(
        client: MockClient(
          (req) async => http.Response(
            jsonEncode({
              'id': 'p1',
              'qrCode': '9005-ETBIC-TST/2026',
              'status': 'DELIVERED',
              'motherName': 'Mother Test',
            }),
            200,
            headers: {'content-type': 'application/json'},
          ),
        ),
      );
      final work = RepeatVisitWork()..annexure.add(draft.boxPhoto!);
      await t.pumpWidget(
        MultiProvider(
          providers: [Provider<ApiClient>.value(value: repeatApi)],
          child: MaterialApp(
            theme: buildTheme(),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => RepeatCollectScreen(
                        draft: draft,
                        sampleId: 'p1',
                        tubeNames: const ['Swab 1'],
                        work: work,
                      ),
                    ),
                  ),
                  child: const Text('pickup'),
                ),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('pickup'));
      await settle(t);
      expect(find.text('Step 2 of 3'), findsOneWidget);
      // Back from the annexure step returns to pickup.
      await t.runAsync(
        () => t.tap(find.widgetWithText(OutlinedButton, 'Back')),
      );
      await settle(t);
      expect(find.text('pickup'), findsOneWidget);

      await t.tap(find.text('pickup'));
      await settle(t);
      await t.runAsync(() => t.tap(find.text('Continue')));
      await settle(t);
      expect(find.text('Step 3 of 3'), findsOneWidget);
      expect(find.text('COLLECTION SUMMARY'), findsOneWidget);
      expect(find.text('Patient’s house'), findsOneWidget);
      expect(find.text('4.2 °C'), findsOneWidget);
      expect(find.text('1 page'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) => w is InputDecorator && w.decoration.labelText == 'Signed by *',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('handed the tube over'), findsNothing);
      // Back from Review returns to the annexure step, not out of the visit.
      await t.runAsync(
        () => t.tap(find.widgetWithText(OutlinedButton, 'Back')),
      );
      await settle(t);
      expect(find.text('Step 2 of 3'), findsOneWidget);
    },
  );

  group('C3: changing a step from Review', () {
    Future<void> tapRow(WidgetTester t, String label) async {
      final row = find.widgetWithText(ListTile, label);
      await t.ensureVisible(row);
      await t.pump();
      await t.runAsync(() => t.tap(row));
      await settle(t);
    }

    testWidgets(
      'a form step opens, then "Back to review" returns straight there',
      (t) async {
        t.view.physicalSize = const Size(390, 844);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        await t.runAsync(() => seed(page: 3));
        await t.runAsync(
          () => t.pumpWidget(host(SampleFormScreen(draft: draft))),
        );
        await settle(t);
        expect(find.text('Check and sign'), findsOneWidget);
        for (final row in [
          'Sample Pick up and cold chain tracking',
          'Consent',
          'Annexure pages',
          'Participants details',
          'Contacts, specimens and lab',
        ]) {
          expect(
            find.widgetWithText(ListTile, row),
            findsOneWidget,
            reason: row,
          );
        }

        await tapRow(t, 'Annexure pages');
        expect(find.text('Step 3 of 6'), findsOneWidget);
        expect(find.text('Continue'), findsNothing);
        await t.runAsync(() => t.tap(find.text('Back to review')));
        await settle(t);
        expect(find.text('Check and sign'), findsOneWidget);
        expect(find.text('Save sample'), findsOneWidget);

        // An ordinary Continue again once back at Review.
        await tapRow(t, 'Participants details');
        await t.enterText(input('Participant Name *'), 'Edited Child');
        await t.runAsync(() => t.tap(find.text('Back to review')));
        await settle(t);
        expect(find.text('Check and sign'), findsOneWidget);
        expect(find.text('Edited Child'), findsOneWidget);
        await t.pumpWidget(const SizedBox.shrink());
        await settle(t);
      },
    );

    testWidgets('pickup opens the screen underneath and comes back to Review', (
      t,
    ) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.runAsync(() => seed(page: 3));
      await t.runAsync(
        () => t.pumpWidget(
          host(
            CollectScreen(qrCode: draft.qrCode, labelCodes: draft.labelCodes),
          ),
        ),
      );
      await settle(t);
      await settle(t);
      expect(find.text('Check and sign'), findsOneWidget);

      await tapRow(t, 'Sample Pick up and cold chain tracking');
      expect(find.text('Step 1 of 6'), findsOneWidget);
      expect(find.byType(SampleFormScreen), findsNothing);
      await t.runAsync(() => t.tap(find.text('Back to review')));
      await settle(t);
      await settle(t);
      // Straight to Review: consent is not shown again on the way.
      expect(find.text('Check and sign'), findsOneWidget);
      expect(find.text('Test Child'), findsOneWidget);

      await tapRow(t, 'Consent');
      expect(find.text('Step 2 of 6'), findsOneWidget);
      await t.runAsync(() => t.tap(find.text('Back to review')));
      await settle(t);
      await settle(t);
      expect(find.text('Check and sign'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
      await settle(t);
    });
  });

  group('C3: finish later', () {
    testWidgets('from Review: home, a note, and the draft kept at Review', (
      t,
    ) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.runAsync(() => seed(page: 3));
      await t.runAsync(
        () => t.pumpWidget(
          host(
            launcher(
              CollectScreen(qrCode: draft.qrCode, labelCodes: draft.labelCodes),
            ),
          ),
        ),
      );
      await t.runAsync(() => t.tap(find.text('open')));
      await settle(t);
      await settle(t);
      expect(find.text('Check and sign'), findsOneWidget);

      await t.runAsync(() => t.tap(find.text('Finish later')));
      await settle(t);
      expect(find.byType(CollectScreen), findsNothing);
      expect(find.byType(SampleFormScreen), findsNothing);
      expect(find.text('open'), findsOneWidget);
      expect(
        find.text('Kept on this phone. Resume it from here.'),
        findsOneWidget,
      );
      final kept = await t.runAsync(() => DraftStore.instance.load());
      expect(kept!.step, 2);
      expect(kept.uiPage, 3);
      expect(kept.form!.name, 'Test Child');
      await t.pumpWidget(const SizedBox.shrink());
      await settle(t);
    });

    testWidgets('from pickup: the draft is kept at step one', (t) async {
      await t.runAsync(
        () => t.pumpWidget(
          host(
            launcher(
              CollectScreen(qrCode: draft.qrCode, labelCodes: draft.labelCodes),
            ),
          ),
        ),
      );
      await t.runAsync(() => t.tap(find.text('open')));
      await settle(t);
      await t.runAsync(() => t.tap(find.text('Finish later')));
      await settle(t);
      expect(find.byType(CollectScreen), findsNothing);
      final kept = await t.runAsync(() => DraftStore.instance.load());
      expect(kept!.step, 1);
      expect(kept.draft.qrCode, draft.qrCode);
      await t.pumpWidget(const SizedBox.shrink());
      await settle(t);
    });

    testWidgets('not offered on a repeat visit, whose pages live in memory', (
      t,
    ) async {
      await t.runAsync(
        () => t.pumpWidget(
          host(
            CollectScreen(
              qrCode: draft.qrCode,
              labelCodes: draft.labelCodes,
              existingSampleId: 'sample-test',
            ),
          ),
        ),
      );
      await settle(t);
      expect(find.text('Finish later'), findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
      await settle(t);
    });
  });

  group('C6: fewer repeated choices', () {
    Future<void> seedForm(FormDraft form, {int page = 1}) =>
        DraftStore.instance.save(
          CollectionDraftSnapshot(
            startedAt: DateTime.now(),
            step: 2,
            uiPage: page,
            draft: draft,
            form: form,
          ),
        );

    Future<void> open(WidgetTester t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.runAsync(
        () => t.pumpWidget(host(SampleFormScreen(draft: draft))),
      );
      await settle(t);
    }

    ProgrammeCity? chosenCity(WidgetTester t) => t
        .widget<DropdownButtonFormField<ProgrammeCity>>(
          find.byType(DropdownButtonFormField<ProgrammeCity>),
        )
        .initialValue;

    testWidgets('the city this phone used last is chosen already', (t) async {
      FlutterSecureStorage.setMockInitialValues({
        'mjk.token': 'test',
        'mjk.lastCityId': '2',
      });
      final two = [
        geography.single,
        {'id': 2, 'name': 'Second city', 'districts': [], 'labs': []},
      ];
      api = ApiClient(
        client: MockClient(
          (req) async => http.Response(
            jsonEncode(req.url.path.endsWith('programme-geography') ? two : {}),
            200,
            headers: {'content-type': 'application/json'},
          ),
        ),
      );
      await t.runAsync(() => seedForm(const FormDraft(name: 'Test Child')));
      await open(t);
      expect(chosenCity(t)?.name, 'Second city');
      await t.pumpWidget(const SizedBox.shrink());
      await settle(t);
    });

    testWidgets('a city chosen in the draft is kept over the remembered one', (
      t,
    ) async {
      FlutterSecureStorage.setMockInitialValues({
        'mjk.token': 'test',
        'mjk.lastCityId': '2',
      });
      await t.runAsync(() => seed(page: 1));
      await open(t);
      expect(chosenCity(t)?.name, 'Test city');
      await t.pumpWidget(const SizedBox.shrink());
      await settle(t);
    });

    testWidgets('one contact: they are already chosen as "Signed by"', (
      t,
    ) async {
      final city = ProgrammeCity.fromJson(geography.single);
      await t.runAsync(
        () => seedForm(
          FormDraft(
            annexure: [draft.boxPhoto!],
            name: 'Test Child',
            sex: 'FEMALE',
            ageYears: '1',
            projectId: 'TST-5',
            city: city,
            tbDistrict: city.districts.single,
            treatmentUnit: 'TU-1',
            motherName: 'Mother Test',
            motherMobile: '9000000002',
            irlLabId: 5,
          ),
          page: 2,
        ),
      );
      await open(t);
      await t.runAsync(() => t.tap(find.text('Continue')));
      await settle(t);
      expect(find.text('Check and sign'), findsOneWidget);
      expect(find.text('Mother — Mother Test'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
      await settle(t);
    });

    testWidgets('two contacts: nobody is chosen for the rider', (t) async {
      await t.runAsync(
        () => seed(page: 2).then((_) async {
          final snap = await DraftStore.instance.load();
          final f = snap!.form!;
          await DraftStore.instance.save(
            CollectionDraftSnapshot(
              startedAt: snap.startedAt,
              step: 2,
              uiPage: 2,
              draft: draft,
              form: FormDraft(
                annexure: f.annexure,
                name: f.name,
                sex: f.sex,
                ageYears: f.ageYears,
                projectId: f.projectId,
                city: f.city,
                tbDistrict: f.tbDistrict,
                treatmentUnit: f.treatmentUnit,
                fatherName: f.fatherName,
                fatherMobile: f.fatherMobile,
                motherName: f.motherName,
                motherMobile: f.motherMobile,
                irlLabId: f.irlLabId,
              ),
            ),
          );
        }),
      );
      await open(t);
      await t.runAsync(() => t.tap(find.text('Continue')));
      await settle(t);
      expect(find.text('Check and sign'), findsOneWidget);
      expect(find.text('Mother — Mother Test'), findsNothing);
      expect(find.text('Father — Father Test'), findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
      await settle(t);
    });
  });

  testWidgets('D5: pickup marks what it requires with *', (t) async {
    await t.runAsync(
      () => t.pumpWidget(
        host(CollectScreen(qrCode: draft.qrCode, labelCodes: draft.labelCodes)),
      ),
    );
    await settle(t);
    expect(find.text('COLLECTED FROM *'), findsOneWidget);
    expect(find.text('Photo of the sample box *'), findsOneWidget);
    expect(find.text('Box temperature *'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
    await settle(t);
  });

  // D6: steps 4 and 5 opened with an empty band at the top of their card.
  for (final (page, header) in [(1, 'PARTICIPANT'), (2, 'PARENT OR GUARDIAN')]) {
    testWidgets('D6: step ${page + 3} starts at the top of its card', (
      t,
    ) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.runAsync(() => seed(page: page));
      await t.runAsync(
        () => t.pumpWidget(host(SampleFormScreen(draft: draft))),
      );
      await settle(t);
      final card = t.getRect(
        find.ancestor(of: find.text(header), matching: find.byType(Card)),
      );
      expect(t.getRect(find.text(header)).top - card.top, lessThan(24));
      await t.pumpWidget(const SizedBox.shrink());
      await settle(t);
    });
  }

  // D8: a one-second timer in the screen rebuilt the whole form to move the
  // clock on the signature pad. The stamp now ticks by itself.
  testWidgets('D8: a second on the signing step does not rebuild the form', (
    t,
  ) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.runAsync(() => seed(page: 3));
    await t.runAsync(() => t.pumpWidget(host(SampleFormScreen(draft: draft))));
    await settle(t);
    expect(find.text('Check and sign'), findsOneWidget);
    final before = t.widget(find.byType(CollectionSteps));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1300)),
    );
    await t.pump();
    expect(identical(before, t.widget(find.byType(CollectionSteps))), isTrue);
    await t.pumpWidget(const SizedBox.shrink());
    await settle(t);
  });

  // Phone check: after Continue flagged a name with digits, fixing it left
  // "A name cannot contain numbers" up until the next Continue.
  testWidgets('a fixed box loses its error as it is edited', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.runAsync(() => seed(page: 1));
    await t.runAsync(() => t.pumpWidget(host(SampleFormScreen(draft: draft))));
    await settle(t);
    await t.enterText(input('Participant Name *'), 'Child9');
    await t.runAsync(() => t.tap(find.text('Continue')));
    await settle(t);
    await t.runAsync(() => t.tap(find.text('OK')));
    await settle(t);
    expect(find.text('A name cannot contain numbers'), findsOneWidget);
    await t.enterText(input('Participant Name *'), 'Child');
    await t.pump();
    expect(find.text('A name cannot contain numbers'), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
    await settle(t);
  });

  group('D5: contacts are a count', () {
    Future<void> openAt2(WidgetTester t, FormDraft form) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.runAsync(
        () => DraftStore.instance.save(
          CollectionDraftSnapshot(
            startedAt: DateTime.now(),
            step: 2,
            uiPage: 2,
            draft: draft,
            form: form,
          ),
        ),
      );
      await t.runAsync(
        () => t.pumpWidget(host(SampleFormScreen(draft: draft))),
      );
      await settle(t);
      expect(find.text('Contacts, specimens and lab'), findsOneWidget);
    }

    testWidgets('none yet: "at least 1"', (t) async {
      await openAt2(t, FormDraft(annexure: [draft.boxPhoto!]));
      expect(find.text('at least 1'), findsWidgets);
      expect(find.text('one required'), findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
      await settle(t);
    });

    testWidgets('one entered: no "ok", nothing left to say', (t) async {
      await openAt2(
        t,
        FormDraft(
          annexure: [draft.boxPhoto!],
          motherName: 'Mother Test',
          motherMobile: '9000000002',
        ),
      );
      expect(find.text('ok'), findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
      await settle(t);
    });
  });

  testWidgets('C8: pickup leads with "Location found", not coordinates', (
    t,
  ) async {
    await t.runAsync(
      () => t.pumpWidget(
        host(CollectScreen(qrCode: draft.qrCode, labelCodes: draft.labelCodes)),
      ),
    );
    await settle(t);
    expect(find.text('Location found · accurate to 10 m'), findsOneWidget);
    expect(find.text('19.00000, 72.00000'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
    await settle(t);
  });
}
