import '../models/vn.dart';
import '../providers/theme_provider.dart';

/// Resolves which title string to display for a VN based on the user's
/// [TitleDisplayMode] preference.
class TitleResolver {
  const TitleResolver._();

  /// Resolves the display title for a [Vn] given the user's preference
  /// using a single pass over `vn.titles`.
  static String resolve(Vn vn, TitleDisplayMode mode) {
    switch (mode) {
      case TitleDisplayMode.romanized:
        return vn.title;
      case TitleDisplayMode.chinese:
        String? zhHans;
        String? zhOther;
        String? mainTitle;
        for (final t in vn.titles) {
          if (t.lang == 'zh-Hans') {
            zhHans = t.title;
            break;
          }
          if (zhOther == null && (t.lang == 'zh' || t.lang == 'zh-Hant')) {
            zhOther = t.title;
          }
          if (mainTitle == null && t.main) {
            mainTitle = t.title;
          }
        }
        if (zhHans != null) return zhHans;
        if (zhOther != null) return zhOther;
        if (vn.alttitle != null && vn.alttitle!.isNotEmpty) {
          return vn.alttitle!;
        }
        return mainTitle ?? vn.title;
      case TitleDisplayMode.japanese:
        if (vn.alttitle != null && vn.alttitle!.isNotEmpty) {
          return vn.alttitle!;
        }
        for (final t in vn.titles) {
          if (t.main) return t.title;
        }
        return vn.title;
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

  /// Convenience for list views that only have `title` and `alttitle`.
  static String resolveSimple(
    String title,
    String? alttitle,
    TitleDisplayMode mode,
  ) {
    switch (mode) {
      case TitleDisplayMode.romanized:
        return title;
      case TitleDisplayMode.japanese:
      case TitleDisplayMode.chinese:
        return (alttitle != null && alttitle.isNotEmpty) ? alttitle : title;
    }
  }
}
