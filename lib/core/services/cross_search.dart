import '../models/vn.dart';

/// Search keyword mode for cross-site lookup.
enum CrossSearchMode {
  /// Search by one of the VN's titles (default or user-selected candidate).
  title,

  /// Search by VNDB identifier (e.g. `v66374`).
  vnId,
}

/// How a target site should be launched when tapped.
enum CrossSearchOpenMode {
  /// Open directly in the system external browser via `url_launcher`.
  externalBrowser,

  /// Open in the in-app WebView and inject an Enter/submit trigger for
  /// SearchGal after `?s=` pre-fills the input.
  inAppSearchGal,
}

/// Data-driven definition of a single external search site.
class CrossSearchSite {
  const CrossSearchSite({
    required this.id,
    required this.name,
    required this.openMode,
    required this.urlBuilder,
    this.encodeAsPathSegment = false,
  });

  final String id;
  final String name;
  final CrossSearchOpenMode openMode;
  final String Function(String encodedKeyword) urlBuilder;

  /// When true, encodes the keyword with [Uri.encodeComponent] (for URL path
  /// segments such as Bangumi, parameterless query strings such as Hitomi, or
  /// the ExHentai mirror site); otherwise uses [Uri.encodeQueryComponent].
  final bool encodeAsPathSegment;

  /// Whether default opening relies on in-app WebView JS injection.
  bool get requiresInjection =>
      openMode != CrossSearchOpenMode.externalBrowser;

  /// Builds the target URL for [keyword].
  String buildUrl(String keyword) {
    final trimmed = keyword.trim();
    final encoded = encodeAsPathSegment
        ? Uri.encodeComponent(trimmed)
        : Uri.encodeQueryComponent(trimmed);
    return urlBuilder(encoded);
  }
}

/// A selectable title candidate displayed as a chip in the cross-site panel.
class CrossSearchTitleCandidate {
  const CrossSearchTitleCandidate({
    required this.text,
    required this.langTag,
    required this.isDefault,
  });

  final String text;
  final String langTag;
  final bool isDefault;
}

/// Pure, testable logic for VNora's cross-site search feature:
/// fixed site table, title candidate extraction, default keyword selection,
/// mode resolution, and URL building.
class CrossSearch {
  const CrossSearch._();

  /// Matches Japanese Hiragana or Katakana characters.
  static final RegExp _kanaPattern = RegExp(r'[\u3040-\u309F\u30A0-\u30FF]');

  static const int maxTitleCandidates = 8;

  /// Fixed ordered table of supported external search sites.
  static final List<CrossSearchSite> sites = List.unmodifiable([
    CrossSearchSite(
      id: 'kungal',
      name: '鲲galgame',
      openMode: CrossSearchOpenMode.externalBrowser,
      urlBuilder: (q) => 'https://www.kungal.com/search?keywords=$q',
    ),
    CrossSearchSite(
      id: 'shinnku',
      name: '失落小站',
      openMode: CrossSearchOpenMode.externalBrowser,
      urlBuilder: (q) => 'https://www.shinnku.com/search?q=$q',
    ),
    CrossSearchSite(
      id: 'letmoe',
      name: '一起萌',
      openMode: CrossSearchOpenMode.externalBrowser,
      urlBuilder: (q) => 'https://www.letmoe.com/search?q=$q',
    ),
    CrossSearchSite(
      id: 'inarigal',
      name: '稻荷',
      openMode: CrossSearchOpenMode.externalBrowser,
      urlBuilder: (q) => 'https://inarigal.com/?search=$q',
    ),
    CrossSearchSite(
      id: 'searchgal',
      name: 'SearchGal',
      openMode: CrossSearchOpenMode.inAppSearchGal,
      urlBuilder: (q) => 'https://www.searchgal.top/?s=$q',
    ),
    CrossSearchSite(
      id: 'touchgal',
      name: 'TouchGal',
      openMode: CrossSearchOpenMode.externalBrowser,
      urlBuilder: (_) => 'https://www.touchgal.pro/search',
    ),
    CrossSearchSite(
      id: '2dfan',
      name: '2DFan',
      openMode: CrossSearchOpenMode.externalBrowser,
      urlBuilder: (q) => 'https://2dfan.com/subjects/search?keyword=$q',
    ),
    CrossSearchSite(
      id: 'moyu',
      name: 'Moyu',
      openMode: CrossSearchOpenMode.externalBrowser,
      urlBuilder: (q) => 'https://www.moyu.moe/search?q=$q',
    ),
    CrossSearchSite(
      id: 'bangumi',
      name: 'Bangumi',
      openMode: CrossSearchOpenMode.externalBrowser,
      encodeAsPathSegment: true,
      urlBuilder: (q) => 'https://bangumi.tv/subject_search/$q?cat=4',
    ),
    CrossSearchSite(
      id: 'ehentai',
      name: 'eHentai',
      openMode: CrossSearchOpenMode.externalBrowser,
      urlBuilder: (q) => 'https://e-hentai.org/?f_search=$q',
    ),
    CrossSearchSite(
      id: 'exhentai',
      name: 'ExHentai',
      openMode: CrossSearchOpenMode.externalBrowser,
      encodeAsPathSegment: true,
      urlBuilder: (q) => 'https://ex.moonchan.xyz/?f_search=$q',
    ),
    CrossSearchSite(
      id: 'hitomi',
      name: 'Hitomi',
      openMode: CrossSearchOpenMode.externalBrowser,
      encodeAsPathSegment: true,
      urlBuilder: (q) => 'https://hitomi.la/search.html?$q',
    ),
  ]);

