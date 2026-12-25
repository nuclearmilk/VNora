import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/http_adapter_factory.dart';
import '../providers/cache_utils.dart';
import '../providers/prefs_provider.dart';
import '../providers/theme_provider.dart';

/// Simple fixed-capacity LRU map helper.
class _LruMap<K, V> {
  _LruMap(this.maxEntries);

  final int maxEntries;
  final LinkedHashMap<K, V> _map = LinkedHashMap<K, V>();

  bool containsKey(K key) => _map.containsKey(key);

  Iterable<MapEntry<K, V>> get entries => _map.entries;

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

  void clear() => _map.clear();
}

/// Result of a machine-translation call including which engine succeeded.
class MachineTranslationResult {
  const MachineTranslationResult({
    required this.text,
    required this.engine,
  });

  final String text;
  final TranslationEngine engine;

  String get sourceLabel => switch (engine) {
        TranslationEngine.google => 'Google 翻译',
        TranslationEngine.microsoft => 'Microsoft 翻译',
        TranslationEngine.mymemory => 'MyMemory 翻译',
        TranslationEngine.auto => '机器翻译',
      };
}

/// The result of a VN description translation attempt.
class DescriptionTranslation {
  const DescriptionTranslation({
    required this.text,
    required this.humanTranslated,
    this.engine,
  });

  /// The translated (Chinese) description text.
  final String text;

  /// True when the text came from the community human-translation mirror
  /// (vndbtran); false when it was machine-translated.
  final bool humanTranslated;

  /// The machine-translation engine that produced [text], when
  /// [humanTranslated] is false.
  final TranslationEngine? engine;

