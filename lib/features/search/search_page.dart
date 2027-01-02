import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/endpoints/character_endpoint.dart';
import '../../core/api/endpoints/release_endpoint.dart';
import '../../core/api/endpoints/vn_endpoint.dart';
import '../../core/api/vndb_filter_helpers.dart';
import '../../core/i18n/vndb_zh.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/release.dart';
import '../../core/models/tag.dart';
import '../../core/models/trait.dart';
import '../../core/models/vn.dart';
import '../../core/providers/endpoints_provider.dart';
import '../../core/providers/theme_provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/title_resolver.dart';
import '../../widgets/async_value_widget.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/release_card.dart';
import '../../widgets/vn_card.dart';
import '../../widgets/vn_card_grid.dart';

/// 搜索目标类型。每种目标有独立的字段筛选与排序选项。
enum SearchTarget {
  vn('VN 作品', '/vn', Icons.book),
  character('角色', '/character', Icons.person),
  producer('制作商', '/producer', Icons.business),
  staff('制作人员', '/staff', Icons.people),
  release('发行版本', '/release', Icons.album),
  tag('标签', '/tag', Icons.label),
  trait('特质', '/trait', Icons.category);

  const SearchTarget(this.label, this.route, this.icon);
  final String label;
  final String route;
  final IconData icon;
}

