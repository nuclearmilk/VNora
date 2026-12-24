import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';

import '../constants/app_constants.dart';
import 'http_adapter_factory.dart';

/// Thrown when the VNDB API rejects a request with an HTTP error.
class VndbApiException implements Exception {
  VndbApiException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  bool get isUnauthorized => statusCode == 401;
  bool get isThrottled => statusCode == 429;
  bool get isNotFound => statusCode == 404;
  bool get isServerError => statusCode >= 500;

  @override
  String toString() => 'VndbApiException($statusCode): $message';
}

/// Converts any API / network exception into a concise, user-friendly
/// Chinese message without exposing raw Dio stack/host internals.
String friendlyErrorMessage(Object error) {
  if (error is VndbApiException) {
    if (error.isThrottled) {
      return error.message.contains('秒')
          ? error.message
          : '请求过于频繁，请稍后再试';
    }
    if (error.isUnauthorized) return '登录凭证已失效，请重新登录';
    if (error.statusCode == 403) return '没有权限执行此操作';
    if (error.isNotFound) return '未找到相关内容';
    if (error.statusCode == 400) {
      return '查询参数格式有误，请检查筛选条件后重试';
    }
    if (error.isServerError) {
      return 'VNDB 服务器暂时不可用（${error.statusCode}），请稍后重试';
    }
    final lower = error.message.toLowerCase();
    if (lower.contains('timeout') || lower.contains('超时')) {
      return '网络连接超时，请检查网络或代理后点击重试';
    }
    if (lower.contains('handshake') ||
        lower.contains('tls') ||
        lower.contains('certificate') ||
        lower.contains('ssl') ||
        lower.contains('握手')) {
      return 'HTTPS 安全连接失败，请检查系统时间或网络代理后重试';
    }
    if (lower.contains('connection closed') ||
        lower.contains('connection reset') ||
        lower.contains('broken pipe') ||
        lower.contains('连接中断') ||
        lower.contains('重置')) {
      return '与 VNDB 的连接意外中断，请点击重试';
    }
    if (lower.contains('failed host lookup') ||
        lower.contains('socketexception') ||
        lower.contains('network') ||
        lower.contains('connection') ||
        lower.contains('无法连接') ||
        error.statusCode == 0) {
      return '无法连接到 VNDB 服务器，请检查网络或代理后点击重试';
    }
    if (error.message.trim().isNotEmpty) {
      return '请求失败（${error.statusCode}），请稍后重试';
    }
  }
  if (error is DioException) {
    if (error.type == DioExceptionType.cancel) {
      return '请求已取消';
    }
    final underlying = '${error.error ?? ''} ${error.message ?? ''}'.toLowerCase();
    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.sendTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        underlying.contains('timeout')) {
      return '网络连接超时，请检查网络或代理后点击重试';
    }
    if (underlying.contains('handshake') ||
        underlying.contains('tls') ||
        underlying.contains('certificate')) {
      return 'HTTPS 安全连接失败，请检查系统时间或网络代理后重试';
    }
    if (underlying.contains('connection closed') ||
        underlying.contains('connection reset')) {
      return '与 VNDB 的连接意外中断，请点击重试';
    }
    if (error.type == DioExceptionType.connectionError ||
        underlying.contains('failed host lookup') ||
        underlying.contains('socketexception')) {
      return '无法连接到 VNDB 服务器，请检查网络或代理后点击重试';
    }
  }
  final raw = error.toString().toLowerCase();
  if (raw.contains('timeout')) {
    return '网络连接超时，请检查网络或代理后点击重试';
  }
  if (raw.contains('handshake') ||
      raw.contains('tls') ||
      raw.contains('certificate')) {
    return 'HTTPS 安全连接失败，请检查系统时间或网络代理后重试';
  }
  if (raw.contains('connection closed') || raw.contains('connection reset')) {
    return '与 VNDB 的连接意外中断，请点击重试';
  }
  if (raw.contains('failed host lookup') ||
      raw.contains('socketexception') ||
      raw.contains('connection error') ||
      raw.contains('connection refused')) {
    return '无法连接到 VNDB 服务器，请检查网络或代理后点击重试';
  }
  return '加载失败，请稍后重试';
}