  String get sourceLabel {
    if (humanTranslated) return '社区翻译';
    return switch (engine) {
      TranslationEngine.google => 'Google 翻译',
      TranslationEngine.microsoft => 'Microsoft 翻译',
      TranslationEngine.mymemory => 'MyMemory 翻译',
      _ => '机器翻译',
    };
  }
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

class _TextChunk {
  const _TextChunk(this.text, this.separatorAfter);
  final String text;
  final String separatorAfter;
}

/// Multi-engine translation service supporting:
///  1. Community human-translation mirror ([VndbtranService]) for VN descriptions,
///  2. Google Translate web/Chrome POST endpoint (default primary),
///  3. Microsoft Edge free translator endpoint (automatic fallback),
///  4. MyMemory API (final fallback),
/// with paragraph-preserving chunking and bounded persistent LRU caching.
class TranslationService {
  TranslationService({
    Dio? dio,
    Dio? googleDio,
    Dio? edgeDio,
    VndbtranService? vndbtran,
    SharedPreferences? prefs,
    TranslationEngine Function()? engineResolver,
  })  : _myMemoryDio = dio ??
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
        _googleDio = googleDio ??
            (Dio(
              BaseOptions(
                baseUrl: 'https://translate.googleapis.com',
                connectTimeout: const Duration(seconds: 12),
                sendTimeout: const Duration(seconds: 12),
                receiveTimeout: const Duration(seconds: 25),
                headers: const {
                  'Accept': 'application/json, text/plain, */*',
                  'User-Agent': _browserUserAgent,
                },
              ),
            )
              ..httpClientAdapter = createAppHttpClientAdapter()
              ..transformer = BackgroundTransformer()),
        _edgeDio = edgeDio ??
            (Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 12),
                sendTimeout: const Duration(seconds: 12),
                receiveTimeout: const Duration(seconds: 25),
                headers: const {
                  'Accept': 'application/json, text/plain, */*',
                  'User-Agent': _browserUserAgent,
                },
              ),
            )
              ..httpClientAdapter = createAppHttpClientAdapter()
              ..transformer = BackgroundTransformer()),
        _vndbtran = vndbtran ?? VndbtranService(),
        _prefs = prefs,
        _engineResolver = engineResolver,
        // Preserve backward compatibility for unit tests that inject only a
        // mock MyMemory `dio` without configuring Google/Edge or a resolver.
        _legacyMyMemoryOnly =
            dio != null &&
                googleDio == null &&
                edgeDio == null &&
                engineResolver == null {
    _loadDiskCache();
  }

  static const _browserUserAgent =
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';
  static const _edgeAuthUrl = 'https://edge.microsoft.com/translate/auth';
  static const _edgeTranslateUrl =
      'https://api-edge.cognitive.microsofttranslator.com/translate';
  static const _diskCacheKey = 'machine_translation_cache_v1';

  /// Large chunk limit for Google & Microsoft Edge POST requests.
  static const int _largeChunkChars = 3500;

  /// MyMemory GET limit in UTF-8 bytes.
  static const int _myMemoryMaxChunkBytes = 380;
  static const int _myMemoryMaxConcurrency = 3;

  static final _paragraphSplitRe = RegExp(r'\r?\n\s*\r?\n');
  static final _sentenceSplitRe = RegExp(r'(?<=[.!?。！？])\s+');

  final Dio _myMemoryDio;
  final Dio _googleDio;
  final Dio _edgeDio;
  final VndbtranService _vndbtran;
  final SharedPreferences? _prefs;
  final TranslationEngine Function()? _engineResolver;
  final bool _legacyMyMemoryOnly;

  /// Bounded LRU cache of machine translations (persisted via [SwrFileStore]).
  final _LruMap<String, MachineTranslationResult> _machineCache = _LruMap(200);
  Timer? _persistTimer;

  // Cooldown timestamps when an engine responds with 429/403 in `auto` mode.
  DateTime? _googleCooldownUntil;
  DateTime? _edgeCooldownUntil;

  // Cached Microsoft Edge JWT token.
  String? _edgeToken;
  DateTime? _edgeTokenExpiry;
  Future<String?>? _edgeTokenInFlight;

  void close() {
    _persistTimer?.cancel();
    _persistTimer = null;
    _myMemoryDio.close(force: true);
    _googleDio.close(force: true);
    _edgeDio.close(force: true);
    _vndbtran.close();
  }

  void clearCache() {
    _machineCache.clear();
    _persistTimer?.cancel();
    _persistTimer = null;
    final prefs = _prefs;
    if (prefs != null) {
      unawaited(SwrFileStore.writeAsync(_diskCacheKey, '{}', prefs));
    }
  }

  /// Deterministic 64-bit FNV-1a hex hash stable across app restarts.
  static String _stableHash(String input) {
    // Use two 32-bit FNV-1a lanes to stay portable across VM and JS runtimes.
    var h1 = 0x811c9dc5;
    var h2 = 0x9e3779b9;
    for (var i = 0; i < input.length; i++) {
      final code = input.codeUnitAt(i);
      h1 ^= code & 0xff;
      h1 = (h1 * 0x01000193) & 0xffffffff;
      h2 ^= (code >> 8) ^ (code & 0xff);
      h2 = (h2 * 0x01000193) & 0xffffffff;
    }
    return '${h1.toRadixString(16).padLeft(8, '0')}'
        '${h2.toRadixString(16).padLeft(8, '0')}';
  }

  void _loadDiskCache() {
    final prefs = _prefs;
    if (prefs == null) return;
    final raw = SwrFileStore.readSync(_diskCacheKey, prefs);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      for (final entry in decoded.entries) {
        final v = entry.value;
        if (v is Map<String, dynamic>) {
          final text = v['t']?.toString();
          final engineKey = v['e']?.toString();
          if (text != null && text.isNotEmpty) {
            _machineCache.put(
              entry.key,
              MachineTranslationResult(
                text: text,
                engine: TranslationEngine.fromKey(engineKey),
              ),
            );
          }
        }
      }
    } catch (_) {
      // Corrupt cache — start clean without crashing.
    }
  }

  void _scheduleDiskCacheFlush() {
    final prefs = _prefs;
    if (prefs == null) return;
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 350), () {
      _persistTimer = null;
      final payload = <String, Map<String, String>>{
        for (final entry in _machineCache.entries)
          entry.key: {
            't': entry.value.text,
            'e': entry.value.engine.key,
          },
      };
      unawaited(
        SwrFileStore.writeAsync(_diskCacheKey, jsonEncode(payload), prefs),
      );
    });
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

  static int _measure(String s, {required bool byUtf8Bytes}) =>
      byUtf8Bytes ? _utf8Len(s) : s.length;

  /// Detects when text passed with default `'en'` source language is actually
  /// predominantly Japanese (kana-heavy) so it still translates cleanly.
  static String _resolveSourceLang(String text, String requested) {
    if (requested != 'en' && requested != 'auto') return requested;
    var kana = 0;
    var latin = 0;
    for (final rune in text.runes) {
      if ((rune >= 0x3040 && rune <= 0x309F) ||
          (rune >= 0x30A0 && rune <= 0x30FF)) {
        kana++;
      } else if ((rune >= 0x41 && rune <= 0x5A) ||
          (rune >= 0x61 && rune <= 0x7A)) {
        latin++;
      }
    }
    if (kana >= 6 && kana > latin) return 'ja';
    return requested == 'auto' ? 'en' : requested;
  }

  static String _googleLang(String code) {
    switch (code.toLowerCase()) {
      case 'zh':
      case 'zh-cn':
      case 'zh_cn':
      case 'zh-hans':
        return 'zh-CN';
      case 'zh-tw':
      case 'zh_tw':
      case 'zh-hant':
        return 'zh-TW';
      default:
        return code;
    }
  }

  static String _microsoftLang(String code) {
    switch (code.toLowerCase()) {
      case 'zh':
      case 'zh-cn':
      case 'zh_cn':
      case 'zh-hans':
        return 'zh-Hans';
      case 'zh-tw':
      case 'zh_tw':
      case 'zh-hant':
        return 'zh-Hant';
      default:
        return code;
    }
  }

  TranslationEngine _effectiveRequestedEngine(TranslationEngine? override) {
    if (override != null) return override;
    if (_legacyMyMemoryOnly) return TranslationEngine.mymemory;
    return _engineResolver?.call() ?? TranslationEngine.auto;
  }

  List<TranslationEngine> _resolveChain(TranslationEngine requested) {
    if (requested != TranslationEngine.auto) {
      return [requested];
    }
    final now = DateTime.now();
    final primary = <TranslationEngine>[];
    final cooledDown = <TranslationEngine>[];

    if (_googleCooldownUntil == null || now.isAfter(_googleCooldownUntil!)) {
      primary.add(TranslationEngine.google);
    } else {
      cooledDown.add(TranslationEngine.google);
    }

    if (_edgeCooldownUntil == null || now.isAfter(_edgeCooldownUntil!)) {
      primary.add(TranslationEngine.microsoft);
    } else {
      cooledDown.add(TranslationEngine.microsoft);
    }

    primary.add(TranslationEngine.mymemory);
    return [...primary, ...cooledDown];
  }

  /// Translates a VN description to Chinese (community human mirror first,
  /// then configured machine-translation chain).
  Future<DescriptionTranslation> translateVnDescription(
    String vnId,
    String description, {
    bool useHumanTranslation = true,
    TranslationEngine? engine,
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
    final machine = await translateWithMeta(
      description,
      sourceLang: 'en',
      targetLang: 'zh',
      engine: engine,
      cancelToken: cancelToken,
    );
    return DescriptionTranslation(
      text: machine.text,
      humanTranslated: false,
      engine: machine.engine,
    );
  }

  /// Translates [text] and returns both the translated string and the engine
  /// that produced it.
  Future<MachineTranslationResult> translateWithMeta(
    String text, {
    String sourceLang = 'en',
    String targetLang = 'zh',
    TranslationEngine? engine,
    CancelToken? cancelToken,
  }) async {
    final trimmed = text.trim();
    final requestedEngine = _effectiveRequestedEngine(engine);
    if (trimmed.isEmpty) {
      return MachineTranslationResult(text: '', engine: requestedEngine);
    }

    final effectiveSource = _resolveSourceLang(trimmed, sourceLang);
    final cacheKey =
        '${requestedEngine.key}|$effectiveSource|$targetLang|${trimmed.length}|${_stableHash(trimmed)}';
    final cached = _machineCache.get(cacheKey);
    if (cached != null) return cached;

    final chain = _resolveChain(requestedEngine);
    final isAuto = requestedEngine == TranslationEngine.auto;

    for (final candidate in chain) {
      if (cancelToken?.isCancelled == true) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: '/translate'),
          reason: 'cancelled',
        );
      }

      final translated = switch (candidate) {
        TranslationEngine.google => await _translateWithGoogle(
            trimmed,
            effectiveSource,
            targetLang,
            recordCooldown: isAuto,
            cancelToken: cancelToken,
          ),
        TranslationEngine.microsoft => await _translateWithMicrosoft(
            trimmed,
            effectiveSource,
            targetLang,
            recordCooldown: isAuto,
            cancelToken: cancelToken,
          ),
        TranslationEngine.mymemory => await _translateWithMyMemory(
            trimmed,
            effectiveSource,
            targetLang,
            cancelToken: cancelToken,
          ),
        TranslationEngine.auto => null,
      };

      if (translated != null &&
          translated.trim().isNotEmpty &&
          translated.trim() != trimmed) {
        final result = MachineTranslationResult(
          text: translated,
          engine: candidate,
        );
        _machineCache.put(cacheKey, result);
        _scheduleDiskCacheFlush();
        return result;
      }
    }

    return MachineTranslationResult(
      text: trimmed,
      engine: chain.first,
    );
  }

  /// Convenience wrapper returning only the translated text.
  Future<String> translate(
    String text, {
    String sourceLang = 'en',
    String targetLang = 'zh',
    TranslationEngine? engine,
    CancelToken? cancelToken,
  }) async {
    final result = await translateWithMeta(
      text,
      sourceLang: sourceLang,
      targetLang: targetLang,
      engine: engine,
      cancelToken: cancelToken,
    );
    return result.text;
  }

  /// Splits [text] into bounded chunks while preserving `\n\n` paragraph breaks
  /// and sentence separators.
  static List<_TextChunk> _splitText(
    String text, {
    required int maxLimit,
    required bool byUtf8Bytes,
  }) {
    if (_measure(text, byUtf8Bytes: byUtf8Bytes) <= maxLimit) {
      return [_TextChunk(text, '')];
    }

    final rawChunks = <({String text, String sep})>[];
    final paragraphs = text.split(_paragraphSplitRe);
    final buffer = StringBuffer();
    var bufferSize = 0;

    void flushBuffer(String sepAfter) {
      if (buffer.isNotEmpty) {
        rawChunks.add((text: buffer.toString().trim(), sep: sepAfter));
        buffer.clear();
        bufferSize = 0;
      }
    }

    void hardSplit(String piece, String sepAfterLast) {
      final sb = StringBuffer();
      var size = 0;
      for (final rune in piece.runes) {
        final chSize = byUtf8Bytes ? _utf8ByteLenOfRune(rune) : 1;
        if (size > 0 && size + chSize > maxLimit) {
          rawChunks.add((text: sb.toString(), sep: ''));
          sb.clear();
          size = 0;
        }
        sb.writeCharCode(rune);
        size += chSize;
      }
      if (sb.isNotEmpty) {
        rawChunks.add((text: sb.toString(), sep: sepAfterLast));
      }
    }

    for (var pIdx = 0; pIdx < paragraphs.length; pIdx++) {
      final para = paragraphs[pIdx].trim();
      if (para.isEmpty) continue;
      final isLastPara = pIdx == paragraphs.length - 1;
      final paraSize = _measure(para, byUtf8Bytes: byUtf8Bytes);

      if (paraSize <= maxLimit) {
        if (bufferSize > 0 && bufferSize + paraSize + 2 > maxLimit) {
          flushBuffer('\n\n');
        }
        if (buffer.isNotEmpty) {
          buffer.write('\n\n');
          bufferSize += 2;
        }
        buffer.write(para);
        bufferSize += paraSize;
        continue;
      }

      flushBuffer('\n\n');
      final sentences = para.split(_sentenceSplitRe);
      for (var sIdx = 0; sIdx < sentences.length; sIdx++) {
        final sentence = sentences[sIdx];
        final sSize = _measure(sentence, byUtf8Bytes: byUtf8Bytes);
        final isLastSentence = sIdx == sentences.length - 1;

        if (sSize <= maxLimit) {
          if (bufferSize > 0 && bufferSize + sSize + 1 > maxLimit) {
            flushBuffer(' ');
          }
          if (buffer.isNotEmpty) {
            buffer.write(' ');
            bufferSize += 1;
          }
          buffer.write(sentence);
          bufferSize += sSize;
          if (isLastSentence) {
            flushBuffer(isLastPara ? '' : '\n\n');
          }
          continue;
        }

        flushBuffer(' ');
        hardSplit(sentence, isLastSentence ? (isLastPara ? '' : '\n\n') : ' ');
      }
    }
    flushBuffer('');

    if (rawChunks.isEmpty) return [_TextChunk(text, '')];
    return [
      for (var i = 0; i < rawChunks.length; i++)
        _TextChunk(
          rawChunks[i].text,
          i == rawChunks.length - 1 ? '' : rawChunks[i].sep,
        ),
    ];
  }

  static String _joinChunks(List<_TextChunk> chunks, List<String> results) {
    final sb = StringBuffer();
    for (var i = 0; i < chunks.length; i++) {
      sb.write(results[i]);
      if (i < chunks.length - 1) {
        sb.write(chunks[i].separatorAfter);
      }
    }
    return sb.toString();
  }

  // ---- Google Translate (unofficial Chrome/web gtx POST endpoint) ----

  Future<String?> _translateWithGoogle(
    String text,
    String sourceLang,
    String targetLang, {
    required bool recordCooldown,
    CancelToken? cancelToken,
  }) async {
    final chunks = _splitText(
      text,
      maxLimit: _largeChunkChars,
      byUtf8Bytes: false,
    );
    final results = <String>[];
    for (final chunk in chunks) {
      if (cancelToken?.isCancelled == true) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: '/translate_a/single'),
          reason: 'cancelled',
        );
      }
      final translated = await _translateGoogleChunk(
        chunk.text,
        sourceLang,
        targetLang,
        recordCooldown: recordCooldown,
        cancelToken: cancelToken,
      );
      if (translated == null) return null;
      results.add(translated);
    }
    return _joinChunks(chunks, results);
  }

  Future<String?> _translateGoogleChunk(
    String chunk,
    String sourceLang,
    String targetLang, {
    required bool recordCooldown,
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await _googleDio.post<dynamic>(
        '/translate_a/single',
        queryParameters: {
          'client': 'gtx',
          'sl': _googleLang(sourceLang),
          'tl': _googleLang(targetLang),
          'dt': 't',
        },
        data: 'q=${Uri.encodeQueryComponent(chunk)}',
        options: Options(contentType: Headers.formUrlEncodedContentType),
        cancelToken: cancelToken,
      );
      var data = response.data;
      if (data is String) {
        data = jsonDecode(data);
      }
      if (data is! List || data.isEmpty || data[0] is! List) return null;
      final segments = data[0] as List;
      final sb = StringBuffer();
      for (final seg in segments) {
        if (seg is List && seg.isNotEmpty && seg[0] is String) {
          sb.write(seg[0] as String);
        }
      }
      final out = sb.toString();
      return out.trim().isEmpty ? null : out;
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
      final code = e.response?.statusCode;
      if (recordCooldown && (code == 429 || code == 403)) {
        _googleCooldownUntil =
            DateTime.now().add(const Duration(minutes: 2));
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  // ---- Microsoft Edge free translator endpoint ----

  static DateTime _parseJwtExpiry(String token) {
    final fallback = DateTime.now().add(const Duration(minutes: 8));
    try {
      final parts = token.split('.');
      if (parts.length < 2) return fallback;
      final normalized = base64Url.normalize(parts[1]);
      final payload = jsonDecode(utf8.decode(base64Url.decode(normalized)));
      if (payload is Map<String, dynamic> && payload['exp'] is num) {
        final exp = DateTime.fromMillisecondsSinceEpoch(
          (payload['exp'] as num).toInt() * 1000,
        );
        return exp.subtract(const Duration(seconds: 60));
      }
    } catch (_) {}
    return fallback;
  }

  Future<String?> _getEdgeToken({
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async {
    final now = DateTime.now();
    if (!forceRefresh &&
        _edgeToken != null &&
        _edgeTokenExpiry != null &&
        now.isBefore(_edgeTokenExpiry!)) {
      return _edgeToken;
    }
    if (forceRefresh) {
      _edgeToken = null;
      _edgeTokenExpiry = null;
    }

    final future = _edgeTokenInFlight ??= _fetchEdgeToken().whenComplete(() {
      _edgeTokenInFlight = null;
    });

    if (cancelToken != null) {
      return Future.any<String?>([
        future,
        cancelToken.whenCancel.then(
          (_) => throw DioException.requestCancelled(
            requestOptions: RequestOptions(path: _edgeAuthUrl),
            reason: 'cancelled',
          ),
        ),
      ]);
    }
    return future;
  }

  Future<String?> _fetchEdgeToken() async {
    try {
      final response = await _edgeDio.get<String>(
        _edgeAuthUrl,
        options: Options(responseType: ResponseType.plain),
      );
      final token = response.data?.trim();
      if (token == null || token.isEmpty) return null;
      _edgeToken = token;
      _edgeTokenExpiry = _parseJwtExpiry(token);
      return token;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _translateWithMicrosoft(
    String text,
    String sourceLang,
    String targetLang, {
    required bool recordCooldown,
    CancelToken? cancelToken,
  }) async {
    final chunks = _splitText(
      text,
      maxLimit: _largeChunkChars,
      byUtf8Bytes: false,
    );
    final results = <String>[];
    for (final chunk in chunks) {
      if (cancelToken?.isCancelled == true) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: _edgeTranslateUrl),
          reason: 'cancelled',
        );
      }
      final translated = await _translateMicrosoftChunk(
        chunk.text,
        sourceLang,
        targetLang,
        recordCooldown: recordCooldown,
        cancelToken: cancelToken,
      );
      if (translated == null) return null;
      results.add(translated);
    }
    return _joinChunks(chunks, results);
  }

  Future<String?> _translateMicrosoftChunk(
    String chunk,
    String sourceLang,
    String targetLang, {
    required bool recordCooldown,
    bool retriedAuth = false,
    CancelToken? cancelToken,
  }) async {
    final token = await _getEdgeToken(
      forceRefresh: retriedAuth,
      cancelToken: cancelToken,
    );
    if (token == null) return null;

    try {
      final response = await _edgeDio.post<dynamic>(
        _edgeTranslateUrl,
        queryParameters: {
          'api-version': '3.0',
          if (sourceLang != 'auto') 'from': _microsoftLang(sourceLang),
          'to': _microsoftLang(targetLang),
          'profanityAction': 'NoAction',
        },
        data: [
          {'Text': chunk},
        ],
        options: Options(
          contentType: Headers.jsonContentType,
          headers: {'Authorization': 'Bearer $token'},
        ),
        cancelToken: cancelToken,
      );
      var data = response.data;
      if (data is String) {
        data = jsonDecode(data);
      }
      if (data is! List || data.isEmpty || data[0] is! Map) return null;
      final first = data[0] as Map;
      final translations = first['translations'];
      if (translations is! List ||
          translations.isEmpty ||
          translations[0] is! Map) {
        return null;
      }
      final out = (translations[0] as Map)['text']?.toString();
      return (out == null || out.trim().isEmpty) ? null : out;
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
      final code = e.response?.statusCode;
      if (code == 401 && !retriedAuth) {
        return _translateMicrosoftChunk(
          chunk,
          sourceLang,
          targetLang,
          recordCooldown: recordCooldown,
          retriedAuth: true,
          cancelToken: cancelToken,
        );
      }
      if (recordCooldown && (code == 429 || code == 403)) {
        _edgeCooldownUntil = DateTime.now().add(const Duration(minutes: 2));
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  // ---- MyMemory API (final fallback) ----

  Future<String?> _translateWithMyMemory(
    String text,
    String sourceLang,
    String targetLang, {
    CancelToken? cancelToken,
  }) async {
    final chunks = _splitText(
      text,
      maxLimit: _myMemoryMaxChunkBytes,
      byUtf8Bytes: true,
    );
    final results = List<String?>.filled(chunks.length, null);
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
        results[idx] = await _translateMyMemoryChunk(
          chunks[idx].text,
          sourceLang,
          targetLang,
          cancelToken: cancelToken,
        );
      }
    }

    final workerCount = chunks.length < _myMemoryMaxConcurrency
        ? chunks.length
        : _myMemoryMaxConcurrency;
    await Future.wait(List.generate(workerCount, (_) => worker()));

    var anyTranslated = false;
    final resolved = <String>[];
    for (var i = 0; i < chunks.length; i++) {
      final hit = results[i];
      if (hit != null) {
        anyTranslated = true;
        resolved.add(hit);
      } else {
        resolved.add(chunks[i].text);
      }
    }
    if (!anyTranslated) return null;
    return _joinChunks(chunks, resolved);
  }

  Future<String?> _translateMyMemoryChunk(
    String chunk,
    String sourceLang,
    String targetLang, {
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await _myMemoryDio.get<Map<String, dynamic>>(
        '/get',
        queryParameters: {
          'q': chunk,
          'langpair': '$sourceLang|$targetLang',
        },
        cancelToken: cancelToken,
      );
      final data = response.data;
      if (data == null) return null;
      final status = data['responseStatus'];
      if (status is num && status.toInt() != 200) return null;
      if (data['quotaFinished'] == true) return null;
      final responseData = data['responseData'] as Map<String, dynamic>?;
      if (responseData == null) return null;
      final translated = responseData['translatedText']?.toString();
      if (translated == null ||
          translated.isEmpty ||
          translated.toUpperCase().startsWith('MYMEMORY WARNING')) {
        return null;
      }
      return translated;
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
      return null;
    } catch (_) {
      return null;
    }
  }
}

/// Shared application-wide [TranslationService] with persistent caching and
/// dynamic engine preference reading.
final translationServiceProvider = Provider<TranslationService>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  final service = TranslationService(
    prefs: prefs,
    engineResolver: () => ref.read(themeNotifierProvider).translationEngine,
  );
  ref.onDispose(service.close);
  return service;
});
