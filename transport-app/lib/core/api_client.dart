import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

/// A file to upload, held in memory.
///
/// Photos are read to bytes rather than passed around as `dart:io` File paths
/// so the same code runs on a phone and in a browser — there is no filesystem
/// on web, and the demo build runs there.
class UploadFile {
  UploadFile(this.filename, this.bytes, {this.path});
  final String filename;
  final Uint8List bytes;

  /// Where these bytes already sit on disk, when the file came from — or was
  /// checkpointed into — the collection draft.
  ///
  /// Photos are the bulk of a draft and the reason an in-memory one dies, so
  /// each is written once at capture and only referenced afterwards. A non-null
  /// path tells the draft store the file is already there and that a checkpoint
  /// need rewrite nothing but `meta.json`.
  final String? path;
}

class ApiException implements Exception {
  ApiException(this.statusCode, this.message, {this.code});

  /// 0 when the server was never reached — no signal, or no answer in time.
  final int statusCode;
  final String message;

  /// A machine-readable reason the server attached, when it sent one — e.g.
  /// `LOCATION_UNVERIFIED`, which the app answers with a "record anyway".
  final String? code;

  bool get isUnauthorized => statusCode == 401;
  bool get isPendingApproval => statusCode == 403;

  @override
  String toString() => message;
}

/// Talks to the same NestJS API the admin panel uses.
///
/// The base URL is compile-time configurable so a debug build can point at a
/// laptop on the LAN and a release build at the deployed server:
///   flutter run --dart-define=API_BASE=http://192.168.1.5:3000/api
class ApiClient {
  ApiClient({
    http.Client? client,
    this.requestTimeout = const Duration(seconds: 30),
  }) : _client = client ?? http.Client();

  /// How long an ordinary request may take before the rider is told the
  /// server is not responding.
  final Duration requestTimeout;

  static const String baseUrl = String.fromEnvironment(
    'API_BASE',
    defaultValue: 'http://10.0.2.2:3000/api', // Android emulator → host machine
  );

  final http.Client _client;

  /// Called when the server refuses this device's token: the session has
  /// expired or been revoked. The auth controller listens, so every screen gets
  /// the same "sign in again" instead of a bare "Unauthorized".
  void Function()? onUnauthorized;

  // Tokens are credentials for patient data — keychain/keystore, never plain prefs.
  // Keychain on iOS, Keystore-backed storage on Android.
  static const _storage = FlutterSecureStorage();
  static const _tokenKey = 'mjk.token';

  String? _cachedToken;

  Future<String?> get token async =>
      _cachedToken ??= await _storage.read(key: _tokenKey);

  Future<void> setToken(String? value) async {
    _cachedToken = value;
    if (value == null) {
      await _storage.delete(key: _tokenKey);
    } else {
      await _storage.write(key: _tokenKey, value: value);
    }
  }

  /// Reads the `exp` claim from the stored JWT without verifying the signature.
  /// Returns null if there is no token or it cannot be parsed.
  DateTime? get tokenExpiresAt {
    final t = _cachedToken;
    if (t == null) return null;
    try {
      final parts = t.split('.');
      if (parts.length != 3) return null;
      var payload = parts[1];
      // Base64url may omit padding; restore it.
      payload += '=' * ((4 - payload.length % 4) % 4);
      final decoded = utf8.decode(base64Url.decode(payload));
      final exp = (jsonDecode(decoded) as Map<String, dynamic>)['exp'] as int?;
      if (exp == null) return null;
      return DateTime.fromMillisecondsSinceEpoch(exp * 1000);
    } catch (_) {
      return null;
    }
  }

  /// True when the token exists and expires within 30 minutes.
  bool get isTokenExpiringSoon {
    final exp = tokenExpiresAt;
    if (exp == null) return false;
    return exp.difference(DateTime.now()).inMinutes < 30;
  }

  Future<Map<String, String>> _headers({bool json = true}) async {
    final t = await token;
    return {
      if (json) 'Content-Type': 'application/json',
      if (t != null) 'Authorization': 'Bearer $t',
    };
  }

