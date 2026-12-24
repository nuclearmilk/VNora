import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/api/vndb_client.dart';
import 'package:vnora/core/api/vndb_filter_helpers.dart';
import 'package:vnora/core/providers/auth_provider.dart';
import 'package:vnora/core/providers/prefs_provider.dart';

/// Custom Dio [HttpClientAdapter] for deterministic retry/error/response tests.
class _ScriptedHttpAdapter implements HttpClientAdapter {
  _ScriptedHttpAdapter(this._handler);

  final Future<ResponseBody> Function(RequestOptions options, int attempt)
      _handler;

  int calls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    calls++;
    return _handler(options, calls);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Map<String, dynamic> data, {int status = 200}) {
  return ResponseBody.fromString(
    jsonEncode(data),
    status,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const secureChannel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(secureChannel, (call) async => null);

  group('VndbFilterHelpers schema-valid filters', () {
    test('expands zh and pt umbrella language codes cleanly', () {
      expect(
        VndbFilterHelpers.buildLanguageFilter('zh'),
        [
          'or',
          ['lang', '=', 'zh-Hans'],
          ['lang', '=', 'zh-Hant'],
        ],
      );
      expect(
        VndbFilterHelpers.buildLanguageFilter('zh', exclude: true),
        [
          'and',
          ['lang', '!=', 'zh-Hans'],
          ['lang', '!=', 'zh-Hant'],
        ],
      );
      expect(
        VndbFilterHelpers.buildLanguageFilter('pt'),
        [
          'or',
          ['lang', '=', 'pt-br'],
          ['lang', '=', 'pt-pt'],
        ],
      );
      expect(
        VndbFilterHelpers.buildLanguageFilter('ja'),
        ['lang', '=', 'ja'],
      );
    });

    test('normalizes mistyped platform codes n3ds and x360', () {
      expect(VndbFilterHelpers.buildPlatformFilter('n3ds'), ['platform', '=', 'n3d']);
      expect(VndbFilterHelpers.buildPlatformFilter('x360'), ['platform', '=', 'xb3']);
      expect(VndbFilterHelpers.buildPlatformFilter('ps5'), ['platform', '=', 'ps5']);
    });

    test('wraps developer, seiyuu, and vn filters in nested expressions', () {
      expect(
        VndbFilterHelpers.buildDeveloperFilter('P1'),
        ['developer', '=', ['id', '=', 'p1']],
      );
      expect(
        VndbFilterHelpers.buildDeveloperFilter('Key'),
        ['developer', '=', ['search', '=', 'Key']],
      );
      expect(
        VndbFilterHelpers.buildSeiyuuFilter('S81'),
        ['seiyuu', '=', ['id', '=', 's81']],
      );
      expect(
        VndbFilterHelpers.buildSeiyuuFilter('Hanazawa'),
        ['seiyuu', '=', ['search', '=', 'Hanazawa']],
      );
      expect(
        VndbFilterHelpers.buildVnNestedFilter('V17'),
        ['vn', '=', ['id', '=', 'v17']],
      );
      expect(
        VndbFilterHelpers.buildVnNestedFilter('Ever17'),
        ['vn', '=', ['search', '=', 'Ever17']],
      );
    });

    test('buildTagFilter resolves Chinese tag names to VNDB tag IDs', () {
      final f = VndbFilterHelpers.buildTagFilter('傲娇');
      expect(f[0], 'tag');
      expect(f[1], '=');
      expect(f[2].toString(), matches(RegExp(r'^g\d+$')));
    });
  });

  group('VndbClient retry, error mapping & auth probing', () {
    test('retries transient keep-alive HttpException and 503 on POST read', () async {
      final adapter = _ScriptedHttpAdapter((options, attempt) async {
        if (attempt == 1) {
          throw const HttpException(
            'Connection closed before full header was received',
          );
        }
        if (attempt == 2) {
          return ResponseBody.fromString('Service Unavailable', 503);
        }
        return _jsonResponse({'results': [], 'more': false});
      });

      final dio = Dio(BaseOptions(baseUrl: 'https://api.vndb.org/kana'))
        ..httpClientAdapter = adapter;
      final client = VndbClient(
        dio: dio,
        maxReadRetries: 2,
        initialRetryDelay: const Duration(milliseconds: 1),
      );

      final res = await client.post('/vn', body: {'fields': 'id'});
      expect(adapter.calls, 3);
      expect(res['more'], isFalse);
      client.close();
    });

    test('does not retry non-transient 400 Bad Request', () async {
      final adapter = _ScriptedHttpAdapter((options, attempt) async {
        return ResponseBody.fromString('Invalid filter', 400);
      });

      final dio = Dio(BaseOptions(baseUrl: 'https://api.vndb.org/kana'))
        ..httpClientAdapter = adapter;
      final client = VndbClient(
        dio: dio,
        maxReadRetries: 2,
        initialRetryDelay: const Duration(milliseconds: 1),
      );

      await expectLater(
        () => client.post('/vn', body: {'filters': ['bad']}),
        throwsA(
          isA<VndbApiException>().having((e) => e.statusCode, 'statusCode', 400),
        ),
      );
      expect(adapter.calls, 1);
      client.close();
    });

    test('turns non-JSON HTML proxy response into clean VndbApiException', () async {
      final adapter = _ScriptedHttpAdapter((options, attempt) async {
        return ResponseBody.fromString(
          '<html><body>Captive Portal</body></html>',
          200,
          headers: {
            Headers.contentTypeHeader: ['text/html'],
          },
        );
      });

      final dio = Dio(BaseOptions(baseUrl: 'https://api.vndb.org/kana'))
        ..httpClientAdapter = adapter;
      final client = VndbClient(
        dio: dio,
        maxReadRetries: 0,
      );

      await expectLater(
        () => client.get('/stats'),
        throwsA(
          isA<VndbApiException>().having(
            (e) => e.message,
            'message',
            contains('非 JSON'),
          ),
        ),
      );
      client.close();
    });

    test('getWithToken suppresses global onAuthInvalid on 401 and does not mutate client token',
        () async {
      var authInvalidCalled = false;
      final adapter = _ScriptedHttpAdapter((options, attempt) async {
        return ResponseBody.fromString('Invalid token', 401);
      });

      final dio = Dio(BaseOptions(baseUrl: 'https://api.vndb.org/kana'))
        ..httpClientAdapter = adapter;
      final client = VndbClient(
        token: 'existing-good-token',
        onAuthInvalid: () => authInvalidCalled = true,
        dio: dio,
        maxReadRetries: 0,
      );

      await expectLater(
        () => client.getWithToken('/authinfo', 'bad-candidate-token'),
        throwsA(isA<VndbApiException>().having((e) => e.isUnauthorized, '401', isTrue)),
      );
      expect(authInvalidCalled, isFalse);
      expect(client.token, 'existing-good-token');
      client.close();
    });

    test('AuthNotifier.login surfaces clear error on 401 and never leaves unverified token on network error',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      // 1. 401 invalid token
      final adapter401 = _ScriptedHttpAdapter((options, attempt) async {
        return ResponseBody.fromString('Invalid token', 401);
      });
      final dio401 = Dio(BaseOptions(baseUrl: 'https://api.vndb.org/kana'))
        ..httpClientAdapter = adapter401;
      final client401 = VndbClient(dio: dio401, maxReadRetries: 0);
      final notifier401 = AuthNotifier(client401, prefs, const PreloadedAuth());

      final ok401 = await notifier401.login('bad-tok');
      expect(ok401, isFalse);
      expect(notifier401.state.status, AuthStatus.error);
      expect(notifier401.state.error, contains('Token 无效'));
      expect(client401.token, isNull);
      notifier401.dispose();
      client401.close();

      // 2. Network timeout during login -> must NOT pollute shared client token
      final adapterNet = _ScriptedHttpAdapter((options, attempt) async {
        throw const SocketException('Connection timed out');
      });
      final dioNet = Dio(BaseOptions(baseUrl: 'https://api.vndb.org/kana'))
        ..httpClientAdapter = adapterNet;
      final clientNet = VndbClient(dio: dioNet, maxReadRetries: 0);
      final notifierNet = AuthNotifier(clientNet, prefs, const PreloadedAuth());

      final okNet = await notifierNet.login('unverified-tok');
      expect(okNet, isFalse);
      expect(notifierNet.state.status, AuthStatus.error);
      expect(clientNet.token, isNull);
      notifierNet.dispose();
      clientNet.close();
    });

    test('friendlyErrorMessage translates TLS, keep-alive reset, and 400 errors', () {
      expect(
        friendlyErrorMessage(VndbApiException(0, 'HandshakeException: bad cert')),
        contains('HTTPS'),
      );
      expect(
        friendlyErrorMessage(
          VndbApiException(0, 'HttpException: Connection closed before full header'),
        ),
        contains('连接意外中断'),
      );
      expect(
        friendlyErrorMessage(VndbApiException(400, 'Invalid filter')),
        contains('查询参数格式有误'),
      );
    });
  });
}
