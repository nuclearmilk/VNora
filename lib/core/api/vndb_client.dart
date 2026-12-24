import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';

import '../constants/app_constants.dart';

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
        Dio(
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
      ..transformer = BackgroundTransformer();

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

  // Simple sliding-window rate limit bookkeeping.
  final List<DateTime> _requestTimes = [];

  /// Parses HTTP `Retry-After` header (integer seconds) when present.
  static int? parseRetryAfterSeconds(Headers? headers) {
    final raw = headers?.value('retry-after')?.trim();
    if (raw == null || raw.isEmpty) return null;
    final secs = int.tryParse(raw);
    if (secs != null && secs > 0) return secs;
    return null;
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

  bool _rateLimitAllows() {
    final now = DateTime.now();
    final cutoff = now.subtract(
      const Duration(seconds: AppConstants.rateLimitWindowSeconds),
    );
    _requestTimes.removeWhere((t) => t.isBefore(cutoff));
    return _requestTimes.length < AppConstants.rateLimitRequests;
  }

  int _retryAfterSeconds() {
    if (_requestTimes.isEmpty) return 0;
    final oldest = _requestTimes.first;
    final freeAt = oldest.add(
      const Duration(seconds: AppConstants.rateLimitWindowSeconds),
    );
    final diff = freeAt.difference(DateTime.now()).inSeconds;
    return diff > 0 ? diff : 1;
  }

  void _recordRequest() {
    _requestTimes.add(DateTime.now());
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

  /// Returns whether a [DioException] is transient and safe to retry for
  /// idempotent read calls (`GET` and Kana query `POST`).
  static bool isRetryableReadError(DioException e) {
    if (e.type == DioExceptionType.cancel) return false;
    final status = e.response?.statusCode;
    if (status != null) {
      if (status == 429) {
        final retryAfter = parseRetryAfterSeconds(e.response?.headers);
        return retryAfter == null || retryAfter <= 5;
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
  }) async {
    for (var attempt = 0; attempt <= _maxReadRetries; attempt++) {
      if (cancelToken?.isCancelled == true) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(),
          reason: 'cancelled',
        );
      }
      _ensureRateLimit();
      _recordRequest();
      try {
        return await request();
      } on DioException catch (e) {
        final canRetry =
            attempt < _maxReadRetries && isRetryableReadError(e);
        if (!canRetry || cancelToken?.isCancelled == true) {
          throw _translate(e);
        }
        final retryHeaderSec = parseRetryAfterSeconds(e.response?.headers);
        final delay = (e.response?.statusCode == 429 && retryHeaderSec != null)
            ? Duration(seconds: retryHeaderSec.clamp(1, 5))
            : _initialRetryDelay * (1 << attempt);
        await Future<void>.delayed(delay);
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

  /// Performs a GET request and returns the decoded JSON body.
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    CancelToken? cancelToken,
  }) async {
    final response = await _executeWithReadRetry(
      () => _dio.get<dynamic>(
        path,
        queryParameters: queryParameters,
        cancelToken: cancelToken,
      ),
      cancelToken: cancelToken,
    );
    return _extractJsonMap(response);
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
  }) async {
    final response = await _executeWithReadRetry(
      () => _dio.post<dynamic>(
        path,
        data: body,
        cancelToken: cancelToken,
      ),
      cancelToken: cancelToken,
    );
    return _extractJsonMap(response);
  }

  /// Performs a PATCH request (e.g. updating a user list entry).
  Future<void> patch(
    String path, {
    Map<String, dynamic> body = const {},
    CancelToken? cancelToken,
  }) async {
    _ensureRateLimit();
    _recordRequest();
    try {
      await _dio.patch<void>(path, data: body, cancelToken: cancelToken);
    } on DioException catch (e) {
      throw _translate(e);
    }
  }

  /// Performs a DELETE request (e.g. removing a user list entry).
  Future<void> delete(String path, {CancelToken? cancelToken}) async {
    _ensureRateLimit();
    _recordRequest();
    try {
      await _dio.delete<void>(path, cancelToken: cancelToken);
    } on DioException catch (e) {
      throw _translate(e);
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
