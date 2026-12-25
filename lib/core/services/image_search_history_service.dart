import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/image_ref.dart';
import '../models/vn.dart';
import '../providers/prefs_provider.dart';
import 'image_search_service.dart';

/// Persisted snapshot of a matched VNDB entry inside an image search history
/// record so results can be reviewed offline without re-querying VNDB.
class ImageSearchHistoryVn {
  const ImageSearchHistoryVn({
    required this.id,
    required this.title,
    this.alttitle,
    this.titles = const [],
    this.released,
    this.rating,
    this.imageUrl,
    this.sexual,
    this.violence,
  });

  final String id;
  final String title;
  final String? alttitle;
  final List<VnTitle> titles;
  final String? released;
  final num? rating;
  final String? imageUrl;
  final num? sexual;
  final num? violence;

  factory ImageSearchHistoryVn.fromVn(Vn vn) {
    return ImageSearchHistoryVn(
      id: vn.id,
      title: vn.title,
      alttitle: vn.alttitle,
      titles: vn.titles,
      released: vn.released,
      rating: vn.rating,
      imageUrl: vn.image?.displayUrl,
      sexual: vn.image?.sexual,
      violence: vn.image?.violence,
    );
  }

  Vn toVn() {
    return Vn(
      id: id,
      title: title,
      alttitle: alttitle,
      titles: titles,
      released: released,
      rating: rating,
      image: imageUrl != null && imageUrl!.isNotEmpty
          ? ImageRef(
              url: imageUrl,
              thumbnail: imageUrl,
              sexual: sexual,
              violence: violence,
            )
          : null,
    );
  }

  factory ImageSearchHistoryVn.fromJson(Map<String, dynamic> json) {
    final rawTitles = json['titles'];
    final titles = <VnTitle>[
      if (rawTitles is List)
        for (final t in rawTitles)
          if (t is Map) VnTitle.fromJson(Map<String, dynamic>.from(t)),
    ];
    return ImageSearchHistoryVn(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? '',
      alttitle: json['alttitle'] as String?,
      titles: titles,
      released: json['released'] as String?,
      rating: json['rating'] as num?,
      imageUrl: json['imageUrl'] as String?,
      sexual: json['sexual'] as num?,
      violence: json['violence'] as num?,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        if (alttitle != null) 'alttitle': alttitle,
        if (titles.isNotEmpty)
          'titles': [
            for (final t in titles)
              {
                'lang': t.lang,
                'title': t.title,
                if (t.latin != null) 'latin': t.latin,
                'main': t.main,
              },
          ],
        if (released != null) 'released': released,
        if (rating != null) 'rating': rating,
        if (imageUrl != null && imageUrl!.isNotEmpty) 'imageUrl': imageUrl,
        if (sexual != null) 'sexual': sexual,
        if (violence != null) 'violence': violence,
      };
}

/// Persisted snapshot of one recognized work and its matched VNDB entries.
class ImageSearchHistoryWork {
  const ImageSearchHistoryWork({
    required this.name,
    required this.characters,
    required this.hitCount,
    required this.confident,
    required this.vns,
  });

  final String name;
  final List<String> characters;
  final int hitCount;
  final bool confident;
  final List<ImageSearchHistoryVn> vns;

  RecognizedWork toRecognizedWork() => RecognizedWork(
        name: name,
        characters: characters,
        hitCount: hitCount,
        confident: confident,
      );

  factory ImageSearchHistoryWork.fromJson(Map<String, dynamic> json) {
    final rawChars = json['characters'];
    final rawVns = json['vns'];
    return ImageSearchHistoryWork(
      name: json['name'] as String? ?? '',
      characters: [
        if (rawChars is List)
          for (final c in rawChars) c.toString(),
      ],
      hitCount: (json['hitCount'] as num?)?.toInt() ?? 1,
      confident: json['confident'] == true,
      vns: [
        if (rawVns is List)
          for (final v in rawVns)
            if (v is Map)
              ImageSearchHistoryVn.fromJson(Map<String, dynamic>.from(v)),
      ],
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'characters': characters,
        'hitCount': hitCount,
        'confident': confident,
        'vns': [for (final v in vns) v.toJson()],
      };
}

/// One completed image search record containing the saved local image path and
/// full recognition results.
class ImageSearchHistoryEntry {
  const ImageSearchHistoryEntry({
    required this.id,
    required this.createdAtMs,
    required this.imagePath,
    required this.filename,
    required this.aiGenerated,
    required this.traceId,
    required this.works,
  });

  final String id;
  final int createdAtMs;
  final String imagePath;
  final String filename;
  final bool aiGenerated;
  final String traceId;
  final List<ImageSearchHistoryWork> works;

  DateTime get createdAt => DateTime.fromMillisecondsSinceEpoch(createdAtMs);

