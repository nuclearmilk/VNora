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
import '../../core/services/friend_service.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/async_value_widget.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/release_card.dart';
import '../../widgets/section_header.dart';
import '../../widgets/silent_pull_to_refresh.dart';
import 'home_provider.dart';

/// Shares real-time horizontal page offset and explicit nav-bar tab taps
/// between [HomeShell] and [HomeBranchPageContainer].
class _HomePageProgressScope extends InheritedWidget {
  const _HomePageProgressScope({
    required this.pageNotifier,
    required this.tabRequestNotifier,
    required super.child,
  });

  final ValueNotifier<double> pageNotifier;
  final ValueNotifier<({int index, int seq})?> tabRequestNotifier;

  static _HomePageProgressScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_HomePageProgressScope>();

  @override
  bool updateShouldNotify(_HomePageProgressScope oldWidget) =>
      pageNotifier != oldWidget.pageNotifier ||
      tabRequestNotifier != oldWidget.tabRequestNotifier;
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
  final ValueNotifier<({int index, int seq})?> _tabRequest =
      ValueNotifier<({int index, int seq})?>(null);
  int _tapSeq = 0;

  @override
  void initState() {
    super.initState();
    _pageProgress =
        ValueNotifier<double>(widget.navigationShell.currentIndex.toDouble());
  }

  @override
  void dispose() {
    _pageProgress.dispose();
    _tabRequest.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    return _HomePageProgressScope(
      pageNotifier: _pageProgress,
      tabRequestNotifier: _tabRequest,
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
            _tabRequest.value = (index: index, seq: ++_tapSeq);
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
  int _animationGeneration = 0;
  bool _isUserDragging = false;
  int? _pendingSwipeBranchIndex;
  ValueNotifier<double>? _pageNotifier;
  ValueNotifier<({int index, int seq})?>? _tabRequestNotifier;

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
    final scope = _HomePageProgressScope.maybeOf(context);
    _pageNotifier = scope?.pageNotifier;
    final nextReq = scope?.tabRequestNotifier;
    if (_tabRequestNotifier != nextReq) {
      _tabRequestNotifier?.removeListener(_handleTabRequest);
      _tabRequestNotifier = nextReq;
      _tabRequestNotifier?.addListener(_handleTabRequest);
    }
  }

  void _handleScroll() {
    if (!_pageController.hasClients) return;
    final page = _pageController.page;
    if (page != null && _pageNotifier != null) {
      _pageNotifier!.value = page;
    }
  }

  void _handleTabRequest() {
    final req = _tabRequestNotifier?.value;
    if (req == null) return;
    _animateToBranch(req.index, force: true);
  }

  void _animateToBranch(
    int target, {
    bool fromDidUpdate = false,
    bool force = false,
  }) {
    if (!_pageController.hasClients) return;
    if (!force && _isUserDragging && target == _pendingSwipeBranchIndex) {
      return;
    }
    if (_programmaticTarget == target) return;
    final rawPage = _pageController.page ?? target.toDouble();
    if ((rawPage - target).abs() <= 0.001 && _programmaticTarget == null) {
      return;
    }

    _isUserDragging = false;
    _pendingSwipeBranchIndex = null;
    final gen = ++_animationGeneration;
    if (fromDidUpdate) {
      _programmaticTarget = target;
    } else {
      setState(() => _programmaticTarget = target);
    }
    _pageController
        .animateToPage(
          target,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
      if (mounted && _animationGeneration == gen) {
        setState(() => _programmaticTarget = null);
      }
    });
  }

  @override
  void didUpdateWidget(HomeBranchPageContainer oldWidget) {
    super.didUpdateWidget(oldWidget);
    _animateToBranch(
      widget.navigationShell.currentIndex,
      fromDidUpdate: true,
    );
  }

