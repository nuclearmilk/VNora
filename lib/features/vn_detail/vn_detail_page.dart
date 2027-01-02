import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/vndb_client.dart';
import '../../core/constants/app_constants.dart';
import '../../core/models/list_entry.dart';
import '../../core/models/release.dart';
import '../../core/models/character.dart';
import '../../core/models/vn.dart';
import '../../core/i18n/vndb_zh.dart';
import '../../core/services/translation_service.dart';
import '../../core/providers/auth_provider.dart';
import '../../core/providers/detail_providers.dart';
import '../../core/providers/locale_provider.dart';
import '../../core/providers/theme_provider.dart';
import '../../core/router/app_router.dart';
import '../../core/services/browsing_history_service.dart';
import '../../core/services/friend_service.dart';
import '../../core/services/friend_taste_analyzer.dart';
import '../../core/services/vndb_web_data_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/title_resolver.dart';
import '../../widgets/async_value_widget.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/nsf_image.dart';
import '../../widgets/section_header.dart';
import '../../widgets/vndb_icons.dart';
import '../../core/l10n/app_localizations.dart';
import '../../widgets/vndb_rich_text.dart';
import 'cross_search_sheet.dart';
import 'length_vote_page.dart';
import 'list_edit_dialog.dart';
import 'vn_reviews_tab.dart';
import 'vn_vote_stats_card.dart';
import 'vote_dialog.dart';

/// Detailed view for a single visual novel.
class VnDetailPage extends ConsumerWidget {
  const VnDetailPage({
    super.key,
    required this.id,
    this.initialListEntry,
  });

  final String id;
  final UlistEntry? initialListEntry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vn = ref.watch(vnDetailProvider(id));
    // Kick off overview dependencies in parallel; characters load lazily when
    // the user opens the Characters tab.
    ref.listen(releasesByVnProvider(id), (_, __) {});
    ref.listen(userVnListEntryProvider(id), (_, __) {});
    ref.listen(vnVoteStatsProvider(id), (_, __) {});
    return Scaffold(
      body: AsyncValueWidget(
        value: vn,
        data: (data) => _VnDetailView(
          vn: data,
          id: id,
          initialListEntry: initialListEntry,
        ),
        errorRetry: () => ref.invalidate(vnDetailProvider(id)),
      ),
      floatingActionButton: vn.maybeWhen(
        data: (d) => _AddToListFab(vnId: d.id),
        orElse: () => const SizedBox.shrink(),
      ),
    );
  }
}

class _AddToListFab extends ConsumerWidget {
  const _AddToListFab({required this.vnId});
  final String vnId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authNotifierProvider);
    final isGuest = !auth.isAuthenticated;
    if (!isGuest && !auth.canWriteList) return const SizedBox.shrink();
    return FloatingActionButton.extended(
      shape: const StadiumBorder(),
      icon: const Icon(Icons.bookmark_add_rounded),
      label: Text(isGuest ? '加入本地列表' : '加入列表'),
      onPressed: () => showDialog<void>(
        context: context,
        builder: (_) => ListEditDialog(vnId: vnId),
      ),
    );
  }
}

class _VnDetailView extends ConsumerStatefulWidget {
  const _VnDetailView({
    required this.vn,
    required this.id,
    this.initialListEntry,
  });

  final Vn vn;
  final String id;
  final UlistEntry? initialListEntry;

  @override
  ConsumerState<_VnDetailView> createState() => _VnDetailViewState();
}

