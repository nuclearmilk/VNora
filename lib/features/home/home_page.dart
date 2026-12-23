import 'dart:async';
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/character.dart';
import '../../core/models/release.dart';
import '../../core/models/vn.dart';
import '../../core/providers/auth_provider.dart';
import '../../core/providers/detail_providers.dart';
import '../../core/providers/theme_provider.dart';
import '../../core/router/app_router.dart';
import '../../core/services/follow_service.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/async_value_widget.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/release_card.dart';
import '../../widgets/section_header.dart';
import 'home_provider.dart';

/// Shares real-time horizontal page offset from [HomeBranchPageContainer] to
/// [_FloatingFrostedNavBar] so the sliding capsule tracks swipes live.
class _HomePageProgressScope extends InheritedWidget {
  const _HomePageProgressScope({
    required this.pageNotifier,
    required super.child,
  });

  final ValueNotifier<double> pageNotifier;

  static ValueNotifier<double>? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_HomePageProgressScope>()
      ?.pageNotifier;

  @override
  bool updateShouldNotify(_HomePageProgressScope oldWidget) =>
      pageNotifier != oldWidget.pageNotifier;
}

/// The bottom-navigation shell hosting the four main tabs with a floating
/// frosted-glass pill navigation bar.
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  late final ValueNotifier<double> _pageProgress;

  @override
  void initState() {
    super.initState();
    _pageProgress =
        ValueNotifier<double>(widget.navigationShell.currentIndex.toDouble());
  }

  @override
  void dispose() {
    _pageProgress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    return _HomePageProgressScope(
      pageNotifier: _pageProgress,
      child: Scaffold(
        extendBody: true,
        body: widget.navigationShell,
        bottomNavigationBar: _FloatingFrostedNavBar(
          selectedIndex: widget.navigationShell.currentIndex,
          pageProgress: _pageProgress,
          onSelected: (index) {
            widget.navigationShell.goBranch(
              index,
              initialLocation: index == widget.navigationShell.currentIndex,
            );
          },
          destinations: [
            _NavItem(
              icon: Icons.home_outlined,
              selectedIcon: Icons.home_rounded,
              label: l10n.tr('home'),
            ),
            _NavItem(
              icon: Icons.search_rounded,
              selectedIcon: Icons.search_rounded,
              label: l10n.tr('search'),
            ),
            _NavItem(
              icon: Icons.bookmark_outline_rounded,
              selectedIcon: Icons.bookmark_rounded,
              label: l10n.tr('list'),
            ),
            _NavItem(
              icon: Icons.person_outline_rounded,
              selectedIcon: Icons.person_rounded,
              label: l10n.tr('profile'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Branch container for [StatefulShellRoute] supporting either direct horizontal
/// swiping across the 4 main pages ([HorizontalSwipeMode.mainPages]) or
/// fixed pages when horizontal gestures belong to inner tab views.
class HomeBranchPageContainer extends ConsumerStatefulWidget {
  const HomeBranchPageContainer({
    super.key,
    required this.navigationShell,
    required this.children,
  });

  final StatefulNavigationShell navigationShell;
  final List<Widget> children;

  @override
  ConsumerState<HomeBranchPageContainer> createState() =>
      _HomeBranchPageContainerState();
}

class _HomeBranchPageContainerState
    extends ConsumerState<HomeBranchPageContainer> {
  late final PageController _pageController;
  int? _programmaticTarget;
  ValueNotifier<double>? _pageNotifier;

  @override
  void initState() {
    super.initState();
    _pageController =
        PageController(initialPage: widget.navigationShell.currentIndex)
          ..addListener(_handleScroll);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _pageNotifier = _HomePageProgressScope.maybeOf(context);
  }

  void _handleScroll() {
    if (!_pageController.hasClients) return;
    final page = _pageController.page;
    if (page != null && _pageNotifier != null) {
      _pageNotifier!.value = page;
    }
  }

  @override
  void didUpdateWidget(HomeBranchPageContainer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.navigationShell.currentIndex;
    final currentPage =
        _pageController.hasClients ? (_pageController.page?.round() ?? next) : next;
    if (next != currentPage && next != _programmaticTarget) {
      _programmaticTarget = next;
      _pageController
          .animateToPage(
            next,
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() {
        if (mounted && _programmaticTarget == next) {
          _programmaticTarget = null;
        }
      });
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final swipeMode = ref.watch(
      themeNotifierProvider.select((s) => s.horizontalSwipeMode),
    );
    return PageView(
      controller: _pageController,
      physics: swipeMode == HorizontalSwipeMode.mainPages
          ? const AlwaysScrollableScrollPhysics()
          : const NeverScrollableScrollPhysics(),
      onPageChanged: (index) {
        if (_programmaticTarget != null && index != _programmaticTarget) {
          return;
        }
        _programmaticTarget = null;
        if (index != widget.navigationShell.currentIndex) {
          widget.navigationShell.goBranch(index);
        }
      },
      children: [
        for (var i = 0; i < widget.children.length; i++)
          _BranchKeepAlive(
            key: ValueKey('branch_keepalive_$i'),
            child: widget.children[i],
          ),
      ],
    );
  }
}

class _BranchKeepAlive extends StatefulWidget {
  const _BranchKeepAlive({super.key, required this.child});
  final Widget child;

  @override
  State<_BranchKeepAlive> createState() => _BranchKeepAliveState();
}

class _BranchKeepAliveState extends State<_BranchKeepAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _NavItem {
  const _NavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });
  final IconData icon;
  final IconData selectedIcon;
  final String label;
}

class _FloatingFrostedNavBar extends StatelessWidget {
  const _FloatingFrostedNavBar({
    required this.selectedIndex,
    required this.pageProgress,
    required this.onSelected,
    required this.destinations,
  });

  final int selectedIndex;
  final ValueNotifier<double> pageProgress;
  final ValueChanged<int> onSelected;
  final List<_NavItem> destinations;

  @override
  Widget build(BuildContext context) {
    final glass = AppGlassTheme.of(context);
    final scheme = Theme.of(context).colorScheme;
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, bottomPad + 12),
      child: RepaintBoundary(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
            child: Container(
              height: 58,
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: glass.glassHigh,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: glass.glassBorder, width: 1),
                boxShadow: [
                  BoxShadow(
                    color: scheme.primary.withValues(
                      alpha: glass.isLight ? 0.14 : 0.24,
                    ),
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final count = destinations.length;
                  final slotWidth = constraints.maxWidth / count;

                  return ValueListenableBuilder<double>(
                    valueListenable: pageProgress,
                    builder: (context, rawPage, _) {
                      final clampedPage = rawPage.clamp(0.0, count - 1.0);
                      final clampedIndex = clampedPage.round();
                      return Stack(
                        children: [
                          Positioned(
                            left: clampedPage * slotWidth,
                            top: 0,
                            bottom: 0,
                            width: slotWidth,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: scheme.primary,
                                borderRadius: BorderRadius.circular(999),
                                boxShadow: [
                                  BoxShadow(
                                    color:
                                        scheme.primary.withValues(alpha: 0.30),
                                    blurRadius: 10,
                                    offset: const Offset(0, 2),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Row(
                            children: [
                              for (var i = 0; i < count; i++)
                                Expanded(
                                  child: _buildNavButton(
                                    context,
                                    destinations[i],
                                    i == clampedIndex,
                                    () => onSelected(i),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNavButton(
    BuildContext context,
    _NavItem item,
    bool selected,
    VoidCallback onTap,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final fg = selected ? scheme.onPrimary : scheme.onSurfaceVariant;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  selected ? item.selectedIcon : item.icon,
                  size: 19,
                  color: fg,
                ),
                const SizedBox(width: 4),
                Text(
                  item.label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: fg,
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

/// The home page, built with Material 3 Expressive frosted glass surfaces
/// over the continuous Daylight Monet / Luminous Aurora canvas.
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  Timer? _followCheckTimer;

  @override
  void initState() {
    super.initState();
    // Defer followed-producer checks so they don't compete with initial
    // above-the-fold rendering or startup API calls.
    _followCheckTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        ref.read(followServiceProvider.notifier).checkForNewWorks();
      }
    });
  }

  @override
  void dispose() {
    _followCheckTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authNotifierProvider);
    final l10n = ref.watch(l10nProvider);
    final followState = ref.watch(followServiceProvider);
    final scheme = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final user = auth.user;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(11),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    scheme.primary,
                    Color.lerp(scheme.primary, const Color(0xFF6366F1), 0.5)!,
                  ],
                ),
              ),
              child: Text(
                'V',
                style: TextStyle(
                  color: scheme.onPrimary,
                  fontWeight: FontWeight.w800,
                  fontSize: 17,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'VNora',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                  if (auth.isAuthenticated && user != null)
                    Text(
                      'Hello, ${user.username}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            fontSize: 11,
                          ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '消息',
            onPressed: () => context.push('/notifications'),
            icon: Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(
                  Icons.notifications_none_rounded,
                  size: 22,
                  color: scheme.onSurface,
                ),
                if (followState.hasUnread)
                  Positioned(
                    right: -4,
                    top: -4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 2),
                      decoration: BoxDecoration(
                        color: scheme.error,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: scheme.surface,
                          width: 1.5,
                        ),
                      ),
                      child: Text(
                        followState.unreadCount > 9
                            ? '9+'
                            : '${followState.unreadCount}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9,
                          fontWeight: FontWeight.bold,
                          height: 1,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: l10n.tr('randomVn'),
            onPressed: () => context.push('/random'),
            icon: Icon(Icons.casino_outlined, size: 22, color: scheme.onSurface),
          ),
          IconButton(
            tooltip: l10n.tr('settings'),
            onPressed: () => context.push('/settings'),
            icon: Icon(Icons.settings_outlined,
                size: 22, color: scheme.onSurface),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          await Future.wait<dynamic>([
            ref.read(homeStatsProvider.notifier).refresh(),
            ref.read(homeRecentVnsProvider.notifier).refresh(),
            ref.read(homeJustReleasedProvider.notifier).refresh(),
            ref.read(homeUpcomingProvider.notifier).refresh(),
            ref.read(todayBirthdaysProvider.notifier).refresh(),
            ref
                .read(recommendationsProvider.notifier)
                .refresh(forceReloadProfile: true),
            ref
                .read(followServiceProvider.notifier)
                .checkForNewWorks(force: true),
          ]);
        },
        child: ListView(
          scrollCacheExtent: const ScrollCacheExtent.pixels(600),
          padding: EdgeInsets.only(top: 6, bottom: bottomInset + 104),
          children: [
            _GeminiSearchBarEntry(),
            for (final module in ref.watch(
              themeNotifierProvider.select((s) => s.homeModuleOrder),
            ))
              _buildModule(module, auth.isAuthenticated),
            _DonationCard(),
            const _FooterSection(),
          ],
        ),
      ),
    );
  }

  Widget _buildModule(HomeModule module, bool isAuthenticated) {
    switch (module) {
      case HomeModule.menuGrid:
        return _MenuGrid();
      case HomeModule.recentChanges:
        return const _RecentChangesSection();
      case HomeModule.recommendations:
        return const _RecommendationsSection();
      case HomeModule.todayBirthdays:
        return const _TodayBirthdaysSection();
      case HomeModule.justReleased:
        return const _ReleasesSection(
          showUpcoming: false,
          showJustReleased: true,
        );
      case HomeModule.stats:
        return const _StatsCard();
      case HomeModule.upcoming:
        return const _ReleasesSection(
          showUpcoming: true,
          showJustReleased: false,
        );
      case HomeModule.userMenu:
        return isAuthenticated
            ? const _UserMenuSection()
            : const _SignInPrompt();
      case HomeModule.editorTools:
        return isAuthenticated
            ? const _EditorSection()
            : const SizedBox.shrink();
      case HomeModule.siteLinks:
        return const _SiteLinksSection();
    }
  }
}

/// Gemini-inspired glowing search capsule at the top of HomePage.
class _GeminiSearchBarEntry extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);
    final auroraFlow =
        ref.watch(themeNotifierProvider.select((s) => s.auroraFlow));

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
      child: GeminiGlowPill(
        animate: auroraFlow,
        onTap: () => context.push('/search'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Icon(Icons.auto_awesome, size: 18, color: scheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '搜索视觉小说、角色、声优或标签…',
                style: TextStyle(
                  fontSize: 13,
                  color: scheme.onSurfaceVariant,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: () => context.push('/random'),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: glass.pillBg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.casino_outlined,
                        size: 14, color: scheme.primary),
                    const SizedBox(width: 4),
                    Text(
                      '随机',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: scheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A menu grid entry with Chinese label, Squircle gradient tint, and route action.
class _MenuEntry {
  const _MenuEntry({
    required this.translatedLabel,
    required this.icon,
    required this.tint,
    required this.onTap,
  });
  final String translatedLabel;
  final IconData icon;
  final Color tint;
  final VoidCallback onTap;
}

class _MenuGrid extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final glass = AppGlassTheme.of(context);
    final entries = <_MenuEntry>[
      _MenuEntry(
        translatedLabel: '视觉小说',
        icon: Icons.menu_book_rounded,
        tint: const Color(0xFF0EA5E9),
        onTap: () => context.push('/search'),
      ),
      _MenuEntry(
        translatedLabel: '标签词典',
        icon: Icons.label_rounded,
        tint: const Color(0xFF8B5CF6),
        onTap: () => context.push('/tags'),
      ),
      _MenuEntry(
        translatedLabel: '发行版本',
        icon: Icons.album_rounded,
        tint: const Color(0xFF10B981),
        onTap: () => context.push('/releases'),
      ),
      _MenuEntry(
        translatedLabel: '制作商',
        icon: Icons.business_rounded,
        tint: const Color(0xFFF59E0B),
        onTap: () => context.push('/producers'),
      ),
      _MenuEntry(
        translatedLabel: '制作人员',
        icon: Icons.palette_rounded,
        tint: const Color(0xFFEC4899),
        onTap: () => context.push('/staff'),
      ),
      _MenuEntry(
        translatedLabel: '角色图鉴',
        icon: Icons.face_rounded,
        tint: const Color(0xFF06B6D4),
        onTap: () => context.push('/characters'),
      ),
      _MenuEntry(
        translatedLabel: '角色特征',
        icon: Icons.auto_awesome_rounded,
        tint: const Color(0xFF6366F1),
        onTap: () => context.push('/traits'),
      ),
      _MenuEntry(
        translatedLabel: '名言语录',
        icon: Icons.format_quote_rounded,
        tint: const Color(0xFFF97316),
        onTap: () => context.push('/quotes'),
      ),
      _MenuEntry(
        translatedLabel: '用户查询',
        icon: Icons.group_rounded,
        tint: const Color(0xFF14B8A6),
        onTap: () => context.push('/users'),
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(
          title: '探索数据库',
          icon: Icons.explore_outlined,
          padding: EdgeInsets.fromLTRB(16, 12, 16, 8),
        ),
        // Single-layer frosted card with borderless squircle cells (zero nested boxes).
        GlassCard(
          margin: const EdgeInsets.symmetric(horizontal: 12),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          child: GridView.count(
            crossAxisCount: 3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            childAspectRatio: 1.25,
            mainAxisSpacing: 4,
            crossAxisSpacing: 4,
            children: entries
                .map(
                  (e) => InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: e.onTap,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(15),
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                e.tint.withValues(
                                  alpha: glass.isLight ? 0.22 : 0.34,
                                ),
                                e.tint.withValues(
                                  alpha: glass.isLight ? 0.08 : 0.14,
                                ),
                              ],
                            ),
                            border: Border.all(
                              color: e.tint.withValues(alpha: 0.32),
                              width: 1,
                            ),
                          ),
                          child: Icon(e.icon, color: e.tint, size: 22),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          e.translatedLabel,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
          ),
        ),
      ],
    );
  }
}

class _DonationCard extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return GlassCard(
      margin: const EdgeInsets.fromLTRB(12, 16, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Icon(Icons.favorite_rounded, size: 18, color: scheme.primary),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              '支持 VNDB',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
          ),
          TextButton(
            onPressed: () => _openExternal(AppLinks.patreon),
            child: const Text('Patreon'),
          ),
          TextButton(
            onPressed: () => _openExternal(AppLinks.subscribestar),
            child: const Text('SubscribeStar'),
          ),
        ],
      ),
    );
  }

  void _openExternal(String url) =>
      launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
}

class _StatsCard extends ConsumerWidget {
  const _StatsCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(homeStatsProvider);
    final scheme = Theme.of(context).colorScheme;

    return AsyncValueWidget(
      value: data,
      loading: const SizedBox(
        height: 110,
        child: Center(child: CircularProgressIndicator()),
      ),
      errorRetry: () => ref.read(homeStatsProvider.notifier).refresh(),
      data: (stats) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: GlassCard(
          margin: const EdgeInsets.symmetric(horizontal: 12),
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'VNDB 数据库统计',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: scheme.primary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${stats.vn} 部作品',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        _statInline(context, '版本', stats.releases),
                        _statInline(context, '角色', stats.chars),
                        _statInline(context, '制作商', stats.producers),
                        _statInline(context, 'Staff', stats.staff),
                        _statInline(context, '标签', stats.tags),
                        _statInline(context, '特征', stats.traits),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              ScallopedBadge(
                size: 62,
                onTap: () => context.push('/random'),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.auto_awesome,
                        size: 18, color: scheme.onPrimary),
                    const SizedBox(height: 2),
                    Text(
                      '探索',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: scheme.onPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statInline(BuildContext context, String label, int count) {
    return Text(
      '$label $count',
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
            fontWeight: FontWeight.w500,
          ),
    );
  }
}

class _RecentChangesSection extends ConsumerWidget {
  const _RecentChangesSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(homeRecentVnsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          title: '最近更改',
          icon: Icons.history_rounded,
          actionLabel: '更多',
          onAction: () => openWebView(
            context,
            AppLinks.recentChanges,
            title: '最近更改',
          ),
        ),
        SizedBox(
          height: 176,
          child: AsyncValueWidget<List<Vn>>(
            value: data,
            loading: const Center(child: CircularProgressIndicator()),
            errorRetry: () =>
                ref.read(homeRecentVnsProvider.notifier).refresh(),
            data: (recentVns) => recentVns.isEmpty
                ? const Center(child: Text('暂无'))
                : ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    itemCount: recentVns.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 10),
                    itemBuilder: (context, i) {
                      final vn = recentVns[i];
                      return SizedBox(
                        width: 132,
                        child: _VnCompactCard(
                          vn: vn,
                          onTap: () => context.push('/vn/${vn.id}'),
                        ),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }
}

/// "猜你喜欢" — recommendations based on the user's wishlist & finished VNs.
class _RecommendationsSection extends ConsumerWidget {
  const _RecommendationsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isAuthenticated =
        ref.watch(authNotifierProvider.select((s) => s.isAuthenticated));
    if (!isAuthenticated) return const SizedBox.shrink();
    final recs = ref.watch(recommendationsProvider);
    return AsyncValueWidget<List<Vn>>(
      value: recs,
      loading: const SizedBox(
        height: 176,
        child: Center(child: CircularProgressIndicator()),
      ),
      data: (list) {
        if (list.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionHeader(
              title: '猜你喜欢',
              icon: Icons.auto_awesome_rounded,
              actionLabel: '换一批',
              onAction: () {
                ref.read(recommendationsProvider.notifier).shuffleNext();
              },
            ),
            SizedBox(
              height: 176,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                itemCount: list.length,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (context, i) {
                  final vn = list[i];
                  return SizedBox(
                    width: 132,
                    child: _VnCompactCard(
                      vn: vn,
                      onTap: () => context.push('/vn/${vn.id}'),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 今日生日的角色区块，横向展示头像与名字。
class _TodayBirthdaysSection extends ConsumerWidget {
  const _TodayBirthdaysSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = ref.watch(l10nProvider);
    final async = ref.watch(todayBirthdaysProvider);
    return AsyncValueWidget<List<Character>>(
      value: async,
      loading: const SizedBox(
        height: 164,
        child: Center(child: CircularProgressIndicator()),
      ),
      data: (list) {
        if (list.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionHeader(
              title: l10n.tr('todayBirthdays'),
              icon: Icons.cake_rounded,
            ),
            SizedBox(
              height: 164,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                itemCount: list.length,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (context, i) => _BirthdayCard(character: list[i]),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 单个今日生日角色卡片：圆角头像 + 名字 + 原名。
class _BirthdayCard extends StatelessWidget {
  const _BirthdayCard({required this.character});
  final Character character;

  @override
  Widget build(BuildContext context) {
    final img = character.image?.url;
    final fallbackBg =
        Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5);
    return SizedBox(
      width: 112,
      child: GlassCard(
        borderRadius: 20,
        enableBlur: false,
        onTap: () => context.push('/character/${character.id}'),
        child: Column(
          children: [
            ClipRRect(
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(20)),
              child: SizedBox(
                height: 108,
                width: double.infinity,
                child: img != null
                    ? CachedNetworkImage(
                        imageUrl: img,
                        memCacheWidth: 240,
                        filterQuality: FilterQuality.medium,
                        fadeInDuration: const Duration(milliseconds: 120),
                        fit: BoxFit.cover,
                        placeholder: (_, __) => Container(color: fallbackBg),
                        errorWidget: (_, __, ___) => Container(
                          color: fallbackBg,
                          child: const Icon(Icons.person_outline, size: 32),
                        ),
                      )
                    : Container(
                        color: fallbackBg,
                        child: const Icon(Icons.person_outline, size: 32),
                      ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Column(
                children: [
                  Text(
                    character.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                  if (character.original != null)
                    Text(
                      character.original!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(fontSize: 10),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VnCompactCard extends StatelessWidget {
  const _VnCompactCard({required this.vn, this.onTap});
  final Vn vn;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final img = vn.image?.thumbnail ?? vn.image?.url;
    final fallbackBg =
        Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5);
    return GlassCard(
      borderRadius: 20,
      enableBlur: false,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            children: [
              ClipRRect(
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(20)),
                child: SizedBox(
                  height: 104,
                  width: double.infinity,
                  child: img != null
                      ? CachedNetworkImage(
                          imageUrl: img,
                          memCacheWidth: 260,
                          filterQuality: FilterQuality.medium,
                          fadeInDuration: const Duration(milliseconds: 120),
                          fit: BoxFit.cover,
                          placeholder: (_, __) => Container(color: fallbackBg),
                          errorWidget: (_, __, ___) => Container(
                            color: fallbackBg,
                            child: const Icon(Icons.book_outlined, size: 28),
                          ),
                        )
                      : Container(
                          color: fallbackBg,
                          child: const Icon(Icons.book_outlined, size: 28),
                        ),
                ),
              ),
              if (vn.rating != null)
                Positioned(
                  left: 7,
                  bottom: 7,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '★ ${(vn.rating! / 10).toStringAsFixed(1)}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  vn.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                  ),
                ),
                if (vn.released != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    vn.released!,
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(fontSize: 10),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ReleasesSection extends ConsumerWidget {
  const _ReleasesSection({
    required this.showUpcoming,
    required this.showJustReleased,
  });

  final bool showUpcoming;
  final bool showJustReleased;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final upcoming = showUpcoming ? ref.watch(homeUpcomingProvider) : null;
    final justReleased =
        showJustReleased ? ref.watch(homeJustReleasedProvider) : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showUpcoming && upcoming != null) ...[
          SectionHeader(
            title: '即将发售',
            icon: Icons.upcoming_rounded,
            actionLabel: '更多',
            onAction: () => context.push('/releases'),
          ),
          SizedBox(
            height: 184,
            child: AsyncValueWidget<List<Release>>(
              value: upcoming,
              loading: const Center(child: CircularProgressIndicator()),
              errorRetry: () =>
                  ref.read(homeUpcomingProvider.notifier).refresh(),
              data: (items) => items.isEmpty
                  ? const Center(child: Text('暂无'))
                  : ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 10),
                      itemBuilder: (context, i) {
                        final r = items[i];
                        return SizedBox(
                          width: 162,
                          child: ReleaseCard(
                            release: r,
                            onTap: () => context.push('/release/${r.id}'),
                          ),
                        );
                      },
                    ),
            ),
          ),
        ],
        if (showJustReleased && justReleased != null) ...[
          SectionHeader(
            title: '刚刚发售',
            icon: Icons.new_releases_rounded,
            actionLabel: '更多',
            onAction: () => context.push('/releases'),
          ),
          SizedBox(
            height: 184,
            child: AsyncValueWidget<List<Release>>(
              value: justReleased,
              loading: const Center(child: CircularProgressIndicator()),
              errorRetry: () =>
                  ref.read(homeJustReleasedProvider.notifier).refresh(),
              data: (items) => items.isEmpty
                  ? const Center(child: Text('暂无'))
                  : ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 10),
                      itemBuilder: (context, i) {
                        final r = items[i];
                        return SizedBox(
                          width: 162,
                          child: ReleaseCard(
                            release: r,
                            onTap: () => context.push('/release/${r.id}'),
                          ),
                        );
                      },
                    ),
            ),
          ),
        ],
      ],
    );
  }
}

class _SiteLinksSection extends StatelessWidget {
  const _SiteLinksSection();

  @override
  Widget build(BuildContext context) {
    const links = <_LinkEntry>[
      _LinkEntry('讨论版', Icons.forum_outlined, AppLinks.discussionBoard),
      _LinkEntry('FAQ', Icons.help_outline_rounded, AppLinks.faq),
      _LinkEntry('API', Icons.code_rounded, AppLinks.apiDocs),
      _LinkEntry('Dumps', Icons.storage_outlined, AppLinks.dumps),
      _LinkEntry('数据库讨论', Icons.dns_outlined, AppLinks.dbDiscussions),
      _LinkEntry('VN 讨论', Icons.book_online_outlined, AppLinks.vnDiscussions),
      _LinkEntry('最新评测', Icons.rate_review_outlined, AppLinks.reviews),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(title: '站点与社区', icon: Icons.public_rounded),
        GlassGroupCard(
          margin: const EdgeInsets.symmetric(horizontal: 12),
          children: links
              .map(
                (e) => ListTile(
                  leading: Icon(e.icon, size: 20),
                  title: Text(e.label, style: const TextStyle(fontSize: 14)),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                  onTap: () => openWebView(context, e.url, title: e.label),
                ),
              )
              .toList(),
        ),
      ],
    );
  }
}

class _LinkEntry {
  const _LinkEntry(this.label, this.icon, this.url);
  final String label;
  final IconData icon;
  final String url;
}

class _UserMenuSection extends ConsumerWidget {
  const _UserMenuSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authNotifierProvider);
    final user = auth.user;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(
            title: '我的菜单', icon: Icons.account_circle_outlined),
        GlassGroupCard(
          margin: const EdgeInsets.symmetric(horizontal: 12),
          children: [
            ListTile(
              leading: const Icon(Icons.person_outline_rounded, size: 20),
              title: Text('我的资料 (${user?.username ?? ""})',
                  style: const TextStyle(fontSize: 14)),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onTap: () =>
                  user != null ? openUserProfile(context, user.id) : null,
            ),
            ListTile(
              leading: const Icon(Icons.bookmark_outline_rounded, size: 20),
              title: const Text('我的 VN 列表', style: TextStyle(fontSize: 14)),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onTap: () => context.push('/list'),
            ),
            ListTile(
              leading: const Icon(Icons.star_outline_rounded, size: 20),
              title: const Text('我的投票', style: TextStyle(fontSize: 14)),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onTap: () => context.push('/list?tab=votes'),
            ),
            ListTile(
              leading: const Icon(Icons.card_giftcard_outlined, size: 20),
              title: const Text('我的愿望单', style: TextStyle(fontSize: 14)),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onTap: () => context.push('/list?tab=wishlist'),
            ),
            ListTile(
              leading: const Icon(Icons.favorite_outline_rounded, size: 20),
              title: const Text('关注列表', style: TextStyle(fontSize: 14)),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onTap: () => context.push('/followed-producers'),
            ),
            ListTile(
              leading: const Icon(Icons.history_rounded, size: 20),
              title: const Text('我的最近更改', style: TextStyle(fontSize: 14)),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onTap: () => user != null
                  ? openWebView(context, 'https://vndb.org/${user.id}/hist',
                      title: '我的最近更改')
                  : null,
            ),
            ListTile(
              leading: const Icon(Icons.label_outline_rounded, size: 20),
              title: const Text('我的标签', style: TextStyle(fontSize: 14)),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onTap: () => user != null
                  ? openWebView(context, 'https://vndb.org/${user.id}/tags',
                      title: '我的标签')
                  : null,
            ),
          ],
        ),
      ],
    );
  }
}

class _EditorSection extends StatelessWidget {
  const _EditorSection();

  @override
  Widget build(BuildContext context) {
    const items = <_LinkEntry>[
      _LinkEntry('图片审核', Icons.image_outlined, AppLinks.imageFlagging),
      _LinkEntry('添加 Visual Novel', Icons.add_rounded, AppLinks.addVn),
      _LinkEntry(
          '添加 Producer', Icons.business_center_outlined, AppLinks.addProducer),
      _LinkEntry('添加 Staff', Icons.person_add_outlined, AppLinks.addStaff),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(title: '编辑工具', icon: Icons.edit_outlined),
        GlassGroupCard(
          margin: const EdgeInsets.symmetric(horizontal: 12),
          children: items
              .map(
                (e) => ListTile(
                  leading: Icon(e.icon, size: 20),
                  title: Text(e.label, style: const TextStyle(fontSize: 14)),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                  onTap: () => openWebView(context, e.url, title: e.label),
                ),
              )
              .toList(),
        ),
      ],
    );
  }
}

class _SignInPrompt extends StatelessWidget {
  const _SignInPrompt();

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      margin: const EdgeInsets.fromLTRB(12, 16, 12, 0),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: const Icon(Icons.login_rounded),
        title: const Text('登录以管理你的列表',
            style: TextStyle(fontWeight: FontWeight.w600)),
        subtitle: const Text('使用 API Token 登录后可访问你的个人列表、投票与愿望单。'),
        trailing: FilledButton(
          onPressed: () => GoRouter.of(context).push('/login'),
          child: const Text('登录'),
        ),
      ),
    );
  }
}

class _FooterSection extends StatelessWidget {
  const _FooterSection();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        children: [
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 12,
            children: [
              TextButton(
                onPressed: () =>
                    openWebView(context, AppLinks.privacy, title: '隐私政策'),
                child: const Text('隐私政策'),
              ),
              TextButton(
                onPressed: () => context.push('/about'),
                child: const Text('关于'),
              ),
              TextButton(
                onPressed: () => context.push('/settings'),
                child: const Text('设置'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '数据来源: vndb.org · 非官方客户端',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