  @override
  void dispose() {
    _tabRequestNotifier?.removeListener(_handleTabRequest);
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final swipeMode = ref.watch(
      themeNotifierProvider.select((s) => s.horizontalSwipeMode),
    );
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.depth != 0) return false;
        if (notification is ScrollStartNotification &&
            notification.dragDetails != null) {
          _isUserDragging = true;
          if (_programmaticTarget != null) {
            _animationGeneration++;
            setState(() => _programmaticTarget = null);
          }
        } else if (notification is ScrollEndNotification) {
          _isUserDragging = false;
          _pendingSwipeBranchIndex = null;
          if (_programmaticTarget == null && _pageController.hasClients) {
            final settled = _pageController.page?.round();
            if (settled != null &&
                settled != widget.navigationShell.currentIndex) {
              widget.navigationShell.goBranch(settled);
            }
          }
        }
        return false;
      },
      child: PageView(
        controller: _pageController,
        physics: swipeMode == HorizontalSwipeMode.mainPages
            ? const AlwaysScrollableScrollPhysics()
            : const NeverScrollableScrollPhysics(),
        onPageChanged: (index) {
          if (_programmaticTarget != null) {
            return;
          }
          if (index != widget.navigationShell.currentIndex) {
            _pendingSwipeBranchIndex = index;
            widget.navigationShell.goBranch(index);
          }
        },
        children: [
          for (var i = 0; i < widget.children.length; i++)
            _BranchKeepAlive(
              key: ValueKey('branch_keepalive_$i'),
              child: TickerMode(
                enabled: i == widget.navigationShell.currentIndex ||
                    i == _programmaticTarget,
                child: widget.children[i],
              ),
            ),
        ],
      ),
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
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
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
          child: ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: Builder(
              builder: (context) {
                final navBarContainer = Container(
                  height: 58,
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: glass.glassHigh,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: glass.controlBorder, width: 1),
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final count = destinations.length;
                      final slotWidth = constraints.maxWidth / count;

                      return Stack(
                        children: [
                          ValueListenableBuilder<double>(
                            valueListenable: pageProgress,
                            builder: (context, rawPage, child) {
                              final clampedPage =
                                  rawPage.clamp(0.0, count - 1.0);
                              return Positioned(
                                left: clampedPage * slotWidth,
                                top: 0,
                                bottom: 0,
                                width: slotWidth,
                                child: child!,
                              );
                            },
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
                          _NavBarButtonsRow(
                            pageProgress: pageProgress,
                            destinations: destinations,
                            onSelected: onSelected,
                          ),
                        ],
                      );
                    },
                  ),
                );
                if (glass.material == GlassMaterial.tinted) {
                  return navBarContainer;
                }
                return BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                  child: navBarContainer,
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Rebuilds the 4 nav buttons only when the rounded active tab index changes,
/// avoiding redundant text/icon widget rebuilds on every swipe pixel.
class _NavBarButtonsRow extends StatefulWidget {
  const _NavBarButtonsRow({
    required this.pageProgress,
    required this.destinations,
    required this.onSelected,
  });

  final ValueNotifier<double> pageProgress;
  final List<_NavItem> destinations;
  final ValueChanged<int> onSelected;

  @override
  State<_NavBarButtonsRow> createState() => _NavBarButtonsRowState();
}

class _NavBarButtonsRowState extends State<_NavBarButtonsRow> {
  late int _activeIndex;

  @override
  void initState() {
    super.initState();
    _activeIndex = _clampedIndex();
    widget.pageProgress.addListener(_onProgress);
  }