  factory ImageSearchHistoryEntry.fromJson(Map<String, dynamic> json) {
    final rawWorks = json['works'];
    return ImageSearchHistoryEntry(
      id: json['id'] as String? ?? '',
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
      imagePath: json['imagePath'] as String? ?? '',
      filename: json['filename'] as String? ?? 'image.jpg',
      aiGenerated: json['aiGenerated'] == true,
      traceId: json['traceId'] as String? ?? '',
      works: [
        if (rawWorks is List)
          for (final w in rawWorks)
            if (w is Map)
              ImageSearchHistoryWork.fromJson(Map<String, dynamic>.from(w)),
      ],
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'createdAtMs': createdAtMs,
        'imagePath': imagePath,
        'filename': filename,
        'aiGenerated': aiGenerated,
        'traceId': traceId,
        'works': [for (final w in works) w.toJson()],
      };
}

/// Manages local persistence of image search history entries and their image
/// copies under `<appDocumentsDir>/image_search_history/`.
class ImageSearchHistoryNotifier
    extends StateNotifier<List<ImageSearchHistoryEntry>> {
  ImageSearchHistoryNotifier(
    this._prefs, {
    Future<Directory> Function()? directoryResolver,
  })  : _directoryResolver = directoryResolver ?? getApplicationDocumentsDirectory,
        super(_load(_prefs));

  static const String _prefsKey = 'image_search_history_v1';
  static const int maxEntries = 30;

  final SharedPreferences _prefs;
  final Future<Directory> Function() _directoryResolver;

  static List<ImageSearchHistoryEntry> _load(SharedPreferences prefs) {
    final raw = prefs.getString(_prefsKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded)
          if (item is Map)
            ImageSearchHistoryEntry.fromJson(Map<String, dynamic>.from(item)),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _persist(List<ImageSearchHistoryEntry> entries) async {
    try {
      await _prefs.setString(
        _prefsKey,
        jsonEncode([for (final e in entries) e.toJson()]),
      );
    } catch (_) {
      // Best-effort persistence.
    }
  }

  /// Saves a completed image search (image copy + recognized works + matched
  /// VNDB entries) to history.
  Future<ImageSearchHistoryEntry> record({
    required Uint8List imageBytes,
    required String filename,
    required ImageSearchResult result,
    required List<({RecognizedWork work, List<Vn> vns})> matchedWorks,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = 'img_${now}_${imageBytes.length}';
    final ext = _safeExtension(filename);
    var savedPath = '';

    try {
      final baseDir = await _directoryResolver();
      final historyDir = Directory('${baseDir.path}/image_search_history');
      if (!await historyDir.exists()) {
        await historyDir.create(recursive: true);
      }
      final file = File('${historyDir.path}/$id.$ext');
      await file.writeAsBytes(imageBytes, flush: true);
      savedPath = file.path;
    } catch (_) {
      // Fall back to metadata-only history if disk storage fails.
    }

    final entry = ImageSearchHistoryEntry(
      id: id,
      createdAtMs: now,
      imagePath: savedPath,
      filename: filename,
      aiGenerated: result.aiGenerated,
      traceId: result.traceId,
      works: [
        for (final m in matchedWorks)
          ImageSearchHistoryWork(
            name: m.work.name,
            characters: m.work.characters,
            hitCount: m.work.hitCount,
            confident: m.work.confident,
            vns: [for (final vn in m.vns) ImageSearchHistoryVn.fromVn(vn)],
          ),
      ],
    );

    final next = <ImageSearchHistoryEntry>[entry, ...state];
    final evicted = next.length > maxEntries
        ? next.sublist(maxEntries)
        : const <ImageSearchHistoryEntry>[];
    final trimmed = next.length > maxEntries ? next.sublist(0, maxEntries) : next;

    state = List.unmodifiable(trimmed);
    await _persist(state);
    for (final old in evicted) {
      await _deleteFileQuietly(old.imagePath);
    }
    return entry;
  }

  /// Removes a single history entry and deletes its saved local image file.
  Future<void> remove(String id) async {
    ImageSearchHistoryEntry? removed;
    final remaining = <ImageSearchHistoryEntry>[];
    for (final e in state) {
      if (e.id == id && removed == null) {
        removed = e;
      } else {
        remaining.add(e);
      }
    }
    if (removed == null) return;
    state = List.unmodifiable(remaining);
    await _persist(state);
    await _deleteFileQuietly(removed.imagePath);
  }

  /// Clears all history entries and deletes all saved local image files.
  Future<void> clear() async {
    final oldEntries = state;
    state = const [];
    await _persist(const []);
    for (final e in oldEntries) {
      await _deleteFileQuietly(e.imagePath);
    }
  }

  /// Reads the persisted image bytes for [entry], or returns `null` if the
  /// local file is no longer available.
  static Future<Uint8List?> readImageBytes(
    ImageSearchHistoryEntry entry,
  ) async {
    if (entry.imagePath.isEmpty) return null;
    try {
      final file = File(entry.imagePath);
      if (!await file.exists()) return null;
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  static Future<void> _deleteFileQuietly(String path) async {
    if (path.isEmpty) return;
    try {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Ignore cleanup errors.
    }
  }

  static String _safeExtension(String filename) {
    final lower = filename.toLowerCase();
    if (lower.endsWith('.png')) return 'png';
    if (lower.endsWith('.webp')) return 'webp';
    if (lower.endsWith('.gif')) return 'gif';
    return 'jpg';
  }
}

/// Riverpod provider exposing persisted image search history.
final imageSearchHistoryProvider = StateNotifierProvider<
    ImageSearchHistoryNotifier, List<ImageSearchHistoryEntry>>((ref) {
  return ImageSearchHistoryNotifier(ref.watch(sharedPreferencesProvider));
});
