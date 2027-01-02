import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/startup_theme_sync.dart';
import '../theme/app_backgrounds.dart';
import 'prefs_provider.dart';

/// How a VN's title should be displayed in lists and detail pages.
enum TitleDisplayMode {
  /// Romanized / main title (the API `title` field).
  romanized,

  /// Original-script title (the API `alttitle` / main title's `title` field).
  japanese,

  /// Chinese title (look for lang == 'zh-Hans' or 'zh').
  chinese,
}

enum StartupPage { home, search, list, profile }

/// Which date metadata is displayed on each card in [UserListPage].
enum ListDateDisplay {
  /// User's play dates (`开始 YYYY-MM-DD · 完成 YYYY-MM-DD`). Default.
  playDates('playDates', '游玩日期'),

  /// The game's original release date (`发售 YYYY-MM-DD`).
  releaseDate('releaseDate', '发售日期'),

  /// Hide dates on list cards.
  none('none', '无');

  const ListDateDisplay(this.key, this.label);
  final String key;
  final String label;

  static ListDateDisplay fromKey(String? key) {
    for (final v in values) {
      if (v.key == key) return v;
    }
    return ListDateDisplay.playDates;
  }
}

/// Controls which pager handles left/right horizontal swipes.
enum HorizontalSwipeMode {
  /// Swipes slide between inner page tabs (e.g. "全部 / 在玩" in List).
  innerTabs,

  /// Swipes slide directly between the 4 main bottom navigation pages.
  mainPages,
}

/// Visual surface material for section cards and floating bars.
enum GlassMaterial { frosted, tinted } // 毛玻璃 / 染色玻璃

/// Animated ambient effect rendered over the application's backdrop.
enum BackgroundEffect {
  none('none', '关闭', '仅显示静态主题底色或壁纸'),
  aurora('aurora', '弥散流光', '在磨砂玻璃卡片底层呈现动态弥散光晕'),
  rainGlass('rainGlass', '雨滴玻璃', 'GPU 着色器实时模拟雨滴积累、滑落与雾气折射'),
  sakura('sakura', '樱花飘落', '修长樱瓣带花脉随风翻滚飘落，日夜柔和通透'),
  snow('snow', '雪花飘落', '多景深细雪与六角冰晶轻柔坠落，适配明暗背景'),
  feather('feather', '羽毛飘落', '轻盈白羽随空气钟摆滑翔飘落，自带细腻羽丝纹理');

  const BackgroundEffect(this.key, this.label, this.description);
  final String key;
  final String label;
  final String description;

  /// Concrete selectable effects (excluding [none]), ordered for UI display.
  static const List<BackgroundEffect> selectableEffects = [
    aurora,
    rainGlass,
    sakura,
    snow,
    feather,
  ];

  bool get isConcrete => this != BackgroundEffect.none;

  static BackgroundEffect fromKey(String? key) {
    for (final v in values) {
      if (v.key == key) return v;
    }
    return BackgroundEffect.aurora;
  }

  static BackgroundEffect? tryFromKey(String? key) {
    if (key == null) return null;
    for (final v in values) {
      if (v.key == key) return v;
    }
    return null;
  }
}

/// Preferred machine-translation engine used when community human translations
/// are unavailable (or for character bios and reviews).
enum TranslationEngine {
  /// Try Google Translate first, then fall back to Microsoft Edge and MyMemory.
  auto(
    'auto',
    '自动',
    '自动（Google 优先）',
    '优先 Google 翻译，超时或限频时自动切换 Microsoft / MyMemory',
  ),

  /// Unofficial Google Translate web/Chrome endpoint (POST).
  google(
    'google',
    'Google',
    'Google 翻译',
    '单次字数大、保留段落换行，需可访问 Google 网络',
  ),

  /// Unofficial Microsoft Edge browser translator endpoint.
  microsoft(
    'microsoft',
    'Microsoft',
    'Microsoft 翻译',
    'Edge 内置同款免费接口，免 Key、直连友好',
  ),

  /// Legacy MyMemory anonymous free API (~5,000 chars/day per IP).
  mymemory(
    'mymemory',
    'MyMemory',
    'MyMemory',
    '传统免费接口（约 5000 字符/天限制）',
  );

  const TranslationEngine(
    this.key,
    this.shortLabel,
    this.label,
    this.description,
  );
  final String key;
  final String shortLabel;
  final String label;
  final String description;

  static TranslationEngine fromKey(String? key) {
    for (final v in values) {
      if (v.key == key) return v;
    }
    return TranslationEngine.auto;
  }
}

/// Predefined list tab descriptors shared between Settings and UserListPage.
class ListTabDef {
  const ListTabDef(this.key, this.label, this.labelId, this.icon);
  final String key;
  final String label;
  final int? labelId;
  final IconData icon;

  static const List<ListTabDef> defaults = [
    ListTabDef('all', '全部', null, Icons.apps_rounded),
    ListTabDef('1', '在玩', 1, Icons.play_circle_outline_rounded),
    ListTabDef('2', '已完成', 2, Icons.check_circle_outline_rounded),
    ListTabDef('3', '搁置', 3, Icons.pause_circle_outline_rounded),
    ListTabDef('4', '弃坑', 4, Icons.cancel_outlined),
    ListTabDef('5', '愿望单', 5, Icons.favorite_outline_rounded),
    ListTabDef('7', '已投票', 7, Icons.star_outline_rounded),
    ListTabDef('6', '黑名单', 6, Icons.block_rounded),
  ];

  static final List<String> defaultKeys =
      defaults.map((d) => d.key).toList(growable: false);

  static ListTabDef? byKey(String key) {
    for (final d in defaults) {
      if (d.key == key) return d;
    }
    return null;
  }
}

/// Reorderable sections on [HomePage].
enum HomeModule {
  menuGrid('menuGrid', '探索数据库', Icons.explore_outlined),
  recentChanges('recentChanges', '最近更改', Icons.history_rounded),
  recommendations('recommendations', '猜你喜欢', Icons.auto_awesome_rounded),
  todayBirthdays('todayBirthdays', '今日生日', Icons.cake_rounded),
  justReleased('justReleased', '刚刚发售', Icons.new_releases_rounded),
  stats('stats', '数据库统计', Icons.bar_chart_rounded),
  upcoming('upcoming', '即将发售', Icons.upcoming_rounded),
  userMenu('userMenu', '我的菜单', Icons.account_circle_outlined),
  editorTools('editorTools', '编辑工具', Icons.edit_outlined),
  siteLinks('siteLinks', '站点与社区', Icons.public_rounded);

  const HomeModule(this.id, this.label, this.icon);
  final String id;
  final String label;
  final IconData icon;

  static HomeModule? fromId(String id) {
    for (final m in values) {
      if (m.id == id) return m;
    }
    return null;
  }
}

