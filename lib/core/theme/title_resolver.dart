import '../models/release.dart';
import '../models/vn.dart';
import '../providers/theme_provider.dart';

/// Resolves which title string to display for a VN or Release based on the
/// user's [TitleDisplayMode] preference.
class TitleResolver {
  const TitleResolver._();

  /// Resolves the display title for a [Vn] given the user's preference
  /// using a single pass over `vn.titles`.
  static String resolve(Vn vn, TitleDisplayMode mode) => resolveTitles(
        title: vn.title,
        alttitle: vn.alttitle,
        titles: vn.titles,
        mode: mode,
      );

  /// Shared resolver for any VN-like object carrying `title`, optional
  /// `alttitle`, and optional `titles` array (`Vn`, `ReleaseVn`, `VnRelation`,
  /// `CharacterVn`, `QuoteVn`).
  static String resolveTitles({
    required String title,
    String? alttitle,
    List<VnTitle> titles = const [],
    required TitleDisplayMode mode,
  }) {
    final cleanAlt = alttitle?.trim();
    switch (mode) {
      case TitleDisplayMode.romanized:
        return title;
      case TitleDisplayMode.chinese:
        String? zhHans;
        String? zhOther;
        String? mainTitle;
        for (final t in titles) {
          final tt = t.title.trim();
          if (tt.isEmpty) continue;
          if (t.lang == 'zh-Hans') {
            zhHans = tt;
            break;
          }
          if (zhOther == null && (t.lang == 'zh' || t.lang == 'zh-Hant')) {
            zhOther = tt;
          }
          if (mainTitle == null && t.main) {
            mainTitle = tt;
          }
        }
        if (zhHans != null) return zhHans;
        if (zhOther != null) return zhOther;
        if (cleanAlt != null && cleanAlt.isNotEmpty) {
          return cleanAlt;
        }
        return mainTitle ?? title;
      case TitleDisplayMode.japanese:
        if (cleanAlt != null && cleanAlt.isNotEmpty) {
          return cleanAlt;
        }
        for (final t in titles) {
          if (t.main && t.title.trim().isNotEmpty) return t.title.trim();
        }
        return title;
    }
  }

  /// Resolves the "secondary" title so it can be shown as a subtitle.
  static String? secondary(Vn vn, TitleDisplayMode mode) {
    switch (mode) {
      case TitleDisplayMode.romanized:
        if (vn.alttitle != null && vn.alttitle!.isNotEmpty) {
          return vn.alttitle;
        }
        return null;
      case TitleDisplayMode.japanese:
        return vn.title;
      case TitleDisplayMode.chinese:
        return (vn.alttitle != null && vn.alttitle!.isNotEmpty)
            ? vn.alttitle
            : null;
    }
  }

  /// Resolves the primary display title for a [Release] according to [mode].
  ///
  /// For localized/fan-patch releases whose own `alttitle` is null (e.g. an
  /// English/French release of a Japanese VN), falls back to the linked parent
  /// VN's Chinese or original title so users who prefer original/Chinese names
  /// never see hardcoded romanized English.
  static String resolveRelease(Release release, TitleDisplayMode mode) {
    if (mode == TitleDisplayMode.romanized) {
      return release.title;
    }

    if (mode == TitleDisplayMode.chinese) {
      String? zhHans;
      String? zhOther;
      for (final l in release.languages) {
        final lt = l.title?.trim();
        if (lt == null || lt.isEmpty) continue;
        if (l.lang == 'zh-Hans') {
          zhHans = lt;
          break;
        }
        if (zhOther == null && (l.lang == 'zh' || l.lang == 'zh-Hant')) {
          zhOther = lt;
        }
      }
      if (zhHans != null) return zhHans;
      if (zhOther != null) return zhOther;

      // Check linked VN's Chinese title if the release itself has none.
      if (release.vns.isNotEmpty) {
        final firstVn = release.vns.first;
        String? vnZhHans;
        String? vnZhOther;
        for (final t in firstVn.titles) {
          final tt = t.title.trim();
          if (tt.isEmpty) continue;
          if (t.lang == 'zh-Hans') {
            vnZhHans = tt;
            break;
          }
          if (vnZhOther == null && (t.lang == 'zh' || t.lang == 'zh-Hant')) {
            vnZhOther = tt;
          }
        }
        if (vnZhHans != null) return vnZhHans;
        if (vnZhOther != null) return vnZhOther;
      }
    }

    // Original-script title (used by TitleDisplayMode.japanese and as fallback
    // for TitleDisplayMode.chinese when no Chinese title exists).
    final alt = release.alttitle?.trim();
    if (alt != null && alt.isNotEmpty) return alt;

    for (final l in release.languages) {
      final lt = l.title?.trim();
      if (l.main && lt != null && lt.isNotEmpty && lt != release.title) {
        return lt;
      }
    }

    if (release.vns.isNotEmpty) {
      final firstVn = release.vns.first;
      final vnOriginal = resolveTitles(
        title: firstVn.title,
        alttitle: firstVn.alttitle,
        titles: firstVn.titles,
        mode: TitleDisplayMode.japanese,
      ).trim();
      if (vnOriginal.isNotEmpty && vnOriginal != firstVn.title.trim()) {
        return vnOriginal;
      }
    }

    return release.title;
  }

  /// Resolves the secondary subtitle for a [Release] (never duplicating the
  /// primary title).
  static String? secondaryRelease(Release release, TitleDisplayMode mode) {
    final primary = resolveRelease(release, mode).trim();
    final rawTitle = release.title.trim();
    final rawAlt = release.alttitle?.trim();

    if (mode == TitleDisplayMode.romanized) {
      if (rawAlt != null && rawAlt.isNotEmpty && rawAlt != primary) {
        return rawAlt;
      }
      if (release.vns.isNotEmpty) {
        final vnAlt = release.vns.first.alttitle?.trim();
        if (vnAlt != null && vnAlt.isNotEmpty && vnAlt != primary) {
          return vnAlt;
        }
        final vnTitle = release.vns.first.title.trim();
        if (vnTitle.isNotEmpty && vnTitle != primary) {
          return vnTitle;
        }
      }
      return null;
    }

    if (rawTitle.isNotEmpty && rawTitle != primary) {
      return rawTitle;
    }
    if (rawAlt != null && rawAlt.isNotEmpty && rawAlt != primary) {
      return rawAlt;
    }
    return null;
  }

  /// Convenience for list views that only have `title` and `alttitle`.
  static String resolveSimple(
    String title,
    String? alttitle,
    TitleDisplayMode mode,
  ) {
    final cleanAlt = alttitle?.trim();
    switch (mode) {
      case TitleDisplayMode.romanized:
        return title;
      case TitleDisplayMode.japanese:
      case TitleDisplayMode.chinese:
        return (cleanAlt != null && cleanAlt.isNotEmpty) ? cleanAlt : title;
    }
  }

  /// Matching secondary title for views that only have `title` and `alttitle`.
  static String? secondarySimple(
    String title,
    String? alttitle,
    TitleDisplayMode mode,
  ) {
    final cleanTitle = title.trim();
    final cleanAlt = alttitle?.trim();
    if (cleanAlt == null || cleanAlt.isEmpty || cleanAlt == cleanTitle) {
      return null;
    }
    switch (mode) {
      case TitleDisplayMode.romanized:
        return cleanAlt;
      case TitleDisplayMode.japanese:
      case TitleDisplayMode.chinese:
        return cleanTitle;
    }
  }
}