  /// Returns `true` if [text] contains any Hiragana or Katakana character.
  static bool containsKana(String text) => _kanaPattern.hasMatch(text);

  /// Picks the default search keyword for [vn]:
  /// 1. Japanese title containing kana (preferring `main == true` among `ja`
  ///    titles in `vn.titles`; falls back to `alttitle` if it contains kana).
  /// 2. `vn.alttitle` (non-empty).
  /// 3. `vn.title` (non-empty).
  /// 4. Fallback `vn.id`.
  static String pickDefaultKeyword(Vn vn) {
    String? jaKanaMain;
    String? jaKanaFirst;
    for (final entry in vn.titles) {
      if (entry.lang != 'ja') continue;
      final t = entry.title.trim();
      if (t.isEmpty || !containsKana(t)) continue;
      if (entry.main) {
        jaKanaMain ??= t;
      } else {
        jaKanaFirst ??= t;
      }
    }
    if (jaKanaMain != null) return jaKanaMain;
    if (jaKanaFirst != null) return jaKanaFirst;

    final alt = vn.alttitle?.trim() ?? '';
    if (alt.isNotEmpty) return alt;

    final primary = vn.title.trim();
    if (primary.isNotEmpty) return primary;

    return vn.id.trim();
  }

  /// Collects up to [maxCount] unique title candidates from `vn.alttitle`,
  /// `vn.titles` (`title` and `latin`), and `vn.title`.
  ///
  /// The default keyword is always placed first with `isDefault == true`.
  static List<CrossSearchTitleCandidate> collectTitleCandidates(
    Vn vn, {
    int maxCount = maxTitleCandidates,
  }) {
    final defaultKw = pickDefaultKeyword(vn);
    final raw = <({String text, String langTag})>[];
    final seen = <String>{};

    void addCandidate(String? value, String langTag) {
      final trimmed = value?.trim() ?? '';
      if (trimmed.isEmpty) return;
      if (!seen.add(trimmed)) return;
      raw.add((text: trimmed, langTag: langTag));
    }

    // 1. Collect from alttitle first if present.
    if (vn.alttitle != null && vn.alttitle!.trim().isNotEmpty) {
      addCandidate(vn.alttitle, _labelForLang(vn.olang ?? 'alt'));
    }

    // 2. Collect from titles (both native title and latin transliteration).
    for (final entry in vn.titles) {
      addCandidate(entry.title, _labelForLang(entry.lang));
      if (entry.latin != null && entry.latin!.trim().isNotEmpty) {
        final latinTag =
            entry.lang.isNotEmpty ? '${_labelForLang(entry.lang)}·拉丁' : '拉丁';
        addCandidate(entry.latin, latinTag);
      }
    }

    // 3. Ensure primary title is available as candidate.
    addCandidate(vn.title, '主标题');

    // Move the default keyword to index 0 (or prepend if it came from vn.id).
    final defaultIndex = raw.indexWhere((e) => e.text == defaultKw);
    final ordered = <CrossSearchTitleCandidate>[];
    if (defaultIndex >= 0) {
      final def = raw.removeAt(defaultIndex);
      ordered.add(
        CrossSearchTitleCandidate(
          text: def.text,
          langTag: def.langTag,
          isDefault: true,
        ),
      );
    } else if (defaultKw.isNotEmpty) {
      ordered.add(
        CrossSearchTitleCandidate(
          text: defaultKw,
          langTag: 'ID',
          isDefault: true,
        ),
      );
    }

    for (final item in raw) {
      if (ordered.length >= maxCount) break;
      ordered.add(
        CrossSearchTitleCandidate(
          text: item.text,
          langTag: item.langTag,
          isDefault: false,
        ),
      );
    }

    return List.unmodifiable(ordered);
  }

  /// Resolves the effective keyword given [mode] and optional [selectedTitle].
  static String resolveKeyword(
    Vn vn, {
    required CrossSearchMode mode,
    String? selectedTitle,
  }) {
    if (mode == CrossSearchMode.vnId) {
      return vn.id.trim();
    }
    final chosen = selectedTitle?.trim() ?? '';
    if (chosen.isNotEmpty) return chosen;
    return pickDefaultKeyword(vn);
  }

  static String _labelForLang(String code) {
    switch (code.toLowerCase()) {
      case 'ja':
        return '日文';
      case 'zh-hans':
        return '简中';
      case 'zh-hant':
        return '繁中';
      case 'zh':
        return '中文';
      case 'en':
        return '英文';
      case 'ko':
        return '韩文';
      case 'ru':
        return '俄文';
      case 'fr':
        return '法文';
      case 'de':
        return '德文';
      case 'es':
        return '西文';
      case 'alt':
        return '原名';
      default:
        return code.isEmpty ? '标题' : code.toUpperCase();
    }
  }
}