class _VnDetailViewState extends ConsumerState<_VnDetailView>
    with TickerProviderStateMixin {
  late TabController _tabController;
  bool _hasReviewsTab = false;

  @override
  void initState() {
    super.initState();
    _hasReviewsTab = ref.read(themeNotifierProvider).showDetailReviewsTab;
    _tabController = TabController(
      length: _hasReviewsTab ? 5 : 4,
      vsync: this,
    );
    // Record this VN in the browsing history (most-recent first).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(browsingHistoryProvider.notifier).record(widget.id);
    });
  }

  void _syncTabControllerLength(bool showReviewsTab) {
    if (_hasReviewsTab == showReviewsTab) return;
    final oldController = _tabController;
    final prevIndex = oldController.index;
    _hasReviewsTab = showReviewsTab;
    final nextLen = showReviewsTab ? 5 : 4;
    setState(() {
      _tabController = TabController(
        length: nextLen,
        initialIndex: prevIndex.clamp(0, nextLen - 1),
        vsync: this,
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      oldController.dispose();
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vn = widget.vn;
    final titleMode =
        ref.watch(themeNotifierProvider.select((s) => s.titleDisplay));
    final showReviewsTab =
        ref.watch(themeNotifierProvider.select((s) => s.showDetailReviewsTab));
    ref.listen<bool>(
      themeNotifierProvider.select((s) => s.showDetailReviewsTab),
      (_, next) => _syncTabControllerLength(next),
    );
    final displayTitle = TitleResolver.resolve(vn, titleMode);
    final secondaryTitle = TitleResolver.secondary(vn, titleMode);

    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);

    return NestedScrollView(
      headerSliverBuilder: (context, innerBoxIsScrolled) => [
        // --- 1. Frosted top nav bar ---
        SliverAppBar(
          pinned: true,
          expandedHeight: 0,
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          leading: IconButton(
            icon: Icon(Icons.arrow_back_rounded,
                size: 22, color: scheme.onSurface),
            onPressed: () => Navigator.of(context).maybePop(),
            tooltip: '返回',
          ),
          actions: [
            PopupMenuButton<String>(
              icon: Icon(Icons.share_rounded,
                  size: 21, color: scheme.onSurface),
              tooltip: '分享',
              onSelected: (value) {
                if (value == 'copy_link') {
                  _shareVn(context, vn);
                } else if (value == 'cross_search') {
                  showCrossSearchSheet(context, vn);
                }
              },
              itemBuilder: (ctx) {
                final l10n = ref.read(l10nProvider);
                return [
                  PopupMenuItem<String>(
                    value: 'copy_link',
                    child: Row(
                      children: [
                        Icon(Icons.link_rounded,
                            size: 18, color: scheme.primary),
                        const SizedBox(width: 10),
                        Text(l10n.tr('copyVnLink')),
                      ],
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'cross_search',
                    child: Row(
                      children: [
                        Icon(Icons.travel_explore_rounded,
                            size: 18, color: scheme.primary),
                        const SizedBox(width: 10),
                        Text(l10n.tr('crossSearchExternalMenu')),
                      ],
                    ),
                  ),
                ];
              },
            ),
            const SizedBox(width: 6),
          ],
        ),

        // --- 2. Main info area: left cover + right text ---
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Cover with rounded corners + soft shadow
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: scheme.primary.withValues(
                          alpha: glass.isLight ? 0.18 : 0.30,
                        ),
                        blurRadius: 18,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: SizedBox(
                      width: 118,
                      height: 168,
                      child: nsfImageFromRef(
                        vn.image,
                        width: 118,
                        height: 168,
                        fit: BoxFit.cover,
                        placeholder: Container(
                          color: scheme.surfaceContainerHighest,
                          child: const Icon(Icons.book_outlined, size: 40),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                // Right side: title + dev/play status
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      GestureDetector(
                        onLongPress: () {
                          Clipboard.setData(ClipboardData(text: displayTitle));
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('已复制标题')),
                          );
                        },
                        child: Text(
                          displayTitle,
                          style: Theme.of(context)
                              .textTheme
                              .titleLarge
                              ?.copyWith(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                height: 1.25,
                              ),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (secondaryTitle != null &&
                          secondaryTitle != displayTitle) ...[
                        const SizedBox(height: 4),
                        GestureDetector(
                          onLongPress: () {
                            Clipboard.setData(
                                ClipboardData(text: secondaryTitle));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('已复制副标题')),
                            );
                          },
                          child: Text(
                            secondaryTitle,
                            style: Theme.of(context)
                                .textTheme
                                .bodyMedium
                                ?.copyWith(
                                  fontSize: 13,
                                  color: scheme.onSurfaceVariant,
                                ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      if (vn.developers.isNotEmpty)
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            for (final dev in vn.developers)
                              _ClickableDeveloper(
                                name: dev.name,
                                onTap: dev.id.isNotEmpty
                                    ? () => context.push('/producer/${dev.id}')
                                    : null,
                              ),
                          ],
                        ),
                      if ((vn.released != null &&
                              vn.released!.trim().isNotEmpty) ||
                          vn.devstatus != 0) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            if (vn.released != null &&
                                vn.released!.trim().isNotEmpty)
                              _HeaderPill(
                                text: '发售时间 · ${vn.released!.trim()}',
                                backgroundColor: glass.pillBg,
                                foregroundColor: scheme.primary,
                              ),
                            if (vn.devstatus == 1)
                              _HeaderPill(
                                text: '开发中',
                                backgroundColor: glass.pillBg,
                                foregroundColor: scheme.onSurfaceVariant,
                              )
                            else if (vn.devstatus == 2)
                              _HeaderPill(
                                text: '已取消',
                                backgroundColor:
                                    scheme.errorContainer.withValues(alpha: 0.75),
                                foregroundColor: scheme.onErrorContainer,
                              ),
                          ],
                        ),
                      ],
                      Consumer(
                        builder: (context, badgeRef, _) {
                          final userListEntry =
                              badgeRef.watch(userVnListEntryProvider(vn.id));
                          final canWriteList = badgeRef.watch(
                            authNotifierProvider.select(
                              (a) => !a.isAuthenticated || a.canWriteList,
                            ),
                          );
                          return _UserListStatusBadges(
                            vnId: vn.id,
                            entryAsync: userListEntry,
                            initialEntry: widget.initialListEntry,
                            canEdit: canWriteList,
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),

        // --- 3. Single-layer Frosted Stats Telemetry Card ---
        SliverToBoxAdapter(
          child: GlassCard(
            margin: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
            child: Row(
              children: [
                ScallopedBadge(
                  size: 54,
                  onTap: () => _openVote(context, vn),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        vn.rating != null
                            ? (vn.rating! / 10).toStringAsFixed(1)
                            : '-',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: scheme.onPrimary,
                          height: 1.1,
                        ),
                      ),
                      Text(
                        '评分',
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w600,
                          color: scheme.onPrimary.withValues(alpha: 0.9),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                _StatColumn(
                  label: '投票',
                  value: '${vn.votecount}',
                  onTap: () => context.push(
                    '/vn/${vn.id}/votes?title=${Uri.encodeComponent(displayTitle)}',
                  ),
                ),
                Consumer(
                  builder: (context, rankRef, _) {
                    final ratingRank = rankRef.watch(vnRatingRankProvider(vn.id));
                    return _StatColumn(
                      label: '贝叶斯排名',
                      value: ratingRank.when(
                        data: (rank) => rank != null ? '#$rank' : '-',
                        loading: () => '...',
                        error: (_, __) => '-',
                      ),
                    );
                  },
                ),
                _StatColumn(
                  label: '时长',
                  value: vn.lengthMinutes != null
                      ? '${(vn.lengthMinutes! / 60).toStringAsFixed(1)}h'
                      : vn.lengthLabel,
                  onTap: () => _openLengthVote(context, vn),
                ),
              ],
            ),
          ),
        ),

        // --- 4. Flat Pill Tab Bar (All tabs fit cleanly in one screen width) ---
        SliverToBoxAdapter(
          child: SizedBox(
            height: 44,
            child: TabBar(
              controller: _tabController,
              isScrollable: false,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
              labelPadding: EdgeInsets.zero,
              dividerColor: Colors.transparent,
              indicatorSize: TabBarIndicatorSize.tab,
              indicator: BoxDecoration(
                color: scheme.primary,
                borderRadius: BorderRadius.circular(999),
              ),
              labelColor: scheme.onPrimary,
              unselectedLabelColor: scheme.onSurfaceVariant,
              labelStyle:
                  const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              unselectedLabelStyle:
                  const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
              splashBorderRadius: BorderRadius.circular(999),
              tabs: [
                const Tab(text: '概况'),
                const Tab(text: '角色'),
                const Tab(text: '版本'),
                const Tab(text: '人员'),
                if (showReviewsTab) const Tab(text: '评论'),
              ],
            ),
          ),
        ),
      ],
      body: TabBarView(
            controller: _tabController,
            children: [
              // Overview tab
              _OverviewTab(
                vn: vn,
                displayTitle: displayTitle,
                onOpenReviewsTab: showReviewsTab
                    ? () => _tabController.animateTo(4)
                    : null,
              ),
              // Characters tab (lazy-fetched on tab mount)
              _CharactersTab(vnId: vn.id),
              // Releases tab
              _ReleasesTab(vnId: vn.id),
              // Staff tab
              _StaffTab(vn: vn),
              // Reviews tab (optional, disabled by default in Settings)
              if (showReviewsTab) VnReviewsTab(vnId: vn.id),
            ],
          ),
    );
  }

  void _shareVn(BuildContext context, Vn vn) async {
    final url = 'https://vndb.org/${vn.id}';
    await Clipboard.setData(ClipboardData(text: url));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已复制链接: $url'), duration: const Duration(seconds: 2)),
    );
  }

  /// Opens the quick vote dialog. Requires an authenticated user with list
  /// write permission (voting is implemented via PATCH /ulist/<id> with the
  /// `vote` field, which is the VNDB mechanism for casting a rating).
  void _openVote(BuildContext context, Vn vn) {
    final auth = ref.read(authNotifierProvider);
    if (auth.isAuthenticated && !auth.canWriteList) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先在 VNDB 获取 listwrite 权限的 Token 以投票')),
      );
      return;
    }
    showDialog<bool>(
      context: context,
      builder: (_) => VoteDialog(vnId: vn.id, vnTitle: vn.title),
    ).then((voted) {
      if (voted == true && context.mounted) {
        ref.invalidate(vnDetailProvider(vn.id));
      }
    });
  }

  /// Opens the full official play time / length voting page.
  void _openLengthVote(BuildContext context, Vn vn) {
    Navigator.of(context)
        .push<bool>(
          MaterialPageRoute(
            builder: (_) => LengthVotePage(
              vnId: vn.id,
              vnTitle: vn.title,
              currentLengthMinutes: vn.lengthMinutes,
              currentLengthVotes: vn.lengthVotes,
            ),
          ),
        )
        .then((saved) {
      if (saved == true && context.mounted) {
        ref.invalidate(vnDetailProvider(vn.id));
      }
    });
  }
}

/// A clickable developer name under the VN title that opens `/producer/:id`.
class _ClickableDeveloper extends StatelessWidget {
  const _ClickableDeveloper({required this.name, this.onTap});

  final String name;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            name,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: primary,
                ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (onTap != null)
          Icon(
            Icons.chevron_right_rounded,
            size: 16,
            color: primary.withValues(alpha: 0.8),
          ),
      ],
    );
    if (onTap == null) return content;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: content,
        ),
      ),
    );
  }
}

