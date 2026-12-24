import 'dart:convert';

import 'package:dio/dio.dart';

/// The result of a VN description translation attempt.
class DescriptionTranslation {
  const DescriptionTranslation({
    required this.text,
    required this.humanTranslated,
  });

  /// The translated (Chinese) description text.
  final String text;

  /// True when the text came from the community human-translation mirror
  /// (vndbtran); false when it was machine-translated via MyMemory.
  final bool humanTranslated;

  String get sourceLabel =>
      humanTranslated ? '社区翻译' : 'MyMemory API 机器翻译';
}

/// A client for the community human-translation mirror of VN descriptions:
/// `https://vndbtran.hjymoon.bbroot.com/000001.json`.
///
/// The mirror stores 500 VNs per JSON shard. Each shard is a JSON array of
/// entries shaped like `{"v": "<vn id>", "translate": "<Chinese description>"}`.
/// Shard files are zero-padded to 6 digits; a VN with numeric id `n` lives in
/// shard `((n - 1) ~/ 500) + 1`. Missing shards (HTTP 404) and misses are
/// cached so repeated lookups are cheap.
class VndbtranService {
  VndbtranService()
      : _dio = Dio(
          BaseOptions(
            baseUrl: 'https://vndbtran.hjymoon.bbroot.com',
            connectTimeout: const Duration(seconds: 15),
            sendTimeout: const Duration(seconds: 15),
            receiveTimeout: const Duration(seconds: 30),
            headers: {
              'Accept': 'application/json',
              'User-Agent': 'VNora-Flutter/VNDB-Kana',
            },
          ),
        )..transformer = BackgroundTransformer();

  final Dio _dio;

  /// Number of VNs stored per JSON shard.
  static const int perShard = 500;

  /// shard index -> parsed entries (keyed by numeric VN id), or null when the
  /// shard is known to be unavailable (404 / network error).
  final Map<int, Map<String, String>?> _shardCache = {};

  /// vn id (e.g. "v17") -> cached hit translation.
  final Map<String, String> _hitCache = {};

  int? _vnNumber(String vnId) {
    final trimmed = vnId.trim();
    if (!trimmed.startsWith('v')) return null;
    return int.tryParse(trimmed.substring(1));
  }

  /// Looks up the community human translation for [vnId].
  /// Returns null when the VN is not present in the mirror.
  Future<String?> lookup(String vnId, {CancelToken? cancelToken}) async {
    final n = _vnNumber(vnId);
    if (n == null) return null;

    final cachedHit = _hitCache[vnId];
    if (cachedHit != null) return cachedHit;

    final shard = ((n - 1) ~/ perShard) + 1;
    final shardFile =
        shard.toString().padLeft(6, '0');

    Map<String, String>? shardMap;
    if (_shardCache.containsKey(shard)) {
      shardMap = _shardCache[shard];
    } else {
      final result = await _downloadShard(shardFile, cancelToken: cancelToken);
      shardMap = result.data;
      // Only negative-cache confirmed 404 shards; never cache transient
      // network failures permanently for the whole session.
      if (result.shouldCache) {
        _shardCache[shard] = shardMap;
      }
    }

    final hit = shardMap?[n.toString()];
    if (hit != null && hit.trim().isNotEmpty) {
      _hitCache[vnId] = hit;
      return hit;
    }
    return null;
  }

  Future<({Map<String, String>? data, bool shouldCache})> _downloadShard(
    String shardFile, {
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await _dio.get<List<dynamic>>(
        '/$shardFile.json',
        cancelToken: cancelToken,
      );
      final list = response.data;
      if (list == null) return (data: null, shouldCache: false);
      final map = <String, String>{};
      for (final entry in list) {
        if (entry is Map<String, dynamic>) {
          final v = entry['v']?.toString();
          final t = entry['translate']?.toString();
          if (v == null || t == null) continue;
          // Normalize "v17" / "17" forms to the bare number.
          final key = v.startsWith('v') ? v.substring(1) : v;
          map[key] = t;
        }
      }
      return (data: map, shouldCache: true);
    } on DioException catch (e) {
      // Cache confirmed 404 (shard not published yet), but allow retry on
      // transient network/timeout/5xx errors.
      final isNotFound = e.response?.statusCode == 404;
      return (data: null, shouldCache: isNotFound);
    } catch (_) {
      return (data: null, shouldCache: false);
    }
  }
}

/// A simple translation service using the MyMemory API.
///
/// API spec: https://mymemory.translated.net/doc/spec.php
/// Endpoint: GET https://api.mymemory.translated.net/get?q=TEXT&langpair=src|tgt
///
/// The free tier limits queries to 500 bytes per request, so long texts are
/// split into chunks and translated individually, then rejoined.
class TranslationService {
  TranslationService()
      : _dio = Dio(
          BaseOptions(
            baseUrl: 'https://api.mymemory.translated.net',
            connectTimeout: const Duration(seconds: 15),
            receiveTimeout: const Duration(seconds: 30),
          ),
        ),
        _vndbtran = VndbtranService();

  final Dio _dio;
  final VndbtranService _vndbtran;

  /// Maximum text length per request in UTF-8 bytes. The MyMemory free tier
  /// allows 500 bytes; we use 380 to leave headroom for URL-encoding overhead.
  static const int _maxChunkBytes = 380;