/// 搜索页：可切换搜索目标，VN 与角色目标各自带完整高级筛选面板。
class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({
    super.key,
    this.initialTarget,
    this.initialDeveloperId,
    this.initialDeveloperName,
    this.initialQuery,
    this.standalone = false,
  });

  final SearchTarget? initialTarget;
  final String? initialDeveloperId;
  final String? initialDeveloperName;
  final String? initialQuery;
  final bool standalone;

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  late SearchTarget _target = widget.initialTarget ?? SearchTarget.vn;
  final _termController = TextEditingController();
  final _scrollController = ScrollController();

  final List<dynamic> _items = [];
  bool _hasMore = true;
  bool _loading = false;
  Object? _error;
  int _page = 1;
  int _epoch = 0;
  CancelToken? _cancelToken;
  Object? _activeFilters;
  String _activeTerm = '';
  bool _showAdvanced = false;
  final ValueNotifier<bool> _headerCollapsed = ValueNotifier<bool>(false);

  // ---- VN 高级筛选状态 ----
  String? _language;
  String? _platform;
  String? _releasedFrom;
  String? _releasedTo;
  double _minRating = 0;
  String _sort = 'searchrank';
  final _tagController = TextEditingController();
  final _devController = TextEditingController();
  final _releasedFromController = TextEditingController();
  final _releasedToController = TextEditingController();

  // ---- 角色高级筛选状态 ----
  String? _charRole; // main / primary / side / appears
  String? _charBlood; // a / b / ab / o
  String? _charSex; // m / f / b / n
  String? _charGender; // m / f / o / a
  String? _charCup; // AAA, AA, A-Z
  int? _charHeightMin;
  int? _charHeightMax;
  int? _charWeightMin;
  int? _charWeightMax;
  int? _charBustMin;
  int? _charWaistMin;
  int? _charHipsMin;
  int? _charAgeMin;
  int? _charAgeMax;
  int? _charBirthdayMonth; // 1-12
  int _charTraitSpoiler = 0;
  String _charSort = 'searchrank';
  final _traitController = TextEditingController(); // 如 i1
  final _seiyuuController = TextEditingController(); // 如 s81
  final _vnController = TextEditingController(); // 如 v17
  final _heightMinCtrl = TextEditingController();
  final _heightMaxCtrl = TextEditingController();
  final _weightMinCtrl = TextEditingController();
  final _weightMaxCtrl = TextEditingController();
  final _ageMinCtrl = TextEditingController();
  final _ageMaxCtrl = TextEditingController();
  final _bustMinCtrl = TextEditingController();
  final _waistMinCtrl = TextEditingController();
  final _hipsMinCtrl = TextEditingController();

  static const _languages = <_DropdownOption>[
    _DropdownOption(label: '全部', value: null),
    _DropdownOption(label: '英语', value: 'en'),
    _DropdownOption(label: '日语', value: 'ja'),
    _DropdownOption(label: '中文', value: 'zh'),
    _DropdownOption(label: '韩语', value: 'ko'),
    _DropdownOption(label: '法语', value: 'fr'),
    _DropdownOption(label: '德语', value: 'de'),
    _DropdownOption(label: '西班牙语', value: 'es'),
    _DropdownOption(label: '俄语', value: 'ru'),
    _DropdownOption(label: '意大利语', value: 'it'),
    _DropdownOption(label: '葡萄牙语', value: 'pt'),
  ];

  static const _platforms = <_DropdownOption>[
    _DropdownOption(label: '全部', value: null),
    _DropdownOption(label: 'Windows', value: 'win'),
    _DropdownOption(label: 'Linux', value: 'lin'),
    _DropdownOption(label: 'macOS', value: 'mac'),
    _DropdownOption(label: 'Android', value: 'and'),
    _DropdownOption(label: 'iOS', value: 'ios'),
    _DropdownOption(label: 'PC-98', value: 'p98'),
    _DropdownOption(label: 'PC-88', value: 'p88'),
    _DropdownOption(label: 'PS2', value: 'ps2'),
    _DropdownOption(label: 'PSP', value: 'psp'),
    _DropdownOption(label: 'PS Vita', value: 'psv'),
    _DropdownOption(label: 'PS3', value: 'ps3'),
    _DropdownOption(label: 'PS4', value: 'ps4'),
    _DropdownOption(label: 'PS5', value: 'ps5'),
    _DropdownOption(label: 'Nintendo Switch', value: 'swi'),
    _DropdownOption(label: 'Nintendo Switch 2', value: 'sw2'),
    _DropdownOption(label: 'Nintendo DS', value: 'nds'),
    _DropdownOption(label: 'Nintendo 3DS', value: 'n3d'),
    _DropdownOption(label: 'Wii', value: 'wii'),
    _DropdownOption(label: 'Wii U', value: 'wiu'),
    _DropdownOption(label: 'Xbox 360', value: 'xb3'),
    _DropdownOption(label: 'Xbox One', value: 'xbo'),
    _DropdownOption(label: 'Xbox X/S', value: 'xxs'),
    _DropdownOption(label: 'Web', value: 'web'),
    _DropdownOption(label: 'Other', value: 'oth'),
  ];

  static const _sorts = <_SortOption>[
    _SortOption(label: '搜索相关度', value: 'searchrank'),
    _SortOption(label: '贝叶斯评分', value: 'rating'),
    _SortOption(label: '投票数', value: 'votecount'),
    _SortOption(label: '发行日期', value: 'released'),
    _SortOption(label: '标题', value: 'title'),
    _SortOption(label: 'ID', value: 'id'),
  ];

  // 角色排序选项 (api 仅支持 id / name / searchrank)。
  static const _charSorts = <_SortOption>[
    _SortOption(label: '搜索相关度', value: 'searchrank'),
    _SortOption(label: '名字', value: 'name'),
    _SortOption(label: 'ID', value: 'id'),
  ];

  static const _charRoles = <_DropdownOption>[
    _DropdownOption(label: '全部', value: null),
    _DropdownOption(label: '主角', value: 'main'),
    _DropdownOption(label: '主要', value: 'primary'),
    _DropdownOption(label: '次要', value: 'side'),
    _DropdownOption(label: '客串', value: 'appears'),
  ];

  static const _charBloods = <_DropdownOption>[
    _DropdownOption(label: '全部', value: null),
    _DropdownOption(label: 'A', value: 'a'),
    _DropdownOption(label: 'B', value: 'b'),
    _DropdownOption(label: 'AB', value: 'ab'),
    _DropdownOption(label: 'O', value: 'o'),
  ];

  static const _charSexes = <_DropdownOption>[
    _DropdownOption(label: '全部', value: null),
    _DropdownOption(label: '男', value: 'm'),
    _DropdownOption(label: '女', value: 'f'),
    _DropdownOption(label: '双性', value: 'b'),
    _DropdownOption(label: '无性', value: 'n'),
  ];

  static const _charGenders = <_DropdownOption>[
    _DropdownOption(label: '全部', value: null),
    _DropdownOption(label: '男', value: 'm'),
    _DropdownOption(label: '女', value: 'f'),
    _DropdownOption(label: '非二元', value: 'o'),
    _DropdownOption(label: '模糊', value: 'a'),
  ];

  static final _charCups = <_DropdownOption>[
    const _DropdownOption(label: '全部', value: null),
    const _DropdownOption(label: 'AAA', value: 'AAA'),
    const _DropdownOption(label: 'AA', value: 'AA'),
    for (var c = 'A'.codeUnitAt(0); c <= 'Z'.codeUnitAt(0); c++)
      _DropdownOption(
          label: String.fromCharCode(c), value: String.fromCharCode(c)),
  ];

  static final _charBirthdayMonths = <_DropdownOption>[
    const _DropdownOption(label: '全部', value: null),
    for (var m = 1; m <= 12; m++)
      _DropdownOption(label: '$m 月', value: m),
  ];

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    if (widget.initialDeveloperId != null) {
      _target = SearchTarget.vn;
      _termController.clear();
      _devController.text = widget.initialDeveloperId!;
      _showAdvanced = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _runSearch();
      });
    } else if (widget.initialQuery != null &&
        widget.initialQuery!.trim().isNotEmpty) {
      _target = SearchTarget.vn;
      _termController.text = widget.initialQuery!.trim();
      _showAdvanced = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _runSearch();
      });
    }
  }

  @override
  void didUpdateWidget(covariant SearchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialDeveloperId != null &&
        widget.initialDeveloperId != oldWidget.initialDeveloperId) {
      _target = SearchTarget.vn;
      _termController.clear();
      _devController.text = widget.initialDeveloperId!;
      _showAdvanced = false;
      _runSearch();
    } else if (widget.initialQuery != null &&
        widget.initialQuery!.trim().isNotEmpty &&
        widget.initialQuery != oldWidget.initialQuery) {
      _target = SearchTarget.vn;
      _termController.text = widget.initialQuery!.trim();
      _showAdvanced = false;
      _runSearch();
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel('disposed');
    _headerCollapsed.dispose();
    _termController.dispose();
    _scrollController.dispose();
    _tagController.dispose();
    _devController.dispose();
    _releasedFromController.dispose();
    _releasedToController.dispose();
    _traitController.dispose();
    _seiyuuController.dispose();
    _vnController.dispose();
    _heightMinCtrl.dispose();
    _heightMaxCtrl.dispose();
    _weightMinCtrl.dispose();
    _weightMaxCtrl.dispose();
    _ageMinCtrl.dispose();
    _ageMaxCtrl.dispose();
    _bustMinCtrl.dispose();
    _waistMinCtrl.dispose();
    _hipsMinCtrl.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
            _scrollController.position.maxScrollExtent - 650 &&
        !_loading &&
        _hasMore &&
        _error == null) {
      _loadMore();
    }
  }

  /// 切换搜索目标并清空当前结果。
  void _switchTarget(SearchTarget target) {
    if (target == _target) return;
    _cancelToken?.cancel('target switched');
    _epoch++;
    _headerCollapsed.value = false;
    setState(() {
      _target = target;
      _items.clear();
      _hasMore = true;
      _loading = false;
      _error = null;
      _activeFilters = null;
      _activeTerm = '';
      _page = 1;
      _showAdvanced = false;
    });
  }

  /// 构建 VN 的高级筛选 filter 树。
  Object? _buildVnFilters() {
    final parts = <List<dynamic>>[];
    final term = _termController.text.trim();
    if (term.isNotEmpty) {
      parts.add(['search', '=', term]);
    }
    if (_language != null) {
      parts.add(VndbFilterHelpers.buildLanguageFilter(_language!));
    }
    if (_platform != null) {
      parts.add(VndbFilterHelpers.buildPlatformFilter(_platform!));
    }
    if (_releasedFrom != null && _releasedFrom!.isNotEmpty) {
      parts.add(['released', '>=', _releasedFrom!]);
    }
    if (_releasedTo != null && _releasedTo!.isNotEmpty) {
      parts.add(['released', '<=', _releasedTo!]);
    }
    if (_minRating > 0) {
      parts.add(['rating', '>=', (_minRating * 10).round()]);
    }
    final tagTerm = _tagController.text.trim();
    if (tagTerm.isNotEmpty) {
      parts.add(VndbFilterHelpers.buildTagFilter(tagTerm));
    }
    final devTerm = _devController.text.trim();
    if (devTerm.isNotEmpty) {
      parts.add(VndbFilterHelpers.buildDeveloperFilter(devTerm));
    }
    if (parts.isEmpty) return <Object>[];
    if (parts.length == 1) return parts.first;
    return ['and', ...parts];
  }

  /// 构建角色的高级筛选 filter 树。
  Object? _buildCharacterFilters() {
    final parts = <List<dynamic>>[];
    final term = _termController.text.trim();
    if (term.isNotEmpty) {
      parts.add(['search', '=', term]);
    }
    if (_charRole != null) parts.add(['role', '=', _charRole!]);
    if (_charBlood != null) parts.add(['blood_type', '=', _charBlood!]);
    if (_charSex != null) parts.add(['sex', '=', _charSex!]);
    if (_charGender != null) parts.add(['gender', '=', _charGender!]);
    if (_charCup != null) parts.add(['cup', '=', _charCup!]);
    if (_charHeightMin != null) parts.add(['height', '>=', _charHeightMin!]);
    if (_charHeightMax != null) parts.add(['height', '<=', _charHeightMax!]);
    if (_charWeightMin != null) parts.add(['weight', '>=', _charWeightMin!]);
    if (_charWeightMax != null) parts.add(['weight', '<=', _charWeightMax!]);
    if (_charBustMin != null) parts.add(['bust', '>=', _charBustMin!]);
    if (_charWaistMin != null) parts.add(['waist', '>=', _charWaistMin!]);
    if (_charHipsMin != null) parts.add(['hips', '>=', _charHipsMin!]);
    if (_charAgeMin != null) parts.add(['age', '>=', _charAgeMin!]);
    if (_charAgeMax != null) parts.add(['age', '<=', _charAgeMax!]);
    if (_charBirthdayMonth != null) {
      parts.add(['birthday', '=', [_charBirthdayMonth, 0]]);
    }
    final traitId = _traitController.text.trim();
    if (traitId.isNotEmpty) {
      parts.add([
        'trait',
        '=',
        [VndbZh.resolveTraitFilter(traitId), _charTraitSpoiler],
      ]);
    }
    final seiyuuId = _seiyuuController.text.trim();
    if (seiyuuId.isNotEmpty) {
      parts.add(VndbFilterHelpers.buildSeiyuuFilter(seiyuuId));
    }
    final vnId = _vnController.text.trim();
    if (vnId.isNotEmpty) {
      parts.add(VndbFilterHelpers.buildVnNestedFilter(vnId));
    }
    if (parts.isEmpty) return null;
    if (parts.length == 1) return parts.first;
    return ['and', ...parts];
  }

  bool get _hasVnAdvancedFilters =>
      _language != null ||
      _platform != null ||
      (_releasedFrom != null && _releasedFrom!.isNotEmpty) ||
      (_releasedTo != null && _releasedTo!.isNotEmpty) ||
      _minRating > 0 ||
      _tagController.text.trim().isNotEmpty ||
      _devController.text.trim().isNotEmpty;

  bool get _hasCharAdvancedFilters =>
      _charRole != null ||
      _charBlood != null ||
      _charSex != null ||
      _charGender != null ||
      _charCup != null ||
      _charHeightMin != null ||
      _charHeightMax != null ||
      _charWeightMin != null ||
      _charWeightMax != null ||
      _charBustMin != null ||
      _charWaistMin != null ||
      _charHipsMin != null ||
      _charAgeMin != null ||
      _charAgeMax != null ||
      _charBirthdayMonth != null ||
      _traitController.text.trim().isNotEmpty ||
      _seiyuuController.text.trim().isNotEmpty ||
      _vnController.text.trim().isNotEmpty;

  Future<void> _runSearch() async {
    _cancelToken?.cancel('new search');
    _epoch++;
    _activeTerm = _termController.text.trim();
    switch (_target) {
      case SearchTarget.vn:
        _activeFilters = _buildVnFilters();
        break;
      case SearchTarget.character:
        _activeFilters = _buildCharacterFilters();
        break;
      default:
        // 其它目标只把搜索词作为 filter。
        _activeFilters =
            _activeTerm.isEmpty ? null : ['search', '=', _activeTerm];
    }
    await _fetch(reset: true);
  }

  Future<void> _loadMore() async {
    if (_loading || !_hasMore) return;
    await _fetch(reset: false);
  }

  Future<void> _fetch({required bool reset}) async {
    final epoch = _epoch;
    final token = CancelToken();
    _cancelToken = token;
    final targetPage = reset ? 1 : _page + 1;
    setState(() {
      _loading = true;
      _error = null;
      if (reset) {
        _items.clear();
        _page = 1;
        _hasMore = true;
      }
    });
    try {
      final dynamic result =
          await _runQuery(page: targetPage, cancelToken: token);
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _items.addAll(result.results as List);
        _page = targetPage;
        _hasMore = result.more as bool;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || epoch != _epoch) return;
      if (e is DioException && e.type == DioExceptionType.cancel) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  /// Dispatches the query to the endpoint matching the current [_target].
  Future<dynamic> _runQuery({
    required int page,
    bool compactFilters = false,
    CancelToken? cancelToken,
  }) async {
    final filters = _activeFilters;
    switch (_target) {
      case SearchTarget.vn:
        return ref.read(vnEndpointProvider).query(
              filters: filters,
              fields: VnEndpoint.listFields,
              sort: _sort,
              reverse: _sort == 'rating' ||
                  _sort == 'votecount' ||
                  _sort == 'released' ||
                  _sort == 'id',
              results: 20,
              page: page,
              compactFilters: compactFilters,
              normalizedFilters: compactFilters,
              cancelToken: cancelToken,
            );
      case SearchTarget.character:
        return ref.read(characterEndpointProvider).query(
              filters: filters,
              fields: CharacterEndpoint.listFields,
              sort: _charSort,
              results: 20,
              page: page,
              cancelToken: cancelToken,
            );
      case SearchTarget.producer:
        return ref.read(producerEndpointProvider).query(
              filters: filters,
              fields: 'name, original, lang, type',
              sort: 'searchrank',
              results: 20,
              page: page,
              cancelToken: cancelToken,
            );
      case SearchTarget.staff:
        // 始终带 ismain=1 去重别名。
        final f = filters == null
            ? ['ismain', '=', 1]
            : (filters is List && filters.isNotEmpty && filters.first == 'and'
                ? ['and', ...filters.sublist(1), ['ismain', '=', 1]]
                : ['and', filters, ['ismain', '=', 1]]);
        return ref.read(staffEndpointProvider).query(
              filters: f,
              fields: 'aid, ismain, name, original, lang, gender',
              sort: 'searchrank',
              results: 20,
              page: page,
              cancelToken: cancelToken,
            );
      case SearchTarget.release:
        return ref.read(releaseEndpointProvider).query(
              filters: filters,
              fields: ReleaseEndpoint.listFields,
              sort: 'searchrank',
              results: 20,
              page: page,
              cancelToken: cancelToken,
            );
      case SearchTarget.tag:
        return ref.read(tagEndpointProvider).search(
              _activeTerm,
              page: page,
              results: 20,
              fields: 'name, category, vn_count, searchable',
              cancelToken: cancelToken,
            );
      case SearchTarget.trait:
        return ref.read(traitEndpointProvider).search(
              _activeTerm,
              page: page,
              results: 20,
              fields:
                  'name, group_id, group_name, char_count, searchable, sexual',
              cancelToken: cancelToken,
            );
    }
  }

  void _resetVnFilters() {
    setState(() {
      _language = null;
      _platform = null;
      _releasedFrom = null;
      _releasedTo = null;
      _minRating = 0;
      _tagController.clear();
      _devController.clear();
      _releasedFromController.clear();
      _releasedToController.clear();
    });
  }

  void _resetCharFilters() {
    setState(() {
      _charRole = null;
      _charBlood = null;
      _charSex = null;
      _charGender = null;
      _charCup = null;
      _charHeightMin = null;
      _charHeightMax = null;
      _charWeightMin = null;
      _charWeightMax = null;
      _charBustMin = null;
      _charWaistMin = null;
      _charHipsMin = null;
      _charAgeMin = null;
      _charAgeMax = null;
      _charBirthdayMonth = null;
      _charTraitSpoiler = 0;
      _traitController.clear();
      _seiyuuController.clear();
      _vnController.clear();
      _heightMinCtrl.clear();
      _heightMaxCtrl.clear();
      _weightMinCtrl.clear();
      _weightMaxCtrl.clear();
      _ageMinCtrl.clear();
      _ageMaxCtrl.clear();
      _bustMinCtrl.clear();
      _waistMinCtrl.clear();
      _hipsMinCtrl.clear();
    });
  }

  bool _targetHasAdvanced() =>
      _target == SearchTarget.vn || _target == SearchTarget.character;

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);
    final prefs = ref.watch(
      themeNotifierProvider.select(
        (s) => (s.auroraFlow, s.autoCollapseTopBar, s.effectiveVnCardColumns),
      ),
    );
    final auroraFlow = prefs.$1;
    final autoCollapse = prefs.$2;
    final columns = prefs.$3;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.tr('search')),
        actions: [
          IconButton(
            icon: const Icon(Icons.image_search_rounded),
            tooltip: l10n.tr('imageSearch'),
            onPressed: () => context.push('/image-search'),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          ValueListenableBuilder<bool>(
            valueListenable: _headerCollapsed,
            builder: (context, isCollapsed, child) => CollapsibleHeader(
              collapsed: autoCollapse && isCollapsed && !_showAdvanced,
              child: child!,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              // Paint the search pill before the target selector above it so
              // the upward rainbow glow stays on the background behind the
              // category chips while keeping identical top-to-bottom layout.
              verticalDirection: VerticalDirection.up,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                  child: GeminiGlowPill(
                    animate: auroraFlow,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                    child: Row(
                      children: [
                        if (_targetHasAdvanced())
                          InkWell(
                            borderRadius: BorderRadius.circular(999),
                            onTap: () =>
                                setState(() => _showAdvanced = !_showAdvanced),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: _showAdvanced
                                    ? scheme.primary
                                    : glass.pillBg,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    _showAdvanced
                                        ? Icons.expand_less_rounded
                                        : Icons.tune_rounded,
                                    size: 15,
                                    color: _showAdvanced
                                        ? scheme.onPrimary
                                        : scheme.primary,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    '筛选',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: _showAdvanced
                                          ? scheme.onPrimary
                                          : scheme.primary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        else
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Icon(Icons.auto_awesome,
                                size: 18, color: scheme.primary),
                          ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: _termController,
                            style: const TextStyle(fontSize: 14),
                            decoration: InputDecoration(
                              hintText: _searchHint(),
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                              isDense: true,
                              contentPadding:
                                  const EdgeInsets.symmetric(vertical: 9),
                            ),
                            textInputAction: TextInputAction.search,
                            onSubmitted: (_) => _runSearch(),
                          ),
                        ),
                        ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _termController,
                          builder: (context, value, _) {
                            if (value.text.isEmpty) {
                              return const SizedBox.shrink();
                            }
                            return IconButton(
                              icon: const Icon(Icons.close_rounded, size: 18),
                              tooltip: '清空',
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints.tightFor(
                                width: 34,
                                height: 34,
                              ),
                              style: IconButton.styleFrom(
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: () {
                                _cancelToken?.cancel('cleared');
                                _epoch++;
                                _termController.clear();
                                setState(() {
                                  _items.clear();
                                  _loading = false;
                                  _page = 1;
                                  _hasMore = true;
                                  _error = null;
                                  _activeFilters = null;
                                  _activeTerm = '';
                                });
                              },
                            );
                          },
                        ),
                        IconButton(
                          icon: Icon(Icons.search_rounded,
                              size: 20, color: scheme.primary),
                          tooltip: '搜索',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(
                            width: 34,
                            height: 34,
                          ),
                          style: IconButton.styleFrom(
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: _runSearch,
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: _buildTargetSelector(),
                ),
              ],
            ),
          ),
          if (_showAdvanced && _target == SearchTarget.vn)
            Flexible(child: _buildVnAdvancedFilters()),
          if (_showAdvanced && _target == SearchTarget.character)
            Flexible(child: _buildCharacterAdvancedFilters()),
          Expanded(
            child: NotificationListener<ScrollNotification>(
              onNotification: (n) {
                final next = resolveHeaderCollapsedOnScroll(
                  n,
                  currentCollapsed: _headerCollapsed.value,
                  autoCollapse: autoCollapse,
                );
                if (next != null && next != _headerCollapsed.value) {
                  _headerCollapsed.value = next;
                }
                return false;
              },
              child: _buildList(columns),
            ),
          ),
        ],
      ),
    );
  }

  String _searchHint() {
    switch (_target) {
      case SearchTarget.vn:
        return '搜索 VN 标题、别名、发行版本…';
      case SearchTarget.character:
        return '搜索角色名、别名…';
      case SearchTarget.producer:
        return '搜索制作商名称…';
      case SearchTarget.staff:
        return '搜索制作人员名、别名…';
      case SearchTarget.release:
        return '搜索发行版本标题…';
      case SearchTarget.tag:
        return '搜索标签（支持中/英文或 g ID）…';
      case SearchTarget.trait:
        return '搜索特质（支持中/英文或 i ID）…';
    }
  }

  Widget _buildTargetSelector() {
    return SlidingPillTabStrip(
      items: [
        for (final t in SearchTarget.values)
          SlidingPillTabItem(label: t.label, icon: t.icon),
      ],
      selectedIndex: SearchTarget.values.indexOf(_target),
      onSelected: (i) => _switchTarget(SearchTarget.values[i]),
    );
  }

  Widget _buildVnAdvancedFilters() {
    return GlassCard(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      borderRadius: 24,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('高级筛选',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                const Spacer(),
                TextButton.icon(
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('重置'),
                  onPressed: _resetVnFilters,
                ),
              ],
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String?>(
              value: _language,
              decoration: const InputDecoration(
                labelText: '语言',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              items: _languages
                  .map((e) => DropdownMenuItem<String?>(
                        value: e.value,
                        child: Text(e.label),
                      ))
                  .toList(),
              onChanged: (v) => setState(() => _language = v),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String?>(
              value: _platform,
              decoration: const InputDecoration(
                labelText: '平台',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              items: _platforms
                  .map((e) => DropdownMenuItem<String?>(
                        value: e.value,
                        child: Text(e.label),
                      ))
                  .toList(),
              onChanged: (v) => setState(() => _platform = v),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _releasedFromController,
                    decoration: const InputDecoration(
                      labelText: '发行起 (YYYY)',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    keyboardType: TextInputType.number,
                    onChanged: (v) => _releasedFrom =
                        v.trim().isEmpty ? null : v.trim(),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _releasedToController,
                    decoration: const InputDecoration(
                      labelText: '发行止 (YYYY)',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    keyboardType: TextInputType.number,
                    onChanged: (v) => _releasedTo =
                        v.trim().isEmpty ? null : v.trim(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text('最低贝叶斯评分: ${(_minRating * 10).round()}'),
            Slider(
              value: _minRating,
              min: 0,
              max: 10,
              divisions: 9,
              label: '${(_minRating * 10).round()}',
              onChanged: (v) => setState(() => _minRating = v),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _tagController,
              decoration: const InputDecoration(
                labelText: '标签 ID 或中文名 (如 g1 或 傲娇)',
                isDense: true,
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.label),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _devController,
              decoration: const InputDecoration(
                labelText: '开发商 ID 或名称 (如 p1)',
                isDense: true,
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.business),
              ),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              value: _sort,
              decoration: const InputDecoration(
                labelText: '排序',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              items: _sorts
                  .map((e) => DropdownMenuItem<String>(
                        value: e.value,
                        child: Text(e.label),
                      ))
                  .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _sort = v);
              },
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                icon: const Icon(Icons.search),
                label: const Text('搜索'),
                onPressed: _runSearch,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCharacterAdvancedFilters() {
    return GlassCard(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      borderRadius: 24,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('角色高级筛选',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                const Spacer(),
                TextButton.icon(
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('重置'),
                  onPressed: _resetCharFilters,
                ),
              ],
            ),
            const SizedBox(height: 8),
            _charDropdown('角色类型', _charRole, _charRoles,
                (v) => setState(() => _charRole = v)),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _charDropdown('血型', _charBlood, _charBloods,
                      (v) => setState(() => _charBlood = v)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _charDropdown('生理性别', _charSex, _charSexes,
                      (v) => setState(() => _charSex = v)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _charDropdown('性别认同', _charGender, _charGenders,
                      (v) => setState(() => _charGender = v)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _charDropdown('罩杯', _charCup, _charCups,
                      (v) => setState(() => _charCup = v)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            _charDropdown('生日月份', _charBirthdayMonth, _charBirthdayMonths,
                (v) => setState(() => _charBirthdayMonth = v)),
            const SizedBox(height: 8),
            _rangeRow(
              '身高 (cm)',
              _heightMinCtrl,
              _heightMaxCtrl,
              (v) => _charHeightMin = v,
              (v) => _charHeightMax = v,
            ),
            const SizedBox(height: 8),
            _rangeRow(
              '体重 (kg)',
              _weightMinCtrl,
              _weightMaxCtrl,
              (v) => _charWeightMin = v,
              (v) => _charWeightMax = v,
            ),
            const SizedBox(height: 8),
            _rangeRow(
              '年龄',
              _ageMinCtrl,
              _ageMaxCtrl,
              (v) => _charAgeMin = v,
              (v) => _charAgeMax = v,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _numField(
                      '胸围 ≥', _bustMinCtrl, (v) => _charBustMin = v),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _numField(
                      '腰围 ≥', _waistMinCtrl, (v) => _charWaistMin = v),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _numField(
                      '臀围 ≥', _hipsMinCtrl, (v) => _charHipsMin = v),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _traitController,
              decoration: const InputDecoration(
                labelText: '特质 ID 或中文名 (如 i10 或 红发)',
                isDense: true,
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.category),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const Text('特质剧透级别: '),
                Expanded(
                  child: Slider(
                    value: _charTraitSpoiler.toDouble(),
                    min: 0,
                    max: 2,
                    divisions: 2,
                    label: ['无', '轻度', '重度'][_charTraitSpoiler],
                    onChanged: (v) =>
                        setState(() => _charTraitSpoiler = v.round()),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _seiyuuController,
              decoration: const InputDecoration(
                labelText: '配音演员 ID (如 s81)',
                isDense: true,
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.mic),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _vnController,
              decoration: const InputDecoration(
                labelText: '关联 VN ID (如 v17)',
                isDense: true,
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.book),
              ),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              value: _charSort,
              decoration: const InputDecoration(
                labelText: '排序',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              items: _charSorts
                  .map((e) => DropdownMenuItem<String>(
                        value: e.value,
                        child: Text(e.label),
                      ))
                  .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _charSort = v);
              },
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                icon: const Icon(Icons.search),
                label: const Text('搜索'),
                onPressed: _runSearch,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _charDropdown(
    String label,
    dynamic value,
    List<_DropdownOption> options,
    ValueChanged<dynamic> onChanged,
  ) {
    return DropdownButtonFormField<dynamic>(
      value: value,
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        border: const OutlineInputBorder(),
      ),
      items: options
          .map((e) => DropdownMenuItem<dynamic>(
                value: e.value,
                child: Text(e.label),
              ))
          .toList(),
      onChanged: onChanged,
    );
  }

  Widget _numField(
    String label,
    TextEditingController controller,
    ValueChanged<int?> onChanged,
  ) {
    return TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        border: const OutlineInputBorder(),
      ),
      onChanged: (v) {
        final trimmed = v.trim();
        onChanged(trimmed.isEmpty ? null : int.tryParse(trimmed));
      },
    );
  }

  Widget _rangeRow(
    String label,
    TextEditingController minCtrl,
    TextEditingController maxCtrl,
    ValueChanged<int?> onMin,
    ValueChanged<int?> onMax,
  ) {
    return Row(
      children: [
        Expanded(
          child: _numField('$label ≥', minCtrl, onMin),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _numField('$label ≤', maxCtrl, onMax),
        ),
      ],
    );
  }

  Widget _buildList(int columns) {
    if (_items.isEmpty && !_loading && _error == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.search, size: 56),
            const SizedBox(height: 12),
            Text('输入关键词开始搜索',
                style: Theme.of(context).textTheme.bodyMedium),
            if (_targetHasAdvanced() &&
                ((_target == SearchTarget.vn && _hasVnAdvancedFilters) ||
                    (_target == SearchTarget.character &&
                        _hasCharAdvancedFilters))) ...[
              const SizedBox(height: 8),
              Text('已有高级筛选条件',
                  style: Theme.of(context).textTheme.bodySmall),
            ],
          ],
        ),
      );
    }
    if (_error != null && _items.isEmpty) {
      return VndbErrorView(
        error: _error!,
        onRetry: _runSearch,
      );
    }
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final bottomPad = bottomInset + (widget.standalone ? 24 : 104);
    if (_target == SearchTarget.vn) {
      return VnCardGridList(
        controller: _scrollController,
        scrollCacheExtent: const ScrollCacheExtent.pixels(600),
        padding: EdgeInsets.only(top: 4, bottom: bottomPad),
        itemCount: _items.length,
        columns: columns,
        hasMore: _hasMore,
        errorText: _error != null ? '加载更多失败，请重试' : null,
        onRetryMore: _loadMore,
        itemBuilder: (context, i) {
          final vn = _items[i] as Vn;
          return VnCard(
            vn: vn,
            compactGrid: columns > 1,
            onTap: () => context.push('/vn/${vn.id}'),
          );
        },
      );
    }
    final showFooter = _hasMore || _loading || _error != null;
    return ListView.builder(
      controller: _scrollController,
      scrollCacheExtent: const ScrollCacheExtent.pixels(600),
      padding: EdgeInsets.only(top: 4, bottom: bottomPad),
      itemCount: _items.length + (showFooter ? 1 : 0),
      itemBuilder: (context, i) {
        if (i >= _items.length) {
          if (_error != null) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: FilledButton.tonalIcon(
                  onPressed: _loadMore,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('加载失败，点击重试'),
                ),
              ),
            );
          }
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        return _buildResultTile(_items[i]);
      },
    );
  }

  /// Builds a result tile appropriate for the current search target.
  Widget _buildResultTile(dynamic item) {
    switch (_target) {
      case SearchTarget.vn:
        final vn = item as Vn;
        return VnCard(
          vn: vn,
          onTap: () => context.push('/vn/${vn.id}'),
        );
      case SearchTarget.character:
        return _GenericResultTile(
          leading: item.image?.url != null
              ? ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: CachedNetworkImage(
                    imageUrl: item.image!.url!,
                    width: 48,
                    height: 64,
                    memCacheWidth: 144,
                    filterQuality: FilterQuality.medium,
                    fadeInDuration: const Duration(milliseconds: 120),
                    fit: BoxFit.cover,
                    errorWidget: (_, __, ___) => Container(
                      width: 48,
                      height: 64,
                      color: Theme.of(context).colorScheme.surface,
                      child: const Icon(Icons.person, size: 20),
                    ),
                  ),
                )
              : null,
          title: item.name ?? '',
          subtitle: [
            if (item.original != null) item.original,
            if (item.vns != null && item.vns.isNotEmpty)
              TitleResolver.resolveTitles(
                title: item.vns.first.title as String? ?? '',
                alttitle: item.vns.first.alttitle as String?,
                titles: (item.vns.first.titles as List<VnTitle>?) ?? const [],
                mode: ref.watch(
                  themeNotifierProvider.select((s) => s.titleDisplay),
                ),
              ),
          ].join(' · '),
          onTap: () => context.push('/character/${item.id}'),
        );
      case SearchTarget.producer:
        final pName = (item.name as String?)?.trim() ?? '';
        return _GenericResultTile(
          leading: CircleAvatar(
            child: Text(pName.isNotEmpty ? pName.substring(0, 1) : '?'),
          ),
          title: item.name ?? '',
          subtitle: [
            if (item.original != null) item.original,
            if (item.lang != null) item.lang,
            _producerTypeLabel(item.type),
          ].join(' · '),
          onTap: () => context.push('/producer/${item.id}'),
        );
      case SearchTarget.staff:
        return _GenericResultTile(
          leading: const CircleAvatar(child: Icon(Icons.person)),
          title: item.name ?? '',
          subtitle: [
            if (item.original != null) item.original,
            if (item.lang != null) item.lang,
            if (item.gender != null) item.gender,
          ].join(' · '),
          onTap: () => context.push('/staff/${item.id}'),
        );
      case SearchTarget.release:
        final release = item as Release;
        return ReleaseListCard(
          release: release,
          onTap: () => context.push('/release/${release.id}'),
        );
      case SearchTarget.tag:
        final tag = item as Tag;
        return _GenericResultTile(
          leading: const CircleAvatar(child: Icon(Icons.label)),
          title: VndbZh.tagTitle(tag.id, tag.name),
          subtitle: [
            VndbZh.tagCategory(tag.category),
            '${tag.vnCount} VN',
          ].join(' · '),
          onTap: () => context.push('/tag/${tag.id}'),
        );
      case SearchTarget.trait:
        final trait = item as Trait;
        return _GenericResultTile(
          leading: const CircleAvatar(child: Icon(Icons.category)),
          title: VndbZh.traitTitle(trait.id, trait.name),
          subtitle: [
            if (trait.groupName != null && trait.groupName!.isNotEmpty)
              VndbZh.traitGroup(trait.groupName),
            '${trait.charCount} 角色',
            if (trait.sexual) '色情',
          ].join(' · '),
          onTap: () => context.push('/trait/${trait.id}'),
        );
    }
  }

  String _producerTypeLabel(String? type) {
    switch (type) {
      case 'co':
        return '公司';
      case 'in':
        return '个人';
      case 'ng':
        return '业余组';
      default:
        return '';
    }
  }
}

/// A generic frosted-glass list tile used for non-VN search results.
class _GenericResultTile extends StatelessWidget {
  const _GenericResultTile({
    this.leading,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final Widget? leading;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final glass = AppGlassTheme.of(context);
    return GlassCard(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      borderRadius: 20,
      enableBlur: false,
      onTap: onTap,
      child: ListTile(
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        leading: leading ??
            CircleAvatar(
              backgroundColor: glass.pillBg,
              child: Icon(Icons.tag,
                  color: Theme.of(context).colorScheme.primary),
            ),
        title: Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: subtitle.isEmpty
            ? null
            : Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
        trailing: const Icon(Icons.chevron_right_rounded),
      ),
    );
  }
}

class _DropdownOption {
  const _DropdownOption({required this.label, required this.value});
  final String label;
  final dynamic value;
}

class _SortOption {
  const _SortOption({required this.label, required this.value});
  final String label;
  final String value;
}
