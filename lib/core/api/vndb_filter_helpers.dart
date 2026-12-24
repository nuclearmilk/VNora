import '../i18n/vndb_zh.dart';

/// Shared VNDB Kana API filter helpers so Search, User List, and Random VN
/// always produce schema-valid filter trees without drifting out of sync.
class VndbFilterHelpers {
  VndbFilterHelpers._();

  static final RegExp _producerIdRe = RegExp(r'^p\d+$', caseSensitive: false);
  static final RegExp _staffIdRe = RegExp(r'^s\d+$', caseSensitive: false);
  static final RegExp _vnIdRe = RegExp(r'^v\d+$', caseSensitive: false);

  /// Expands user-facing language umbrella codes to valid VNDB schema codes.
  ///
  /// On VNDB Kana API:
  /// - `lang = "zh"` returns 0 results because Chinese releases are tagged
  ///   `zh-Hans` / `zh-Hant`.
  /// - `lang = "pt"` returns HTTP 400 because Portuguese is split into
  ///   `pt-br` / `pt-pt`.
  static List<String> expandLanguageCode(String code) {
    final trimmed = code.trim();
    return switch (trimmed) {
      'zh' => const ['zh-Hans', 'zh-Hant'],
      'pt' => const ['pt-br', 'pt-pt'],
      _ => [trimmed],
    };
  }

  /// Normalizes legacy/mistyped platform codes to official VNDB platform IDs.
  static String normalizePlatformCode(String code) {
    final lower = code.trim().toLowerCase();
    return switch (lower) {
      'n3ds' => 'n3d',
      'x360' => 'xb3',
      _ => lower,
    };
  }

  /// Builds a VNDB `lang` filter for inclusion (`=`) or exclusion (`!=`).
  static List<dynamic> buildLanguageFilter(
    String code, {
    bool exclude = false,
  }) {
    final expanded = expandLanguageCode(code);
    final op = exclude ? '!=' : '=';
    if (expanded.length == 1) {
      return ['lang', op, expanded.first];
    }
    return [
      exclude ? 'and' : 'or',
      for (final c in expanded) ['lang', op, c],
    ];
  }

  /// Builds an OR-combined inclusion filter for multiple selected languages.
  static List<dynamic> buildMultiLanguageIncludeFilter(Iterable<String> codes) {
    final expanded = <String>[];
    for (final c in codes) {
      for (final item in expandLanguageCode(c)) {
        if (!expanded.contains(item)) expanded.add(item);
      }
    }
    if (expanded.length == 1) {
      return ['lang', '=', expanded.first];
    }
    return ['or', for (final c in expanded) ['lang', '=', c]];
  }

  /// Builds an AND-combined exclusion filter for multiple excluded languages.
  static List<dynamic> buildMultiLanguageExcludeFilter(Iterable<String> codes) {
    final expanded = <String>[];
    for (final c in codes) {
      for (final item in expandLanguageCode(c)) {
        if (!expanded.contains(item)) expanded.add(item);
      }
    }
    if (expanded.length == 1) {
      return ['lang', '!=', expanded.first];
    }
    return ['and', for (final c in expanded) ['lang', '!=', c]];
  }

  /// Builds a schema-valid `platform` filter.
  static List<dynamic> buildPlatformFilter(String code) {
    return ['platform', '=', normalizePlatformCode(code)];
  }

  /// Builds a schema-valid nested `developer` filter.
  ///
  /// Bare `['developer', '=', 'p1']` is rejected with HTTP 400 by VNDB Kana;
  /// it must be wrapped in a nested producer filter (`['id', '=', 'p1']` or
  /// `['search', '=', name]`).
  static List<dynamic> buildDeveloperFilter(String raw) {
    final trimmed = raw.trim();
    if (_producerIdRe.hasMatch(trimmed)) {
      return [
        'developer',
        '=',
        ['id', '=', trimmed.toLowerCase()],
      ];
    }
    return [
      'developer',
      '=',
      ['search', '=', trimmed],
    ];
  }

  /// Builds a schema-valid nested `seiyuu` filter for `/character`.
  static List<dynamic> buildSeiyuuFilter(String raw) {
    final trimmed = raw.trim();
    if (_staffIdRe.hasMatch(trimmed)) {
      return [
        'seiyuu',
        '=',
        ['id', '=', trimmed.toLowerCase()],
      ];
    }
    return [
      'seiyuu',
      '=',
      ['search', '=', trimmed],
    ];
  }

  /// Builds a schema-valid nested `vn` filter for `/character`.
  static List<dynamic> buildVnNestedFilter(String raw) {
    final trimmed = raw.trim();
    if (_vnIdRe.hasMatch(trimmed)) {
      return [
        'vn',
        '=',
        ['id', '=', trimmed.toLowerCase()],
      ];
    }
    return [
      'vn',
      '=',
      ['search', '=', trimmed],
    ];
  }

  /// Builds a `tag` filter resolving Chinese tag names to their VNDB tag ID.
  static List<dynamic> buildTagFilter(String raw, {bool exclude = false}) {
    final resolved = VndbZh.resolveTagFilter(raw.trim());
    return ['tag', exclude ? '!=' : '=', resolved];
  }
}