/// Persisted theme & appearance settings.
class ThemeSettings {
  const ThemeSettings({
    this.seedColor = const Color(0xFF3B82F6),
    this.mode = ThemeMode.light,
    this.backgroundId = 'none',
    this.blurNsfw = true,
    this.customBackgroundPath,
    this.customBackgroundHistory = const [],
    this.titleDisplay = TitleDisplayMode.romanized,
    this.startupPage = StartupPage.home,
    this.useCustomSeedColor = false,
    this.multiBackgroundEffects = false,
    this.activeBackgroundEffects = const {BackgroundEffect.aurora},
    this.auroraIntensity = 1.0,
    this.rainIntensity = 0.62,
    this.rainFog = 0.48,
    this.sakuraIntensity = 0.62,
    this.sakuraSpeed = 0.55,
    this.sakuraWind = 0.42,
    this.snowIntensity = 0.65,
    this.snowSpeed = 0.50,
    this.featherIntensity = 0.45,
    this.featherSpeed = 0.45,
    this.glassOpacity = 0.54,
    this.glassMaterial = GlassMaterial.frosted,
    this.hideCardBorder = false,
    this.customAvatarPath,
    this.showAvatar = true,
    this.homeModuleOrder = HomeModule.values,
    this.hiddenHomeModules = const {},
    this.horizontalSwipeMode = HorizontalSwipeMode.innerTabs,
    this.autoCollapseTopBar = false,
    this.hideListSearchBar = false,
    this.listImageOnlyMode = false,
    this.listImageOnlyColumns = 3,
    this.listTabOrder = const ['all', '1', '2', '3', '4', '5', '7', '6'],
    this.listSortField = 'vote',
    this.listSortReverseMap = const {},
    this.listDateDisplay = ListDateDisplay.playDates,
    this.hideListLangPlat = true,
    this.hideDetailLangPlat = true,
    this.showDetailReviewsTab = false,
    this.showListReleaseDateAfterIcons = true,
    this.enableCustomCoverSize = false,
    this.coverSizeScale = 1.0,
    this.tabletMode = false,
    this.vnCardColumns = 1,
    this.translationEngine = TranslationEngine.auto,
    this.autoTranslate = false,
  });

  final Color seedColor;
  final ThemeMode mode;

  /// The persisted background id (see [AppBackgrounds.byId]).
  final String backgroundId;

  /// Whether sexual/violent cover images are blurred by default.
  final bool blurNsfw;

  /// Absolute path to a user-picked background image (only meaningful when
  /// [backgroundId] is `custom`).
  final String? customBackgroundPath;

  /// Persisted history of saved custom background image paths (newest first),
  /// allowing quick switching and individual deletion.
  final List<String> customBackgroundHistory;

  /// Whether VN titles are shown romanized or in the original script.
  final TitleDisplayMode titleDisplay;
  final StartupPage startupPage;

  /// When true, the user-picked [seedColor] overrides the background's own
  /// seed color.
  final bool useCustomSeedColor;

  /// When true, multiple [BackgroundEffect] layers can be enabled at once and
  /// tuned independently; when false, selecting an effect acts as single-choice.
  final bool multiBackgroundEffects;

  /// Active concrete animated background effects (never contains [BackgroundEffect.none]).
  /// An empty set represents [BackgroundEffect.none].
  final Set<BackgroundEffect> activeBackgroundEffects;

  /// Intensity (0.15 - 1.0) of the diffused aurora flow layer.
  final double auroraIntensity;

  /// Rain intensity (0.15 - 1.0) when [BackgroundEffect.rainGlass] is active.
  final double rainIntensity;

  /// Glass condensation mist intensity (0.0 - 1.0) when [BackgroundEffect.rainGlass]
  /// is active.
  final double rainFog;

  /// Petal density (0.15 - 1.0) when [BackgroundEffect.sakura] is active.
  final double sakuraIntensity;

  /// Falling and breeze speed (0.25 - 1.0) when [BackgroundEffect.sakura] is active.
  final double sakuraSpeed;

  /// Horizontal crosswind (`-1.0` left .. `0.0` calm .. `+1.0` right) for
  /// [BackgroundEffect.sakura].
  final double sakuraWind;

  /// Snowflake density (0.15 - 1.0) when [BackgroundEffect.snow] is active.
  final double snowIntensity;

  /// Falling and breeze speed (0.25 - 1.0) when [BackgroundEffect.snow] is active.
  final double snowSpeed;

  /// Feather density (0.15 - 1.0) when [BackgroundEffect.feather] is active.
  final double featherIntensity;

  /// Gliding fall speed (0.25 - 1.0) when [BackgroundEffect.feather] is active.
  final double featherSpeed;

  /// Whether a specific concrete [effect] is currently active.
  bool hasBackgroundEffect(BackgroundEffect effect) =>
      effect.isConcrete && activeBackgroundEffects.contains(effect);

  /// Primary active [BackgroundEffect] for single-select UI and legacy callers.
  BackgroundEffect get backgroundEffect {
    if (activeBackgroundEffects.isEmpty) return BackgroundEffect.none;
    if (activeBackgroundEffects.length == 1) {
      return activeBackgroundEffects.first;
    }
    for (final effect in BackgroundEffect.selectableEffects.reversed) {
      if (activeBackgroundEffects.contains(effect)) return effect;
    }
    return BackgroundEffect.aurora;
  }

  /// Whether the animated diffused ambient glow & flowing aurora backdrop is
  /// currently active.
  bool get auroraFlow => activeBackgroundEffects.contains(BackgroundEffect.aurora);

  /// Whether the GPU rain-glass shader backdrop is currently active.
  bool get rainGlassEnabled =>
      activeBackgroundEffects.contains(BackgroundEffect.rainGlass);

  /// Whether the falling sakura petals backdrop is currently active.
  bool get sakuraEnabled =>
      activeBackgroundEffects.contains(BackgroundEffect.sakura);

  /// Whether the falling snowflakes backdrop is currently active.
  bool get snowEnabled =>
      activeBackgroundEffects.contains(BackgroundEffect.snow);

  /// Whether the falling feathers backdrop is currently active.
  bool get featherEnabled =>
      activeBackgroundEffects.contains(BackgroundEffect.feather);

  /// Opacity (0.0 - 0.90) of frosted glass section cards.
  final double glassOpacity;

  /// Surface material for glass cards and floating bars.
  final GlassMaterial glassMaterial;

  /// Whether section card outer borders are hidden regardless of opacity.
  final bool hideCardBorder;

  /// Absolute path to a user-picked local avatar image on disk.
  final String? customAvatarPath;

  /// Whether the avatar is displayed on the profile page.
  final bool showAvatar;

  /// Custom display order for modules on the home page.
  final List<HomeModule> homeModuleOrder;

  /// Modules hidden/removed by the user from the home page.
  final Set<HomeModule> hiddenHomeModules;

  /// Ordered list of home modules currently visible on [HomePage].
  List<HomeModule> get visibleHomeModules => homeModuleOrder
      .where((m) => !hiddenHomeModules.contains(m))
      .toList(growable: false);

  /// Whether horizontal swipes switch inner page tabs or top-level bottom nav pages.
  final HorizontalSwipeMode horizontalSwipeMode;

  /// Whether scrolling down auto-collapses the search bar and top pill strip.
  final bool autoCollapseTopBar;

  /// Whether the top search & filter bar on [UserListPage] is hidden.
  final bool hideListSearchBar;

  /// Whether [UserListPage] renders entries as a cover-only poster grid.
  final bool listImageOnlyMode;

  /// Column count (`2`, `3`, or `4`) for [UserListPage] when [listImageOnlyMode] is enabled.
  final int listImageOnlyColumns;

  /// Custom display order keys for tabs on the user list page.
  final List<String> listTabOrder;

  /// Default sort field used by the user list page ('vote', 'finished', 'rating', etc.).
  final String listSortField;

  /// Per-sort-field descending flag (`true` = high-to-low / newest-first).
  final Map<String, bool> listSortReverseMap;

