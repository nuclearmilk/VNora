import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/http_adapter_factory.dart';

/// Error categories returned by [ImageSearchService].
enum ImageSearchErrorKind {
  notImage,
  tooLarge,
  busy,
  maintenance,
  unsupportedFormat,
  tooManyCharacters,
  usageLimit,
  rateLimited,
  serverCrowded,
  timeout,
  network,
  generic,
}

/// Structured exception thrown when an AnimeTrace recognition request fails.
class ImageSearchException implements Exception {
  const ImageSearchException({
    required this.kind,
    required this.message,
    this.code,
    this.httpStatus,
  });

  final ImageSearchErrorKind kind;
  final String message;
  final int? code;
  final int? httpStatus;

  /// Localization key in `L10n` corresponding to [kind].
  String get l10nKey {
    switch (kind) {
      case ImageSearchErrorKind.notImage:
        return 'imageSearchErrorNotImage';
      case ImageSearchErrorKind.tooLarge:
        return 'imageSearchErrorTooLarge';
      case ImageSearchErrorKind.busy:
        return 'imageSearchErrorBusy';
      case ImageSearchErrorKind.maintenance:
        return 'imageSearchErrorMaintenance';
      case ImageSearchErrorKind.unsupportedFormat:
        return 'imageSearchErrorFormat';
      case ImageSearchErrorKind.tooManyCharacters:
        return 'imageSearchErrorTooMany';
      case ImageSearchErrorKind.usageLimit:
        return 'imageSearchErrorLimit';
      case ImageSearchErrorKind.rateLimited:
        return 'imageSearchErrorRateLimit';
      case ImageSearchErrorKind.serverCrowded:
        return 'imageSearchErrorCrowded';
      case ImageSearchErrorKind.timeout:
        return 'imageSearchErrorTimeout';
      case ImageSearchErrorKind.network:
        return 'imageSearchErrorNetwork';
      case ImageSearchErrorKind.generic:
        return 'imageSearchErrorGeneric';
    }
  }

  @override
  String toString() =>
      'ImageSearchException($kind, code: $code, status: $httpStatus, $message)';
}

/// A single recognized work aggregated across all character bounding boxes.
class RecognizedWork {
  const RecognizedWork({
    required this.name,
    required this.characters,
    required this.hitCount,
    required this.confident,
  });

  final String name;
  final List<String> characters;
  final int hitCount;
  final bool confident;
}

/// Normalized result returned by AnimeTrace `/v1/search`.
class ImageSearchResult {
  const ImageSearchResult({
    required this.works,
    required this.aiGenerated,
    required this.traceId,
  });

  final List<RecognizedWork> works;
  final bool aiGenerated;
  final String traceId;
}

/// Client for AnimeTrace (`api.animetrace.com/v1/search`) reverse image search.
///
/// Intentionally omits the `model` form field so the server always routes to
/// its current default active model and never breaks when older models are
/// deprecated or disabled.
class ImageSearchService {
  ImageSearchService({Dio? dio})
      : _ownsDio = dio == null,
        _dio = dio ?? _createDefaultDio();

  static const String apiUrl = 'https://api.animetrace.com/v1/search';

  /// Upper size guard matching AnimeTrace / client safety limit (20 MiB).
  static const int maxImageBytes = 20 * 1024 * 1024;

  /// Target longest edge (px) when picking & compressing images for upload.
  static const double maxUploadEdge = 1280;

  /// Target JPEG quality (0-100) when picking & compressing images for upload.
  static const int jpegQuality = 85;

  static const Duration requestTimeout = Duration(seconds: 30);

  final Dio _dio;
  final bool _ownsDio;

  static Dio _createDefaultDio() {
    final dio = Dio(
      BaseOptions(
        connectTimeout: requestTimeout,
        sendTimeout: requestTimeout,
        receiveTimeout: requestTimeout,
        responseType: ResponseType.plain,
        // Accept 4xx/5xx bodies so AnimeTrace JSON error codes (e.g. 429/17737,
        // 413/17701, 500/17724, 503/17702) are parsed accurately.
        validateStatus: (status) => status != null && status < 600,
      ),
    );
    dio.httpClientAdapter = createAppHttpClientAdapter();
    return dio;
  }

