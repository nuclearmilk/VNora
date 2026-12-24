import 'dart:io' show HttpClient, Platform;
import 'dart:typed_data' show Uint8List;

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:native_dio_adapter/native_dio_adapter.dart';

/// Creates a tuned pure-Dart [IOHttpClientAdapter] with longer keep-alive
/// reuse (25s vs Dio's 3s default) and bounded per-host sockets.
IOHttpClientAdapter createTunedIoAdapter({
  Duration idleTimeout = const Duration(seconds: 25),
  int maxConnectionsPerHost = 6,
}) {
  return IOHttpClientAdapter(
    createHttpClient: () {
      return HttpClient()
        ..idleTimeout = idleTimeout
        ..maxConnectionsPerHost = maxConnectionsPerHost
        ..autoUncompress = true;
    },
  );
}

/// Creates a resilient [HttpClientAdapter] that uses the platform's native
/// HTTP stack on mobile/macOS:
/// - Android: Cronet (HTTP/2, HTTP/3/QUIC, Brotli, system HTTP proxy & VPN,
///   with system DNS resolver enabled for Chinese proxy/fake-IP compatibility).
///   Falls back seamlessly to [createTunedIoAdapter] on devices without Google
///   Play Services or with disabled Cronet providers.
/// - iOS / macOS: NSURLSession (`cupertino_http`: HTTP/2, HTTP/3, Brotli,
///   system proxy & VPN).
/// - Desktop / tests: [createTunedIoAdapter].
HttpClientAdapter createAppHttpClientAdapter({
  Duration idleTimeout = const Duration(seconds: 25),
  int maxConnectionsPerHost = 6,
}) {
  if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
    return _ResilientNativeHttpAdapter(
      idleTimeout: idleTimeout,
      maxConnectionsPerHost: maxConnectionsPerHost,
    );
  }
  return createTunedIoAdapter(
    idleTimeout: idleTimeout,
    maxConnectionsPerHost: maxConnectionsPerHost,
  );
}

class _ResilientNativeHttpAdapter implements HttpClientAdapter {
  _ResilientNativeHttpAdapter({
    required this.idleTimeout,
    required this.maxConnectionsPerHost,
  });

  final Duration idleTimeout;
  final int maxConnectionsPerHost;

  HttpClientAdapter? _delegate;
  bool _closed = false;

  HttpClientAdapter _fallback() => createTunedIoAdapter(
        idleTimeout: idleTimeout,
        maxConnectionsPerHost: maxConnectionsPerHost,
      );

  HttpClientAdapter _resolve() {
    final existing = _delegate;
    if (existing != null) return existing;

    try {
      if (Platform.isAndroid) {
        final engine = CronetEngine.build(
          cacheMode: CacheMode.memory,
          cacheMaxSize: 4 * 1024 * 1024,
          enableHttp2: true,
          enableQuic: true,
          enableBrotli: true,
          // Keep system DNS resolver so VPN / Clash fake-IP DNS works cleanly.
          useBuiltInDnsResolver: false,
        );
        return _delegate = NativeAdapter(
          createCronetEngine: () => engine,
        );
      }
      if (Platform.isIOS || Platform.isMacOS) {
        return _delegate = NativeAdapter();
      }
    } catch (_) {
      // Missing Google Play Services, disabled Cronet provider, or headless
      // runtime: stick to tuned Dart IO adapter for the lifetime of this client.
    }
    return _delegate = _fallback();
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    return _resolve().fetch(options, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {
    if (_closed) return;
    _closed = true;
    _delegate?.close(force: force);
    _delegate = null;
  }
}