  /// Which date metadata is displayed on list cards.
  final ListDateDisplay listDateDisplay;

  /// Hide language flags & platform icons everywhere except the VN detail page.
  final bool hideListLangPlat;

  /// Hide language & platform rows on the VN detail page.
  final bool hideDetailLangPlat;

  /// Whether to show the VNDB user reviews tab after Staff on the VN detail page.
  final bool showDetailReviewsTab;

  /// When [hideListLangPlat] is true, show the VN release date inline after
  /// status icons in the list page (matching the search card style).
  final bool showListReleaseDateAfterIcons;

  /// Whether custom cover image scaling is enabled on list/search/history cards.
  final bool enableCustomCoverSize;

  /// Scale multiplier for cover images when [enableCustomCoverSize] is true.
  final double coverSizeScale;

  /// Effective cover image scale (`1.0` when custom sizing is disabled).
  double get effectiveCoverScale => enableCustomCoverSize ? coverSizeScale : 1.0;

  /// Whether tablet multi-column layout mode is enabled.
  final bool tabletMode;

  /// Column count (`1`, `2`, or `4`) for VN card lists when [tabletMode] is on.
  final int vnCardColumns;

  /// Effective column count for VN card lists (`1` whenever [tabletMode] is off).
  int get effectiveVnCardColumns => tabletMode ? vnCardColumns : 1;

  /// Preferred machine-translation engine when community human translations are
  /// unavailable.
  final TranslationEngine translationEngine;

  /// When true, automatically translates descriptions, bios, and user reviews
  /// upon opening instead of requiring a manual tap on the translate button.
  final bool autoTranslate;

  /// Effective descending direction for [field] (defaults to `true`).
  bool isListSortReverse(String field) => listSortReverseMap[field] ?? true;

  /// Effective descending direction for the currently active [listSortField].
  bool get listSortReverse => isListSortReverse(listSortField);

  /// Resolved background descriptor.
  AppBackground get background =>
      AppBackgrounds.byId(backgroundId, customPath: customBackgroundPath);

  /// The effective seed color.
  Color get effectiveSeedColor {
    if (useCustomSeedColor) return seedColor;
    return backgroundId == 'none' ? seedColor : background.seedColor;
  }

  ThemeSettings copyWith({
    Color? seedColor,
    ThemeMode? mode,
    String? backgroundId,
    bool? blurNsfw,
    String? customBackgroundPath,
    bool clearCustomBackgroundPath = false,
    List<String>? customBackgroundHistory,
    TitleDisplayMode? titleDisplay,
    StartupPage? startupPage,
    bool? useCustomSeedColor,
    bool? multiBackgroundEffects,
    Set<BackgroundEffect>? activeBackgroundEffects,
    BackgroundEffect? backgroundEffect,
    bool? auroraFlow,
    double? auroraIntensity,
    double? rainIntensity,
    double? rainFog,
    double? sakuraIntensity,
    double? sakuraSpeed,
    double? sakuraWind,
    double? snowIntensity,
    double? snowSpeed,
    double? featherIntensity,
    double? featherSpeed,
    double? glassOpacity,
    GlassMaterial? glassMaterial,
    bool? hideCardBorder,
    String? customAvatarPath,
    bool clearCustomAvatarPath = false,
    bool? showAvatar,
    List<HomeModule>? homeModuleOrder,
    Set<HomeModule>? hiddenHomeModules,
    HorizontalSwipeMode? horizontalSwipeMode,
    bool? autoCollapseTopBar,
    bool? hideListSearchBar,
    bool? listImageOnlyMode,
    int? listImageOnlyColumns,
    List<String>? listTabOrder,
    String? listSortField,
    Map<String, bool>? listSortReverseMap,
    ListDateDisplay? listDateDisplay,
    bool? hideListLangPlat,
    bool? hideDetailLangPlat,
    bool? showDetailReviewsTab,
    bool? showListReleaseDateAfterIcons,
    bool? enableCustomCoverSize,
    double? coverSizeScale,
    bool? tabletMode,
    int? vnCardColumns,
    TranslationEngine? translationEngine,
    bool? autoTranslate,
  }) {
    final Set<BackgroundEffect> resolvedEffects;
    if (activeBackgroundEffects != null) {
      resolvedEffects = Set<BackgroundEffect>.unmodifiable(
        activeBackgroundEffects.where((e) => e.isConcrete),
      );
    } else if (backgroundEffect != null) {
      resolvedEffects = backgroundEffect.isConcrete
          ? Set<BackgroundEffect>.unmodifiable({backgroundEffect})
          : const <BackgroundEffect>{};
    } else if (auroraFlow != null) {
      resolvedEffects = auroraFlow
          ? const {BackgroundEffect.aurora}
          : const <BackgroundEffect>{};
    } else {
      resolvedEffects = this.activeBackgroundEffects;
    }
    return ThemeSettings(
      seedColor: seedColor ?? this.seedColor,
      mode: mode ?? this.mode,
      backgroundId: backgroundId ?? this.backgroundId,
      blurNsfw: blurNsfw ?? this.blurNsfw,
      customBackgroundPath: clearCustomBackgroundPath
          ? null
          : (customBackgroundPath ?? this.customBackgroundPath),
      customBackgroundHistory:
          customBackgroundHistory ?? this.customBackgroundHistory,
      titleDisplay: titleDisplay ?? this.titleDisplay,
      startupPage: startupPage ?? this.startupPage,
      useCustomSeedColor: useCustomSeedColor ?? this.useCustomSeedColor,
      multiBackgroundEffects:
          multiBackgroundEffects ?? this.multiBackgroundEffects,
      activeBackgroundEffects: resolvedEffects,
      auroraIntensity: auroraIntensity ?? this.auroraIntensity,
      rainIntensity: rainIntensity ?? this.rainIntensity,
      rainFog: rainFog ?? this.rainFog,
      sakuraIntensity: sakuraIntensity ?? this.sakuraIntensity,
      sakuraSpeed: sakuraSpeed ?? this.sakuraSpeed,
      sakuraWind: sakuraWind ?? this.sakuraWind,
      snowIntensity: snowIntensity ?? this.snowIntensity,
      snowSpeed: snowSpeed ?? this.snowSpeed,
      featherIntensity: featherIntensity ?? this.featherIntensity,
      featherSpeed: featherSpeed ?? this.featherSpeed,
      glassOpacity: glassOpacity ?? this.glassOpacity,
      glassMaterial: glassMaterial ?? this.glassMaterial,
      hideCardBorder: hideCardBorder ?? this.hideCardBorder,
      customAvatarPath: clearCustomAvatarPath
          ? null
          : (customAvatarPath ?? this.customAvatarPath),
      showAvatar: showAvatar ?? this.showAvatar,
      homeModuleOrder: homeModuleOrder ?? this.homeModuleOrder,
      hiddenHomeModules: hiddenHomeModules ?? this.hiddenHomeModules,
      horizontalSwipeMode: horizontalSwipeMode ?? this.horizontalSwipeMode,
      autoCollapseTopBar: autoCollapseTopBar ?? this.autoCollapseTopBar,
      hideListSearchBar: hideListSearchBar ?? this.hideListSearchBar,
      listImageOnlyMode: listImageOnlyMode ?? this.listImageOnlyMode,
      listImageOnlyColumns: listImageOnlyColumns ?? this.listImageOnlyColumns,
      listTabOrder: listTabOrder ?? this.listTabOrder,
      listSortField: listSortField ?? this.listSortField,
      listSortReverseMap: listSortReverseMap ?? this.listSortReverseMap,
      listDateDisplay: listDateDisplay ?? this.listDateDisplay,
      hideListLangPlat: hideListLangPlat ?? this.hideListLangPlat,
      hideDetailLangPlat: hideDetailLangPlat ?? this.hideDetailLangPlat,
      showDetailReviewsTab: showDetailReviewsTab ?? this.showDetailReviewsTab,
      showListReleaseDateAfterIcons:
          showListReleaseDateAfterIcons ?? this.showListReleaseDateAfterIcons,
      enableCustomCoverSize:
          enableCustomCoverSize ?? this.enableCustomCoverSize,
      coverSizeScale: coverSizeScale ?? this.coverSizeScale,
      tabletMode: tabletMode ?? this.tabletMode,
      vnCardColumns: vnCardColumns ?? this.vnCardColumns,
      translationEngine: translationEngine ?? this.translationEngine,
      autoTranslate: autoTranslate ?? this.autoTranslate,
    );
  }
}

