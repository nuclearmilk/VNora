import 'dart:async';
import 'dart:collection';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/http_adapter_factory.dart';

/// Simple fixed-capacity LRU map helper.
class _LruMap<K, V> {
  _LruMap(this.maxEntries);

  final int maxEntries;
  final LinkedHashMap<K, V> _map = LinkedHashMap<K, V>();

  bool containsKey(K key) => _map.containsKey(key);

  V? get(K key) {
    if (!_map.containsKey(key)) return null;
    final val = _map.remove(key) as V;
    _map[key] = val;
    return val;
  }

  void put(K key, V value) {
    if (_map.containsKey(key)) {
      _map.remove(key);
    } else if (_map.length >= maxEntries) {
      _map.remove(_map.keys.first);
    }
    _map[key] = value;
  }
}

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
/// The mirror stores 500 VNs per JSON shard. Shard maps and hit translations
/// are kept in bounded LRU caches, and concurrent lookups for the same shard
/// coalesce onto a single HTTP download.
class VndbtranService {
  VndbtranService({Dio? dio})
      : _dio = dio ??
            (Dio(
              BaseOptions(
                baseUrl: 'https://vndbtran.hjymoon.bbroot.com',
                connectTimeout: const Duration(seconds: 15),
                sendTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 30),
                headers: const {
                  'Accept': 'application/json',
                  'User-Agent': 'VNora-Flutter/VNDB-Kana',
                },
              ),
            )
              ..httpClientAdapter = createAppHttpClientAdapter()
              ..transformer = BackgroundTransformer());

  final Dio _dio;

  /// Number of VNs stored per JSON shard.
  static const int perShard = 500;

  /// Bounded LRU cache: shard index -> parsed entries (null = confirmed 404).
  final _LruMap<int, Map<String, String>?> _shardCache = _LruMap(8);

  /// Bounded LRU cache: vn id -> cached hit translation.
  final _LruMap<String, String> _hitCache = _LruMap(200);

  /// In-flight shard downloads coalesced by shard index.
  final Map<int, Future<({Map<String, String>? data, bool shouldCache})>>
      _inFlightShards = {};

  void close() => _dio.close(force: true);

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

    final cachedHit = _hitCache.get(vnId);
    if (cachedHit != null) return cachedHit;

    final shard = ((n - 1) ~/ perShard) + 1;
    final shardFile = shard.toString().padLeft(6, '0');

    Map<String, String>? shardMap;
    if (_shardCache.containsKey(shard)) {
      shardMap = _shardCache.get(shard);
    } else {
      final future = _inFlightShards.putIfAbsent(
        shard,
        () => _downloadShard(shardFile).whenComplete(() {
          _inFlightShards.remove(shard);
        }),
      );
      final result = cancelToken != null
          ? await Future.any<({Map<String, String>? data, bool shouldCache})>([
              future,
              cancelToken.whenCancel.then(
                (_) => throw DioException.requestCancelled(
                  requestOptions: RequestOptions(path: '/$shardFile.json'),
                  reason: 'cancelled',
                ),
              ),
            ])
          : await future;
      shardMap = result.data;
      if (result.shouldCache) {
        _shardCache.put(shard, shardMap);
      }
    }

    final hit = shardMap?[n.toString()];
    if (hit != null && hit.trim().isNotEmpty) {
      _hitCache.put(vnId, hit);
      return hit;
    }
    return null;
  }

  Future<({Map<String, String>? data, bool shouldCache})> _downloadShard(
    String shardFile,
  ) async {
    try {
      final response = await _dio.get<List<dynamic>>('/$shardFile.json');
      final list = response.data;
      if (list == null) return (data: null, shouldCache: false);
      final map = <String, String>{};
      for (final entry in list) {
        if (entry is Map<String, dynamic>) {
          final v = entry['v']?.toString();
          final t = entry['translate']?.toString();
          if (v == null || t == null) continue;
          final key = v.startsWith('v') ? v.substring(1) : v;
          map[key] = t;
        }
      }
      return (data: map, shouldCache: true);
    } on DioException catch (e) {
      final isNotFound = e.response?.statusCode == 404;
      return (data: null, shouldCache: isNotFound);
    } catch (_) {
      return (data: null, shouldCache: false);
    }
  }
}

