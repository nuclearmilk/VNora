import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/l10n/app_localizations.dart';
import '../../core/models/vn.dart';
import '../../core/services/cross_search.dart';
import '../../core/services/cross_search_webview_injector.dart';
import '../../core/theme/app_theme.dart';

/// Opens the cross-site search modal bottom sheet for [vn].
Future<void> showCrossSearchSheet(BuildContext context, Vn vn) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => CrossSearchSheet(vn: vn),
  );
}

/// Interactive cross-site search sheet rendered in VNora's theme & glass style.
///
/// Contains:
/// - Mode toggle (`按标题搜` / `按 VN 编号搜`)
/// - Fixed 7-site flow wrap (ungrouped)
/// - Up to 8 deduplicated candidate title chips with language tags
class CrossSearchSheet extends ConsumerStatefulWidget {
  const CrossSearchSheet({
    super.key,
    required this.vn,
    this.onLaunchExternalOverride,
    this.onOpenWebViewOverride,
  });

  final Vn vn;

  /// Optional test hook overriding external URL launching.
  final Future<void> Function(Uri uri)? onLaunchExternalOverride;

  /// Optional test hook overriding in-app WebView opening.
  final void Function(String url, CrossSearchWebViewConfig config)?
      onOpenWebViewOverride;

  @override
  ConsumerState<CrossSearchSheet> createState() => _CrossSearchSheetState();
}

class _CrossSearchSheetState extends ConsumerState<CrossSearchSheet> {
  late final List<CrossSearchTitleCandidate> _candidates =
      CrossSearch.collectTitleCandidates(widget.vn);
  CrossSearchMode _mode = CrossSearchMode.title;
  String? _selectedTitle;

  String get _activeKeyword => CrossSearch.resolveKeyword(
        widget.vn,
        mode: _mode,
        selectedTitle: _selectedTitle,
      );

  Future<void> _openSite(
    CrossSearchSite site, {
    bool forceExternal = false,
  }) async {
    final keyword = _activeKeyword;
    final urlStr = site.buildUrl(keyword);
    final uri = Uri.tryParse(urlStr);
    if (uri == null) return;

    if (!forceExternal && site.requiresInjection) {
      final config = CrossSearchWebViewConfig(
        siteId: site.id,
        siteName: site.name,
        openMode: site.openMode,
        keyword: keyword,
        allowedHost: uri.host,
      );
      if (widget.onOpenWebViewOverride != null) {
        widget.onOpenWebViewOverride!(urlStr, config);
        return;
      }
      final router = GoRouter.of(context);
      Navigator.of(context).pop();
      final encodedUrl = Uri.encodeComponent(urlStr);
      final encodedTitle = Uri.encodeComponent('${site.name} · $keyword');
      router.push(
        '/webview?url=$encodedUrl&title=$encodedTitle',
        extra: config,
      );
      return;
    }

    if (widget.onLaunchExternalOverride != null) {
      await widget.onLaunchExternalOverride!(uri);
      return;
    }
    if (site.id == 'touchgal' && keyword.isNotEmpty) {
      // TouchGal does not read search keywords from URL query params; copy the
      // keyword so the user can paste it immediately in the external browser.
      await Clipboard.setData(ClipboardData(text: keyword));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('已复制关键词「$keyword」，正在外部浏览器打开 TouchGal'),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);
    final keyword = _activeKeyword;
    final defaultKeyword = CrossSearch.pickDefaultKeyword(widget.vn);

    return Container(
      decoration: BoxDecoration(
        color: scheme.surface.withValues(alpha: glass.isLight ? 0.96 : 0.94),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(
          top: BorderSide(color: glass.controlBorder, width: 1),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Icon(Icons.travel_explore_rounded,
                      size: 20, color: scheme.primary),
                  const SizedBox(width: 8),
                  Text(
                    l10n.tr('crossSearch'),
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      keyword,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: scheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.copy_rounded, size: 17),
                    tooltip: '复制关键词',
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: keyword));
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('已复制关键词: $keyword'),
                          duration: const Duration(seconds: 2),
                        ),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Mode toggle: title vs VN ID
              Row(
                children: [
                  _ModePill(
                    label: l10n.tr('crossSearchByTitle'),
                    selected: _mode == CrossSearchMode.title,
                    onTap: () => setState(() => _mode = CrossSearchMode.title),
                  ),
                  const SizedBox(width: 8),
                  _ModePill(
                    label: '${l10n.tr('crossSearchById')} (${widget.vn.id})',
                    selected: _mode == CrossSearchMode.vnId,
                    onTap: () => setState(() => _mode = CrossSearchMode.vnId),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // 7 external sites (fixed order, ungrouped)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final site in CrossSearch.sites)
                    _SiteChip(
                      site: site,
                      onTap: () => _openSite(site),
                      onLongPress: () => _openSite(site, forceExternal: true),
                    ),
                ],
              ),

              if (_mode == CrossSearchMode.title && _candidates.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  l10n.tr('crossSearchCandidates'),
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (var i = 0; i < _candidates.length; i++) ...[
                        if (i > 0) const SizedBox(width: 8),
                        _CandidateTitleChip(
                          candidate: _candidates[i],
                          defaultBadge: l10n.tr('crossSearchDefault'),
                          selected: (_selectedTitle ?? defaultKeyword) ==
                              _candidates[i].text,
                          onTap: () {
                            setState(() {
                              _selectedTitle = _candidates[i].isDefault
                                  ? null
                                  : _candidates[i].text;
                            });
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Text(
                l10n.tr('crossSearchHint'),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ModePill extends StatelessWidget {
  const _ModePill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);
    return Material(
      color: selected ? scheme.primary : glass.pillBg,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: selected ? scheme.onPrimary : scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _SiteChip extends StatelessWidget {
  const _SiteChip({
    required this.site,
    required this.onTap,
    required this.onLongPress,
  });

  final CrossSearchSite site;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);
    return Material(
      color: glass.pillBg,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: glass.controlBorder.a > 0.001
                ? Border.all(color: glass.controlBorder, width: 1)
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                site.requiresInjection
                    ? Icons.language_rounded
                    : Icons.open_in_new_rounded,
                size: 15,
                color: scheme.primary,
              ),
              const SizedBox(width: 6),
              Text(
                site.name,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CandidateTitleChip extends StatelessWidget {
  const _CandidateTitleChip({
    required this.candidate,
    required this.defaultBadge,
    required this.selected,
    required this.onTap,
  });

  final CrossSearchTitleCandidate candidate;
  final String defaultBadge;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);
    final badge = candidate.isDefault
        ? '${candidate.langTag}·$defaultBadge'
        : candidate.langTag;

    return Material(
      color: selected
          ? scheme.primaryContainer
          : glass.pillBg.withValues(alpha: 0.7),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 260),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected
                  ? scheme.primary.withValues(alpha: 0.6)
                  : glass.controlBorder,
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: selected
                      ? scheme.primary.withValues(alpha: 0.16)
                      : scheme.surfaceContainerHighest.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  badge,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: selected
                        ? scheme.onPrimaryContainer
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  candidate.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected
                        ? scheme.onPrimaryContainer
                        : scheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