  /// Recognizes works/characters from a local image [file].
  Future<ImageSearchResult> searchByFile(
    File file, {
    CancelToken? cancelToken,
  }) async {
    final exists = await file.exists();
    if (!exists) {
      throw const ImageSearchException(
        kind: ImageSearchErrorKind.notImage,
        message: 'Image file does not exist',
      );
    }
    final length = await file.length();
    if (length <= 0) {
      throw const ImageSearchException(
        kind: ImageSearchErrorKind.notImage,
        message: 'Image file is empty',
      );
    }
    if (length > maxImageBytes) {
      throw const ImageSearchException(
        kind: ImageSearchErrorKind.tooLarge,
        message: 'Image file exceeds 20 MiB',
      );
    }
    final bytes = await file.readAsBytes();
    final name = _basename(file.path);
    return searchByBytes(
      bytes,
      filename: name.isEmpty ? 'image.jpg' : name,
      cancelToken: cancelToken,
    );
  }

  /// Recognizes works/characters from raw image [bytes].
  ///
  /// Only sends `is_multi=1`, `ai_detect=1`, and `file` — omits `model` so
  /// AnimeTrace always selects its default active model.
  Future<ImageSearchResult> searchByBytes(
    Uint8List bytes, {
    String filename = 'image.jpg',
    CancelToken? cancelToken,
  }) async {
    if (bytes.isEmpty) {
      throw const ImageSearchException(
        kind: ImageSearchErrorKind.notImage,
        message: 'Image bytes are empty',
      );
    }
    if (bytes.length > maxImageBytes) {
      throw const ImageSearchException(
        kind: ImageSearchErrorKind.tooLarge,
        message: 'Image exceeds 20 MiB',
      );
    }

    final formData = FormData.fromMap({
      'is_multi': '1',
      'ai_detect': '1',
      'file': MultipartFile.fromBytes(
        bytes,
        filename: filename,
        contentType: DioMediaType('image', _imageSubtype(filename)),
      ),
    });

    try {
      final response = await _dio.post<dynamic>(
        apiUrl,
        data: formData,
        cancelToken: cancelToken,
      );
      return parseResponse(
        response.data,
        httpStatus: response.statusCode,
      );
    } on DioException catch (e) {
      if (CancelToken.isCancel(e) || e.type == DioExceptionType.cancel) {
        rethrow;
      }
      if (e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.sendTimeout ||
          e.type == DioExceptionType.receiveTimeout) {
        throw ImageSearchException(
          kind: ImageSearchErrorKind.timeout,
          message: e.message ?? 'Request timed out',
        );
      }
      if (e.response != null) {
        return parseResponse(
          e.response!.data,
          httpStatus: e.response!.statusCode,
        );
      }
      if (e.type == DioExceptionType.connectionError ||
          e.type == DioExceptionType.badCertificate) {
        throw ImageSearchException(
          kind: ImageSearchErrorKind.network,
          message: e.message ?? 'Network error',
        );
      }
      throw ImageSearchException(
        kind: ImageSearchErrorKind.generic,
        message: e.message ?? 'Unknown request error',
      );
    }
  }