/// Callback used to notify the auth layer that the current token is invalid.
typedef OnAuthInvalid = void Function();

/// A resilient HTTP client for the VNDB Kana API.
///
/// Handles:
///  - token injection via the `Authorization: Token <token>` header,
///  - `ListFormat.multi` query serialization for multi-value `GET /user?q=...`,
///  - automatic jittered retry for idempotent reads (`GET` & Kana query `POST`)
///    on transient socket/keep-alive resets, timeouts, 502/503/504, and short
///    429 `Retry-After` responses,
///  - safe non-JSON response guards (e.g., captive portals / proxy HTML pages),
///  - 401/429/500 mapping to [VndbApiException],
///  - an in-memory sliding-window rate-limit guard (200 req / 5 min).
class VndbClient {
  VndbClient({
    String? token,
    this.onAuthInvalid,
    Dio? dio,
    int maxReadRetries = 2,
    Duration initialRetryDelay = const Duration(milliseconds: 400),
  })  : _token = token?.trim().isEmpty == true ? null : token?.trim(),
        _maxReadRetries = maxReadRetries,
        _initialRetryDelay = initialRetryDelay {
    _dio = dio ??
        (Dio(
          BaseOptions(
            baseUrl: AppConstants.apiBaseUrl,
            connectTimeout: const Duration(seconds: 15),
            sendTimeout: const Duration(seconds: 15),
            receiveTimeout: const Duration(seconds: 30),
            listFormat: ListFormat.multi,
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'User-Agent': 'VNora-Flutter/VNDB-Kana',
              if (_token != null) 'Authorization': 'Token $_token',
            },
          ),
        )
          ..httpClientAdapter = createAppHttpClientAdapter()
          ..transformer = BackgroundTransformer());

