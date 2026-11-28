/// The real screens, driven end to end against a fake server that answers as
/// the API does: BUG-4 (failures shown), BUG-5 (missing evidence re-attached to
/// the right stage), BUG-6 (an expired session signs out with a message) and
/// BUG-7 (the lab override, at check-in and at sign-off).
///
/// `sample_missing_evidence.json` is a real response from the API, captured
/// from a local test database: a collection saved with neither its box photo
/// nor its signature. Test data only.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mjk_transport/core/api_client.dart';
import 'package:mjk_transport/core/auth.dart';
import 'package:mjk_transport/core/location.dart';
import 'package:mjk_transport/core/models.dart';
import 'package:mjk_transport/core/submit_draft.dart';
import 'package:mjk_transport/core/update_check.dart';
import 'package:mjk_transport/core/time_format.dart';
import 'package:mjk_transport/screens/auth_screens.dart';
import 'package:mjk_transport/screens/otp_screens.dart';
import 'package:mjk_transport/screens/sample_detail_screen.dart';
import 'package:mjk_transport/screens/samples_screen.dart';
import 'package:mjk_transport/screens/sites_screen.dart';
import 'package:mjk_transport/screens/submit_ack_screen.dart';
import 'package:mjk_transport/screens/submit_checkin_screen.dart';
import 'package:mjk_transport/screens/submit_line_list_screen.dart';
import 'package:mjk_transport/widgets/common.dart';
import 'package:provider/provider.dart';
import 'package:signature/signature.dart';

/// A GPS that answers instantly, so screens that need a fix can be driven.
class FakeLocation extends LocationService {
  FakeLocation(super.api);
  @override
  Future<void> ensurePermission() async {}
  @override
  Future<Fix> currentFix({Duration timeout = const Duration(seconds: 25)}) async =>
      Fix(latitude: 19.07, longitude: 72.87, accuracyM: 20, capturedAt: DateTime.now(), isMocked: false);
}

/// A GPS that counts how often it is asked, and answers with a fix of a
/// chosen age -- an old one makes every later sample in a batch ask again.
class CountingLocation extends FakeLocation {
  CountingLocation(super.api, {this.age = Duration.zero});
  final Duration age;
  int asked = 0;
  @override
  Future<Fix> currentFix({Duration timeout = const Duration(seconds: 25)}) async {
    asked++;
    return Fix(latitude: 19.07, longitude: 72.87, accuracyM: 20,
        capturedAt: DateTime.now().subtract(age), isMocked: false);
  }
}

/// A GPS that never gets a fix, as indoors at a lab.
class NoFixLocation extends FakeLocation {
  NoFixLocation(super.api);
  int asked = 0;
  @override
  Future<Fix> currentFix({Duration timeout = const Duration(seconds: 25)}) async {
    asked++;
    throw TimeoutException('No location fix');
  }
}

Widget host(ApiClient api, Widget child, {AuthController? auth, LocationService? gps}) => MultiProvider(
      providers: [
        Provider<ApiClient>.value(value: api),
        ChangeNotifierProvider<AuthController>.value(value: auth ?? AuthController(api)),
        ChangeNotifierProvider<LocationService>(create: (_) => gps ?? FakeLocation(api)),
      ],
      child: MaterialApp(home: child),
    );

Future<void> sign(WidgetTester t) async {
  final pad = find.byType(Signature).first;
  await t.ensureVisible(pad);
  await t.pumpAndSettle();
  final c = t.getCenter(pad);
  final g = await t.startGesture(c - const Offset(40, 10));
  for (var i = 0; i < 10; i++) {
    await g.moveBy(const Offset(8, 3));
    await t.pump(const Duration(milliseconds: 16));
  }
  await g.up();
  await t.pump();
}

/// Lets real async work (PNG encoding of the signature) finish outside the
/// fake clock, then settles the UI. Repeated because each step may start more.
Future<void> settleReal(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pumpAndSettle();
  }
}