class _HeaderPill extends StatelessWidget {
  const _HeaderPill({
    required this.text,
    required this.backgroundColor,
    required this.foregroundColor,
    this.leading,
    this.onTap,
  });

  final String text;
  final Color backgroundColor;
  final Color foregroundColor;
  final Widget? leading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading != null) ...[
            leading!,
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: foregroundColor,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return pill;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: pill,
      ),
    );
  }
}

/// Renders the user's own list status labels below the release date.
/// When a label is `Finished` and the user has filled in a finish date,
/// that date is appended; otherwise only the label name is shown.
class _UserListStatusBadges extends StatelessWidget {
  const _UserListStatusBadges({
    required this.vnId,
    required this.entryAsync,
    this.initialEntry,
    required this.canEdit,
  });

  final String vnId;
  final AsyncValue<UlistEntry?> entryAsync;
  final UlistEntry? initialEntry;
  final bool canEdit;

  @override
  Widget build(BuildContext context) {
    final entry = entryAsync.hasValue ? entryAsync.valueOrNull : initialEntry;
    if (entry == null) return const SizedBox.shrink();

    final statusLabels = entry.labels
        .where((l) => l.id != 0 && l.id != AppConstants.labelVoted)
        .toList();
    if (statusLabels.isEmpty) return const SizedBox.shrink();

    final finishedDate = entry.finished?.trim();
    final hasFinishedDate = finishedDate != null && finishedDate.isNotEmpty;
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          for (final l in statusLabels)
            _HeaderPill(
              leading: l.id >= 1 && l.id <= 6
                  ? VndbIcons.listImage(l.id, size: 13)
                  : null,
              text: (l.id == AppConstants.labelFinished ||
                          l.label.toLowerCase() == 'finished') &&
                      hasFinishedDate
                  ? '${l.label} · $finishedDate'
                  : l.label,
              backgroundColor: glass.pillBg,
              foregroundColor: scheme.primary,
              onTap: canEdit
                  ? () => showDialog<void>(
                        context: context,
                        builder: (_) => ListEditDialog(vnId: vnId),
                      )
                  : null,
            ),
        ],
      ),
    );
  }
}

