import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/vndb_filter_helpers.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/list_entry.dart';
import '../../core/providers/auth_provider.dart';
import '../../core/providers/detail_providers.dart';
import '../../core/providers/endpoints_provider.dart';
import '../../core/providers/theme_provider.dart';
import '../../core/services/friend_service.dart';
import '../../core/services/local_list_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/title_resolver.dart';
import '../../widgets/async_value_widget.dart';
import '../../widgets/avatar_picker_sheet.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/section_header.dart';
import '../../widgets/vn_card_grid.dart';
import '../../widgets/vndb_icons.dart';
import '../../widgets/silent_pull_to_refresh.dart';
import '../vn_detail/list_edit_dialog.dart';

/// A tabbed view of the user's VN list. The top bar shows all available
/// labels (Playing, Finished, Stalled, Dropped, Wishlist, Voted, Blacklist,
/// plus any custom labels) fetched from the API.
class UserListPage extends ConsumerStatefulWidget {
  const UserListPage({
    super.key,
    this.initialTab,
    this.standalone = false,
  });

  /// `'votes'`, `'wishlist'`, `'playing'`, `'finished'`, `'stalled'`,
  /// `'dropped'`, `'blacklist'` or null (all).
  final String? initialTab;

  /// True when pushed as a standalone secondary page outside [HomeShell]
  /// without the floating bottom navigation bar.
  final bool standalone;

  @override
  ConsumerState<UserListPage> createState() => _UserListPageState();
}