/// State notifier that persists theme & layout settings via [SharedPreferences].
class ThemeNotifier extends StateNotifier<ThemeSettings> {
  ThemeNotifier(this._prefs) : super(_readInitial(_prefs));

  final SharedPreferences _prefs;

  static const _keySeed = 'theme_seed_color';
  static const _keyMode = 'theme_mode';
  static const _keyBg = 'theme_background';
  static const _keyBlur = 'theme_blur_nsfw';
  static const _keyCustomBg = 'theme_custom_bg_path';
  static const _keyCustomBgHistory = 'theme_custom_bg_history';
  static const _keyTitleDisplay = 'theme_title_display';
  static const _keyStartupPage = 'startup_page';
  static const _keyUseCustomSeed = 'theme_use_custom_seed';
  static const _keyAuroraFlow = 'theme_aurora_flow';
  static const _keyBackgroundEffect = 'theme_background_effect';
  static const _keyMultiBackgroundEffects = 'theme_multi_background_effects';
  static const _keyActiveBackgroundEffects = 'theme_active_background_effects';
  static const _keyAuroraIntensity = 'theme_aurora_intensity';
  static const _keyRainIntensity = 'theme_rain_intensity';
  static const _keyRainFog = 'theme_rain_fog';
  static const _keySakuraIntensity = 'theme_sakura_intensity';
  static const _keySakuraSpeed = 'theme_sakura_speed';
  static const _keySakuraWind = 'theme_sakura_wind';
  static const _keySnowIntensity = 'theme_snow_intensity';
  static const _keySnowSpeed = 'theme_snow_speed';
  static const _keyFeatherIntensity = 'theme_feather_intensity';
  static const _keyFeatherSpeed = 'theme_feather_speed';
  static const _keyGlassOpacity = 'theme_glass_opacity';
  static const _keyGlassMaterial = 'theme_glass_material';
  static const _keyHideCardBorder = 'theme_hide_card_border';
  static const _keyCustomAvatar = 'theme_custom_avatar_path';
  static const _keyShowAvatar = 'theme_show_avatar';
  static const _keyHomeModuleOrder = 'home_module_order';
  static const _keyHiddenHomeModules = 'hidden_home_modules';
  static const _keyHorizontalSwipeMode = 'horizontal_swipe_mode';
  static const _keyAutoCollapseTopBar = 'auto_collapse_top_bar';
  static const _keyHideListSearchBar = 'hide_list_search_bar';
  static const _keyListImageOnlyMode = 'list_image_only_mode';
  static const _keyListImageOnlyColumns = 'list_image_only_columns';
  static const _keyListTabOrder = 'list_tab_order';
  static const _keyListSortField = 'list_sort_field';
  static const _keyListSortReverseMap = 'list_sort_reverse_map';
  static const _keyListDateDisplay = 'list_date_display';
  static const _keyHideListLangPlat = 'hide_list_lang_plat';
  static const _keyHideDetailLangPlat = 'hide_detail_lang_plat';
  static const _keyShowDetailReviewsTab = 'show_detail_reviews_tab';
  static const _keyShowListReleaseDateAfterIcons =
      'show_list_release_date_after_icons';
  static const _keyEnableCustomCoverSize = 'enable_custom_cover_size';
  static const _keyCoverSizeScale = 'cover_size_scale';
  static const _keyTabletMode = 'tablet_mode';
  static const _keyVnCardColumns = 'vn_card_columns';
  static const _keyTranslationEngine = 'translation_engine';
  static const _keyAutoTranslate = 'auto_translate';

