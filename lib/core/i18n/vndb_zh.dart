/// 标签与特征的简体中文显示辅助。
///
/// 词典数据见 [tag_zh.dart] 与 [trait_zh.dart],保留社区人工译名优先,
/// 并使用 `illusionlie/vndb-tags-cn` (MIT License) 补全其余词条。
/// 未收录的条目回退显示英文原名。
library;

import 'dart:collection';

import 'tag_zh.dart';
import 'trait_zh.dart';

/// Pre-lowercased flat search index built lazily on first Chinese lookup,
/// avoiding per-query `dict.entries` MapEntry allocation & `.toLowerCase()`.
class _ZhSearchIndex {
  _ZhSearchIndex(Map<String, String> dict) {
    final len = dict.length;
    ids = List<String>.filled(len, '');
    lowerValues = List<String>.filled(len, '');
    final exact = <String, List<String>>{};
    var i = 0;
    dict.forEach((key, value) {
      final lower = value.toLowerCase();
      ids[i] = key;
      lowerValues[i] = lower;
      (exact[lower] ??= <String>[]).add(key);
      i++;
    });
    exactIndex = exact;
  }

  late final List<String> ids;
  late final List<String> lowerValues;
  late final Map<String, List<String>> exactIndex;

  // Small LRU cache so paginating pages 2, 3, ... in TagEndpoint/TraitEndpoint
  // doesn't re-scan all 3,000+ entries.
  final LinkedHashMap<String, List<String>> _cache = LinkedHashMap();

  List<String> search(String q, {required int limit}) {
    // O(1) fast path for resolveTagFilter / resolveTraitFilter (`limit == 1`).
    final exactHits = exactIndex[q];
    if (limit == 1 && exactHits != null && exactHits.isNotEmpty) {
      return exactHits.length == 1 ? exactHits : [exactHits.first];
    }

    final cacheKey = '$limit|$q';
    if (_cache.containsKey(cacheKey)) {
      final hit = _cache.remove(cacheKey)!;
      _cache[cacheKey] = hit;
      return hit;
    }

    final exact = <String>[];
    final startsWith = <String>[];
    final contains = <String>[];

    for (var i = 0; i < ids.length; i++) {
      final zh = lowerValues[i];
      if (zh == q) {
        exact.add(ids[i]);
      } else if (zh.startsWith(q)) {
        startsWith.add(ids[i]);
      } else if (zh.contains(q)) {
        contains.add(ids[i]);
      }
    }

    final combined = <String>[...exact, ...startsWith, ...contains];
    final result = combined.length > limit
        ? combined.sublist(0, limit)
        : combined;
    if (_cache.length >= 16) {
      _cache.remove(_cache.keys.first);
    }
    _cache[cacheKey] = result;
    return result;
  }
}

class VndbZh {
  VndbZh._();

  static final _tagIdRe = RegExp(r'^g\d+$', caseSensitive: false);
  static final _traitIdRe = RegExp(r'^i\d+$', caseSensitive: false);
  static final _asciiRe = RegExp(r'[A-Za-z0-9]');

  static _ZhSearchIndex? _tagIndex;
  static _ZhSearchIndex? _traitIndex;

  static _ZhSearchIndex get _tags => _tagIndex ??= _ZhSearchIndex(kTagZh);
  static _ZhSearchIndex get _traits => _traitIndex ??= _ZhSearchIndex(kTraitZh);

  static String? tag(String? id) {
    if (id == null) return null;
    return kTagZh[id];
  }

  static String? trait(String? id) {
    if (id == null) return null;
    return kTraitZh[id];
  }

  static String traitGroup(String? name) {
    if (name == null || name.isEmpty) return '';
    return kTraitGroupZh[name] ?? name;
  }

  static String tagCategory(String? category) {
    switch (category) {
      case 'cont':
        return '内容';
      case 'ero':
        return '成人内容';
      case 'tech':
        return '技术';
      default:
        return category ?? '其他';
    }
  }

  static String tagTitle(String id, String english) {
    final zh = kTagZh[id];
    if (zh == null || zh == english) return english;
    return '$zh ($english)';
  }

  static String traitTitle(String id, String english) {
    final zh = kTraitZh[id];
    if (zh == null || zh == english) return english;
    return '$zh ($english)';
  }

  static String tagShort(String id, String english) {
    return kTagZh[id] ?? english;
  }

  static String traitShort(String id, String english) {
    return kTraitZh[id] ?? english;
  }

  static List<String> searchTagIdsByZh(String query, {int limit = 100}) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    if (_tagIdRe.hasMatch(q)) return [q];
    return _tags.search(q, limit: limit);
  }

  static List<String> searchTraitIdsByZh(String query, {int limit = 100}) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    if (_traitIdRe.hasMatch(q)) return [q];
    return _traits.search(q, limit: limit);
  }

  static String resolveTagFilter(String raw) {
    final trimmed = raw.trim();
    if (_tagIdRe.hasMatch(trimmed)) {
      return trimmed.toLowerCase();
    }
    final hits = searchTagIdsByZh(trimmed, limit: 1);
    return hits.isNotEmpty ? hits.first : trimmed;
  }

  static String resolveTraitFilter(String raw) {
    final trimmed = raw.trim();
    if (_traitIdRe.hasMatch(trimmed)) {
      return trimmed.toLowerCase();
    }
    final hits = searchTraitIdsByZh(trimmed, limit: 1);
    return hits.isNotEmpty ? hits.first : trimmed;
  }

  static bool hasAsciiSearchToken(String query) {
    return _asciiRe.hasMatch(query);
  }

  static String producerType(String? type) {
    switch (type) {
      case 'co':
        return '公司';
      case 'in':
        return '个人';
      case 'ng':
        return '同人社团';
      default:
        return type ?? '未知';
    }
  }

  static String characterRole(String? role) {
    switch (role) {
      case 'main':
        return '主人公';
      case 'primary':
        return '主要角色';
      case 'side':
        return '次要角色';
      case 'appears':
        return '客串登场';
      default:
        return role ?? '';
    }
  }

  static String releaseListStatus(int status) {
    switch (status) {
      case 1:
        return '待入手';
      case 2:
        return '已入手';
      case 3:
        return '外借中';
      case 4:
        return '已删除';
      default:
        return '未知';
    }
  }

  static String staffRole(String role) {
    const map = {
      'scenario': '剧本',
      'script': '剧本',
      'director': '导演',
      'art': '美术',
      'music': '音乐',
      'songs': '音乐',
      'staff': '制作人员',
      'seiyuu': '配音',
      'producer': '制作人',
      'character design': '角色设计',
      'chardesign': '角色设计',
      'cg': 'CG',
      'graphics': '图像',
      'vocals': '演唱',
      'voice actor': '配音',
    };
    return map[role.toLowerCase()] ?? role;
  }
}