    _dio.interceptors.add(
      InterceptorsWrapper(
        onError: (DioException e, ErrorInterceptorHandler handler) {
          final response = e.response;
          if (response != null) {
            final code = response.statusCode ?? 0;
            String msg = '';
            try {
              msg = response.data is String
                  ? response.data as String
                  : response.data.toString();
            } catch (_) {
              msg = e.message ?? '';
            }
            if (code == 429) {
              final retrySec = parseRetryAfterSeconds(response.headers);
              _recordServerThrottle(retrySec);
              if (retrySec != null && retrySec > 0) {
                msg = '请求过于频繁，请约 $retrySec 秒后再试';
              }
            }
            final apiError = VndbApiException(code, msg);
            final suppress401 =
                e.requestOptions.extra['suppressAuthInvalid'] == true;
            if (apiError.isUnauthorized && !suppress401) {
              onAuthInvalid?.call();
            }
            return handler.reject(
              DioException(
                requestOptions: e.requestOptions,
                error: apiError,
                type: e.type,
                response: response,
              ),
            );
          }
          handler.next(e);
        },
      ),
    );
  }

  String? _token;
  OnAuthInvalid? onAuthInvalid;
  final int _maxReadRetries;
  final Duration _initialRetryDelay;

  late final Dio _dio;
  final math.Random _rng = math.Random();

  // O(1) sliding-window rate limit bookkeeping.
  final Queue<DateTime> _requestTimes = Queue<DateTime>();
  DateTime? _throttledUntil;

  // Optional async token hydration barrier for fast cold starts.
  Future<void>? _tokenHydration;

  // Bounded concurrency semaphore protecting VNDB's 1s SQL/min limit.
  static const int _maxConcurrentRequests = 6;
  int _activeRequests = 0;
  final Queue<Completer<void>> _concurrencyWaiters = Queue<Completer<void>>();

  // In-flight read request coalescing for identical concurrent uncancelled reads.
  final Map<String, Future<Map<String, dynamic>>> _inFlightReads = {};

  /// Registers a one-time cold-start token hydration future so authenticated
  /// requests wait briefly if the background Keystore read has not finished yet.
  void attachTokenHydration(Future<void> future) {
    _tokenHydration = future;
    future.whenComplete(() {
      if (identical(_tokenHydration, future)) {
        _tokenHydration = null;
      }
    });
  }

  Future<void> _waitForTokenIfNeeded() async {
    final pending = _tokenHydration;
    if (pending != null) {
      await pending;
    }
  }

  /// Parses HTTP `Retry-After` header (integer seconds or HTTP-date) when present.
  static int? parseRetryAfterSeconds(Headers? headers) {
    final raw = headers?.value('retry-after')?.trim();
    if (raw == null || raw.isEmpty) return null;
    final secs = int.tryParse(raw);
    if (secs != null && secs > 0) return secs;
    try {
      final date = HttpDate.parse(raw);
      final diff = date.difference(DateTime.now().toUtc()).inSeconds;
      if (diff > 0) return diff;
    } catch (_) {
      // Ignore unparseable Retry-After date formats.
    }
    return null;
  }

  void _recordServerThrottle(int? retryAfterSec) {
    final waitSec = (retryAfterSec ?? 5).clamp(1, 300);
    final candidate = DateTime.now().add(Duration(seconds: waitSec));
    if (_throttledUntil == null || candidate.isAfter(_throttledUntil!)) {
      _throttledUntil = candidate;
    }
  }

  /// Updates the auth token and rebuilds the auth header.
  void setToken(String? token) {
    final clean = token?.trim();
    _token = (clean == null || clean.isEmpty) ? null : clean;
    if (_token == null) {
      _dio.options.headers.remove('Authorization');
    } else {
      _dio.options.headers['Authorization'] = 'Token $_token';
    }
  }

  String? get token => _token;

  /// Releases underlying HTTP resources.
  void close() => _dio.close(force: true);

  void _pruneRequestTimes(DateTime now) {
    final cutoff = now.subtract(
      const Duration(seconds: AppConstants.rateLimitWindowSeconds),
    );
    while (_requestTimes.isNotEmpty && _requestTimes.first.isBefore(cutoff)) {
      _requestTimes.removeFirst();
    }
  }

  bool _rateLimitAllows() {
    final now = DateTime.now();
    _pruneRequestTimes(now);
    if (_throttledUntil != null && now.isBefore(_throttledUntil!)) {
      return false;
    }
    return _requestTimes.length < AppConstants.rateLimitRequests;
  }

  int _retryAfterSeconds() {
    final now = DateTime.now();
    var waitSec = 0;
    if (_throttledUntil != null && now.isBefore(_throttledUntil!)) {
      waitSec = _throttledUntil!.difference(now).inSeconds + 1;
    }
    _pruneRequestTimes(now);
    if (_requestTimes.length >= AppConstants.rateLimitRequests &&
        _requestTimes.isNotEmpty) {
      final freeAt = _requestTimes.first.add(
        const Duration(seconds: AppConstants.rateLimitWindowSeconds),
      );
      final diff = freeAt.difference(now).inSeconds + 1;
      if (diff > waitSec) waitSec = diff;
    }
    return waitSec > 0 ? waitSec : 1;
  }

  /// Returns how long callers should wait before the next API slot opens, or
  /// `null` when a request can be dispatched immediately.
  Duration? nextAvailableSlotDelay() {
    if (_rateLimitAllows()) return null;
    return Duration(seconds: _retryAfterSeconds());
  }

  /// Waits in cancellable 500ms ticks until a rate-limit slot is open.
  Future<void> waitForRateLimitSlot({
    bool Function()? isCancelled,
    CancelToken? cancelToken,
    void Function(int remainingSeconds)? onWaiting,
  }) async {
    while (!_rateLimitAllows()) {
      if (isCancelled?.call() == true || cancelToken?.isCancelled == true) {
        return;
      }
      final secs = _retryAfterSeconds();
      onWaiting?.call(secs);
      final stepMs = secs <= 1 ? 350 : 500;
      await _sleepCancellable(Duration(milliseconds: stepMs), cancelToken);
    }
  }

  DateTime _recordRequest() {
    final ts = DateTime.now();
    _requestTimes.addLast(ts);
    return ts;
  }

  void _rollbackRequest(DateTime ts) {
    _requestTimes.remove(ts);
  }

  void _ensureRateLimit() {
    if (!_rateLimitAllows()) {
      final wait = _retryAfterSeconds();
      throw VndbApiException(
        429,
        '请求过于频繁，请约 $wait 秒后再试',
      );
    }
  }

  Future<void> _acquireConcurrencySlot(CancelToken? cancelToken) async {
    if (_activeRequests < _maxConcurrentRequests) {
      _activeRequests++;
      return;
    }
    final waiter = Completer<void>();
    _concurrencyWaiters.addLast(waiter);
    if (cancelToken == null) {
      await waiter.future;
      return;
    }
    var cancelled = false;
    final cancelSub = cancelToken.whenCancel.then((_) {
      cancelled = true;
      if (!waiter.isCompleted) {
        _concurrencyWaiters.remove(waiter);
        waiter.completeError(
          DioException.requestCancelled(
            requestOptions: RequestOptions(),
            reason: 'cancelled',
          ),
        );
      }
    });
    try {
      await waiter.future;
      if (cancelled || cancelToken.isCancelled) {
        _releaseConcurrencySlot();
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(),
          reason: 'cancelled',
        );
      }
    } finally {
      // Ignore cancelSub unhandled completion when waiter finishes first.
      unawaited(cancelSub.then<void>((_) {}, onError: (_, __) {}));
    }
  }

  void _releaseConcurrencySlot() {
    while (_concurrencyWaiters.isNotEmpty) {
      final next = _concurrencyWaiters.removeFirst();
      if (!next.isCompleted) {
        next.complete();
        return;
      }
    }
    if (_activeRequests > 0) _activeRequests--;
  }

  Future<void> _sleepCancellable(
    Duration delay,
    CancelToken? cancelToken,
  ) async {
    if (delay <= Duration.zero) return;
    if (cancelToken == null) {
      await Future<void>.delayed(delay);
      return;
    }
    if (cancelToken.isCancelled) {
      throw DioException.requestCancelled(
        requestOptions: RequestOptions(),
        reason: 'cancelled',
      );
    }
    final timerCompleter = Completer<void>();
    final timer = Timer(delay, () {
      if (!timerCompleter.isCompleted) timerCompleter.complete();
    });
    unawaited(
      cancelToken.whenCancel.then((_) {
        timer.cancel();
        if (!timerCompleter.isCompleted) {
          timerCompleter.completeError(
            DioException.requestCancelled(
              requestOptions: RequestOptions(),
              reason: 'cancelled',
            ),
          );
        }
      }),
    );
    await timerCompleter.future;
  }

  Duration _jitteredDelay(int attempt, {int? retryHeaderSec}) {
    if (retryHeaderSec != null) {
      return Duration(seconds: retryHeaderSec.clamp(1, 5));
    }
    final baseMs = (_initialRetryDelay.inMilliseconds * (1 << attempt)).clamp(1, 10000);
    // Keep 1ms test delays fast while applying real jitter (0.65x-1.35x) in prod.
    if (baseMs <= 5) return Duration(milliseconds: baseMs);
    final factor = 0.65 + _rng.nextDouble() * 0.70;
    return Duration(milliseconds: (baseMs * factor).round());
  }

  /// Returns whether a [DioException] is transient and safe to retry for
  /// idempotent read calls (`GET` and Kana query `POST`).
  static bool isRetryableReadError(DioException e) {
    if (e.type == DioExceptionType.cancel) return false;
    final status = e.response?.statusCode;
    if (status != null) {
      if (status == 429) {
        final retryAfter = parseRetryAfterSeconds(e.response?.headers);
        // Only auto-retry 429 when the server gives an explicit short window.
        return retryAfter != null && retryAfter <= 5;
      }
      // Retry transient gateway / overload errors only.
      return status == 502 ||
          status == 503 ||
          status == 504 ||
          status == 520 ||
          status == 522 ||
          status == 524;
    }
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.connectionError) {
      return true;
    }
    if (e.type == DioExceptionType.unknown) {
      final err = e.error;
      if (err is SocketException ||
          err is HttpException ||
          err is HandshakeException ||
          err is TimeoutException) {
        return true;
      }
      final msg = '${err ?? ''} ${e.message ?? ''}'.toLowerCase();
      return msg.contains('connection closed') ||
          msg.contains('connection reset') ||
          msg.contains('broken pipe') ||
          msg.contains('socketexception') ||
          msg.contains('handshake');
    }
    return false;
  }

  Future<Response<dynamic>> _executeWithReadRetry(
    Future<Response<dynamic>> Function() request, {
    CancelToken? cancelToken,
    bool awaitTokenHydration = true,
  }) async {
    if (awaitTokenHydration) {
      await _waitForTokenIfNeeded();
    }
    for (var attempt = 0; attempt <= _maxReadRetries; attempt++) {
      if (cancelToken?.isCancelled == true) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(),
          reason: 'cancelled',
        );
      }
      await _acquireConcurrencySlot(cancelToken);
      var slotHeld = true;
      DateTime? recordedAt;
      try {
        _ensureRateLimit();
        recordedAt = _recordRequest();
        return await request();
      } on DioException catch (e) {
        // Do not penalize local quota when the request never reached VNDB.
        if (recordedAt != null && e.response == null) {
          _rollbackRequest(recordedAt);
        }
        final canRetry =
            attempt < _maxReadRetries && isRetryableReadError(e);
        if (!canRetry || cancelToken?.isCancelled == true) {
          throw _translate(e);
        }
        final retryHeaderSec = parseRetryAfterSeconds(e.response?.headers);
        final delay = _jitteredDelay(
          attempt,
          retryHeaderSec:
              e.response?.statusCode == 429 ? retryHeaderSec : null,
        );
        // Release slot before sleeping so other requests aren't stalled.
        _releaseConcurrencySlot();
        slotHeld = false;
        await _sleepCancellable(delay, cancelToken);
      } finally {
        if (slotHeld) {
          _releaseConcurrencySlot();
        }
      }
    }
    throw VndbApiException(0, '加载失败，请稍后重试');
  }

  Map<String, dynamic> _extractJsonMap(Response<dynamic> response) {
    final data = response.data;
    if (data == null) return const {};
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    throw VndbApiException(
      response.statusCode ?? 0,
      'VNDB 返回了非 JSON 响应，请检查网络或代理设置',
    );
  }

  Future<Map<String, dynamic>> _coalesceRead(
    String key,
    Future<Map<String, dynamic>> Function() runner,
    CancelToken? cancelToken,
  ) {
    // Coalesce identical uncancelled concurrent read requests (e.g. two widgets
    // asking for the same VN or user record simultaneously).
    if (cancelToken != null) return runner();
    final existing = _inFlightReads[key];
    if (existing != null) return existing;
    final future = runner().whenComplete(() {
      _inFlightReads.remove(key);
    });
    _inFlightReads[key] = future;
    return future;
  }

  /// Performs a GET request and returns the decoded JSON body.
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    CancelToken? cancelToken,
  }) {
    final key =
        'GET|$path|${queryParameters == null ? '' : jsonEncode(queryParameters)}|${_token ?? ''}';
    return _coalesceRead(key, () async {
      final response = await _executeWithReadRetry(
        () => _dio.get<dynamic>(
          path,
          queryParameters: queryParameters,
          cancelToken: cancelToken,
        ),
        cancelToken: cancelToken,
      );
      return _extractJsonMap(response);
    }, cancelToken);
  }

  /// Performs a GET request with an explicit one-off [token] without mutating
  /// the shared client header and without triggering global [onAuthInvalid].
  Future<Map<String, dynamic>> getWithToken(
    String path,
    String token, {
    Map<String, dynamic>? queryParameters,
    CancelToken? cancelToken,
  }) async {
    final cleanToken = token.trim();
    final response = await _executeWithReadRetry(
      () => _dio.get<dynamic>(
        path,
        queryParameters: queryParameters,
        options: Options(
          headers: {'Authorization': 'Token $cleanToken'},
          extra: const {'suppressAuthInvalid': true},
        ),
        cancelToken: cancelToken,
      ),
      cancelToken: cancelToken,
      awaitTokenHydration: false,
    );
    return _extractJsonMap(response);
  }

  /// Performs a POST query against a database endpoint (e.g. `/vn`).
  ///
  /// [body] should follow the Kana query format documented at
  /// https://api.vndb.org/kana. All Kana POST endpoints are pure read queries
  /// and therefore safe to retry on transient network drops.
  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic> body = const {},
    CancelToken? cancelToken,
  }) {
    final key = 'POST|$path|${jsonEncode(body)}|${_token ?? ''}';
    return _coalesceRead(key, () async {
      final response = await _executeWithReadRetry(
        () => _dio.post<dynamic>(
          path,
          data: body,
          cancelToken: cancelToken,
        ),
        cancelToken: cancelToken,
      );
      return _extractJsonMap(response);
    }, cancelToken);
  }

  /// Performs a PATCH request (e.g. updating a user list entry).
  Future<void> patch(
    String path, {
    Map<String, dynamic> body = const {},
    CancelToken? cancelToken,
  }) async {
    await _waitForTokenIfNeeded();
    await _acquireConcurrencySlot(cancelToken);
    DateTime? recordedAt;
    try {
      _ensureRateLimit();
      recordedAt = _recordRequest();
      await _dio.patch<void>(path, data: body, cancelToken: cancelToken);
    } on DioException catch (e) {
      if (recordedAt != null && e.response == null) {
        _rollbackRequest(recordedAt);
      }
      throw _translate(e);
    } finally {
      _releaseConcurrencySlot();
    }
  }

  /// Performs a DELETE request (e.g. removing a user list entry).
  Future<void> delete(String path, {CancelToken? cancelToken}) async {
    await _waitForTokenIfNeeded();
    await _acquireConcurrencySlot(cancelToken);
    DateTime? recordedAt;
    try {
      _ensureRateLimit();
      recordedAt = _recordRequest();
      await _dio.delete<void>(path, cancelToken: cancelToken);
    } on DioException catch (e) {
      if (recordedAt != null && e.response == null) {
        _rollbackRequest(recordedAt);
      }
      throw _translate(e);
    } finally {
      _releaseConcurrencySlot();
    }
  }

  Exception _translate(DioException e) {
    if (e.error is VndbApiException) return e.error as VndbApiException;
    if (e.type == DioExceptionType.cancel) {
      return e;
    }
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.receiveTimeout) {
      return VndbApiException(0, '网络连接超时，请检查网络或代理后点击重试');
    }
    if (e.type == DioExceptionType.connectionError) {
      return VndbApiException(0, '无法连接到 VNDB 服务器，请检查网络或代理后点击重试');
    }
    final inner = e.error;
    if (inner is HandshakeException || inner is TlsException) {
      return VndbApiException(0, 'HTTPS 握手失败，请检查系统时间或网络代理后重试');
    }
    if (inner is HttpException) {
      return VndbApiException(0, '与 VNDB 的连接中断（${inner.message}），请重试');
    }
    if (inner is SocketException) {
      return VndbApiException(0, '无法连接到 VNDB 服务器（${inner.message}）');
    }
    final fallbackMsg = (e.message != null && e.message!.trim().isNotEmpty)
        ? e.message!
        : (inner?.toString() ?? '未知网络错误');
    return VndbApiException(
      e.response?.statusCode ?? 0,
      fallbackMsg,
    );
  }
}