  static ThemeSettings _readInitial(SharedPreferences prefs) {
    final seed = prefs.getInt(_keySeed);
    final modeStr = prefs.getString(_keyMode);
    final bgId = prefs.getString(_keyBg);
    final blur = prefs.getBool(_keyBlur);
    final customBg = prefs.getString(_keyCustomBg);
    final rawCustomBgHistory = prefs.getStringList(_keyCustomBgHistory);
    final titleStr = prefs.getString(_keyTitleDisplay);
    final startupStr = prefs.getString(_keyStartupPage);
    final useCustomSeed = prefs.getBool(_keyUseCustomSeed);
    final auroraFlow = prefs.getBool(_keyAuroraFlow);
    final backgroundEffectStr = prefs.getString(_keyBackgroundEffect);
    final multiBackgroundEffects =
        prefs.getBool(_keyMultiBackgroundEffects) ?? false;
    final rawActiveEffects = prefs.getStringList(_keyActiveBackgroundEffects);
    final auroraIntensity = prefs.getDouble(_keyAuroraIntensity);
    final rainIntensity = prefs.getDouble(_keyRainIntensity);
    final rainFog = prefs.getDouble(_keyRainFog);
    final sakuraIntensity = prefs.getDouble(_keySakuraIntensity);
    final sakuraSpeed = prefs.getDouble(_keySakuraSpeed);
    final sakuraWind = prefs.getDouble(_keySakuraWind);
    final snowIntensity = prefs.getDouble(_keySnowIntensity);
    final snowSpeed = prefs.getDouble(_keySnowSpeed);
    final featherIntensity = prefs.getDouble(_keyFeatherIntensity);
    final featherSpeed = prefs.getDouble(_keyFeatherSpeed);
    final glassOpacity = prefs.getDouble(_keyGlassOpacity);
    final glassMaterialStr = prefs.getString(_keyGlassMaterial);
    final hideCardBorder = prefs.getBool(_keyHideCardBorder);
    final customAvatar = prefs.getString(_keyCustomAvatar);
    final showAvatar = prefs.getBool(_keyShowAvatar);
    final rawOrder = prefs.getStringList(_keyHomeModuleOrder);
    final rawHiddenHome = prefs.getStringList(_keyHiddenHomeModules);
    final swipeModeStr = prefs.getString(_keyHorizontalSwipeMode);
    final autoCollapse = prefs.getBool(_keyAutoCollapseTopBar);
    final hideListSearchBar = prefs.getBool(_keyHideListSearchBar);
    final listImageOnlyMode = prefs.getBool(_keyListImageOnlyMode);
    final listImageOnlyColumns = prefs.getInt(_keyListImageOnlyColumns);
    final rawListTabOrder = prefs.getStringList(_keyListTabOrder);
    final listSortField = prefs.getString(_keyListSortField);
    final listSortMapStr = prefs.getString(_keyListSortReverseMap);
    final listDateDisplayStr = prefs.getString(_keyListDateDisplay);
    final hideListLangPlat = prefs.getBool(_keyHideListLangPlat);
    final hideDetailLangPlat = prefs.getBool(_keyHideDetailLangPlat);
    final showDetailReviewsTab = prefs.getBool(_keyShowDetailReviewsTab);
    final showListReleaseDateAfterIcons =
        prefs.getBool(_keyShowListReleaseDateAfterIcons);
    final enableCustomCoverSize = prefs.getBool(_keyEnableCustomCoverSize);
    final coverSizeScale = prefs.getDouble(_keyCoverSizeScale);
    final tabletMode = prefs.getBool(_keyTabletMode);
    final vnCardColumns = prefs.getInt(_keyVnCardColumns);
    final translationEngineStr = prefs.getString(_keyTranslationEngine);
    final autoTranslate = prefs.getBool(_keyAutoTranslate);

    final Set<BackgroundEffect> resolvedEffects;
    if (rawActiveEffects != null) {
      final parsed = <BackgroundEffect>{};
      for (final key in rawActiveEffects) {
        final e = BackgroundEffect.tryFromKey(key);
        if (e != null && e.isConcrete) parsed.add(e);
      }
      if (!multiBackgroundEffects && parsed.length > 1) {
        resolvedEffects = {parsed.last};
      } else {
        resolvedEffects = Set<BackgroundEffect>.unmodifiable(parsed);
      }
    } else if (backgroundEffectStr != null) {
      final single = BackgroundEffect.fromKey(backgroundEffectStr);
      resolvedEffects = single.isConcrete
          ? Set<BackgroundEffect>.unmodifiable({single})
          : const <BackgroundEffect>{};
    } else {
      resolvedEffects = auroraFlow == false
          ? const <BackgroundEffect>{}
          : const {BackgroundEffect.aurora};
    }

    return ThemeSettings(
      seedColor: seed == null
          ? const Color(0xFF3B82F6)
          : Color(seed).withValues(alpha: 1.0),
      mode: switch (modeStr) {
        'dark' => ThemeMode.dark,
        'system' => ThemeMode.system,
        _ => ThemeMode.light,
      },
      backgroundId: (bgId == null || bgId == 'angel') ? 'none' : bgId,
      blurNsfw: blur ?? true,
      customBackgroundPath: customBg,
      customBackgroundHistory: _parseCustomBackgroundHistory(
        rawCustomBgHistory,
        customBg,
      ),
      titleDisplay: switch (titleStr) {
        'japanese' => TitleDisplayMode.japanese,
        'chinese' => TitleDisplayMode.chinese,
        _ => TitleDisplayMode.romanized,
      },
      startupPage: switch (startupStr) {
        'search' => StartupPage.search,
        'list' => StartupPage.list,
        'profile' => StartupPage.profile,
        _ => StartupPage.home,
      },
      useCustomSeedColor: useCustomSeed ?? false,
      multiBackgroundEffects: multiBackgroundEffects,
      activeBackgroundEffects: resolvedEffects,
      auroraIntensity: (auroraIntensity ?? 1.0).clamp(0.15, 1.0),
      rainIntensity: (rainIntensity ?? 0.62).clamp(0.15, 1.0),
      rainFog: (rainFog ?? 0.48).clamp(0.0, 1.0),
      sakuraIntensity: (sakuraIntensity ?? 0.62).clamp(0.15, 1.0),
      sakuraSpeed: (sakuraSpeed ?? 0.55).clamp(0.25, 1.0),
      sakuraWind: (sakuraWind ?? 0.42).clamp(-1.0, 1.0),
      snowIntensity: (snowIntensity ?? 0.65).clamp(0.15, 1.0),
      snowSpeed: (snowSpeed ?? 0.50).clamp(0.25, 1.0),
      featherIntensity: (featherIntensity ?? 0.45).clamp(0.15, 1.0),
      featherSpeed: (featherSpeed ?? 0.45).clamp(0.25, 1.0),
      glassOpacity: (glassOpacity ?? 0.54).clamp(0.0, 0.90),
      glassMaterial: switch (glassMaterialStr) {
        'tinted' => GlassMaterial.tinted,
        _ => GlassMaterial.frosted,
      },
      hideCardBorder: hideCardBorder ?? false,
      customAvatarPath: customAvatar,
      showAvatar: showAvatar ?? true,
      homeModuleOrder: _parseModuleOrder(rawOrder),
      hiddenHomeModules: _parseHiddenModules(rawHiddenHome),
      horizontalSwipeMode: swipeModeStr == 'mainPages'
          ? HorizontalSwipeMode.mainPages
          : HorizontalSwipeMode.innerTabs,
      autoCollapseTopBar: autoCollapse ?? false,
      hideListSearchBar: hideListSearchBar ?? false,
      listImageOnlyMode: listImageOnlyMode ?? false,
      listImageOnlyColumns:
          _normalizeListImageOnlyColumns(listImageOnlyColumns),
      listTabOrder: _parseListTabOrder(rawListTabOrder),
      listSortField: (listSortField == null || listSortField.isEmpty)
          ? 'vote'
          : listSortField,
      listSortReverseMap: _parseSortReverseMap(listSortMapStr),
      listDateDisplay: ListDateDisplay.fromKey(listDateDisplayStr),
      hideListLangPlat: hideListLangPlat ?? true,
      hideDetailLangPlat: hideDetailLangPlat ?? true,
      showDetailReviewsTab: showDetailReviewsTab ?? false,
      showListReleaseDateAfterIcons: showListReleaseDateAfterIcons ?? true,
      enableCustomCoverSize: enableCustomCoverSize ?? false,
      coverSizeScale: (coverSizeScale ?? 1.0).clamp(0.6, 2.5),
      tabletMode: tabletMode ?? false,
      vnCardColumns: _normalizeVnCardColumns(vnCardColumns),
      translationEngine: TranslationEngine.fromKey(translationEngineStr),
      autoTranslate: autoTranslate ?? false,
    );
  }

  static List<String> _parseCustomBackgroundHistory(
    List<String>? raw,
    String? activeCustomBg,
  ) {
    final result = <String>[];
    if (raw != null) {
      for (final path in raw) {
        if (path.isNotEmpty && !result.contains(path)) {
          result.add(path);
        }
      }
    }
    if (activeCustomBg != null &&
        activeCustomBg.isNotEmpty &&
        !result.contains(activeCustomBg)) {
      result.insert(0, activeCustomBg);
    }
    return List<String>.unmodifiable(result);
  }

  static int _normalizeVnCardColumns(int? value) {
    if (value == 2 || value == 4) return value!;
    return 1;
  }

  static int _normalizeListImageOnlyColumns(int? value) {
    if (value == 2 || value == 3 || value == 4) return value!;
    return 3;
  }

  static List<String> _parseListTabOrder(List<String>? raw) {
    final defaults = ListTabDef.defaultKeys;
    if (raw == null || raw.isEmpty) return defaults;
    final parsed = <String>[];
    for (final key in raw) {
      if (key.isNotEmpty && !parsed.contains(key)) {
        parsed.add(key);
      }
    }
    for (final key in defaults) {
      if (!parsed.contains(key)) parsed.add(key);
    }
    return parsed;
  }