  @override
  void didUpdateWidget(_NavBarButtonsRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pageProgress != widget.pageProgress) {
      oldWidget.pageProgress.removeListener(_onProgress);
      widget.pageProgress.addListener(_onProgress);
    }
    _activeIndex = _clampedIndex();
  }

  @override
  void dispose() {
    widget.pageProgress.removeListener(_onProgress);
    super.dispose();
  }

  int _clampedIndex() =>
      widget.pageProgress.value.round().clamp(0, widget.destinations.length - 1);

  void _onProgress() {
    final next = _clampedIndex();
    if (next != _activeIndex) {
      setState(() => _activeIndex = next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        for (var i = 0; i < widget.destinations.length; i++)
          Expanded(
            child: _buildNavButton(
              scheme,
              widget.destinations[i],
              i == _activeIndex,
              () => widget.onSelected(i),
            ),
          ),
      ],
    );
  }

  Widget _buildNavButton(
    ColorScheme scheme,
    _NavItem item,
    bool selected,
    VoidCallback onTap,
  ) {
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
    final authSlice = ref.watch(
      authNotifierProvider.select((s) => (s.isAuthenticated, s.user?.username)),
    );
    final isAuthenticated = authSlice.$1;
    final username = authSlice.$2;
    final l10n = ref.watch(l10nProvider);
    final unreadCount =
        ref.watch(followServiceProvider.select((s) => s.unreadCount));
    final layoutSlice = ref.watch(
      themeNotifierProvider
          .select((s) => (s.homeModuleOrder, s.hiddenHomeModules)),
    );
    final visibleModules = [
      for (final m in layoutSlice.$1)
        if (!layoutSlice.$2.contains(m)) m,
    ];
    final scheme = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'VNora',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            if (isAuthenticated && username != null)
              Text(
                'Hello, $username',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontSize: 11,
                    ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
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
                if (unreadCount > 0)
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
                        unreadCount > 9 ? '9+' : '$unreadCount',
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
          const SizedBox(width: 4),
        ],
      ),
      body: SilentPullToRefresh(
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
            ref.read(friendServiceProvider.notifier).syncAll(force: false),
          ]);
        },
        child: ListView(
          scrollCacheExtent: const ScrollCacheExtent.pixels(600),
          padding: EdgeInsets.only(top: 6, bottom: bottomInset + 104),
          children: [
            for (final module in visibleModules)
              _buildModule(module, isAuthenticated),
            const _DonationCard(),
            const _FooterSection(),
          ],
        ),
      ),
    );
  }

  Widget _buildModule(HomeModule module, bool isAuthenticated) {
    switch (module) {
      case HomeModule.menuGrid:
        return const _MenuGrid();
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

/// Formats an integer with ASCII thousands separators (e.g. `69344` -> `69,344`).
String formatStatCount(int count) {
  final negative = count < 0;
  final digits = count.abs().toString();
  if (digits.length <= 3) return negative ? '-$digits' : digits;
  final buf = StringBuffer();
  final firstGroup = digits.length % 3;
  if (firstGroup > 0) {
    buf.write(digits.substring(0, firstGroup));
  }
  for (var i = firstGroup; i < digits.length; i += 3) {
    if (buf.isNotEmpty) buf.write(',');
    buf.write(digits.substring(i, i + 3));
  }
  return negative ? '-${buf.toString()}' : buf.toString();
}

/// Database menu section rendered as 2 primary feature cards followed by a
/// 7-row grouped list card, sharing live counts from [homeStatsProvider].
class _MenuGrid extends ConsumerWidget {
  const _MenuGrid();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final stats = ref.watch(homeStatsProvider).valueOrNull;

    Widget buildFeatureCard({
      required String title,
      required IconData icon,
      required String route,
      String? subtitle,
    }) {
      return Expanded(
        child: GlassCard(
          padding: const EdgeInsets.all(14),
          onTap: () => context.push(route),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: scheme.primary.withValues(alpha: 0.28),
                    width: 1,
                  ),
                ),
                child: Icon(icon, color: scheme.primary, size: 18),
              ),
              const SizedBox(height: 10),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontSize: 11,
                      ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
      );
    }

    Widget buildListRow({
      required String label,
      required IconData icon,
      required String route,
      int? count,
    }) {
      return InkWell(
        onTap: () => context.push(route),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: scheme.primary.withValues(alpha: 0.28),
                      width: 1,
                    ),
                  ),
                  child: Icon(icon, color: scheme.primary, size: 17),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (count != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    formatStatCount(count),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontSize: 11,
                        ),
                  ),
                ],
                const SizedBox(width: 4),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(
          title: '探索数据库',
          icon: Icons.explore_outlined,
          padding: EdgeInsets.fromLTRB(16, 12, 16, 8),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                buildFeatureCard(
                  title: '视觉小说',
                  icon: Icons.menu_book_rounded,
                  route: '/vns',
                  subtitle: stats != null
                      ? '${formatStatCount(stats.vn)} 部作品'
                      : null,
                ),
                const SizedBox(width: 10),
                buildFeatureCard(
                  title: '角色图鉴',
                  icon: Icons.face_rounded,
                  route: '/characters',
                  subtitle: stats != null
                      ? '${formatStatCount(stats.chars)} 位角色'
                      : null,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        GlassGroupCard(
          margin: const EdgeInsets.symmetric(horizontal: 12),
          children: [
            buildListRow(
              label: '标签词典',
              icon: Icons.label_rounded,
              route: '/tags',
              count: stats?.tags,
            ),
            buildListRow(
              label: '发行版本',
              icon: Icons.album_rounded,
              route: '/releases',
              count: stats?.releases,
            ),
            buildListRow(
              label: '制作商',
              icon: Icons.business_rounded,
              route: '/producers',
              count: stats?.producers,
            ),
            buildListRow(
              label: '制作人员',
              icon: Icons.palette_rounded,
              route: '/staff',
              count: stats?.staff,
            ),
            buildListRow(
              label: '角色特征',
              icon: Icons.auto_awesome_rounded,
              route: '/traits',
              count: stats?.traits,
            ),
            buildListRow(
              label: '名言语录',
              icon: Icons.format_quote_rounded,
              route: '/quotes',
            ),
            buildListRow(
              label: '用户查询',
              icon: Icons.group_rounded,
              route: '/users',
            ),
          ],
        ),
      ],
    );
  }
}

class _DonationCard extends StatelessWidget {
  const _DonationCard();

  @override
  Widget build(BuildContext context) {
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
                      '${formatStatCount(stats.vn)} 部作品',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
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
    final user = ref.watch(authNotifierProvider.select((s) => s.user));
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
              onTap: () => context.push('/my-list'),
            ),
            ListTile(
              leading: const Icon(Icons.star_outline_rounded, size: 20),
              title: const Text('我的投票', style: TextStyle(fontSize: 14)),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onTap: () => context.push('/my-list?tab=votes'),
            ),
            ListTile(
              leading: const Icon(Icons.card_giftcard_outlined, size: 20),
              title: const Text('我的愿望单', style: TextStyle(fontSize: 14)),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onTap: () => context.push('/my-list?tab=wishlist'),
            ),
            ListTile(
              leading: const Icon(Icons.people_outline_rounded, size: 20),
              title: const Text('好友关注', style: TextStyle(fontSize: 14)),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onTap: () => context.push('/friends'),
            ),
            ListTile(
              leading: const Icon(Icons.favorite_outline_rounded, size: 20),
              title: const Text('关注制作商', style: TextStyle(fontSize: 14)),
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