/// A simple translation service using the MyMemory API with bounded LRU
/// caching, bounded parallel chunk translation, and cancellation support.
class TranslationService {
  TranslationService({Dio? dio, VndbtranService? vndbtran})
      : _dio = dio ??
            (Dio(
              BaseOptions(
                baseUrl: 'https://api.mymemory.translated.net',
                connectTimeout: const Duration(seconds: 15),
                sendTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 30),
                headers: const {
                  'Accept': 'application/json',
                  'User-Agent': 'VNora-Flutter/VNDB-Kana',
                },
              ),
            )
              ..httpClientAdapter = createAppHttpClientAdapter()
              ..transformer = BackgroundTransformer()),
        _vndbtran = vndbtran ?? VndbtranService();

  final Dio _dio;
  final VndbtranService _vndbtran;

  /// Maximum text length per request in UTF-8 bytes.
  static const int _maxChunkBytes = 380;
  static const int _maxChunkConcurrency = 3;

  static final _paragraphSplitRe = RegExp(r'\n\s*\n');
  static final _sentenceSplitRe = RegExp(r'(?<=[.!?。！？])\s+');

  /// Bounded LRU cache of machine translations.
  final _LruMap<String, String> _machineCache = _LruMap(200);

  void close() {
    _dio.close(force: true);
    _vndbtran.close();
  }

  /// O(n) UTF-8 byte length calculation without allocating a `Uint8List`.
  static int _utf8ByteLenOfRune(int rune) {
    if (rune <= 0x7F) return 1;
    if (rune <= 0x7FF) return 2;
    if (rune <= 0xFFFF) return 3;
    return 4;
  }

  static int _utf8Len(String s) {
    var total = 0;
    for (final rune in s.runes) {
      total += _utf8ByteLenOfRune(rune);
    }
    return total;
  }

  /// Translates a VN description to Chinese.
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
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel) rethrow;
      } catch (_) {
        // Mirror unavailable — fall through to machine translation.
      }
    }
    final cacheKey = '$vnId|en|zh|${description.length}|${description.hashCode}';
    final cached = _machineCache.get(cacheKey);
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
      _machineCache.put(cacheKey, machine);
    }
    return DescriptionTranslation(text: machine, humanTranslated: false);
  }

  /// Translates [text] from [sourceLang] to [targetLang] with bounded parallel
  /// chunks and LRU caching.
  Future<String> translate(
    String text, {
    String sourceLang = 'en',
    String targetLang = 'zh',
    CancelToken? cancelToken,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return '';

    final cacheKey =
        'raw|$sourceLang|$targetLang|${trimmed.length}|${trimmed.hashCode}';
    final cached = _machineCache.get(cacheKey);
    if (cached != null) return cached;

    final chunks = _splitText(trimmed);
    final results = List<String>.filled(chunks.length, '');
    var nextIndex = 0;

    Future<void> worker() async {
      while (true) {
        if (cancelToken?.isCancelled == true) {
          throw DioException.requestCancelled(
            requestOptions: RequestOptions(path: '/get'),
            reason: 'cancelled',
          );
        }
        final idx = nextIndex++;
        if (idx >= chunks.length) break;
        results[idx] = await _translateChunk(
          chunks[idx],
          sourceLang,
          targetLang,
          cancelToken: cancelToken,
        );
      }
    }

    final workerCount =
        chunks.length < _maxChunkConcurrency ? chunks.length : _maxChunkConcurrency;
    await Future.wait(List.generate(workerCount, (_) => worker()));

    final joined = results.join(' ');
    if (joined.trim().isNotEmpty && joined.trim() != trimmed) {
      _machineCache.put(cacheKey, joined);
    }
    return joined;
  }

  /// Splits [text] into chunks whose UTF-8 byte length stays within
  /// [_maxChunkBytes].
  List<String> _splitText(String text) {
    if (_utf8Len(text) <= _maxChunkBytes) return [text];

    final chunks = <String>[];
    final paragraphs = text.split(_paragraphSplitRe);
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
        final chBytes = _utf8ByteLenOfRune(rune);
        if (bytes > 0 && bytes + chBytes > _maxChunkBytes) {
          chunks.add(sb.toString());
          sb.clear();
          bytes = 0;
        }
        sb.writeCharCode(rune);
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
      final sentences = para.split(_sentenceSplitRe);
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
      final status = data['responseStatus'];
      if (status is num && status.toInt() != 200) return chunk;
      if (data['quotaFinished'] == true) return chunk;
      final responseData = data['responseData'] as Map<String, dynamic>?;
      if (responseData == null) return chunk;
      final translated = responseData['translatedText']?.toString();
      if (translated == null ||
          translated.isEmpty ||
          translated.toUpperCase().startsWith('MYMEMORY WARNING')) {
        return chunk;
      }
      return translated;
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
      return chunk;
    } catch (_) {
      return chunk;
    }
  }
}

/// Shared application-wide [TranslationService] with proper disposal.
final translationServiceProvider = Provider<TranslationService>((ref) {
  final service = TranslationService();
  ref.onDispose(service.close);
  return service;
});