  static Map<String, bool> _parseSortReverseMap(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      return {
        for (final entry in decoded.entries)
          if (entry.key is String && entry.value is bool)
            entry.key as String: entry.value as bool,
      };
    } catch (_) {
      return const {};
    }
  }

  static List<HomeModule> _parseModuleOrder(List<String>? raw) {
    if (raw == null || raw.isEmpty) return HomeModule.values;
    final parsed = <HomeModule>[];
    for (final id in raw) {
      final m = HomeModule.fromId(id);
      if (m != null && !parsed.contains(m)) {
        parsed.add(m);
      }
    }
    for (final m in HomeModule.values) {
      if (!parsed.contains(m)) parsed.add(m);
    }
    return parsed;
  }

  static Set<HomeModule> _parseHiddenModules(List<String>? raw) {
    if (raw == null || raw.isEmpty) return const {};
    final result = <HomeModule>{};
    for (final id in raw) {
      final m = HomeModule.fromId(id);
      if (m != null) result.add(m);
    }
    return result;
  }

  /// Picks a custom seed color.
  Future<void> setSeedColor(Color color) async {
    state = state.copyWith(seedColor: color, useCustomSeedColor: true);
    await _prefs.setInt(_keySeed, color.toARGB32());
    await _prefs.setBool(_keyUseCustomSeed, true);
  }

  /// Clears the manual seed color override and follows the background theme.
  Future<void> clearSeedColorOverride() async {
    final bgSeed = state.background.seedColor;
    state = state.copyWith(
      useCustomSeedColor: false,
      seedColor: bgSeed,
    );
    await _prefs.setBool(_keyUseCustomSeed, false);
    await _prefs.setInt(_keySeed, bgSeed.toARGB32());
  }

  Future<void> setMode(ThemeMode mode) async {
    state = state.copyWith(mode: mode);
    await _prefs.setString(
      _keyMode,
      StartupThemeSync.modeToKey(mode),
    );
    await StartupThemeSync.syncMode(mode);
  }

  Future<void> setBackground(String backgroundId) async {
    final bg = AppBackgrounds.byId(backgroundId);
    state = state.copyWith(
      backgroundId: backgroundId,
      seedColor: bg.seedColor,
      useCustomSeedColor: false,
    );
    await _prefs.setString(_keyBg, backgroundId);
    await _prefs.setInt(_keySeed, bg.seedColor.toARGB32());
    await _prefs.setBool(_keyUseCustomSeed, false);
  }

  /// Copies a user-picked background image into documents storage under a
  /// unique filename, records it in [ThemeSettings.customBackgroundHistory],
  /// and activates it as the current background.
  Future<void> setCustomBackground(
    File sourceFile, {
    Directory? targetDir,
  }) async {
    final dirPath = targetDir?.path ?? await AppBackgrounds.customBackgroundsDir();
    final dir = Directory(dirPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final ext = _ext(sourceFile.path);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    var destPath = '$dirPath/custom_bg_$stamp$ext';
    var suffix = 1;
    while (await File(destPath).exists()) {
      destPath = '$dirPath/custom_bg_${stamp}_$suffix$ext';
      suffix++;
    }
    await sourceFile.copy(destPath);
    final nextHistory = List<String>.unmodifiable([
      destPath,
      ...state.customBackgroundHistory.where((p) => p != destPath),
    ]);
    state = state.copyWith(
      backgroundId: 'custom',
      customBackgroundPath: destPath,
      customBackgroundHistory: nextHistory,
    );
    await _prefs.setString(_keyBg, 'custom');
    await _prefs.setString(_keyCustomBg, destPath);
    await _prefs.setStringList(_keyCustomBgHistory, nextHistory);
  }

  /// Switches the active background to a previously saved custom image [path]
  /// without disturbing the user's theme color override or history order.
  Future<void> selectCustomBackground(String path) async {
    if (path.isEmpty) return;
    final nextHistory = state.customBackgroundHistory.contains(path)
        ? state.customBackgroundHistory
        : List<String>.unmodifiable([path, ...state.customBackgroundHistory]);
    state = state.copyWith(
      backgroundId: 'custom',
      customBackgroundPath: path,
      customBackgroundHistory: nextHistory,
    );
    await _prefs.setString(_keyBg, 'custom');
    await _prefs.setString(_keyCustomBg, path);
    await _prefs.setStringList(_keyCustomBgHistory, nextHistory);
  }

  /// Removes a single saved custom background image record [path] and deletes
  /// its copied file on disk. If [path] is currently active, switches to the
  /// next remaining saved image, or falls back to the default background when
  /// no saved images remain.
  Future<void> removeCustomBackground(String path) async {
    if (path.isEmpty) return;
    final nextHistory = List<String>.unmodifiable(
      state.customBackgroundHistory.where((p) => p != path),
    );
    final wasActiveCustom =
        state.backgroundId == 'custom' && state.customBackgroundPath == path;
    final wasStoredCustom = state.customBackgroundPath == path;

    if (wasActiveCustom) {
      if (nextHistory.isNotEmpty) {
        final fallback = nextHistory.first;
        state = state.copyWith(
          backgroundId: 'custom',
          customBackgroundPath: fallback,
          customBackgroundHistory: nextHistory,
        );
        await _prefs.setString(_keyBg, 'custom');
        await _prefs.setString(_keyCustomBg, fallback);
      } else {
        state = state.copyWith(
          backgroundId: 'none',
          clearCustomBackgroundPath: true,
          customBackgroundHistory: nextHistory,
        );
        await _prefs.setString(_keyBg, 'none');
        await _prefs.remove(_keyCustomBg);
      }
    } else if (wasStoredCustom) {
      if (nextHistory.isNotEmpty) {
        final fallback = nextHistory.first;
        state = state.copyWith(
          customBackgroundPath: fallback,
          customBackgroundHistory: nextHistory,
        );
        await _prefs.setString(_keyCustomBg, fallback);
      } else {
        state = state.copyWith(
          clearCustomBackgroundPath: true,
          customBackgroundHistory: nextHistory,
        );
        await _prefs.remove(_keyCustomBg);
      }
    } else {
      state = state.copyWith(customBackgroundHistory: nextHistory);
    }

    await _prefs.setStringList(_keyCustomBgHistory, nextHistory);

    try {
      await FileImage(File(path)).evict();
    } catch (_) {}
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  /// Copies a user-picked avatar image into documents storage, removes any
  /// previous custom avatar file, and displays the new avatar.
  Future<void> setCustomAvatar(File sourceFile) async {
    final prevPath = state.customAvatarPath;
    final dir = await getApplicationDocumentsDirectory();
    final avatarDir = Directory('${dir.path}/avatars');
    if (!await avatarDir.exists()) {
      await avatarDir.create(recursive: true);
    }
    final destPath =
        '${avatarDir.path}/custom_avatar_${DateTime.now().millisecondsSinceEpoch}${_ext(sourceFile.path)}';
    await sourceFile.copy(destPath);
    state = state.copyWith(customAvatarPath: destPath, showAvatar: true);
    await _prefs.setString(_keyCustomAvatar, destPath);
    await _prefs.setBool(_keyShowAvatar, true);
    if (prevPath != null && prevPath.isNotEmpty && prevPath != destPath) {
      try {
        final old = File(prevPath);
        if (await old.exists()) await old.delete();
      } catch (_) {}
    }
  }

  Future<void> clearCustomAvatar() async {
    final prevPath = state.customAvatarPath;
    state = state.copyWith(clearCustomAvatarPath: true);
    await _prefs.remove(_keyCustomAvatar);
    if (prevPath != null && prevPath.isNotEmpty) {
      try {
        final old = File(prevPath);
        if (await old.exists()) await old.delete();
      } catch (_) {}
    }
  }

  Future<void> setShowAvatar(bool value) async {
    state = state.copyWith(showAvatar: value);
    await _prefs.setBool(_keyShowAvatar, value);
  }

  Future<void> setHomeModuleOrder(List<HomeModule> order) async {
    final normalized = _parseModuleOrder(order.map((e) => e.id).toList());
    state = state.copyWith(homeModuleOrder: normalized);
    await _prefs.setStringList(
      _keyHomeModuleOrder,
      normalized.map((e) => e.id).toList(),
    );
  }

  Future<void> setHiddenHomeModules(Set<HomeModule> hidden) async {
    final normalized = Set<HomeModule>.unmodifiable(hidden);
    state = state.copyWith(hiddenHomeModules: normalized);
    await _prefs.setStringList(
      _keyHiddenHomeModules,
      normalized.map((e) => e.id).toList(),
    );
  }

  Future<void> setHomeLayout(
    List<HomeModule> order,
    Set<HomeModule> hidden,
  ) async {
    final normalizedOrder = _parseModuleOrder(order.map((e) => e.id).toList());
    final normalizedHidden = Set<HomeModule>.unmodifiable(hidden);
    state = state.copyWith(
      homeModuleOrder: normalizedOrder,
      hiddenHomeModules: normalizedHidden,
    );
    await Future.wait([
      _prefs.setStringList(
        _keyHomeModuleOrder,
        normalizedOrder.map((e) => e.id).toList(),
      ),
      _prefs.setStringList(
        _keyHiddenHomeModules,
        normalizedHidden.map((e) => e.id).toList(),
      ),
    ]);
  }

  Future<void> resetHomeModuleOrder() async {
    state = state.copyWith(
      homeModuleOrder: HomeModule.values,
      hiddenHomeModules: const {},
    );
    await _prefs.remove(_keyHomeModuleOrder);
    await _prefs.remove(_keyHiddenHomeModules);
  }

  Future<void> setBlurNsfw(bool value) async {
    state = state.copyWith(blurNsfw: value);
    await _prefs.setBool(_keyBlur, value);
  }

  Future<void> setTitleDisplay(TitleDisplayMode mode) async {
    state = state.copyWith(titleDisplay: mode);
    await _prefs.setString(
      _keyTitleDisplay,
      switch (mode) {
        TitleDisplayMode.romanized => 'romanized',
        TitleDisplayMode.japanese => 'japanese',
        TitleDisplayMode.chinese => 'chinese',
      },
    );
  }

  Future<void> setStartupPage(StartupPage page) async {
    state = state.copyWith(startupPage: page);
    await _prefs.setString(_keyStartupPage, page.name);
  }

  Future<void> setAuroraFlow(bool value) async {
    await setBackgroundEffect(
      value ? BackgroundEffect.aurora : BackgroundEffect.none,
    );
  }

  Future<void> _persistActiveEffects(Set<BackgroundEffect> effects) async {
    final orderedKeys = [
      for (final e in BackgroundEffect.selectableEffects)
        if (effects.contains(e)) e.key,
    ];
    await _prefs.setStringList(_keyActiveBackgroundEffects, orderedKeys);
    await _prefs.setString(_keyBackgroundEffect, state.backgroundEffect.key);
    await _prefs.setBool(_keyAuroraFlow, state.auroraFlow);
  }

  Future<void> setBackgroundEffect(BackgroundEffect effect) async {
    final next = effect.isConcrete
        ? Set<BackgroundEffect>.unmodifiable({effect})
        : const <BackgroundEffect>{};
    state = state.copyWith(activeBackgroundEffects: next);
    await _persistActiveEffects(next);
  }

  Future<void> setMultiBackgroundEffects(bool enabled) async {
    if (!enabled && state.activeBackgroundEffects.length > 1) {
      final primary = state.backgroundEffect;
      final collapsed = primary.isConcrete
          ? Set<BackgroundEffect>.unmodifiable({primary})
          : const <BackgroundEffect>{};
      state = state.copyWith(
        multiBackgroundEffects: false,
        activeBackgroundEffects: collapsed,
      );
      await _prefs.setBool(_keyMultiBackgroundEffects, false);
      await _persistActiveEffects(collapsed);
      return;
    }
    state = state.copyWith(multiBackgroundEffects: enabled);
    await _prefs.setBool(_keyMultiBackgroundEffects, enabled);
  }

  Future<void> toggleBackgroundEffect(BackgroundEffect effect) async {
    if (!effect.isConcrete) {
      await setBackgroundEffect(BackgroundEffect.none);
      return;
    }
    if (!state.multiBackgroundEffects) {
      await setBackgroundEffect(effect);
      return;
    }
    final next = Set<BackgroundEffect>.from(state.activeBackgroundEffects);
    if (!next.add(effect)) {
      next.remove(effect);
    }
    final frozen = Set<BackgroundEffect>.unmodifiable(next);
    state = state.copyWith(activeBackgroundEffects: frozen);
    await _persistActiveEffects(frozen);
  }

  Future<void> setAuroraIntensity(double value, {bool persist = true}) async {
    final clamped = value.clamp(0.15, 1.0);
    state = state.copyWith(auroraIntensity: clamped);
    if (persist) {
      await _prefs.setDouble(_keyAuroraIntensity, clamped);
    }
  }

  Future<void> setRainIntensity(double value, {bool persist = true}) async {
    final clamped = value.clamp(0.15, 1.0);
    state = state.copyWith(rainIntensity: clamped);
    if (persist) {
      await _prefs.setDouble(_keyRainIntensity, clamped);
    }
  }

  Future<void> setRainFog(double value, {bool persist = true}) async {
    final clamped = value.clamp(0.0, 1.0);
    state = state.copyWith(rainFog: clamped);
    if (persist) {
      await _prefs.setDouble(_keyRainFog, clamped);
    }
  }

  Future<void> setSakuraIntensity(double value, {bool persist = true}) async {
    final clamped = value.clamp(0.15, 1.0);
    state = state.copyWith(sakuraIntensity: clamped);
    if (persist) {
      await _prefs.setDouble(_keySakuraIntensity, clamped);
    }
  }

  Future<void> setSakuraSpeed(double value, {bool persist = true}) async {
    final clamped = value.clamp(0.25, 1.0);
    state = state.copyWith(sakuraSpeed: clamped);
    if (persist) {
      await _prefs.setDouble(_keySakuraSpeed, clamped);
    }
  }

  Future<void> setSnowIntensity(double value, {bool persist = true}) async {
    final clamped = value.clamp(0.15, 1.0);
    state = state.copyWith(snowIntensity: clamped);
    if (persist) {
      await _prefs.setDouble(_keySnowIntensity, clamped);
    }
  }

  Future<void> setSnowSpeed(double value, {bool persist = true}) async {
    final clamped = value.clamp(0.25, 1.0);
    state = state.copyWith(snowSpeed: clamped);
    if (persist) {
      await _prefs.setDouble(_keySnowSpeed, clamped);
    }
  }

  Future<void> setFeatherIntensity(double value, {bool persist = true}) async {
    final clamped = value.clamp(0.15, 1.0);
    state = state.copyWith(featherIntensity: clamped);
    if (persist) {
      await _prefs.setDouble(_keyFeatherIntensity, clamped);
    }
  }

  Future<void> setFeatherSpeed(double value, {bool persist = true}) async {
    final clamped = value.clamp(0.25, 1.0);
    state = state.copyWith(featherSpeed: clamped);
    if (persist) {
      await _prefs.setDouble(_keyFeatherSpeed, clamped);
    }
  }

  Future<void> setSakuraWind(double value, {bool persist = true}) async {
    final clamped = value.clamp(-1.0, 1.0);
    state = state.copyWith(sakuraWind: clamped);
    if (persist) {
      await _prefs.setDouble(_keySakuraWind, clamped);
    }
  }

  Future<void> setGlassOpacity(double value, {bool persist = true}) async {
    final clamped = value.clamp(0.0, 0.90);
    state = state.copyWith(glassOpacity: clamped);
    if (persist) {
      await _prefs.setDouble(_keyGlassOpacity, clamped);
    }
  }

  Future<void> setGlassMaterial(GlassMaterial material) async {
    state = state.copyWith(glassMaterial: material);
    await _prefs.setString(_keyGlassMaterial, material.name);
  }

  Future<void> setHideCardBorder(bool value) async {
    state = state.copyWith(hideCardBorder: value);
    await _prefs.setBool(_keyHideCardBorder, value);
  }

  Future<void> setHorizontalSwipeMode(HorizontalSwipeMode mode) async {
    state = state.copyWith(horizontalSwipeMode: mode);
    await _prefs.setString(_keyHorizontalSwipeMode, mode.name);
  }

  Future<void> setAutoCollapseTopBar(bool value) async {
    state = state.copyWith(autoCollapseTopBar: value);
    await _prefs.setBool(_keyAutoCollapseTopBar, value);
  }

  Future<void> setHideListSearchBar(bool value) async {
    state = state.copyWith(hideListSearchBar: value);
    await _prefs.setBool(_keyHideListSearchBar, value);
  }

  Future<void> setListImageOnlyMode(bool value) async {
    state = state.copyWith(listImageOnlyMode: value);
    await _prefs.setBool(_keyListImageOnlyMode, value);
  }

  Future<void> setListImageOnlyColumns(int columns) async {
    final normalized = _normalizeListImageOnlyColumns(columns);
    state = state.copyWith(listImageOnlyColumns: normalized);
    await _prefs.setInt(_keyListImageOnlyColumns, normalized);
  }

  Future<void> setListTabOrder(List<String> order) async {
    final normalized = _parseListTabOrder(order);
    state = state.copyWith(listTabOrder: normalized);
    await _prefs.setStringList(_keyListTabOrder, normalized);
  }

  Future<void> resetListTabOrder() async {
    state = state.copyWith(listTabOrder: ListTabDef.defaultKeys);
    await _prefs.remove(_keyListTabOrder);
  }

  Future<void> setListSort(String field, {bool? reverse}) async {
    final nextMap = Map<String, bool>.from(state.listSortReverseMap);
    if (reverse != null) {
      nextMap[field] = reverse;
    }
    state = state.copyWith(
      listSortField: field,
      listSortReverseMap: nextMap,
    );
    await _prefs.setString(_keyListSortField, field);
    if (reverse != null) {
      await _prefs.setString(_keyListSortReverseMap, jsonEncode(nextMap));
    }
  }

  Future<void> setListSortDirection(String field, bool reverse) async {
    final nextMap = Map<String, bool>.from(state.listSortReverseMap)
      ..[field] = reverse;
    state = state.copyWith(listSortReverseMap: nextMap);
    await _prefs.setString(_keyListSortReverseMap, jsonEncode(nextMap));
  }

  Future<void> setListDateDisplay(ListDateDisplay mode) async {
    state = state.copyWith(listDateDisplay: mode);
    await _prefs.setString(_keyListDateDisplay, mode.key);
  }

  Future<void> setHideListLangPlat(bool value) async {
    state = state.copyWith(hideListLangPlat: value);
    await _prefs.setBool(_keyHideListLangPlat, value);
  }

  Future<void> setHideDetailLangPlat(bool value) async {
    state = state.copyWith(hideDetailLangPlat: value);
    await _prefs.setBool(_keyHideDetailLangPlat, value);
  }

  Future<void> setShowDetailReviewsTab(bool value) async {
    state = state.copyWith(showDetailReviewsTab: value);
    await _prefs.setBool(_keyShowDetailReviewsTab, value);
  }

  Future<void> setShowListReleaseDateAfterIcons(bool value) async {
    state = state.copyWith(showListReleaseDateAfterIcons: value);
    await _prefs.setBool(_keyShowListReleaseDateAfterIcons, value);
  }

  Future<void> setEnableCustomCoverSize(bool value) async {
    if (!value) {
      state = state.copyWith(
        enableCustomCoverSize: false,
        coverSizeScale: 1.0,
      );
      await _prefs.setBool(_keyEnableCustomCoverSize, false);
      await _prefs.setDouble(_keyCoverSizeScale, 1.0);
    } else {
      state = state.copyWith(enableCustomCoverSize: true);
      await _prefs.setBool(_keyEnableCustomCoverSize, true);
    }
  }

  Future<void> setCoverSizeScale(double value, {bool persist = true}) async {
    final clamped = value.clamp(0.6, 2.5);
    state = state.copyWith(coverSizeScale: clamped);
    if (persist) {
      await _prefs.setDouble(_keyCoverSizeScale, clamped);
    }
  }

  Future<void> setTabletMode(bool value) async {
    state = state.copyWith(tabletMode: value);
    await _prefs.setBool(_keyTabletMode, value);
  }

  Future<void> setVnCardColumns(int columns) async {
    final normalized = _normalizeVnCardColumns(columns);
    state = state.copyWith(vnCardColumns: normalized);
    await _prefs.setInt(_keyVnCardColumns, normalized);
  }

  Future<void> setTranslationEngine(TranslationEngine engine) async {
    state = state.copyWith(translationEngine: engine);
    await _prefs.setString(_keyTranslationEngine, engine.key);
  }

  Future<void> setAutoTranslate(bool value) async {
    state = state.copyWith(autoTranslate: value);
    await _prefs.setBool(_keyAutoTranslate, value);
  }

  String _ext(String path) {
    final slash = math.max(path.lastIndexOf('/'), path.lastIndexOf('\\'));
    final dot = path.lastIndexOf('.');
    if (dot > slash && dot < path.length - 1 && path.length - dot <= 10) {
      return path.substring(dot);
    }
    return '.jpg';
  }
}

final themeNotifierProvider =
    StateNotifierProvider<ThemeNotifier, ThemeSettings>((ref) {
  return ThemeNotifier(ref.watch(sharedPreferencesProvider));
});

/// Whether default automatic translation is enabled.
///
/// Safely falls back to `false` when [sharedPreferencesProvider] is not
/// overridden (for example in isolated widget tests).
final autoTranslateEnabledProvider = Provider<bool>((ref) {
  try {
    return ref.watch(themeNotifierProvider.select((s) => s.autoTranslate));
  } catch (_) {
    return false;
  }
});
