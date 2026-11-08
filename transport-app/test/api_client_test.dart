import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mjk_transport/core/api_client.dart';

/// BUG-4 and BUG-6: every failure reaches the caller as an [ApiException], and
/// a refused token is reported once, centrally, instead of as "Unauthorized".
void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<ApiException> failure(Future<void> Function() call) async {
    try {
      await call();
    } on ApiException catch (e) {
      return e;
    }
    fail('expected an ApiException');
  }

  final photo = [UploadFile('box.jpg', Uint8List.fromList([1, 2, 3]))];

  group('BUG-4: failures are never silent', () {
    test('a dropped connection during a photo upload is an ApiException', () async {
      final api = ApiClient(
        client: MockClient((_) async => throw const SocketException('gone')),
      );
      final e = await failure(() => api.uploadBytes('/x', files: photo));
      expect(e.statusCode, 0);
    });

    test('a client-level connection error is an ApiException', () async {
      final api = ApiClient(
        client: MockClient((_) async => throw http.ClientException('reset')),
      );
      expect((await failure(() => api.get('/x'))).statusCode, 0);
    });

    test('a request that never answers times out as status 0', () async {
      final api = ApiClient(
        client: MockClient((_) => Completer<http.Response>().future),
        requestTimeout: const Duration(milliseconds: 50),
      );
      final e = await failure(() => api.get('/x'));
      expect(e.statusCode, 0);
      expect(e.message, contains('not responding'));
    });

    test('a server error on an upload carries its message', () async {
      final api = ApiClient(
        client: MockClient((_) async =>
            http.Response(jsonEncode({'message': 'Too many pages'}), 400)),
      );
      final e = await failure(() => api.uploadBytes('/x', files: photo));
      expect(e.statusCode, 400);
      expect(e.message, 'Too many pages');
    });
  });

  group('BUG-6: an expired session is reported centrally', () {
    late int expired;
    ApiClient client() {
      final api = ApiClient(
        client: MockClient((_) async =>
            http.Response(jsonEncode({'message': 'Unauthorized'}), 401)),
      )..onUnauthorized = () => expired++;
      return api;
    }

    setUp(() => expired = 0);

    test('a 401 on a signed-in request signs the rider out', () async {
      final api = client();
      await api.setToken('a.b.c');
      await failure(() => api.get('/transport/samples'));
      expect(expired, 1);
    });

    test('a 401 on an upload does too', () async {
      final api = client();
      await api.setToken('a.b.c');
      await failure(() => api.uploadBytes('/x', files: photo));
      expect(expired, 1);
    });

    test('a wrong password at sign-in is not a session expiry', () async {
      final api = client();
      await failure(() => api.post('/auth/login', body: {}));
      expect(expired, 0);
    });

    test('a 401 without a token is not a session expiry', () async {
      final api = client();
      await failure(() => api.get('/auth/me'));
      expect(expired, 0);
    });
  });

  test('BUG-7: the server\'s reason code reaches the caller', () async {
    final api = ApiClient(
      client: MockClient((_) async => http.Response(
          jsonEncode({
            'message': 'Location is only accurate to 300 m.',
            'code': 'LOCATION_UNVERIFIED',
          }),
          400)),
    );
    final e = await failure(() => api.post('/x', body: {}));
    expect(e.code, 'LOCATION_UNVERIFIED');
    expect(e.message, 'Location is only accurate to 300 m.');
  });
}