/// The same, for a screen with a ticking clock, which never "settles".
Future<void> settleTicking(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pump(const Duration(milliseconds: 500));
  }
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({'mjk.token': 'a.b.c'}));
  final s3 = File('test/flows/sample_missing_evidence.json').readAsStringSync();
  final id = (jsonDecode(s3) as Map)['id'] as String;

  group('BUG-5 on the real detail screen', () {
    testWidgets('a collection saved without its evidence shows both as missing', (t) async {
      final api = ApiClient(client: MockClient((r) async => http.Response(s3, 200)));
      await t.pumpWidget(host(api, SampleDetailScreen(sampleId: id)));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.text('Signature missing'), 200);
      expect(find.text('Box photo missing'), findsOneWidget);
      expect(find.text('Signature missing'), findsOneWidget);
      expect(find.text('Add now'), findsNWidgets(2));
    });

    testWidgets('a collection still in the bag offers to add a tube, not a new visit', (t) async {
      // Launch-day bug: one tube saved, the rest of the set never scanned.
      final api = ApiClient(client: MockClient((r) async => http.Response(s3, 200)));
      await t.pumpWidget(host(api, SampleDetailScreen(sampleId: id)));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.text('Add a sample to this collection'), 200);
      expect(find.text('Add a sample to this collection'), findsOneWidget);
      expect(find.text('Collect another sample'), findsNothing);
    });

    testWidgets('re-signing uploads to the collect stage, then the warning clears', (t) async {
      final requests = <String>[];
      var signed = false;
      final api = ApiClient(client: MockClient((r) async {
        requests.add('${r.method} ${r.url.path}?${r.url.query}');
        if (r.method == 'POST') {
          signed = true;
          return http.Response('{"key":"samples/$id/signature-x.png"}', 201);
        }
        final j = jsonDecode(s3) as Map<String, dynamic>;
        if (signed) (j['legs'] as List).first['ackSignatureKey'] = 'samples/$id/signature-x.png';
        return http.Response(jsonEncode(j), 200);
      }));
      await t.pumpWidget(host(api, SampleDetailScreen(sampleId: id)));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.text('Signature missing'), 200);
      final addSig = find.descendant(
          of: find.ancestor(of: find.text('Signature missing'), matching: find.byType(Row)).first,
          matching: find.text('Add now'));
      await t.ensureVisible(addSig);
      await t.pumpAndSettle();
      await t.tap(addSig);
      await t.pumpAndSettle();
      expect(find.text('Signature — Collect from point'), findsOneWidget);
      // Save is disabled until something is drawn.
      final save = find.widgetWithText(FilledButton, 'Save signature');
      expect(t.widget<FilledButton>(save).onPressed, isNull);
      await sign(t);
      await t.pumpAndSettle();
      expect(t.widget<FilledButton>(save).onPressed, isNotNull);
      await t.tap(save);
      await settleReal(t);
      final post = requests.firstWhere((r) => r.startsWith('POST'));
      expect(post, 'POST /api/transport/samples/$id/photos/signature?stage=COLLECT_FROM_POINT');
      expect(find.text('Signature missing'), findsNothing);
      expect(find.text('Box photo missing'), findsOneWidget);
      expect(find.text('Signature saved'), findsOneWidget);
    });

    testWidgets('BUG-4: a dropped connection during that upload is shown, not swallowed', (t) async {
      final api = ApiClient(client: MockClient((r) async {
        if (r.method == 'POST') throw const SocketException('gone');
        return http.Response(s3, 200);
      }));
      await t.pumpWidget(host(api, SampleDetailScreen(sampleId: id)));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.text('Signature missing'), 200);
      final addSig = find.descendant(
          of: find.ancestor(of: find.text('Signature missing'), matching: find.byType(Row)).first,
          matching: find.text('Add now'));
      await t.ensureVisible(addSig);
      await t.pumpAndSettle();
      await t.tap(addSig);
      await t.pumpAndSettle();
      await sign(t);
      await t.tap(find.text('Save signature'));
      await settleReal(t);
      expect(find.textContaining('No connection'), findsOneWidget);
      expect(find.text('Signature missing'), findsOneWidget); // still offered
    });
  });

  group('BUG-7 on the real check-in screen', () {
    Future<ApiClient> labAt(double metres) async => ApiClient(client: MockClient((r) async =>
        http.Response(jsonEncode([{'id': 1, 'name': 'Bandra IRL', 'city': 'Mumbai', 'distanceM': metres}]), 200)));

    testWidgets('outside the radius: blocked, but "I am at the lab" unblocks it', (t) async {
      await t.pumpWidget(host(await labAt(900), const SubmitCheckinScreen()));
      await t.pumpAndSettle();
      final cont = find.widgetWithText(FilledButton, 'Continue');
      expect(t.widget<FilledButton>(cont).onPressed, isNull);
      await t.tap(find.text('I am at the lab — record anyway'));
      await t.pumpAndSettle();
      expect(find.descendant(of: find.byType(AlertDialog), matching: find.textContaining('900 m from Bandra IRL')),
          findsOneWidget);
      await t.tap(find.widgetWithText(FilledButton, 'I am at the lab'));
      await t.pumpAndSettle();
      expect(find.text('Recording as at the lab'), findsOneWidget);
      expect(t.widget<FilledButton>(cont).onPressed, isNotNull);
    });

    testWidgets('cancelling the dialog keeps it blocked', (t) async {
      await t.pumpWidget(host(await labAt(900), const SubmitCheckinScreen()));
      await t.pumpAndSettle();
      await t.tap(find.text('I am at the lab — record anyway'));
      await t.pumpAndSettle();
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue')).onPressed, isNull);
    });

    testWidgets('inside the radius: no override offered', (t) async {
      await t.pumpWidget(host(await labAt(120), const SubmitCheckinScreen()));
      await t.pumpAndSettle();
      expect(find.text('I am at the lab — record anyway'), findsNothing);
      expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue')).onPressed, isNotNull);
    });
  });

  group('B1: check-in without signal says why', () {
    testWidgets('no GPS fix: plain words, no "ask an admin", reason above Continue', (t) async {
      final api = ApiClient(client: MockClient((r) async => http.Response('[]', 200)));
      await t.pumpWidget(host(api, const SubmitCheckinScreen(), gps: NoFixLocation(api)));
      await t.pumpAndSettle();
      expect(find.textContaining('TimeoutException'), findsNothing);
      expect(find.textContaining('Could not find your location'), findsOneWidget);
      expect(find.textContaining('Ask an admin'), findsNothing);
      expect(find.text('Waiting for your location'), findsOneWidget);
      expect(find.text('Your location is needed. Tap Retry.'), findsOneWidget);
      expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue')).onPressed, isNull);
    });

    testWidgets('lab list fails offline: says so, and Retry loads it', (t) async {
      var offline = true;
      final api = ApiClient(client: MockClient((r) async {
        if (offline) throw const SocketException('no signal');
        return http.Response(jsonEncode([{'id': 1, 'name': 'Bandra IRL', 'city': 'Mumbai', 'distanceM': 120}]), 200);
      }));
      await t.pumpWidget(host(api, const SubmitCheckinScreen()));
      await t.pumpAndSettle();
      expect(find.text('Labs not loaded'), findsOneWidget);
      expect(find.textContaining('Check your signal'), findsOneWidget);
      expect(find.textContaining('Ask an admin'), findsNothing);
      expect(find.text('The labs could not be loaded. Tap Retry.'), findsOneWidget);
      offline = false;
      await t.tap(find.descendant(of: find.ancestor(of: find.text('Labs not loaded'), matching: find.byType(ListTile)),
          matching: find.text('Retry')));
      await t.pumpAndSettle();
      expect(find.text('Bandra IRL'), findsOneWidget);
      expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue')).onPressed, isNotNull);
    });

    testWidgets('server answers with no located labs: "ask an admin" is right', (t) async {
      final api = ApiClient(client: MockClient((r) async => http.Response('[]', 200)));
      await t.pumpWidget(host(api, const SubmitCheckinScreen()));
      await t.pumpAndSettle();
      expect(find.text('No labs with a location'), findsOneWidget);
    });
  });

  group('B2: a missing field at sign-off is not a failure', () {
    Future<void> tapSubmitWith(WidgetTester t, {String name = '', bool signed = false}) async {
      final sample = Sample.fromJson(jsonDecode(s3) as Map<String, dynamic>);
      final draft = SubmitDraft(
          lab: const IrlLab(id: 1, name: 'Bandra IRL', city: 'Mumbai', distanceM: 100),
          fix: Fix(latitude: 19.07, longitude: 72.87, accuracyM: 20, capturedAt: DateTime.now(), isMocked: false));
      final api = ApiClient(client: MockClient((r) async => http.Response('{}', 201)));
      await t.pumpWidget(host(api, SubmitAckScreen(draft: draft, samples: [sample], ticked: {sample.id: {'STOOL_1'}})));
      await t.pump(const Duration(milliseconds: 500));
      if (name.isNotEmpty) await t.enterText(find.byType(TextField).first, name);
      if (signed) await sign(t);
      await t.tap(find.textContaining('Submit 1 sample'));
      await t.pump(const Duration(milliseconds: 500));
    }

    for (final c in [
      ('no technician name', '', false, 'Enter the lab technician name.'),
      ('digits in the name', '98765', true, 'The lab technician name cannot contain numbers.'),
      ('no signature', 'Lab Tech', false, 'Take the signature.'),
    ]) {
      testWidgets(c.$1, (t) async {
        await tapSubmitWith(t, name: c.$2, signed: c.$3);
        expect(find.text('One thing missing'), findsOneWidget);
        expect(find.text(c.$4), findsOneWidget);
        expect(find.text("That didn't go through"), findsNothing);
      });
    }
  });

  group('BUG-7 at sign-off', () {
    testWidgets('server refusal asks, then retries flagged as overridden', (t) async {
      final bodies = <Map<String, dynamic>>[];
      final api = ApiClient(client: MockClient((r) async {
        if (r.url.path.endsWith('/legs')) {
          final b = jsonDecode(r.body) as Map<String, dynamic>;
          bodies.add(b);
          if (b['geofenceOverridden'] != true) {
            return http.Response(jsonEncode({'message': 'Location is only accurate to 300 m. Move into the open and wait for a better signal.', 'code': 'LOCATION_UNVERIFIED', 'check': 'INACCURATE'}), 400);
          }
          return http.Response('{}', 201);
        }
        return http.Response('{"key":"k"}', 201);
      }));
      final sample = Sample.fromJson(jsonDecode(s3) as Map<String, dynamic>);
      final draft = SubmitDraft(
          lab: const IrlLab(id: 1, name: 'Bandra IRL', city: 'Mumbai', distanceM: 100),
          fix: Fix(latitude: 19.07, longitude: 72.87, accuracyM: 300, capturedAt: DateTime.now(), isMocked: false));
      await t.pumpWidget(host(api, SubmitAckScreen(draft: draft, samples: [sample], ticked: {sample.id: {'STOOL_1'}})));
      await t.pump(const Duration(milliseconds: 500));
      await t.enterText(find.byType(TextField).first, 'Lab Tech');
      await sign(t);
      await t.tap(find.textContaining('Submit 1 sample'));
      await settleTicking(t);
      expect(find.text('Location not confirmed'), findsOneWidget);
      expect(find.textContaining('accurate to 300 m'), findsOneWidget);
      expect(find.textContaining('Record anyway" if'), findsNothing);
      await t.tap(find.text('Record anyway'));
      await settleTicking(t);
      expect(bodies.length, 2);
      expect(bodies[0]['geofenceOverridden'], false);
      expect(bodies[1]['geofenceOverridden'], true);
      expect(find.text('2 samples submitted'), findsOneWidget);
      expect(find.text('Submitted to Bandra IRL.'), findsOneWidget);
      // B4: behind the popup the button says it is done, not still spinning.
      expect(find.text('Submitted'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('BUG-9: a hand-over the server already holds does not block the batch', (t) async {
      // The first sample's leg landed on an earlier tap whose reply was lost.
      final requests = <String>[];
      final first = Sample.fromJson(jsonDecode(s3) as Map<String, dynamic>);
      final second = Sample.fromJson({...jsonDecode(s3) as Map<String, dynamic>, 'id': 'other-sample'});
      final api = ApiClient(client: MockClient((r) async {
        requests.add('${r.method} ${r.url.path}');
        if (r.url.path == '/api/transport/samples/${first.id}/legs') {
          return http.Response('{"message":"That stage is already recorded"}', 409);
        }
        if (r.url.path.endsWith('/legs')) return http.Response('{}', 201);
        return http.Response('{"key":"k"}', 201);
      }));
      final draft = SubmitDraft(
          lab: const IrlLab(id: 1, name: 'Bandra IRL', city: 'Mumbai', distanceM: 100),
          fix: Fix(latitude: 19.07, longitude: 72.87, accuracyM: 10, capturedAt: DateTime.now(), isMocked: false));
      await t.pumpWidget(host(api, SubmitAckScreen(
          draft: draft,
          samples: [first, second],
          ticked: {first.id: {'STOOL_1'}, second.id: {'STOOL_1'}})));
      await t.pump(const Duration(milliseconds: 500));
      await t.enterText(find.byType(TextField).first, 'Lab Tech');
      await sign(t);
      await t.tap(find.textContaining('Submit 2 samples'));
      await settleTicking(t);
      expect(requests, contains('POST /api/transport/samples/other-sample/legs'));
      // Its signature still goes on, so the hand-over is not left half-evidenced.
      expect(requests, contains('POST /api/transport/samples/${first.id}/photos/signature'));
      expect(find.text('4 samples submitted'), findsOneWidget);
    });
  });

  group('B6: hand-over shows its progress', () {
    final draft = SubmitDraft(
        lab: const IrlLab(id: 1, name: 'Bandra IRL', city: 'Mumbai', distanceM: 100),
        fix: Fix(latitude: 19.07, longitude: 72.87, accuracyM: 10, capturedAt: DateTime.now(), isMocked: false));
    List<Sample> batch() => [
          for (final id in ['sample-a', 'sample-b'])
            Sample.fromJson({...jsonDecode(s3) as Map<String, dynamic>, 'id': id}),
        ];

    testWidgets('"Handing over 2 of 2…" while the second sample goes', (t) async {
      final gate = Completer<void>();
      final api = ApiClient(client: MockClient((r) async {
        if (r.url.path == '/api/transport/samples/sample-b/legs') await gate.future;
        return http.Response('{}', 201);
      }));
      final b = batch();
      await t.pumpWidget(host(api, SubmitAckScreen(draft: draft, samples: b, ticked: {for (final s in b) s.id: {'STOOL_1'}})));
      await t.pump(const Duration(milliseconds: 500));
      await t.enterText(find.byType(TextField).first, 'Lab Tech');
      await sign(t);
      await t.tap(find.textContaining('Submit 2 samples'));
      await settleTicking(t);
      expect(find.text('Handing over 2 of 2…'), findsOneWidget);
      gate.complete();
      await settleTicking(t);
      expect(find.text('4 samples submitted'), findsOneWidget);
    });

    testWidgets('a failure on the second says the first went through', (t) async {
      var failB = true;
      final api = ApiClient(client: MockClient((r) async {
        if (failB && r.url.path == '/api/transport/samples/sample-b/legs') {
          return http.Response('{"message":"Server busy"}', 500);
        }
        return http.Response('{}', 201);
      }));
      final b = batch();
      await t.pumpWidget(host(api, SubmitAckScreen(draft: draft, samples: b, ticked: {for (final s in b) s.id: {'STOOL_1'}})));
      await t.pump(const Duration(milliseconds: 500));
      await t.enterText(find.byType(TextField).first, 'Lab Tech');
      await sign(t);
      await t.tap(find.textContaining('Submit 2 samples'));
      await settleTicking(t);
      expect(find.textContaining('1 of 2 was handed over. Tap Submit to finish the rest.'), findsOneWidget);
      await t.tap(find.text('OK'));
      await settleTicking(t);
      expect(find.text('Submit the remaining 1 sample'), findsOneWidget);
      failB = false;
      await t.tap(find.text('Submit the remaining 1 sample'));
      await settleTicking(t);
      expect(find.text('4 samples submitted'), findsOneWidget);
    });
  });

  group('B8: sign-in errors', () {
    ApiClient wrongPassword() => ApiClient(client: MockClient((r) async =>
        http.Response('{"message":"Invalid credentials"}', 401)));
    final email = find.byKey(const ValueKey('email'));
    final password = find.byKey(const ValueKey('password'));

    testWidgets('D3: sign-in shows the real logo, not a placeholder "M"', (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      await t.pumpWidget(host(wrongPassword(), const SignInScreen()));
      await t.pumpAndSettle();
      expect(find.byType(BrandMark), findsOneWidget);
      expect(find.text('M'), findsNothing);
    });

    testWidgets('errors are not carried over to Create account', (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      await t.pumpWidget(host(wrongPassword(), const SignInScreen()));
      await t.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await t.pumpAndSettle();
      expect(find.text('Enter a valid email'), findsOneWidget);
      expect(find.text('Enter your password'), findsOneWidget);
      await t.tap(find.text('Create an account'));
      await t.pumpAndSettle();
      expect(find.text('Enter a valid email'), findsNothing);
      expect(find.text('Enter your password'), findsNothing);
    });

    testWidgets('a box loses its error as it is fixed', (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      await t.pumpWidget(host(wrongPassword(), const SignInScreen()));
      await t.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await t.pumpAndSettle();
      expect(find.text('Enter a valid email'), findsOneWidget);
      await t.enterText(email, 'rider@example.org');
      await t.pump();
      expect(find.text('Enter a valid email'), findsNothing);
      expect(find.text('Enter your password'), findsOneWidget);
    });

    testWidgets('a wrong password says so plainly, and clears on retyping', (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      await t.pumpWidget(host(wrongPassword(), const SignInScreen()));
      await t.enterText(email, 'rider@example.org');
      await t.enterText(password, 'nope');
      await t.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await t.pumpAndSettle();
      expect(find.text('Wrong email or password.'), findsOneWidget);
      expect(find.textContaining('Invalid credentials'), findsNothing);
      await t.enterText(password, 'nope2');
      await t.pump();
      expect(find.text('Wrong email or password.'), findsNothing);
    });
  });

  group('BUG-12 at sign-off', () {
    // By default the check-in fix is five minutes old by the time the
    // technician signs: past the server's two-minute freshness rule.
    Future<List<Map<String, dynamic>>> signOff(
      WidgetTester t, {
      LocationService? Function(ApiClient)? gps,
      Duration checkInAge = const Duration(minutes: 5),
      int samples = 1,
    }) async {
      final legs = <Map<String, dynamic>>[];
      final api = ApiClient(client: MockClient((r) async {
        if (r.url.path.endsWith('/legs')) {
          legs.add(jsonDecode(r.body) as Map<String, dynamic>);
          return http.Response('{}', 201);
        }
        return http.Response('{"key":"k"}', 201);
      }));
      final batch = [
        for (var i = 0; i < samples; i++)
          Sample.fromJson({...jsonDecode(s3) as Map<String, dynamic>, 'id': 'sample-$i'}),
      ];
      final draft = SubmitDraft(
          lab: const IrlLab(id: 1, name: 'Bandra IRL', city: 'Mumbai', distanceM: 100),
          fix: Fix(latitude: 19.0, longitude: 72.8, accuracyM: 30,
              capturedAt: DateTime.now().subtract(checkInAge), isMocked: false));
      await t.pumpWidget(host(api,
          SubmitAckScreen(draft: draft, samples: batch, ticked: {for (final s in batch) s.id: {'STOOL_1'}}),
          gps: gps?.call(api)));
      await t.pump(const Duration(milliseconds: 500));
      await t.enterText(find.byType(TextField).first, 'Lab Tech');
      await sign(t);
      await t.tap(find.textContaining('Submit $samples sample'));
      await settleTicking(t);
      return legs;
    }

    testWidgets('sends a position taken at sign-off, not at check-in', (t) async {
      final leg = (await signOff(t)).single;
      // FakeLocation's fix, not the draft's.
      expect(leg['latitude'], 19.07);
      expect(leg['accuracyM'], 20);
      final age = DateTime.now().difference(DateTime.parse(leg['capturedAt'] as String));
      expect(age.inSeconds, lessThan(60));
    });

    testWidgets('keeps the check-in position when GPS gives up indoors', (t) async {
      final leg = (await signOff(t, gps: NoFixLocation.new)).single;
      expect(leg['latitude'], 19.0);
      expect(leg['accuracyM'], 30);
      expect(find.text('Submitted to Bandra IRL.'), findsOneWidget);
    });

    testWidgets('a young check-in fix is sent as it is, without asking GPS', (t) async {
      // Asking again indoors could only make it worse: a reading wider than
      // 150 m is refused where the check-in one would have passed.
      late CountingLocation gps;
      final leg = (await signOff(t,
              checkInAge: const Duration(seconds: 20),
              gps: (api) => gps = CountingLocation(api)))
          .single;
      expect(gps.asked, 0);
      expect(leg['latitude'], 19.0);
    });

    testWidgets('a long batch asks again once its position gets old', (t) async {
      // Every fix this GPS returns is already past the reuse window, standing
      // in for time running on while a slow batch uploads.
      late CountingLocation gps;
      final legs = await signOff(t,
          samples: 3,
          gps: (api) => gps = CountingLocation(api, age: const Duration(seconds: 95)));
      expect(legs.length, 3);
      expect(gps.asked, 3);
    });

    testWidgets('GPS that gives up indoors is asked once, not once per sample', (t) async {
      late NoFixLocation gps;
      final legs = await signOff(t, samples: 3, gps: (api) => gps = NoFixLocation(api));
      expect(gps.asked, 1);
      expect(legs.map((l) => l['latitude']), everyElement(19.0));
      expect(find.text('6 samples submitted'), findsOneWidget);
    });
  });

  group('BUG-11 on the real hand-over list', () {
    SubmitDraft labDraft() => SubmitDraft(
        lab: const IrlLab(id: 1, name: 'Bandra IRL', city: 'Mumbai', distanceM: 100),
        fix: Fix(latitude: 19.07, longitude: 72.87, accuracyM: 10, capturedAt: DateTime.now(), isMocked: false));

    testWidgets('asks for the whole queue, not the default page of 25', (t) async {
      final queries = <Map<String, String>>[];
      final api = ApiClient(client: MockClient((r) async {
        queries.add(r.url.queryParameters);
        return http.Response(jsonEncode({'items': [jsonDecode(s3)], 'total': 1}), 200);
      }));
      await t.pumpWidget(host(api, SubmitLineListScreen(draft: labDraft())));
      await t.pumpAndSettle();
      expect(queries.single['limit'], '200');
      expect(queries.single['status'], 'COLLECTED');
      expect(find.textContaining('more samples are not shown'), findsNothing);
    });

    testWidgets('a patient with only some tubes ticked is not handed over', (t) async {
      // The fixture is one child with Stool 1 and Swab 1 on this visit.
      final api = ApiClient(client: MockClient((r) async =>
          http.Response(jsonEncode({'items': [jsonDecode(s3)], 'total': 1}), 200)));
      await t.pumpWidget(host(api, SubmitLineListScreen(draft: labDraft())));
      await t.pumpAndSettle();

      await t.tap(find.text('Stool 1'));
      await t.pump();
      await t.tap(find.text('Continue to sign-off'));
      await t.pumpAndSettle();
      expect(find.text('Tick every sample'), findsOneWidget);
      expect(find.textContaining('Not every sample is ticked for: Test Child'), findsOneWidget);
      expect(find.byType(SubmitAckScreen), findsNothing);

      // Every tube ticked: through to the sign-off.
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
      await t.tap(find.text('Swab 1'));
      await t.pump();
      await t.tap(find.text('Continue to sign-off'));
      await t.pumpAndSettle();
      expect(find.byType(SubmitAckScreen), findsOneWidget);
    });

    testWidgets('says so when the queue is bigger than one load', (t) async {
      final api = ApiClient(client: MockClient((r) async =>
          http.Response(jsonEncode({'items': [jsonDecode(s3)], 'total': 201}), 200)));
      await t.pumpWidget(host(api, SubmitLineListScreen(draft: labDraft())));
      await t.pumpAndSettle();
      expect(find.textContaining('200 more samples are not shown'), findsOneWidget);
    });
  });

  group('BUG-6 with the real auth controller and sign-in screen', () {
    testWidgets('a 401 mid-session signs out with the message', (t) async {
      final api = ApiClient(client: MockClient((r) async => r.url.path.endsWith('/auth/me')
          ? http.Response(jsonEncode({'id': 'u', 'name': 'A', 'email': 'a@x', 'role': 'COURIER', 'regions': []}), 200)
          : http.Response('{"message":"Unauthorized"}', 401)));
      final auth = AuthController(api);
      await auth.restore();
      expect(auth.status, AuthStatus.signedIn);
      await expectLater(api.get('/transport/samples'), throwsA(isA<ApiException>()));
      await t.pump();
      expect(auth.status, AuthStatus.signedOut);
      expect(auth.signedOutMessage, 'Your session expired. Please sign in again.');
      expect(await api.token, isNull);
      await t.pumpWidget(host(api, const SignInScreen(), auth: auth));
      await t.pumpAndSettle();
      expect(find.text('Your session expired. Please sign in again.'), findsOneWidget);
    });

    testWidgets('a wrong password does not show the expiry message', (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      final api = ApiClient(client: MockClient((r) async => http.Response('{"message":"Invalid credentials"}', 401)));
      final auth = AuthController(api);
      await expectLater(auth.signIn('a@x', 'bad'), throwsA(isA<ApiException>()));
      expect(auth.signedOutMessage, isNull);
    });
  });

  group('C2: hand-over matches the collection form', () {
    // A stacked popup: the main choice filled on top, the other outlined below,
    // and no small text-link button left in it.
    void expectStacked(WidgetTester t, String primary, String secondary) {
      final dialog = find.byType(AlertDialog);
      final p = find.descendant(of: dialog, matching: find.widgetWithText(FilledButton, primary));
      final s = find.descendant(of: dialog, matching: find.widgetWithText(OutlinedButton, secondary));
      expect(p, findsOneWidget);
      expect(s, findsOneWidget);
      expect(find.descendant(of: dialog, matching: find.byType(TextButton)), findsNothing);
      expect(t.getTopLeft(p).dy, lessThan(t.getTopLeft(s).dy));
      expect(t.getSize(p).width, t.getSize(s).width);
      // A visible outline: the theme's hairline vanishes on the dialog surface.
      final style = t.widget<OutlinedButton>(s).style!;
      expect(style.side!.resolve({})!.width, 1.5);
    }

    testWidgets('check-in is step 1 of 3, and "Are you at the lab?" is stacked', (t) async {
      final api = ApiClient(client: MockClient((r) async =>
          http.Response(jsonEncode([{'id': 1, 'name': 'Bandra IRL', 'city': 'Mumbai', 'distanceM': 900}]), 200)));
      await t.pumpWidget(host(api, const SubmitCheckinScreen()));
      await t.pumpAndSettle();
      expect(find.text('Step 1 of 3'), findsOneWidget);
      expect(find.text('Check in at the lab'), findsOneWidget);
      await t.tap(find.text('I am at the lab — record anyway'));
      await t.pumpAndSettle();
      expectStacked(t, 'I am at the lab', 'Cancel');
    });

    testWidgets('the tube list is step 2 of 3', (t) async {
      final api = ApiClient(client: MockClient((r) async =>
          http.Response(jsonEncode({'items': [jsonDecode(s3)], 'total': 1}), 200)));
      await t.pumpWidget(host(api, SubmitLineListScreen(draft: SubmitDraft(
          lab: const IrlLab(id: 1, name: 'Bandra IRL', city: 'Mumbai', distanceM: 100),
          fix: Fix(latitude: 19.07, longitude: 72.87, accuracyM: 10, capturedAt: DateTime.now(), isMocked: false)))));
      await t.pumpAndSettle();
      expect(find.text('Step 2 of 3'), findsOneWidget);
      expect(find.text('Sample selection'), findsOneWidget);
      expect(find.text('Stool 1'), findsOneWidget);
    });

    testWidgets('sign-off is step 3 of 3, and "Location not confirmed" is stacked', (t) async {
      final api = ApiClient(client: MockClient((r) async {
        if (r.url.path.endsWith('/legs')) {
          return http.Response(jsonEncode({'message': 'Location is only accurate to 300 m.', 'code': 'LOCATION_UNVERIFIED', 'check': 'INACCURATE'}), 400);
        }
        return http.Response('{"key":"k"}', 201);
      }));
      final sample = Sample.fromJson(jsonDecode(s3) as Map<String, dynamic>);
      final draft = SubmitDraft(
          lab: const IrlLab(id: 1, name: 'Bandra IRL', city: 'Mumbai', distanceM: 100),
          fix: Fix(latitude: 19.07, longitude: 72.87, accuracyM: 300, capturedAt: DateTime.now(), isMocked: false));
      await t.pumpWidget(host(api, SubmitAckScreen(draft: draft, samples: [sample], ticked: {sample.id: {'STOOL_1'}})));
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('Step 3 of 3'), findsOneWidget);
      expect(find.text('Submission to lab'), findsOneWidget);
      await t.enterText(find.byType(TextField).first, 'Lab Tech');
      await sign(t);
      await t.tap(find.textContaining('Submit 1 sample'));
      await settleTicking(t);
      expectStacked(t, 'Record anyway', 'Cancel');
      await t.tap(find.text('Cancel'));
      await settleTicking(t);
      expect(find.byType(AlertDialog), findsNothing);
    });

    Future<void> openUpdate(WidgetTester t, UpdateLevel level) async {
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showUpdateDialog(context, UpdateStatus(level, '1.0.12',
                const Release(latest: '1.0.13', url: 'https://example.invalid/app.apk'))),
            child: const Text('open'),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
    }

    testWidgets('"Update available" is stacked, and Later closes it', (t) async {
      await openUpdate(t, UpdateLevel.optional);
      expectStacked(t, 'Update', 'Later');
      await t.tap(find.text('Later'));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('"Update required" offers only Update', (t) async {
      await openUpdate(t, UpdateLevel.forced);
      expect(find.text('Update required'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Update'), findsOneWidget);
      expect(find.text('Later'), findsNothing);
    });
  });

  testWidgets('C8: check-in leads with "Location found", not coordinates', (t) async {
    final api = ApiClient(client: MockClient((r) async =>
        http.Response(jsonEncode([{'id': 1, 'name': 'Bandra IRL', 'city': 'Mumbai', 'distanceM': 120}]), 200)));
    await t.pumpWidget(host(api, const SubmitCheckinScreen()));
    await t.pumpAndSettle();
    expect(find.textContaining('Location found · accurate to'), findsOneWidget);
  });

  testWidgets('C9: the lab is named once, Change picks another, box is optional', (t) async {
    final api = ApiClient(client: MockClient((r) async => http.Response(jsonEncode([
          {'id': 1, 'name': 'Bandra IRL', 'city': 'Mumbai', 'distanceM': 120},
          {'id': 2, 'name': 'Sion IRL', 'city': 'Mumbai', 'distanceM': 2400},
        ]), 200)));
    await t.pumpWidget(host(api, const SubmitCheckinScreen()));
    await t.pumpAndSettle();
    expect(find.text('Bandra IRL'), findsOneWidget);
    expect(find.text('Change lab'), findsNothing);
    await t.tap(find.text('Change'));
    await t.pumpAndSettle();
    await t.tap(find.text('Sion IRL'));
    await t.pumpAndSettle();
    expect(find.text('Sion IRL'), findsOneWidget);
    expect(find.text('Bandra IRL'), findsNothing);

    await t.scrollUntilVisible(find.text('SAMPLE BOX'), 200);
    expect(find.text('SAMPLE BOX'), findsOneWidget);
    expect(find.text('Photo of the sample box (optional)'), findsOneWidget);
    expect(find.textContaining('ransport box'), findsNothing);
  });

  testWidgets('C10: one tap on the patient ticks every tube, again unticks', (t) async {
    final api = ApiClient(client: MockClient((r) async =>
        http.Response(jsonEncode({'items': [jsonDecode(s3)], 'total': 1}), 200)));
    await t.pumpWidget(host(api, SubmitLineListScreen(draft: SubmitDraft(
        lab: const IrlLab(id: 1, name: 'Bandra IRL', city: 'Mumbai', distanceM: 100),
        fix: Fix(latitude: 19.07, longitude: 72.87, accuracyM: 10, capturedAt: DateTime.now(), isMocked: false)))));
    await t.pumpAndSettle();
    bool? tube(String name) =>
        t.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, name)).value;

    await t.tap(find.text('Test Child'));
    await t.pump();
    expect(tube('Stool 1'), isTrue);
    expect(tube('Swab 1'), isTrue);
    expect(find.text('Hand over — 1 of 1'), findsOneWidget);

    // Part-ticked shows as part-filled; a tap then ticks the rest.
    await t.tap(find.text('Swab 1'));
    await t.pump();
    final patientBox = find.descendant(of: find.widgetWithText(ListTile, 'Test Child'), matching: find.byType(Checkbox));
    expect(t.widget<Checkbox>(patientBox).value, isNull);
    await t.tap(find.text('Test Child'));
    await t.pump();
    expect(tube('Swab 1'), isTrue);

    await t.tap(find.text('Test Child'));
    await t.pump();
    expect(tube('Stool 1'), isFalse);
    expect(tube('Swab 1'), isFalse);
  });

  testWidgets('C11: the record page reads in order and explains itself', (t) async {
    final j = jsonDecode(s3) as Map<String, dynamic>;
    j['specimenKinds'] = ['SWAB_2', 'STOOL_2', 'STOOL_1', 'SWAB_1'];
    j['formPhotoKeys'] = ['f1'];
    // A reading the server could not use, so the explanation shows. A verified
    // one with the override reads "Location captured" instead.
    ((j['legs'] as List).first as Map<String, dynamic>)['locationCheck'] = 'STALE';
    final api = ApiClient(client: MockClient((r) async => http.Response(jsonEncode(j), 200)));
    await t.pumpWidget(host(api, SampleDetailScreen(sampleId: id)));
    await t.pumpAndSettle();

    // The status pill keeps its own width.
    final pill = find.byType(StatusPill).first;
    expect(t.getSize(pill).width, lessThan(t.getSize(find.byType(ListView).first).width / 2));
    expect(find.text('Stool 1, Stool 2, Swab 1, Swab 2'), findsOneWidget);

    // Tubes grouped under one "Collected by", not the name on every row.
    expect(find.text('Stool 1, Swab 1'), findsOneWidget);
    expect(find.text('Collected by Rider A'), findsOneWidget);

    await t.scrollUntilVisible(find.textContaining('Consent form — 1 page'), 200);
    expect(find.text('Consent form — 1 page'), findsOneWidget);

    await t.scrollUntilVisible(find.textContaining('Unverified:'), 200);
    expect(find.textContaining('MJK Staff confirmed it'), findsOneWidget);
    // The next stage is not bold: tapping it does nothing.
    final submit = t.widget<Text>(find.text('Submit to lab'));
    expect(submit.style!.fontWeight, isNot(FontWeight.w700));
    expect(find.textContaining('Done at the lab'), findsOneWidget);
  });

  testWidgets('C12: the Collected list shows cards with name, time and tubes', (t) async {
    final api = ApiClient(client: MockClient((r) async =>
        http.Response(jsonEncode({'items': [jsonDecode(s3)], 'total': 1}), 200)));
    await t.pumpWidget(host(api, const SamplesScreen(status: 'COLLECTED', title: 'In my bag')));
    await t.pumpAndSettle();
    expect(find.widgetWithText(Card, 'Test Child'), findsOneWidget);
    expect(find.text('0003-ETBIC-MUM/2026'), findsOneWidget);
    expect(find.text('2 samples'), findsOneWidget);
    final leg = (jsonDecode(s3)['legs'] as List).first['occurredAt'] as String;
    expect(find.text(dayAndTime(DateTime.parse(leg).toLocal())), findsOneWidget);
  });

  testWidgets('C13: sites are shown one city at a time, remembered', (t) async {
    final searches = <Map<String, String>>[];
    final api = ApiClient(client: MockClient((r) async {
      if (r.url.path.endsWith('filter-options')) {
        return http.Response(jsonEncode({'states': ['Chennai', 'Delhi', 'Mumbai']}), 200);
      }
      searches.add(r.url.queryParameters);
      final city = r.url.queryParameters['state'];
      return http.Response(jsonEncode({'items': [
        if (city == null || city == 'Mumbai') {'hfid': 1, 'name': 'Dadar Hospital', 'state': 'Mumbai'},
        if (city == null || city == 'Chennai') {'hfid': 2, 'name': 'Adyar Clinic', 'state': 'Chennai'},
      ], 'total': 2}), 200);
    }));
    await t.pumpWidget(host(api, const SitesScreen()));
    await t.pumpAndSettle();
    expect(find.text('All cities'), findsOneWidget);
    expect(find.text('Adyar Clinic'), findsOneWidget);

    await t.tap(find.widgetWithText(ChoiceChip, 'Mumbai'));
    await t.pumpAndSettle();
    expect(searches.last['state'], 'Mumbai');
    expect(find.text('Dadar Hospital'), findsOneWidget);
    expect(find.text('Adyar Clinic'), findsNothing);

    // Opened again: still Mumbai.
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpWidget(host(api, const SitesScreen()));
    await t.pumpAndSettle();
    expect(searches.last['state'], 'Mumbai');
    expect(t.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Mumbai')).selected, isTrue);

    // The site sheet stacks its buttons full width.
    await t.tap(find.text('Dadar Hospital'));
    await t.pumpAndSettle();
    final arrived = find.widgetWithText(FilledButton, 'I have arrived');
    final nav = find.widgetWithText(OutlinedButton, 'Navigate');
    expect(t.getTopLeft(arrived).dy, lessThan(t.getTopLeft(nav).dy));
    expect(t.getSize(arrived).width, t.getSize(nav).width);
  });

  group('C15: sign-in and reset', () {
    testWidgets('the last email is filled in again, and Done signs in', (t) async {
      FlutterSecureStorage.setMockInitialValues({'mjk.lastEmail': 'rider@example.org'});
      final calls = <String>[];
      final api = ApiClient(client: MockClient((r) async {
        calls.add(r.url.path);
        return http.Response('{"message":"Invalid credentials"}', 401);
      }));
      await t.pumpWidget(host(api, const SignInScreen()));
      await t.pumpAndSettle();
      final email = find.byKey(const ValueKey('email'));
      expect(t.widget<TextFormField>(email).controller!.text, 'rider@example.org');

      await t.enterText(find.byKey(const ValueKey('password')), 'secret');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(calls.where((c) => c.endsWith('/login')), isNotEmpty);
    });

    testWidgets('a successful sign-in remembers the email', (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      final api = ApiClient(client: MockClient((r) async {
        if (r.url.path.endsWith('/login')) {
          return http.Response(jsonEncode({'accessToken': 'a.b.c', 'user': {'id': 'u', 'email': 'new@example.org', 'role': 'COURIER', 'name': 'New'}}), 200);
        }
        return http.Response(jsonEncode({'id': 'u', 'email': 'new@example.org', 'role': 'COURIER', 'name': 'New'}), 200);
      }));
      await t.pumpWidget(host(api, const SignInScreen()));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('email')), 'new@example.org');
      await t.enterText(find.byKey(const ValueKey('password')), 'secret');
      await t.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await t.pumpAndSettle();
      expect(await const FlutterSecureStorage().read(key: 'mjk.lastEmail'), 'new@example.org');
    });

    testWidgets('reset: no fake "000000", and Confirm has its own eye', (t) async {
      final api = ApiClient(client: MockClient((r) async => http.Response('{}', 200)));
      await t.pumpWidget(host(api, const ResetPasswordScreen(email: 'rider@example.org')));
      await t.pumpAndSettle();
      expect(find.text('000000'), findsNothing);
      expect(find.text('6-digit code'), findsOneWidget);
      expect(find.byIcon(Icons.visibility_outlined), findsNWidgets(2));
    });
  });
}