  /// In-memory cache of machine translations keyed by
  /// `vnId|sourceLang|targetLang|textHash`.
  final Map<String, String> _machineCache = {};

  static int _utf8Len(String s) => utf8.encode(s).length;

  /// Translates a VN description to Chinese.
  ///
  /// First consults the community human-translation mirror (vndbtran, 500
  /// VNs per JSON shard); when the VN isn't found there, falls back to
  /// machine translation via MyMemory. The human-translation mirror holds
  /// Chinese text, so it is only consulted when [useHumanTranslation] is
  /// true — i.e. when the app language is set to Chinese.
  Future<DescriptionTranslation> translateVnDescription(
    String vnId,
    String description, {
    bool useHumanTranslation = true,
    CancelToken? cancelToken,
  }) async {
    if (useHumanTranslation) {
      try {
        final human = await _vndbtran.lookup(vnId, cancelToken: cancelToken);
        if (human != null && human.trim().isNotEmpty) {
          return DescriptionTranslation(text: human, humanTranslated: true);
        }
      } catch (_) {
        // Mirror unavailable — fall through to machine translation.
      }
    }
    final cacheKey = '$vnId|en|zh|${description.hashCode}';
    final cached = _machineCache[cacheKey];
    if (cached != null) {
      return DescriptionTranslation(text: cached, humanTranslated: false);
    }
    final machine = await translate(
      description,
      sourceLang: 'en',
      targetLang: 'zh',
      cancelToken: cancelToken,
    );
    if (machine.trim().isNotEmpty && machine.trim() != description.trim()) {
      _machineCache[cacheKey] = machine;
    }
    return DescriptionTranslation(text: machine, humanTranslated: false);
  }

  /// Translates [text] from [sourceLang] to [targetLang].
  ///
  /// [sourceLang] and [targetLang] are ISO-639-1 codes (e.g. 'en', 'zh',
  /// 'ja'). For long texts the input is split on sentence/paragraph
  /// boundaries within the UTF-8 byte budget and each chunk is translated
  /// separately.
  Future<String> translate(
    String text, {
    String sourceLang = 'en',
    String targetLang = 'zh',
    CancelToken? cancelToken,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return '';

    final chunks = _splitText(trimmed);
    final translations = <String>[];
    for (final chunk in chunks) {
      final translated = await _translateChunk(
        chunk,
        sourceLang,
        targetLang,
        cancelToken: cancelToken,
      );
      translations.add(translated);
    }
    return translations.join(' ');
  }

  /// Splits [text] into chunks whose UTF-8 byte length stays within
  /// [_maxChunkBytes], preferring paragraph then sentence boundaries and
  /// never splitting inside a multi-byte rune.
  List<String> _splitText(String text) {
    if (_utf8Len(text) <= _maxChunkBytes) return [text];

    final chunks = <String>[];
    final paragraphs = text.split(RegExp(r'\n\s*\n'));
    final buffer = StringBuffer();
    var bufferBytes = 0;

    void flushBuffer() {
      if (buffer.isNotEmpty) {
        chunks.add(buffer.toString().trim());
        buffer.clear();
        bufferBytes = 0;
      }
    }

    void hardSplitByBytes(String piece) {
      final sb = StringBuffer();
      var bytes = 0;
      for (final rune in piece.runes) {
        final ch = String.fromCharCode(rune);
        final chBytes = _utf8Len(ch);
        if (bytes > 0 && bytes + chBytes > _maxChunkBytes) {
          chunks.add(sb.toString());
          sb.clear();
          bytes = 0;
        }
        sb.write(ch);
        bytes += chBytes;
      }
      if (sb.isNotEmpty) chunks.add(sb.toString());
    }

    for (final para in paragraphs) {
      final paraBytes = _utf8Len(para);
      if (paraBytes <= _maxChunkBytes) {
        if (bufferBytes > 0 && bufferBytes + paraBytes + 2 > _maxChunkBytes) {
          flushBuffer();
        }
        if (buffer.isNotEmpty) {
          buffer.write('\n\n');
          bufferBytes += 2;
        }
        buffer.write(para);
        bufferBytes += paraBytes;
        continue;
      }
      flushBuffer();
      final sentences = para.split(RegExp(r'(?<=[.!?。！？])\s+'));
      for (final sentence in sentences) {
        final sBytes = _utf8Len(sentence);
        if (sBytes <= _maxChunkBytes) {
          if (bufferBytes > 0 && bufferBytes + sBytes + 1 > _maxChunkBytes) {
            flushBuffer();
          }
          if (buffer.isNotEmpty) {
            buffer.write(' ');
            bufferBytes += 1;
          }
          buffer.write(sentence);
          bufferBytes += sBytes;
          continue;
        }
        flushBuffer();
        hardSplitByBytes(sentence);
      }
    }
    flushBuffer();
    return chunks;
  }

  Future<String> _translateChunk(
    String chunk,
    String sourceLang,
    String targetLang, {
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '/get',
        queryParameters: {
          'q': chunk,
          'langpair': '$sourceLang|$targetLang',
        },
        cancelToken: cancelToken,
      );
      final data = response.data;
      if (data == null) return chunk;
      final responseData = data['responseData'] as Map<String, dynamic>?;
      if (responseData == null) return chunk;
      final translated = responseData['translatedText'];
      if (translated == null) return chunk;
      return translated.toString();
    } catch (_) {
      // On error, return the original chunk so partial results still show.
      return chunk;
    }
  }
}