  /// Parses and normalizes an AnimeTrace response payload into an
  /// [ImageSearchResult], or throws a mapped [ImageSearchException].
  static ImageSearchResult parseResponse(
    dynamic rawData, {
    int? httpStatus,
  }) {
    final payload = _decodeJsonMap(rawData);
    if (payload == null) {
      throw ImageSearchException(
        kind: _mapHttpStatus(httpStatus),
        httpStatus: httpStatus,
        message: httpStatus != null
            ? 'HTTP $httpStatus'
            : 'Invalid JSON response from AnimeTrace',
      );
    }

    final code = _toInt(payload['code']);
    if (code != 0) {
      final msg = (payload['zh_message'] ??
              payload['message'] ??
              (code != null ? 'code $code' : 'HTTP ${httpStatus ?? 0}'))
          .toString();
      throw ImageSearchException(
        kind: _mapErrorKind(code: code, httpStatus: httpStatus),
        code: code,
        httpStatus: httpStatus,
        message: msg,
      );
    }

    final entries = <String, _WorkAccumulator>{};
    var order = 0;
    final boxes = payload['data'];
    if (boxes is List) {
      for (final box in boxes) {
        if (box is! Map) continue;
        final notConfident = box['not_confident'] == true;
        final characters = box['character'];
        if (characters is! List) continue;
        for (final ch in characters) {
          if (ch is! Map) continue;
          final workName = (ch['work'] ?? '').toString().trim();
          if (workName.isEmpty) continue;
          final acc = entries.putIfAbsent(
            workName,
            () => _WorkAccumulator(name: workName, firstOrder: order++),
          );
          acc.hitCount += 1;
          final charName = (ch['character'] ?? '').toString().trim();
          if (charName.isNotEmpty && !acc.characters.contains(charName)) {
            acc.characters.add(charName);
          }
          if (!notConfident) {
            acc.confident = true;
          }
        }
      }
    }

    final sorted = entries.values.toList()
      ..sort((a, b) {
        final byHits = b.hitCount.compareTo(a.hitCount);
        if (byHits != 0) return byHits;
        return a.firstOrder.compareTo(b.firstOrder);
      });

    return ImageSearchResult(
      works: [
        for (final e in sorted)
          RecognizedWork(
            name: e.name,
            characters: List.unmodifiable(e.characters),
            hitCount: e.hitCount,
            confident: e.confident,
          ),
      ],
      aiGenerated: payload['ai'] == true,
      traceId: (payload['trace_id'] ?? '').toString(),
    );
  }

  static Map<String, dynamic>? _decodeJsonMap(dynamic raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) return decoded;
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  static int? _toInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  static ImageSearchErrorKind _mapErrorKind({
    int? code,
    int? httpStatus,
  }) {
    if (httpStatus == 429) return ImageSearchErrorKind.rateLimited;
    switch (code) {
      case 17701:
        return ImageSearchErrorKind.tooLarge;
      case 17702:
        return ImageSearchErrorKind.busy;
      case 17704:
        return ImageSearchErrorKind.maintenance;
      case 17705:
        return ImageSearchErrorKind.unsupportedFormat;
      case 17708:
        return ImageSearchErrorKind.tooManyCharacters;
      case 17724:
        return ImageSearchErrorKind.notImage;
      case 17728:
        return ImageSearchErrorKind.usageLimit;
      case 17731:
        return ImageSearchErrorKind.serverCrowded;
      case 17737:
        // Undocumented AnimeTrace code used for HTTP 429 rate-limiting (and
        // occasionally disabled models; we omit `model` so here it means rate
        // limiting).
        return ImageSearchErrorKind.rateLimited;
      default:
        return _mapHttpStatus(httpStatus);
    }
  }

  static ImageSearchErrorKind _mapHttpStatus(int? status) {
    switch (status) {
      case 413:
        return ImageSearchErrorKind.tooLarge;
      case 429:
        return ImageSearchErrorKind.rateLimited;
      case 403:
        return ImageSearchErrorKind.maintenance;
      case 503:
        return ImageSearchErrorKind.busy;
      default:
        return ImageSearchErrorKind.generic;
    }
  }

  static String _imageSubtype(String filename) {
    final lower = filename.toLowerCase();
    if (lower.endsWith('.png')) return 'png';
    if (lower.endsWith('.webp')) return 'webp';
    if (lower.endsWith('.gif')) return 'gif';
    if (lower.endsWith('.bmp')) return 'bmp';
    return 'jpeg';
  }

  static String _basename(String path) {
    final normalized = path.replaceAll('\\', '/');
    final idx = normalized.lastIndexOf('/');
    return idx >= 0 ? normalized.substring(idx + 1) : normalized;
  }

  void dispose() {
    if (_ownsDio) {
      _dio.close(force: true);
    }
  }
}

class _WorkAccumulator {
  _WorkAccumulator({required this.name, required this.firstOrder});

  final String name;
  final int firstOrder;
  final List<String> characters = [];
  int hitCount = 0;
  bool confident = false;
}

/// Shared Riverpod provider for [ImageSearchService].
final imageSearchServiceProvider = Provider<ImageSearchService>((ref) {
  final service = ImageSearchService();
  ref.onDispose(service.dispose);
  return service;
});