  Uri _uri(String path, [Map<String, dynamic>? query]) {
    final cleaned = <String, String>{};
    query?.forEach((k, v) {
      if (v != null && '$v'.isNotEmpty) cleaned[k] = '$v';
    });
    return Uri.parse('$baseUrl$path').replace(
      queryParameters: cleaned.isEmpty ? null : cleaned,
    );
  }

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    final res = await _send(() async =>
        _client.get(_uri(path, query), headers: await _headers(json: false)));
    return _decode(res);
  }

  Future<dynamic> post(String path, {Object? body}) async {
    final res = await _send(() async => _client.post(
          _uri(path),
          headers: await _headers(),
          body: body == null ? null : jsonEncode(body),
        ));
    return _decode(res);
  }

  Future<dynamic> patch(String path, {Object? body}) async {
    final res = await _send(() async => _client.patch(
          _uri(path),
          headers: await _headers(),
          body: body == null ? null : jsonEncode(body),
        ));
    return _decode(res);
  }

  Future<dynamic> delete(String path) async {
    final res = await _send(
        () async => _client.delete(_uri(path), headers: await _headers()));
    return _decode(res);
  }

  /// Multipart upload — used for patient documents and visit photos.
  Future<dynamic> upload(
    String path, {
    required List<File> files,
    String field = 'file',
    Map<String, String> fields = const {},
  }) async {
    final request = http.MultipartRequest('POST', _uri(path))
      ..headers.addAll(await _headers(json: false))
      ..fields.addAll(fields);

    for (final file in files) {
      request.files.add(await http.MultipartFile.fromPath(field, file.path));
    }

    return _decode(await _send(
      () async => http.Response.fromStream(await _client.send(request)),
      timeout: _uploadTimeout,
    ));
  }

  /// Multipart upload from memory. The server decides the file type from the
  /// filename extension, so that has to be right.
  Future<dynamic> uploadBytes(
    String path, {
    required List<UploadFile> files,
    String field = 'file',
    Map<String, String> fields = const {},
  }) async {
    final request = http.MultipartRequest('POST', _uri(path))
      ..headers.addAll(await _headers(json: false))
      ..fields.addAll(fields);

    for (final file in files) {
      request.files.add(
        http.MultipartFile.fromBytes(field, file.bytes, filename: file.filename),
      );
    }

    return _decode(await _send(
      () async => http.Response.fromStream(await _client.send(request)),
      timeout: _uploadTimeout,
    ));
  }

  /// Photos are large and riders' signal is not, so uploads get longer than
  /// the 30 s an ordinary request does.
  static const _uploadTimeout = Duration(minutes: 2);

  /// Every request goes through here, uploads included, so a failure always
  /// reaches the caller as an [ApiException]. Callers catch only that; anything
  /// else used to escape, clear the spinner and tell the rider nothing.
  ///
  /// A timeout is reported as status 0, the same as no connection: the scan
  /// screen already reads 0 as "server unreachable" and falls back to the
  /// cached label pool, and a server that does not answer is unreachable.
  Future<http.Response> _send(
    Future<http.Response> Function() run, {
    Duration? timeout,
  }) async {
    // Every request attaches the stored token when there is one, so this says
    // whether the server was shown a session at all.
    final hadToken = await token != null;
    final http.Response res;
    try {
      res = await run().timeout(timeout ?? requestTimeout);
    } on TimeoutException {
      throw ApiException(
          0, 'The server is not responding. Check your signal and try again.');
    } on SocketException {
      throw ApiException(0, 'No connection. Check your network and try again.');
    } on HttpException {
      throw ApiException(0, 'Could not reach the server.');
    } on http.ClientException {
      throw ApiException(0, 'No connection. Check your network and try again.');
    }

    // Only a request that carried a token can have a session to expire. A
    // wrong password at sign-in is also a 401, and must stay just that.
    if (res.statusCode == 401 &&
        hadToken &&
        res.request?.url.path.endsWith('/auth/login') != true) {
      onUnauthorized?.call();
    }
    return res;
  }

  dynamic _decode(http.Response res) {
    if (res.statusCode >= 200 && res.statusCode < 300) {
      if (res.body.isEmpty) return null;
      return jsonDecode(res.body);
    }

    var message = 'Request failed (${res.statusCode})';
    String? code;
    try {
      final body = jsonDecode(res.body);
      final raw = body is Map ? body['message'] : null;
      if (raw is List) {
        message = raw.join(', ');
      } else if (raw is String) {
        message = raw;
      }
      if (body is Map && body['code'] is String) code = body['code'] as String;
    } catch (_) {
      // Non-JSON error body — keep the generic message.
    }
    throw ApiException(res.statusCode, message, code: code);
  }
}
