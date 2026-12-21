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
    if (error.isServerError) {
      return 'VNDB 服务器暂时不可用（${error.statusCode}），请稍后重试';
    }
    final lower = error.message.toLowerCase();
    if (lower.contains('timeout') || lower.contains('超时')) {
      return '网络连接超时，请检查网络后点击重试';
    }
    if (lower.contains('failed host lookup') ||
        lower.contains('socketexception') ||
        lower.contains('network') ||
        lower.contains('connection') ||
        error.statusCode == 0) {
      return '无法连接到 VNDB 服务器，请检查网络后点击重试';
    }
    if (error.message.trim().isNotEmpty) {
      return '请求失败（${error.statusCode}），请稍后重试';
    }
  }
  final raw = error.toString().toLowerCase();
  if (raw.contains('timeout')) {
    return '网络连接超时，请检查网络后点击重试';
  }
  if (raw.contains('failed host lookup') ||
      raw.contains('socketexception') ||
      raw.contains('connection error') ||
      raw.contains('connection refused')) {
    return '无法连接到服务器，请检查网络后点击重试';
  }
  return '加载失败，请稍后重试';
}

/// Callback used to notify the auth layer that the current token is invalid.
typedef OnAuthInvalid = void Function();

/// A thin HTTP client for the VNDB Kana API.
///
/// Handles:
///  - token injection via the `Authorization: Token <token>` header,
///  - 401/429/500 mapping to [VndbApiException],
///  - a simple in-memory rate-limit guard (200 req / 5 min).
class VndbClient {
  VndbClient({String? token, this.onAuthInvalid}) : _token = token {
    _dio = Dio(
      BaseOptions(
        baseUrl: AppConstants.apiBaseUrl,
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 30),
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          if (_token != null) 'Authorization': 'Token $_token',
        },
      ),
    )..transformer = BackgroundTransformer();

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
            final apiError = VndbApiException(code, msg);
            if (apiError.isUnauthorized) {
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

  late final Dio _dio;

  // Simple sliding-window rate limit bookkeeping.
  final List<DateTime> _requestTimes = [];

  /// Updates the auth token and rebuilds the auth header.
  void setToken(String? token) {
    _token = token;
    if (token == null || token.isEmpty) {
      _dio.options.headers.remove('Authorization');
    } else {
      _dio.options.headers['Authorization'] = 'Token $token';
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

  /// Performs a GET request and returns the decoded JSON body.
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    CancelToken? cancelToken,
  }) async {
    if (!_rateLimitAllows()) {
      final wait = _retryAfterSeconds();
      throw VndbApiException(
        429,
        '请求过于频繁，请约 $wait 秒后再试',
      );
    }
    _recordRequest();
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        path,
        queryParameters: queryParameters,
        cancelToken: cancelToken,
      );
      return response.data ?? const {};
    } on DioException catch (e) {
      throw _translate(e);
    }
  }

  /// Performs a POST query against a database endpoint (e.g. `/vn`).
  ///
  /// [body] should follow the Kana query format documented at
  /// https://api.vndb.org/kana.
  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic> body = const {},
    CancelToken? cancelToken,
  }) async {
    if (!_rateLimitAllows()) {
      final wait = _retryAfterSeconds();
      throw VndbApiException(
        429,
        '请求过于频繁，请约 $wait 秒后再试',
      );
    }
    _recordRequest();
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        path,
        data: body,
        cancelToken: cancelToken,
      );
      return response.data ?? const {};
    } on DioException catch (e) {
      throw _translate(e);
    }
  }

  /// Performs a PATCH request (e.g. updating a user list entry).
  Future<void> patch(
    String path, {
    Map<String, dynamic> body = const {},
    CancelToken? cancelToken,
  }) async {
    if (!_rateLimitAllows()) {
      final wait = _retryAfterSeconds();
      throw VndbApiException(429, '请求过于频繁，请约 $wait 秒后再试');
    }
    _recordRequest();
    try {
      await _dio.patch<void>(path, data: body, cancelToken: cancelToken);
    } on DioException catch (e) {
      throw _translate(e);
    }
  }

  /// Performs a DELETE request (e.g. removing a user list entry).
  Future<void> delete(String path, {CancelToken? cancelToken}) async {
    if (!_rateLimitAllows()) {
      final wait = _retryAfterSeconds();
      throw VndbApiException(429, '请求过于频繁，请约 $wait 秒后再试');
    }
    _recordRequest();
    try {
      await _dio.delete<void>(path, cancelToken: cancelToken);
    } on DioException catch (e) {
      throw _translate(e);
    }
  }

  Exception _translate(DioException e) {
    if (e.error is VndbApiException) return e.error as VndbApiException;
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.receiveTimeout) {
      return VndbApiException(0, '网络连接超时，请检查网络后点击重试');
    }
    if (e.type == DioExceptionType.connectionError) {
      return VndbApiException(0, '无法连接到 VNDB 服务器，请检查网络后点击重试');
    }
    return VndbApiException(
      e.response?.statusCode ?? 0,
      e.message ?? '未知网络错误',
    );
  }
}