/// A three-column stat display: label on top, value below.
class _StatColumn extends StatelessWidget {
  const _StatColumn({required this.label, required this.value, this.onTap});
  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Column(
      children: [
        Text(
          value,
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
    if (onTap == null) return Expanded(child: content);
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: content,
        ),
      ),
    );
  }
}

// ---- Tab content widgets ----

/// Overview tab: description, tags, screenshots, relations, extlinks.
class _OverviewTab extends ConsumerStatefulWidget {
  const _OverviewTab({
    required this.vn,
    required this.displayTitle,
    this.onOpenReviewsTab,
  });

  final Vn vn;
  final String displayTitle;
  final VoidCallback? onOpenReviewsTab;

  @override
  ConsumerState<_OverviewTab> createState() => _OverviewTabState();
}

class _OverviewTabState extends ConsumerState<_OverviewTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final vn = widget.vn;
    final displayTitle = widget.displayTitle;
    final onOpenReviewsTab = widget.onOpenReviewsTab;
    final releases = ref.watch(releasesByVnProvider(vn.id));
    final hideDetailLangPlat =
        ref.watch(themeNotifierProvider.select((s) => s.hideDetailLangPlat));
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      children: [
        // Zero-request local-cache friend evaluations (hidden if no friend played it)
        _FriendReviewsCard(vnId: vn.id),
        // Description with translation
        _DescriptionSection(vnId: vn.id, description: vn.description),
        // Info rows
        _Section(
          title: '详情',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!hideDetailLangPlat && vn.platforms.isNotEmpty)
                _IconInfoRow(
                  label: '平台',
                  icons: VndbIcons.platRow(vn.platforms, size: 16),
                  text: vn.platforms.join(', '),
                ),
              if (!hideDetailLangPlat && vn.languages.isNotEmpty)
                _IconInfoRow(
                  label: '语言',
                  icons: VndbIcons.langRow(vn.languages, size: 16),
                  text: vn.languages.join(', '),
                ),
              if (vn.olang != null) _InfoRow('原始语言', vn.olang!),
              if (vn.lengthMinutes != null)
                _InfoRow('时长',
                    '约 ${(vn.lengthMinutes! / 60).toStringAsFixed(1)} 小时 (${vn.lengthLabel})'),
              if (vn.developers.isNotEmpty)
                _InfoChipRow(
                  label: '开发商',
                  chips: vn.developers
                      .map((d) => _NamedChip(
                            id: d.id,
                            name: d.name,
                            routePrefix: '/producer',
                          ))
                      .toList(),
                ),
              if (releases.hasValue && releases.value!.isNotEmpty)
                _PublisherRow(releases: releases.value!),
            ],
          ),
        ),
        // Aliases
        if (vn.aliases.isNotEmpty)
          _Section(
            title: '别名',
            child: Text(
              vn.aliases.join(', '),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        // Tags (collapsible)
        if (vn.tags.isNotEmpty) _CollapsibleTagsSection(tags: vn.tags),
        // Screenshots
        if (vn.screenshots.isNotEmpty) ...[
          const SizedBox(height: 4),
          const SectionHeader(
              title: '截图', icon: Icons.photo_outlined, padding: EdgeInsets.zero),
          const SizedBox(height: 10),
          SizedBox(
            height: 180,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: vn.screenshots.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (context, i) {
                final shot = vn.screenshots[i];
                final url = shot.image?.url ?? shot.image?.thumbnail;
                return GestureDetector(
                  onTap: () => _showFullScreen(context, url),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: SizedBox(
                      width: 248,
                      child: nsfImageFromRef(
                        shot.image,
                        fit: BoxFit.cover,
                        width: 248,
                        placeholder: Container(
                          width: 248,
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 14),
        ],
        // Relations
        if (vn.relations.isNotEmpty) ...[
          const SectionHeader(
              title: '相关作品',
              icon: Icons.link_rounded,
              padding: EdgeInsets.only(top: 4, bottom: 8)),
          GlassGroupCard(
            children: [
              for (final r in vn.relations)
                ListTile(
                  dense: true,
                  title: Text(
                    TitleResolver.resolveTitles(
                      title: r.title,
                      alttitle: r.alttitle,
                      titles: r.titles,
                      mode: ref.watch(
                        themeNotifierProvider.select((s) => s.titleDisplay),
                      ),
                    ),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(r.relation +
                      (r.released != null ? ' · ${r.released}' : '')),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                  onTap: () => context.push('/vn/${r.id}'),
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        // External links
        if (vn.extlinks.isNotEmpty) ...[
          const SectionHeader(
            title: '外部链接',
            icon: Icons.link_outlined,
            padding: EdgeInsets.only(top: 4, bottom: 8),
          ),
          GlassGroupCard(
            children: [
              for (final link in vn.extlinks)
                ListTile(
                  dense: true,
                  title: Text(link.label),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                  onTap: () => openWebView(context, link.url, title: link.label),
                ),
            ],
          ),
        ],
        // Modern Material 3 vote distribution chart & recent votes
        VnVoteStatsSection(
          vnId: vn.id,
          vnTitle: displayTitle,
          onOpenReviewsTab: onOpenReviewsTab,
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  void _showFullScreen(BuildContext context, String? url) {
    if (url == null) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => Scaffold(
        backgroundColor: Colors.black,
        body: GestureDetector(
          onTap: () => Navigator.pop(context),
          child: Center(
            child: InteractiveViewer(
              child: CachedNetworkImage(imageUrl: url),
            ),
          ),
        ),
      ),
    ));
  }
}

/// Zero-request card displaying followed friends who have this VN in their
/// locally cached public lists (status, vote, and optional short notes).
class _FriendReviewsCard extends ConsumerWidget {
  const _FriendReviewsCard({required this.vnId});

  final String vnId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final records = ref.watch(friendVnRecordsProvider(vnId));
    if (records.isEmpty) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: GlassCard(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.people_alt_rounded, size: 17, color: scheme.primary),
                const SizedBox(width: 6),
                Text(
                  '好友评价 · ${records.length} 位好友',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < records.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 12,
                  thickness: 1,
                  color: glass.hairlineDivider,
                ),
              _buildFriendRow(context, records[i], scheme, glass),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFriendRow(
    BuildContext context,
    FriendVnRecord record,
    ColorScheme scheme,
    AppGlassTheme glass,
  ) {
    final friend = record.friend;
    final entry = record.entry;
    final statusLabels = entry.labels
        .where((l) => l.id != 0 && l.id != AppConstants.labelVoted)
        .toList();

    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => context.push('/user/${friend.id}'),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    friend.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                for (final l in statusLabels.take(2)) ...[
                  const SizedBox(width: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 6, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: glass.pillBg,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      translateListLabel(l.id, l.label),
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: scheme.primary,
                      ),
                    ),
                  ),
                ],
                if (entry.vote != null) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '★ ${(entry.vote! / 10).toStringAsFixed(1)}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: scheme.primary,
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 2),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 16,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
            if (entry.notes != null && entry.notes!.trim().isNotEmpty) ...[
              const SizedBox(height: 5),
              Text(
                '“${entry.notes!.trim()}”',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontSize: 12,
                      height: 1.35,
                    ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Characters tab (lazy-loads characters when first opened & kept alive).
class _CharactersTab extends ConsumerStatefulWidget {
  const _CharactersTab({required this.vnId});
  final String vnId;

  @override
  ConsumerState<_CharactersTab> createState() => _CharactersTabState();
}

class _CharactersTabState extends ConsumerState<_CharactersTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final characters = ref.watch(charactersByVnProvider(widget.vnId));
    return AsyncValueWidget(
      value: characters,
      errorRetry: () => ref.invalidate(charactersByVnProvider(widget.vnId)),
      data: (list) {
        if (list.isEmpty) {
          return const Center(child: Text('暂无角色'));
        }
        return GridView.builder(
          padding: const EdgeInsets.all(16),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 140,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: 0.6,
          ),
          itemCount: list.length,
          itemBuilder: (context, i) => _CharacterTile(character: list[i]),
        );
      },
    );
  }
}

/// Releases tab (kept alive across tab switches).
class _ReleasesTab extends ConsumerStatefulWidget {
  const _ReleasesTab({required this.vnId});
  final String vnId;

  @override
  ConsumerState<_ReleasesTab> createState() => _ReleasesTabState();
}

class _ReleasesTabState extends ConsumerState<_ReleasesTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final releases = ref.watch(releasesByVnProvider(widget.vnId));
    return AsyncValueWidget(
      value: releases,
      errorRetry: () => ref.invalidate(releasesByVnProvider(widget.vnId)),
      data: (list) {
        if (list.isEmpty) {
          return const Center(child: Text('暂无发行版本'));
        }
        return _ReleaseGroupsListView(vnId: widget.vnId, releases: list);
      },
    );
  }
}

/// Staff tab (kept alive & virtualized by role).
class _StaffTab extends StatefulWidget {
  const _StaffTab({required this.vn});
  final Vn vn;

  @override
  State<_StaffTab> createState() => _StaffTabState();
}

class _StaffTabState extends State<_StaffTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (widget.vn.staff.isEmpty) {
      return const Center(child: Text('暂无制作人员'));
    }
    return _StaffByRoleListView(vnId: widget.vn.id, staff: widget.vn.staff);
  }
}

// ---- Shared widgets ----

/// A single-layer frosted section card with a bold title and content.
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

/// Description section with translation support.
///
/// Shows the original description and a translate button. When tapped, the
/// translation is resolved through two sources in order:
///  1. the community human-translation mirror (500 VNs per JSON shard),
///     which yields hand-edited Chinese descriptions — only consulted while
///     the app language is Chinese, since the mirror only holds Chinese;
///  2. the configured machine-translation engine (Google / Microsoft / MyMemory)
///     as a fallback.
/// The active source is shown under the translated text, and the user can
/// toggle between original and translated views.
class _DescriptionSection extends ConsumerStatefulWidget {
  const _DescriptionSection({this.vnId, this.description});
  final String? vnId;
  final String? description;

  @override
  ConsumerState<_DescriptionSection> createState() =>
      _DescriptionSectionState();
}

class _DescriptionSectionState extends ConsumerState<_DescriptionSection> {
  CancelToken? _cancelToken;
  String? _translated;
  bool _humanTranslated = false;
  String? _sourceLabel;
  bool _translating = false;
  bool _showTranslated = false;
  bool _autoAttempted = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scheduleAutoTranslateIfEnabled();
  }

  @override
  void didUpdateWidget(_DescriptionSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.vnId != widget.vnId ||
        oldWidget.description != widget.description) {
      _cancelToken?.cancel();
      _cancelToken = null;
      _translated = null;
      _humanTranslated = false;
      _sourceLabel = null;
      _translating = false;
      _showTranslated = false;
      _autoAttempted = false;
      _error = null;
      _scheduleAutoTranslateIfEnabled();
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  void _scheduleAutoTranslateIfEnabled() {
    final desc = widget.description;
    if (_autoAttempted || desc == null || desc.trim().isEmpty) return;
    if (!ref.read(autoTranslateEnabledProvider)) return;
    _autoAttempted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!ref.read(autoTranslateEnabledProvider)) return;
      if (_translated != null || _translating) return;
      _translate();
    });
  }

  Future<void> _translate() async {
    final desc = widget.description;
    if (desc == null || desc.isEmpty) return;
    _cancelToken?.cancel();
    final cancelToken = CancelToken();
    _cancelToken = cancelToken;
    setState(() {
      _translating = true;
      _error = null;
    });
    try {
      final isZh =
          ref.read(localeNotifierProvider).languageCode == 'zh';
      final result =
          await ref.read(translationServiceProvider).translateVnDescription(
                widget.vnId ?? '',
                desc,
                useHumanTranslation: isZh,
                cancelToken: cancelToken,
              );
      if (!mounted || cancelToken.isCancelled) return;
      if (!result.succeeded) {
        setState(() {
          _error = '所有翻译引擎均不可用，请检查网络或稍后重试';
          _translating = false;
        });
        return;
      }
      setState(() {
        _translated = result.text;
        _humanTranslated = result.humanTranslated;
        _sourceLabel = result.sourceLabel;
        _translating = false;
        _showTranslated = true;
      });
    } catch (e) {
      if (!mounted || cancelToken.isCancelled) return;
      setState(() {
        _error = friendlyErrorMessage(e);
        _translating = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(
      autoTranslateEnabledProvider,
      (prev, next) {
        if (next && prev != true) {
          if (_translated != null) {
            if (!_showTranslated) {
              setState(() => _showTranslated = true);
            }
          } else if (!_translating && !_autoAttempted) {
            _autoAttempted = true;
            _translate();
          }
        }
      },
    );

    final desc = widget.description ?? '暂无简介';
    final hasDescription = widget.description != null &&
        widget.description!.isNotEmpty;
    final glass = AppGlassTheme.of(context);
    final scheme = Theme.of(context).colorScheme;
    return GlassCard(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome, size: 16, color: scheme.primary),
              const SizedBox(width: 6),
              const Text(
                '简介',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              if (hasDescription)
                TranslatePillButton(
                  translating: _translating,
                  showingTranslated: _showTranslated && _translated != null,
                  onTap: () {
                    _autoAttempted = true;
                    if (_showTranslated && _translated != null) {
                      setState(() => _showTranslated = false);
                    } else if (_translated != null) {
                      setState(() => _showTranslated = true);
                    } else {
                      _translate();
                    }
                  },
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (_showTranslated && _translated != null) ...[
            VndbRichText(
              text: _translated!,
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(height: 1.55),
            ),
            if (_humanTranslated || _sourceLabel != null) ...[
              const SizedBox(height: 10),
              Divider(height: 1, color: glass.hairlineDivider),
              const SizedBox(height: 8),
              Text(
                _humanTranslated
                    ? '— 来自 vndbtran 社区人工翻译'
                    : '— 由 $_sourceLabel',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontStyle: FontStyle.italic,
                      color: _humanTranslated ? scheme.primary : null,
                    ),
              ),
            ],
          ] else
            VndbRichText(
              text: desc,
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(height: 1.55),
            ),
          if (_error != null) ...[
            const SizedBox(height: 6),
            Text(
              '翻译失败: $_error',
              style: TextStyle(
                color: scheme.error,
                fontSize: 12,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A tags section with category filtering (content / technical / ero),
/// spoiler-level control (hide / show minor / spoil me) and a summary view.
///
/// Mirrors the VNDB website tag panel:
/// - Categories: 全部 (all) / 内容 (cont) / 技术 (tech) / 色情 (ero)
/// - Spoiler levels: 隐藏剧透 (0) / 显示轻微剧透 (1) / 全部剧透 (2)
/// - Summary mode: collapses the list to the top-rated tags per category.
class _CollapsibleTagsSection extends StatefulWidget {
  const _CollapsibleTagsSection({required this.tags});
  final List<VnTag> tags;

  @override
  State<_CollapsibleTagsSection> createState() =>
      _CollapsibleTagsSectionState();
}

class _CollapsibleTagsSectionState extends State<_CollapsibleTagsSection> {
  /// Selected category filter: null = all.
  String? _category;
  /// Maximum spoiler level to display (0, 1 or 2).
  int _spoilerLevel = 0;
  /// Whether the summary (top tags only) view is active.
  bool _summary = true;
  static const int _summaryCount = 8;

  List<VnTag>? _cachedFiltered;
  List<VnTag>? _lastTags;
  String? _lastCategory;
  int _lastSpoilerLevel = -1;

  List<VnTag> _getFilteredTags() {
    if (_cachedFiltered != null &&
        identical(_lastTags, widget.tags) &&
        _lastCategory == _category &&
        _lastSpoilerLevel == _spoilerLevel) {
      return _cachedFiltered!;
    }
    _lastTags = widget.tags;
    _lastCategory = _category;
    _lastSpoilerLevel = _spoilerLevel;
    final list = widget.tags.where((t) {
      if (_category != null && t.category != _category) return false;
      if (t.spoiler > _spoilerLevel) return false;
      return true;
    }).toList()
      ..sort((a, b) => b.rating.compareTo(a.rating));
    return _cachedFiltered = list;
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _getFilteredTags();

    final visible = _summary && filtered.length > _summaryCount
        ? filtered.sublist(0, _summaryCount)
        : filtered;

    return GlassCard(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '标签 (${widget.tags.length})',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              if (filtered.length > _summaryCount)
                TextButton.icon(
                  icon: Icon(
                      _summary ? Icons.expand_rounded : Icons.compress_rounded,
                      size: 16),
                  label: Text(_summary ? '全部' : '摘要'),
                  onPressed: () => setState(() => _summary = !_summary),
                ),
            ],
          ),
          const SizedBox(height: 4),
          // Category filter chips.
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              _filterChip('全部', null),
              _filterChip('内容', 'cont'),
              _filterChip('技术', 'tech'),
              _filterChip('色情', 'ero'),
            ],
          ),
          const SizedBox(height: 4),
          // Spoiler-level segmented control.
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              _spoilerChip('隐藏剧透', 0),
              _spoilerChip('显示轻微剧透', 1),
              _spoilerChip('全部剧透', 2),
            ],
          ),
          const SizedBox(height: 8),
          if (visible.isEmpty)
            Text('当前筛选下无标签',
                style: Theme.of(context).textTheme.bodySmall)
          else
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: visible.map<Widget>((t) {
                return GlassChip(
                  leading: t.lie
                      ? const Icon(Icons.close, size: 14)
                      : (_spoilerLevel > 0 && t.spoiler > 0
                          ? const Icon(Icons.warning_amber, size: 14)
                          : null),
                  // 标签优先显示中文译名,无译名时回退英文原名。
                  label:
                      '${VndbZh.tagShort(t.id, t.name)} (${t.rating.toStringAsFixed(1)})',
                  onTap: () => context.push('/tag/${t.id}'),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }

  Widget _filterChip(String label, String? value) {
    final selected = _category == value;
    return GlassChip(
      label: label,
      selected: selected,
      showCheckmark: true,
      onTap: () => setState(() => _category = selected ? null : value),
    );
  }

  Widget _spoilerChip(String label, int value) {
    final selected = _spoilerLevel == value;
    return GlassChip(
      label: label,
      selected: selected,
      showCheckmark: true,
      onTap: () => setState(() => _spoilerLevel = value),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    if (value.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 64,
            child: Text(label,
                style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(child: Text(value, style: Theme.of(context).textTheme.bodyMedium)),
        ],
      ),
    );
  }
}

/// Like [_InfoRow] but leads the value with a row of icon widgets (e.g.
/// language flags / platform icons) followed by the textual code list.
class _IconInfoRow extends StatelessWidget {
  const _IconInfoRow({
    required this.label,
    required this.icons,
    required this.text,
  });
  final String label;
  final Widget icons;
  final String text;

  @override
  Widget build(BuildContext context) {
    if (text.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 64,
            child: Text(label,
                style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 4,
              children: [
                icons,
                Text(text, style: Theme.of(context).textTheme.bodyMedium),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CharacterTile extends StatelessWidget {
  const _CharacterTile({required this.character});
  final Character character;

  @override
  Widget build(BuildContext context) {
    final url = character.image?.thumbnail ?? character.image?.url;
    return GestureDetector(
      onTap: () => context.push('/character/${character.id}'),
      child: Column(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              height: 160,
              child: url == null
                  ? Container(
                      color: Theme.of(context).colorScheme.surfaceContainerHighest,
                      child: const Icon(Icons.person, size: 40),
                    )
                  : nsfImageFromRef(
                      character.image,
                      fit: BoxFit.cover,
                      height: 160,
                      placeholder: Container(
                        height: 160,
                        color: Theme.of(context).colorScheme.surfaceContainerHighest,
                        child: const Icon(Icons.person, size: 40),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            character.original?.isNotEmpty == true
                ? character.original!
                : character.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12),
          ),
          if (character.roleDisplay.isNotEmpty)
            Text(
              character.roleLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10),
            ),
        ],
      ),
    );
  }
}

class _ReleaseGroupsListView extends ConsumerStatefulWidget {
  const _ReleaseGroupsListView({required this.vnId, required this.releases});
  final String vnId;
  final List<Release> releases;

  @override
  ConsumerState<_ReleaseGroupsListView> createState() =>
      _ReleaseGroupsListViewState();
}

class _ReleaseGroupsListViewState
    extends ConsumerState<_ReleaseGroupsListView> {
  late List<({String lang, List<Release> items})> _groups;

  @override
  void initState() {
    super.initState();
    _groups = _buildGroups(widget.releases);
  }

  @override
  void didUpdateWidget(_ReleaseGroupsListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.releases, widget.releases)) {
      _groups = _buildGroups(widget.releases);
    }
  }

  static List<({String lang, List<Release> items})> _buildGroups(
    List<Release> releases,
  ) {
    final groups = <String, List<Release>>{};
    final seenIdsByLang = <String, Set<String>>{};
    for (final r in releases) {
      final langs = r.languages.map((l) => l.lang).toSet();
      final keysForRelease = langs.isEmpty ? const {'未知'} : langs;
      for (final key in keysForRelease) {
        final seen = seenIdsByLang.putIfAbsent(key, () => <String>{});
        if (seen.add(r.id)) {
          groups.putIfAbsent(key, () => []).add(r);
        }
      }
    }
    final keys = groups.keys.toList()..sort();
    return [for (final k in keys) (lang: k, items: groups[k]!)];
  }

  @override
  Widget build(BuildContext context) {
    final titleMode = ref.watch(
      themeNotifierProvider.select((s) => s.titleDisplay),
    );
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      itemCount: _groups.length,
      itemBuilder: (context, idx) {
        final g = _groups[idx];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionHeader(
              title: '${g.lang} (${g.items.length})',
              icon: Icons.album_outlined,
              padding: const EdgeInsets.fromLTRB(2, 10, 2, 8),
            ),
            GlassGroupCard(
              children: [
                for (final r in g.items)
                  ListTile(
                    dense: true,
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                    title: Text(
                      TitleResolver.resolveRelease(r, titleMode),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      [
                        if (r.released != null) r.released,
                        if (r.platforms.isNotEmpty) r.platforms.join(', '),
                        if (r.official) 'Official' else 'Unofficial',
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing:
                        const Icon(Icons.chevron_right_rounded, size: 18),
                    onTap: () => context.push('/release/${r.id}'),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _NamedChip {
  const _NamedChip({required this.id, required this.name, required this.routePrefix});
  final String id;
  final String name;
  final String routePrefix;
}

class _InfoChipRow extends StatelessWidget {
  const _InfoChipRow({required this.label, required this.chips});
  final String label;
  final List<_NamedChip> chips;

  @override
  Widget build(BuildContext context) {
    if (chips.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 64,
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: chips
                  .map((c) => GlassChip(
                        label: c.name,
                        onTap: () => context.push('${c.routePrefix}/${c.id}'),
                      ))
                  .toList(),
            ),
          ),
        ],
      ),
    );
  }
}

class _PublisherRow extends StatelessWidget {
  const _PublisherRow({required this.releases});
  final List<Release> releases;

  @override
  Widget build(BuildContext context) {
    final seen = <String>{};
    final publishers = <_NamedChip>[];
    for (final r in releases) {
      for (final p in r.producers) {
        if (p.publisher && p.id.isNotEmpty && seen.add(p.id)) {
          publishers.add(_NamedChip(
            id: p.id,
            name: p.name,
            routePrefix: '/producer',
          ));
        }
      }
    }
    return _InfoChipRow(label: '发行商', chips: publishers);
  }
}

class _StaffByRoleListView extends StatefulWidget {
  const _StaffByRoleListView({required this.vnId, required this.staff});
  final String vnId;
  final List<VnStaff> staff;

  @override
  State<_StaffByRoleListView> createState() => _StaffByRoleListViewState();
}

class _StaffByRoleListViewState extends State<_StaffByRoleListView> {
  late List<({String role, List<VnStaff> items})> _groups;

  @override
  void initState() {
    super.initState();
    _groups = _buildGroups(widget.staff);
  }

  @override
  void didUpdateWidget(_StaffByRoleListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.staff, widget.staff)) {
      _groups = _buildGroups(widget.staff);
    }
  }

  static List<({String role, List<VnStaff> items})> _buildGroups(
    List<VnStaff> staff,
  ) {
    final byRole = <String, List<VnStaff>>{};
    for (final s in staff) {
      final role = s.role.isEmpty ? '其他' : s.role;
      byRole.putIfAbsent(role, () => []).add(s);
    }
    final roles = byRole.keys.toList()..sort();
    return [for (final r in roles) (role: r, items: byRole[r]!)];
  }

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      itemCount: _groups.length,
      itemBuilder: (context, idx) {
        final g = _groups[idx];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionHeader(
              title: '${g.role} (${g.items.length})',
              icon: Icons.person_outline_rounded,
              padding: const EdgeInsets.fromLTRB(2, 10, 2, 8),
            ),
            GlassGroupCard(
              children: [
                for (final s in g.items)
                  ListTile(
                    dense: true,
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                    title: Text(
                      s.name,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: s.note != null && s.note!.isNotEmpty
                        ? Text(
                            s.note!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          )
                        : null,
                    trailing:
                        const Icon(Icons.chevron_right_rounded, size: 18),
                    onTap: () => context.push('/staff/${s.id}'),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}