class _UserListPageState extends ConsumerState<UserListPage> {
  final ValueNotifier<bool> _headerCollapsed = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _headerCollapsed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isAuthenticated =
        ref.watch(authNotifierProvider.select((s) => s.isAuthenticated));
    final l10n = ref.watch(l10nProvider);
    final prefs = ref.watch(
      themeNotifierProvider.select(
        (s) => (s.listTabOrder, s.autoCollapseTopBar, s.horizontalSwipeMode),
      ),
    );
    final listTabOrder = prefs.$1;
    final autoCollapseTopBar = prefs.$2;
    final horizontalSwipeMode = prefs.$3;
    final isGuest = !isAuthenticated;
    final localTotalCount =
        ref.watch(localListServiceProvider.select((s) => s.totalCount));
    if (isGuest && localTotalCount == 0) {
      final scheme = Theme.of(context).colorScheme;
      final bottomInset = MediaQuery.paddingOf(context).bottom;
      return Scaffold(
        appBar: AppBar(
          title: Text(l10n.tr('myList')),
          actions: [
            IconButton(
              icon: Icon(Icons.import_export_rounded,
                  size: 22, color: scheme.onSurface),
              onPressed: () => context.push('/list-backup'),
              tooltip: '导入 / 导出 XML',
            ),
            const SizedBox(width: 6),
          ],
        ),
        body: ListView(
          padding: EdgeInsets.fromLTRB(
            12,
            16,
            12,
            bottomInset + (widget.standalone ? 24 : 104),
          ),
          children: [
            GlassCard(
              padding: const EdgeInsets.all(22),
              child: Column(
                children: [
                  ScallopedBadge(
                    size: 62,
                    child: Icon(
                      Icons.bookmarks_rounded,
                      size: 28,
                      color: scheme.onPrimary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    '个人列表与本地收藏',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '无需登录也可保存游戏到本地、记录评分/游玩时长并导出 VNDB 标准 XML；登录 API Token 后可同步云端列表。',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: () => context.push('/list-backup'),
                        icon: const Icon(Icons.file_upload_outlined, size: 18),
                        label: const Text('导入 VNDB XML'),
                      ),
                      FilledButton.icon(
                        onPressed: () => context.push('/login'),
                        icon: const Icon(Icons.login_rounded, size: 18),
                        label: Text(l10n.tr('signIn')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SectionHeader(title: '本地功能', icon: Icons.folder_open_rounded),
            GlassGroupCard(
              children: [
                ListTile(
                  leading: const Icon(Icons.import_export_rounded),
                  title: const Text('列表导入 / 导出 (XML)'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/list-backup'),
                ),
                ListTile(
                  leading: const Icon(Icons.history_rounded),
                  title: const Text('浏览历史'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/history'),
                ),
                ListTile(
                  leading: const Icon(Icons.people_outline_rounded),
                  title: const Text('好友关注'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/friends'),
                ),
                ListTile(
                  leading: const Icon(Icons.favorite_outline_rounded),
                  title: const Text('关注列表'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/followed-producers'),
                ),
              ],
            ),
          ],
        ),
      );
    }

    final labelsAsync = ref.watch(userLabelsProvider);
    final apiLabels = labelsAsync.valueOrNull ?? const <UlistLabelDef>[];
    final totalCount = ref.watch(userListTotalCountProvider).valueOrNull;

    final countById = <int, int>{
      for (final l in apiLabels) l.id: l.count,
    };

    String tabLabel(String label, int? count) =>
        count == null ? label : '$label ($count)';

    final tabsByKey = <String, _ListTab>{
      'all': _ListTab(
        key: 'all',
        label: tabLabel('全部', totalCount),
        labelId: null,
      ),
    };

    for (final def in ListTabDef.defaults) {
      if (def.key == 'all') continue;
      final id = def.labelId;
      tabsByKey[def.key] = _ListTab(
        key: def.key,
        label: tabLabel(def.label, id == null ? null : countById[id]),
        labelId: id,
      );
    }

    // Custom labels (id >= 10, excluding predefined ones).
    for (final l in apiLabels) {
      if (l.id == 0) continue;
      final key = l.id.toString();
      if (tabsByKey.containsKey(key)) continue;
      tabsByKey[key] = _ListTab(
        key: key,
        label: tabLabel(l.label, l.count),
        labelId: l.id,
      );
    }

    final tabs = <_ListTab>[];
    for (final key in listTabOrder) {
      final found = tabsByKey.remove(key);
      if (found != null) tabs.add(found);
    }
    tabs.addAll(tabsByKey.values);

    // Resolve initial index by key so reordering never breaks /list?tab=... links.
    final targetKey = switch (widget.initialTab) {
      'playing' => '1',
      'finished' => '2',
      'stalled' => '3',
      'dropped' => '4',
      'wishlist' => '5',
      'votes' => '7',
      'blacklist' => '6',
      _ => 'all',
    };
    final foundIndex = tabs.indexWhere((t) => t.key == targetKey);
    final initialIndex = foundIndex >= 0 ? foundIndex : 0;

    final tabOrderKey = tabs.map((t) => t.key).join(',');

    return Scaffold(
      appBar: AppBar(
        title: Text(isGuest ? '${l10n.tr('myList')} (本地)' : l10n.tr('myList')),
        actions: [
          IconButton(
            icon: Icon(Icons.import_export_rounded,
                size: 22, color: Theme.of(context).colorScheme.onSurface),
            onPressed: () => context.push('/list-backup'),
            tooltip: '导入 / 导出 XML',
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: _UserListTabHost(
        key: ValueKey('ulist_tabs_$tabOrderKey'),
        tabs: tabs,
        initialIndex: initialIndex,
        autoCollapseTopBar: autoCollapseTopBar,
        horizontalSwipeMode: horizontalSwipeMode,
        headerCollapsed: _headerCollapsed,
        standalone: widget.standalone,
      ),
    );
  }
}

/// Owns the [TabController], unified tab+search header (so [GeminiGlowPill]'s
/// outer glow is never clipped by [TabBarView]), and an [activeIndex] notifier
/// so offscreen tabs pause tickers via [TickerMode] and defer background
/// refetches until visible.
class _UserListTabHost extends ConsumerStatefulWidget {
  const _UserListTabHost({
    super.key,
    required this.tabs,
    required this.initialIndex,
    required this.autoCollapseTopBar,
    required this.horizontalSwipeMode,
    required this.headerCollapsed,
    required this.standalone,
  });

  final List<_ListTab> tabs;
  final int initialIndex;
  final bool autoCollapseTopBar;
  final HorizontalSwipeMode horizontalSwipeMode;
  final ValueNotifier<bool> headerCollapsed;
  final bool standalone;

  @override
  ConsumerState<_UserListTabHost> createState() => _UserListTabHostState();
}

class _UserListTabHostState extends ConsumerState<_UserListTabHost>
    with SingleTickerProviderStateMixin {
  late final TabController _controller;
  late final ValueNotifier<int> _activeIndex;
  final TextEditingController _searchController = TextEditingController();
  final ValueNotifier<String> _searchTerm = ValueNotifier<String>('');
  final ValueNotifier<bool> _showAdvanced = ValueNotifier<bool>(false);
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _controller = TabController(
      length: widget.tabs.length,
      vsync: this,
      initialIndex: widget.initialIndex.clamp(0, widget.tabs.length - 1),
    )..addListener(_onTabChange);
    _activeIndex = ValueNotifier<int>(_controller.index);
  }

  void _onTabChange() {
    if (_activeIndex.value != _controller.index) {
      _activeIndex.value = _controller.index;
    }
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), () {
      final trimmed = value.trim();
      if (_searchTerm.value != trimmed) {
        _searchTerm.value = trimmed;
      }
    });
  }

  void _clearSearch() {
    _debounce?.cancel();
    _searchController.clear();
    if (_searchTerm.value.isNotEmpty) {
      _searchTerm.value = '';
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onTabChange);
    _controller.dispose();
    _activeIndex.dispose();
    _debounce?.cancel();
    _searchController.dispose();
    _searchTerm.dispose();
    _showAdvanced.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);
    ref.listen<bool>(
      themeNotifierProvider.select((s) => s.hideListSearchBar),
      (_, hidden) {
        if (hidden && _showAdvanced.value) {
          _showAdvanced.value = false;
        }
      },
    );
    final headerPrefs = ref.watch(
      themeNotifierProvider.select((s) => (s.auroraFlow, s.hideListSearchBar)),
    );
    final auroraFlow = headerPrefs.$1;
    final hideListSearchBar = headerPrefs.$2;

    return Column(
      children: [
        AnimatedBuilder(
          animation: Listenable.merge([widget.headerCollapsed, _showAdvanced]),
          builder: (context, child) => CollapsibleHeader(
            collapsed: widget.autoCollapseTopBar &&
                widget.headerCollapsed.value &&
                (hideListSearchBar || !_showAdvanced.value),
            child: child!,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            // Paint the search pill before the tab strip above it so the
            // upward rainbow glow stays on the background behind the
            // "全部 / 在玩" pills and is never clipped by TabBarView, while
            // preserving identical top-to-bottom layout.
            verticalDirection: VerticalDirection.up,
            children: [
              if (!hideListSearchBar)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                  child: GeminiGlowPill(
                    animate: auroraFlow,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                    child: Row(
                      children: [
                        ValueListenableBuilder<bool>(
                          valueListenable: _showAdvanced,
                          builder: (context, showAdvanced, _) => InkWell(
                            borderRadius: BorderRadius.circular(999),
                            onTap: () => _showAdvanced.value = !showAdvanced,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: showAdvanced
                                    ? scheme.primary
                                    : glass.pillBg,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    showAdvanced
                                        ? Icons.expand_less_rounded
                                        : Icons.tune_rounded,
                                    size: 15,
                                    color: showAdvanced
                                        ? scheme.onPrimary
                                        : scheme.primary,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    '筛选',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: showAdvanced
                                          ? scheme.onPrimary
                                          : scheme.primary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: _searchController,
                            style: const TextStyle(fontSize: 14),
                            decoration: const InputDecoration(
                              hintText: '搜索列表中的作品…',
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(vertical: 9),
                            ),
                            onChanged: _onSearchChanged,
                          ),
                        ),
                        ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _searchController,
                          builder: (context, value, _) {
                            if (value.text.isEmpty) {
                              return const SizedBox.shrink();
                            }
                            return IconButton(
                              icon: const Icon(Icons.close_rounded, size: 18),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints.tightFor(
                                width: 34,
                                height: 34,
                              ),
                              style: IconButton.styleFrom(
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: _clearSearch,
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              Padding(
                padding: EdgeInsets.only(
                  top: 4,
                  bottom: hideListSearchBar ? 4 : 0,
                ),
                child: SlidingPillTabStrip(
                  items: [
                    for (final t in widget.tabs)
                      SlidingPillTabItem(label: t.label),
                  ],
                  selectedIndex: _controller.index,
                  positionAnimation: _controller.animation,
                  onSelected: (i) {
                    if (widget.headerCollapsed.value) {
                      widget.headerCollapsed.value = false;
                    }
                    _controller.animateTo(i);
                  },
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              final next = resolveHeaderCollapsedOnScroll(
                n,
                currentCollapsed: widget.headerCollapsed.value,
                autoCollapse: widget.autoCollapseTopBar,
              );
              if (next != null && next != widget.headerCollapsed.value) {
                widget.headerCollapsed.value = next;
              }
              return false;
            },
            child: TabBarView(
              controller: _controller,
              physics: !widget.standalone &&
                      widget.horizontalSwipeMode ==
                          HorizontalSwipeMode.mainPages
                  ? const NeverScrollableScrollPhysics()
                  : null,
              children: [
                for (var i = 0; i < widget.tabs.length; i++)
                  ValueListenableBuilder<int>(
                    valueListenable: _activeIndex,
                    builder: (context, active, child) => TickerMode(
                      enabled: active == i,
                      child: child!,
                    ),
                    child: _ListTabView(
                      key: ValueKey('list_view_${widget.tabs[i].key}'),
                      labelId: widget.tabs[i].labelId,
                      tabIndex: i,
                      activeTabListenable: _activeIndex,
                      searchTermListenable: _searchTerm,
                      showAdvancedListenable: _showAdvanced,
                      standalone: widget.standalone,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ListTab {
  const _ListTab({
    required this.key,
    required this.label,
    required this.labelId,
  });
  final String key;
  final String label;
  final int? labelId;
}

/// A single tab's paginated list, filtered by [labelId].
class _ListTabView extends ConsumerStatefulWidget {
  const _ListTabView({
    super.key,
    this.labelId,
    required this.tabIndex,
    required this.activeTabListenable,
    required this.searchTermListenable,
    required this.showAdvancedListenable,
    required this.standalone,
  });

  final int? labelId;
  final int tabIndex;
  final ValueNotifier<int> activeTabListenable;
  final ValueNotifier<String> searchTermListenable;
  final ValueNotifier<bool> showAdvancedListenable;
  final bool standalone;

  @override
  ConsumerState<_ListTabView> createState() => _ListTabViewState();
}

class _ListTabViewState extends ConsumerState<_ListTabView>
    with AutomaticKeepAliveClientMixin {
  int _page = 1;
  int _epoch = 0;
  CancelToken? _cancelToken;
  final List<UlistEntry> _items = [];
  bool _hasMore = true;
  bool _loading = false;
  bool _needsRefetch = false;
  Object? _error;
  String _searchTerm = '';
  final _scrollController = ScrollController();

  // ---- 高级筛选状态 (与搜索界面保持一致) ----
  String? _language;
  String? _platform;
  String? _releasedFrom;
  String? _releasedTo;
  double _minRating = 0;
  String _sort = 'vote';
  bool _reverse = true;
  final _tagController = TextEditingController();
  final _devController = TextEditingController();
  final _releasedFromController = TextEditingController();
  final _releasedToController = TextEditingController();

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

  /// ulist 排序选项：贝叶斯评分/投票数/发行日期/标题/ID/我的评分。
  static const _sorts = <_SortOption>[
    _SortOption(label: '我的评分', value: 'vote'),
    _SortOption(label: '贝叶斯评分', value: 'rating'),
    _SortOption(label: '投票数', value: 'votecount'),
    _SortOption(label: '发行日期', value: 'released'),
    _SortOption(label: '标题', value: 'title'),
    _SortOption(label: 'ID', value: 'id'),
    _SortOption(label: '添加时间', value: 'added'),
    _SortOption(label: '修改时间', value: 'lastmod'),
    _SortOption(label: '开始日期', value: 'started'),
    _SortOption(label: '完成日期', value: 'finished'),
  ];

  @override
  bool get wantKeepAlive => true;

  bool get _isTabActive => widget.activeTabListenable.value == widget.tabIndex;

  @override
  void initState() {
    super.initState();
    final theme = ref.read(themeNotifierProvider);
    _sort = theme.listSortField;
    _reverse = theme.isListSortReverse(_sort);
    _searchTerm = widget.searchTermListenable.value;
    _scrollController.addListener(_onScroll);
    widget.activeTabListenable.addListener(_onActiveTabChanged);
    widget.searchTermListenable.addListener(_onSharedSearchTermChanged);
    _fetch(reset: true);
  }

  @override
  void didUpdateWidget(_ListTabView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeTabListenable != widget.activeTabListenable) {
      oldWidget.activeTabListenable.removeListener(_onActiveTabChanged);
      widget.activeTabListenable.addListener(_onActiveTabChanged);
    }
    if (oldWidget.searchTermListenable != widget.searchTermListenable) {
      oldWidget.searchTermListenable.removeListener(_onSharedSearchTermChanged);
      widget.searchTermListenable.addListener(_onSharedSearchTermChanged);
      _onSharedSearchTermChanged();
    }
  }

  void _onActiveTabChanged() {
    if (_isTabActive && _needsRefetch && mounted) {
      _needsRefetch = false;
      _fetch(reset: true);
    }
  }

  void _onSharedSearchTermChanged() {
    final nextTerm = widget.searchTermListenable.value;
    if (_searchTerm == nextTerm) return;
    _searchTerm = nextTerm;
    if (!mounted) return;
    if (_isTabActive) {
      _needsRefetch = false;
      _fetch(reset: true);
    } else {
      _needsRefetch = true;
    }
  }

  @override
  void dispose() {
    widget.activeTabListenable.removeListener(_onActiveTabChanged);
    widget.searchTermListenable.removeListener(_onSharedSearchTermChanged);
    _cancelToken?.cancel('disposed');
    _scrollController.dispose();
    _tagController.dispose();
    _devController.dispose();
    _releasedFromController.dispose();
    _releasedToController.dispose();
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

  /// 构造高级筛选的 ulist 兼容 filter 树。
  /// ulist 接受所有 VN 过滤器，但需使用 `['vn','=', [...]]` 包装，
  /// 此处直接平铺到顶层 and 中，因为 VNDB ulist 文档允许使用所有 vn 过滤器。
  Object? _buildExtraFilters() {
    final parts = <List<dynamic>>[];
    if (_searchTerm.isNotEmpty) {
      parts.add(['search', '=', _searchTerm]);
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
    if (parts.isEmpty) return null;
    if (parts.length == 1) return parts.first;
    return ['and', ...parts];
  }

  bool get _hasAdvancedFilters =>
      _language != null ||
      _platform != null ||
      (_releasedFrom != null && _releasedFrom!.isNotEmpty) ||
      (_releasedTo != null && _releasedTo!.isNotEmpty) ||
      _minRating > 0 ||
      _tagController.text.trim().isNotEmpty ||
      _devController.text.trim().isNotEmpty;

  Future<void> _fetch({bool reset = false}) async {
    final auth = ref.read(authNotifierProvider);
    final userId = auth.user?.id;
    if (userId == null) {
      final local = ref.read(localListServiceProvider);
      if (!local.loaded) {
        await ref.read(localListServiceProvider.notifier).ensureLoaded();
      }
      final results = ref.read(localListServiceProvider).queryEntries(
            labelId: widget.labelId,
            searchTerm: _searchTerm,
            sort: _sort,
            reverse: _reverse,
          );
      if (!mounted) return;
      setState(() {
        _items
          ..clear()
          ..addAll(results);
        _hasMore = false;
        _loading = false;
        _error = null;
      });
      return;
    }
    if (_loading && !reset) return;
    if (reset) {
      _cancelToken?.cancel('reset');
      _epoch++;
    }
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
      final result = await ref.read(listEndpointProvider).getList(
            userId,
            labelId: widget.labelId,
            sort: _sort,
            reverse: _reverse,
            page: targetPage,
            extraFilters: _buildExtraFilters(),
            cancelToken: token,
          );
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _items.addAll(result.results);
        _page = targetPage;
        _hasMore = result.more;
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

  Future<void> _loadMore() async {
    if (!_hasMore || _loading) return;
    await _fetch(reset: false);
  }

  Future<void> _onRefresh() async {
    await _fetch(reset: true);
  }

  /// Refreshes a single list entry in place after editing, keeping scroll
  /// position and already loaded pages intact.
  Future<void> _refreshSingleEntry(String vnId) async {
    final userId = ref.read(authNotifierProvider).user?.id;
    if (userId == null) {
      await _fetch(reset: true);
      return;
    }
    try {
      final res = await ref.read(listEndpointProvider).getEntry(userId, vnId);
      if (!mounted) return;
      final idx = _items.indexWhere((e) => e.id == vnId);
      if (idx == -1) return;

      if (res.results.isEmpty) {
        // Removed from user's list.
        setState(() => _items.removeAt(idx));
        return;
      }

      final fresh = res.results.first;
      final activeLabel = widget.labelId;
      final stillMatchesTab = activeLabel == null ||
          fresh.labels.any((l) => l.id == activeLabel);

      if (!stillMatchesTab) {
        setState(() => _items.removeAt(idx));
        return;
      }

      final prev = _items[idx];
      setState(() {
        _items[idx] = UlistEntry(
          id: fresh.id,
          added: prev.added,
          voted: prev.voted,
          lastmod: prev.lastmod,
          vote: fresh.vote,
          started: fresh.started,
          finished: fresh.finished,
          notes: fresh.notes,
          labels: fresh.labels,
          vn: prev.vn,
          releases: prev.releases,
        );
      });
    } catch (_) {
      if (mounted) await _fetch(reset: true);
    }
  }

  void _resetFilters() {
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

  @override
  Widget build(BuildContext context) {
    super.build(context);
    ref.listen<ThemeSettings>(themeNotifierProvider, (prev, next) {
      final nextField = next.listSortField;
      final nextReverse = next.isListSortReverse(nextField);
      final prevField = prev?.listSortField;
      final prevReverse = prev?.isListSortReverse(prev.listSortField);
      if (nextField != prevField || nextReverse != prevReverse) {
        if (_sort != nextField || _reverse != nextReverse) {
          _sort = nextField;
          _reverse = nextReverse;
          if (_isTabActive) {
            _needsRefetch = false;
            _fetch(reset: true);
          } else {
            _needsRefetch = true;
          }
        }
      }
    });

    ref.listen<LocalListState>(localListServiceProvider, (_, __) {
      if (!mounted || ref.read(authNotifierProvider).isAuthenticated) return;
      if (_isTabActive) {
        _needsRefetch = false;
        _fetch(reset: true);
      } else {
        _needsRefetch = true;
      }
    });

    final layoutPrefs = ref.watch(
      themeNotifierProvider.select(
        (s) => (
          s.effectiveVnCardColumns,
          s.listImageOnlyMode,
          s.listImageOnlyColumns,
        ),
      ),
    );
    final columns = layoutPrefs.$1;
    final imageOnlyMode = layoutPrefs.$2;
    final imageOnlyColumns = layoutPrefs.$3;

    return ValueListenableBuilder<bool>(
      valueListenable: widget.showAdvancedListenable,
      builder: (context, showAdvanced, listChild) => Column(
        children: [
          if (showAdvanced) Flexible(child: _buildAdvancedFilters()),
          listChild!,
        ],
      ),
      child: Expanded(
        child: SilentPullToRefresh(
          onRefresh: _onRefresh,
          child: _buildBody(
            columns: columns,
            imageOnlyMode: imageOnlyMode,
            imageOnlyColumns: imageOnlyColumns,
          ),
        ),
      ),
    );
  }

  /// 高级筛选面板 (单层磨砂玻璃卡片)。
  Widget _buildAdvancedFilters() {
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
                  onPressed: _resetFilters,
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
            const SizedBox(height: 8),
            SwitchListTile(
              dense: true,
              title: const Text('倒序'),
              value: _reverse,
              onChanged: (v) => setState(() => _reverse = v),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                icon: const Icon(Icons.search),
                label: const Text('应用筛选'),
                onPressed: () => _fetch(reset: true),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody({
    required int columns,
    required bool imageOnlyMode,
    required int imageOnlyColumns,
  }) {
    if (_items.isEmpty && _loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_items.isEmpty && _error != null) {
      return ListView(children: [
        const SizedBox(height: 64),
        VndbErrorView(
          error: _error!,
          onRetry: () => _fetch(reset: true),
        ),
      ]);
    }
    if (_items.isEmpty) {
      return ListView(children: [
        const SizedBox(height: 160),
        Center(
            child: Text(_searchTerm.isNotEmpty || _hasAdvancedFilters
                ? '未找到匹配的作品'
                : '列表为空')),
      ]);
    }
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final effectiveColumns = imageOnlyMode ? imageOnlyColumns : columns;
    return VnCardGridList(
      controller: _scrollController,
      scrollCacheExtent: const ScrollCacheExtent.pixels(600),
      padding: EdgeInsets.only(
        top: imageOnlyMode ? 6 : 4,
        bottom: bottomInset + (widget.standalone ? 24 : 104),
      ),
      itemCount: _items.length,
      columns: effectiveColumns,
      hasMore: _hasMore,
      errorText: _error != null ? '加载更多失败，请重试' : null,
      onRetryMore: _loadMore,
      itemBuilder: (context, i) {
        final entry = _items[i];
        if (imageOnlyMode) {
          return _ImageOnlyListTile(
            entry: entry,
            columns: effectiveColumns,
            onEdited: () => _refreshSingleEntry(entry.id),
          );
        }
        return _ListEntryTile(
          entry: entry,
          compactGrid: columns > 1,
          onEdited: () => _refreshSingleEntry(entry.id),
        );
      },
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

class _ListEntryTile extends ConsumerWidget {
  const _ListEntryTile({
    required this.entry,
    required this.onEdited,
    this.compactGrid = false,
  });
  final UlistEntry entry;
  final Future<void> Function() onEdited;
  final bool compactGrid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vn = entry.vn;
    final prefs = ref.watch(
      themeNotifierProvider.select((s) => (
            s.titleDisplay,
            s.listDateDisplay,
            s.hideListLangPlat,
            s.showListReleaseDateAfterIcons,
            s.effectiveCoverScale,
          )),
    );
    final titleMode = prefs.$1;
    final dateDisplay = prefs.$2;
    final hideLangPlat = prefs.$3;
    final showInlineRelease = prefs.$4;
    final coverScale = prefs.$5;
    final releasedText = vn?.released?.trim() ?? '';
    final renderInlineRelease =
        hideLangPlat && showInlineRelease && releasedText.isNotEmpty;
    final coverW = 56.0 * coverScale;
    final dateText = switch (dateDisplay) {
      ListDateDisplay.playDates => [
          if (entry.started != null && entry.started!.trim().isNotEmpty)
            '开始 ${entry.started!.trim()}',
          if (entry.finished != null && entry.finished!.trim().isNotEmpty)
            '完成 ${entry.finished!.trim()}',
        ].join(' · '),
      ListDateDisplay.releaseDate =>
        (!renderInlineRelease && releasedText.isNotEmpty)
            ? '发售 $releasedText'
            : '',
      ListDateDisplay.none => '',
    };
    final title = vn == null
        ? entry.id
        : TitleResolver.resolve(vn, titleMode);
    final langs = vn?.languages ?? const <String>[];
    final plats = vn?.platforms ?? const <String>[];
    final labels = entry.labels;

    final glass = AppGlassTheme.of(context);
    final scheme = Theme.of(context).colorScheme;
    final fallbackBg = scheme.surfaceContainerHighest.withValues(alpha: 0.5);

    Widget buildBody(double? maxWidth) {
      final useVertical = compactGrid && maxWidth != null && maxWidth < 230;
      final effectiveW = maxWidth == null
          ? coverW
          : (useVertical
              ? coverW.clamp(48.0, maxWidth)
              : (coverW > maxWidth * 0.42 ? maxWidth * 0.42 : coverW));
      final effectiveH = effectiveW * (80.0 / 56.0);
      final effectiveRadius = (14.0 * (effectiveW / 56.0)).clamp(10.0, 22.0);
      final effectiveCacheW = (effectiveW * 3).round().clamp(112, 720);

      final coverWidget = vn?.image?.thumbnail != null
          ? ClipRRect(
              borderRadius: BorderRadius.circular(effectiveRadius),
              child: CachedNetworkImage(
                imageUrl: vn!.image!.thumbnail!,
                width: effectiveW,
                height: effectiveH,
                memCacheWidth: effectiveCacheW,
                filterQuality: FilterQuality.medium,
                fadeInDuration: const Duration(milliseconds: 120),
                fit: BoxFit.cover,
                placeholder: (_, __) => Container(
                  width: effectiveW,
                  height: effectiveH,
                  color: fallbackBg,
                ),
                errorWidget: (_, __, ___) => Container(
                  width: effectiveW,
                  height: effectiveH,
                  color: fallbackBg,
                  child: const Icon(Icons.broken_image_outlined, size: 20),
                ),
              ),
            )
          : ClipRRect(
              borderRadius: BorderRadius.circular(effectiveRadius),
              child: Container(
                width: effectiveW,
                height: effectiveH,
                color: fallbackBg,
                child: const Icon(Icons.book_outlined),
              ),
            );

      final infoColumn = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: useVertical ? 13 : 14,
                    height: 1.25,
                  ),
                ),
              ),
              if (entry.vote != null) ...[
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: glass.pillBg,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '★ ${(entry.vote! / 10).toStringAsFixed(1)}',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: scheme.primary,
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (labels.any((l) => l.id >= 1 && l.id <= 6) ||
              renderInlineRelease ||
              (!hideLangPlat && (langs.isNotEmpty || plats.isNotEmpty))) ...[
            const SizedBox(height: 5),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final l in labels)
                  if (l.id >= 1 && l.id <= 6)
                    VndbIcons.listImage(l.id, size: 15),
                if (renderInlineRelease)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.calendar_today_outlined,
                        size: 12,
                        color: Theme.of(context).textTheme.bodySmall?.color,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        releasedText,
                        style: Theme.of(context).textTheme.bodySmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                if (!hideLangPlat && langs.isNotEmpty) VndbIcons.langRow(langs),
                if (!hideLangPlat && plats.isNotEmpty) VndbIcons.platRow(plats),
              ],
            ),
          ],
          if (labels.isNotEmpty) ...[
            const SizedBox(height: 5),
            Wrap(
              spacing: 5,
              runSpacing: 4,
              children: labels
                  .map<Widget>(
                    (l) => Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: glass.pillBg,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        l.label,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: scheme.primary,
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ],
          if (dateText.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              dateText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontSize: 11,
                  ),
            ),
          ],
          if (!useVertical &&
              entry.notes != null &&
              entry.notes!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              entry.notes!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      );

      if (useVertical) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(child: coverWidget),
            const SizedBox(height: 8),
            infoColumn,
          ],
        );
      }

      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          coverWidget,
          const SizedBox(width: 12),
          Expanded(child: infoColumn),
        ],
      );
    }

    return GlassCard(
      margin: compactGrid
          ? const EdgeInsets.symmetric(horizontal: 4, vertical: 5)
          : const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      padding: EdgeInsets.all(compactGrid ? 10 : 12),
      borderRadius: compactGrid ? 18 : 22,
      enableBlur: false,
      onTap: () => context.push('/vn/${entry.id}', extra: entry),
      onLongPress: () => showDialog<bool>(
        context: context,
        builder: (_) => ListEditDialog(vnId: entry.id),
      ).then((saved) {
        if (saved == true) onEdited();
      }),
      child: compactGrid
          ? LayoutBuilder(
              builder: (_, constraints) => buildBody(constraints.maxWidth),
            )
          : buildBody(null),
    );
  }
}

/// Pure-cover poster card rendered in [UserListPage] when
/// [ThemeSettings.listImageOnlyMode] is enabled. Displays full-bleed cover
/// artwork with a floating top-right edit button, and falls back to an
/// informative icon + title card when the cover is NSFW-hidden or unavailable.
class _ImageOnlyListTile extends ConsumerWidget {
  const _ImageOnlyListTile({
    required this.entry,
    required this.columns,
    required this.onEdited,
  });

  final UlistEntry entry;
  final int columns;
  final Future<void> Function() onEdited;

  Future<void> _openEditDialog(BuildContext context) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => ListEditDialog(vnId: entry.id),
    );
    if (saved == true) await onEdited();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vn = entry.vn;
    final prefs = ref.watch(
      themeNotifierProvider.select((s) => (s.titleDisplay, s.blurNsfw)),
    );
    final titleMode = prefs.$1;
    final blurNsfw = prefs.$2;

    final title = vn == null
        ? entry.id
        : TitleResolver.resolve(vn, titleMode);
    final img = vn?.image;
    final imageUrl = img?.thumbnail ?? img?.url;
    final isNsfwHidden = blurNsfw &&
        ((img?.sexual != null && img!.sexual! > 0) ||
            (img?.violence != null && img!.violence! > 0));

    final glass = AppGlassTheme.of(context);
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(14);
    final cacheW = switch (columns) {
      <= 2 => 520,
      3 => 360,
      _ => 280,
    };

    Widget buildFallback({required bool nsfwMasked}) {
      return ColoredBox(
        color: scheme.surfaceContainerHighest.withValues(
          alpha: glass.isLight ? 0.90 : 0.78,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.only(top: 18),
                  child: Icon(
                    nsfwMasked
                        ? Icons.visibility_off_outlined
                        : Icons.book_outlined,
                    size: columns >= 4 ? 22 : 26,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.72),
                  ),
                ),
              ),
            ),
            Container(
              padding: EdgeInsets.fromLTRB(
                columns >= 4 ? 6 : 8,
                6,
                columns >= 4 ? 6 : 8,
                8,
              ),
              color: scheme.surface.withValues(
                alpha: glass.isLight ? 0.94 : 0.88,
              ),
              child: Text(
                title,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: columns >= 4 ? 10.5 : 12,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                  color: scheme.onSurface,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final Widget coverContent;
    if (isNsfwHidden) {
      coverContent = buildFallback(nsfwMasked: true);
    } else if (imageUrl == null || imageUrl.isEmpty) {
      coverContent = buildFallback(nsfwMasked: false);
    } else {
      coverContent = CachedNetworkImage(
        imageUrl: imageUrl,
        fit: BoxFit.cover,
        memCacheWidth: cacheW,
        filterQuality: FilterQuality.medium,
        fadeInDuration: const Duration(milliseconds: 120),
        placeholder: (_, __) => ColoredBox(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
        ),
        errorWidget: (_, __, ___) => buildFallback(nsfwMasked: false),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
      child: AspectRatio(
        aspectRatio: 0.72,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            border: glass.hideCardBorder
                ? null
                : Border.all(
                    color: glass.isLight
                        ? Colors.black.withValues(alpha: 0.06)
                        : Colors.white.withValues(alpha: 0.12),
                    width: 0.8,
                  ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: glass.isLight ? 0.08 : 0.24),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: Stack(
              fit: StackFit.expand,
              children: [
                coverContent,
                Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: radius,
                    onTap: () => context.push('/vn/${entry.id}', extra: entry),
                    onLongPress: () => _openEditDialog(context),
                  ),
                ),
                Positioned(
                  top: 6,
                  right: 6,
                  child: Semantics(
                    button: true,
                    label: '编辑列表项',
                    child: Material(
                      color: scheme.surface.withValues(
                        alpha: glass.isLight ? 0.92 : 0.84,
                      ),
                      elevation: 1.5,
                      shadowColor: Colors.black26,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: BorderSide(
                          color: glass.isLight
                              ? Colors.black.withValues(alpha: 0.06)
                              : Colors.white.withValues(alpha: 0.14),
                          width: 0.6,
                        ),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => _openEditDialog(context),
                        child: SizedBox(
                          width: 28,
                          height: 28,
                          child: Icon(
                            Icons.edit_outlined,
                            size: 15,
                            color: scheme.primary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The "profile" / user center tab. Shows the current user's info and links to
/// their lists, or, when [userId] is provided, opens that user's profile.
class ProfilePage extends ConsumerWidget {
  const ProfilePage({super.key, this.userId});

  final String? userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authSlice = ref.watch(
      authNotifierProvider.select((s) => (s.isAuthenticated, s.user)),
    );
    final isAuthenticated = authSlice.$1;
    final user = authSlice.$2;
    final avatarSlice = ref.watch(
      themeNotifierProvider.select((s) => (s.showAvatar, s.customAvatarPath)),
    );
    final showAvatar = avatarSlice.$1;
    final customAvatarPath = avatarSlice.$2;
    final uid = userId ?? user?.id;
    final isOwnProfile = userId == null;
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    final displayName = isOwnProfile
        ? (isAuthenticated ? (user?.username ?? uid ?? '用户') : '本地访客')
        : (uid ?? '用户');
    final subLabel = isOwnProfile
        ? (isAuthenticated ? (uid ?? '') : '未登录 · 点击右上角或下方登录同步列表')
        : (uid ?? '');
    final initial = displayName.isNotEmpty
        ? displayName.substring(0, 1).toUpperCase()
        : 'V';

    return Scaffold(
      appBar: AppBar(
        title: Text(userId != null ? '用户' : '我的'),
        actions: [
          IconButton(
            icon: Icon(Icons.settings_outlined,
                size: 22, color: scheme.onSurface),
            onPressed: () => context.push('/settings'),
            tooltip: '设置',
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.only(top: 8, bottom: bottomInset + 104),
        children: [
          GlassCard(
            margin: const EdgeInsets.symmetric(horizontal: 12),
            padding: const EdgeInsets.all(18),
            child: Row(
              children: [
                if (!isOwnProfile || showAvatar) ...[
                  ProfileAvatar(
                    initial: initial,
                    customAvatarPath: isOwnProfile ? customAvatarPath : null,
                    size: 68,
                    showEditBadge: isOwnProfile,
                    onTap: isOwnProfile
                        ? () => showAvatarOptionsSheet(context, ref)
                        : null,
                  ),
                  const SizedBox(width: 16),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              displayName,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w800),
                            ),
                          ),
                          if (isOwnProfile && !showAvatar)
                            InkWell(
                              borderRadius: BorderRadius.circular(999),
                              onTap: () => showAvatarOptionsSheet(context, ref),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(
                                  color: glass.pillBg,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '头像设置',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: scheme.primary,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(subLabel,
                          style: Theme.of(context).textTheme.bodySmall),
                      if (isOwnProfile && !isAuthenticated) ...[
                        const SizedBox(height: 10),
                        FilledButton.tonalIcon(
                          onPressed: () => context.push('/login'),
                          icon: const Icon(Icons.login_rounded, size: 16),
                          label: const Text('登录 VNDB 账号'),
                        ),
                      ] else if (user != null &&
                          (user.canReadList || user.canWriteList)) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          children: [
                            if (user.canReadList)
                              _permPill('listread', glass.pillBg, scheme.primary),
                            if (user.canWriteList)
                              _permPill(
                                  'listwrite', glass.pillBg, scheme.primary),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SectionHeader(title: '我的列表', icon: Icons.bookmark_rounded),
          GlassGroupCard(
            margin: const EdgeInsets.symmetric(horizontal: 12),
            children: isOwnProfile
                ? [
                    if (isAuthenticated) ...[
                      ListTile(
                        leading: const Icon(Icons.bookmark_outline_rounded),
                        title: const Text('我的 VN 列表'),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => context.push('/my-list'),
                      ),
                      ListTile(
                        leading: const Icon(Icons.star_outline_rounded),
                        title: const Text('我的投票'),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => context.push('/my-list?tab=votes'),
                      ),
                      ListTile(
                        leading: const Icon(Icons.card_giftcard_outlined),
                        title: const Text('我的愿望单'),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => context.push('/my-list?tab=wishlist'),
                      ),
                    ] else ...[
                      ListTile(
                        leading: const Icon(Icons.bookmark_outline_rounded),
                        title: const Text('本地 VN 列表'),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => context.push('/my-list'),
                      ),
                    ],
                    ListTile(
                      leading: const Icon(Icons.import_export_rounded),
                      title: const Text('列表导入 / 导出 (XML)'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => context.push('/list-backup'),
                    ),
                    ListTile(
                      leading: const Icon(Icons.history_rounded),
                      title: const Text('浏览历史'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => context.push('/history'),
                    ),
                    ListTile(
                      leading: const Icon(Icons.people_outline_rounded),
                      title: const Text('好友关注'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Consumer(
                            builder: (ctx, cRef, _) {
                              final count = cRef.watch(
                                friendServiceProvider
                                    .select((s) => s.friends.length),
                              );
                              if (count == 0) return const SizedBox.shrink();
                              return Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: Text(
                                  '$count 位',
                                  style: Theme.of(ctx).textTheme.bodySmall,
                                ),
                              );
                            },
                          ),
                          const Icon(Icons.chevron_right_rounded),
                        ],
                      ),
                      onTap: () => context.push('/friends'),
                    ),
                    ListTile(
                      leading: const Icon(Icons.favorite_outline_rounded),
                      title: const Text('关注制作商'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => context.push('/followed-producers'),
                    ),
                  ]
                : [
                    ListTile(
                      leading: const Icon(Icons.public_rounded),
                      title: const Text('在网页查看'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => context.push(
                          '/webview?url=${Uri.encodeComponent("https://vndb.org/$uid")}&title=${Uri.encodeComponent("用户资料")}'),
                    ),
                  ],
          ),
          const SectionHeader(title: '账户与外观', icon: Icons.manage_accounts_rounded),
          GlassGroupCard(
            margin: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              ListTile(
                leading: const Icon(Icons.settings_outlined),
                title: const Text('外观与通用设置'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => context.push('/settings'),
              ),
              if (uid != null)
                ListTile(
                  leading: const Icon(Icons.person_outline_rounded),
                  title: const Text('我的资料 (网页)'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push(
                      '/webview?url=${Uri.encodeComponent("https://vndb.org/$uid")}&title=${Uri.encodeComponent("用户资料")}'),
                ),
              if (isOwnProfile && isAuthenticated)
                ListTile(
                  leading: Icon(Icons.logout_rounded, color: scheme.error),
                  title: Text('退出登录', style: TextStyle(color: scheme.error)),
                  onTap: () => _logout(context, ref),
                )
              else if (isOwnProfile)
                ListTile(
                  leading: Icon(Icons.login_rounded, color: scheme.primary),
                  title: const Text('使用 API Token 登录'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/login'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _permPill(String text, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: fg),
      ),
    );
  }

  Future<void> _logout(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('退出登录'),
        content: const Text('确定退出登录吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('退出'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(authNotifierProvider.notifier).logout();
      if (context.mounted) context.go('/home');
    }
  }
}
