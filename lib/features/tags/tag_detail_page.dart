import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/vndb_client.dart';
import '../../core/i18n/vndb_zh.dart';
import '../../core/models/tag.dart';
import '../../core/models/vn.dart';
import '../../core/providers/cache_utils.dart';
import '../../core/providers/endpoints_provider.dart';
import '../../core/providers/theme_provider.dart';
import '../../widgets/async_value_widget.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/section_header.dart';
import '../../widgets/translatable_description_section.dart';
import '../../widgets/vn_card.dart';
import '../../widgets/vn_card_grid.dart';

final _tagProvider =
    FutureProvider.autoDispose.family<Tag, String>((ref, id) {
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return keepAliveOnSuccess(
    ref,
    const Duration(minutes: 5),
    () => ref.watch(tagEndpointProvider).getById(id, cancelToken: token),
  );
});

class TagDetailPage extends ConsumerWidget {
  const TagDetailPage({super.key, this.id, this.tag});

  final String? id;
  final Tag? tag;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (tag != null) {
      return Scaffold(
        appBar: AppBar(title: Text(VndbZh.tagTitle(tag!.id, tag!.name))),
        body: _TagBody(tag: tag!),
      );
    }
    final tagAsync = ref.watch(_tagProvider(id!));
    final titleText = tagAsync.maybeWhen(
      data: (t) => VndbZh.tagTitle(t.id, t.name),
      orElse: () => '标签',
    );
    return Scaffold(
      appBar: AppBar(title: Text(titleText)),
      body: AsyncValueWidget(
        value: tagAsync,
        data: (t) => _TagBody(tag: t),
        errorRetry: () => ref.invalidate(_tagProvider(id!)),
      ),
    );
  }
}

class _TagBody extends ConsumerStatefulWidget {
  const _TagBody({required this.tag});
  final Tag tag;

  @override
  ConsumerState<_TagBody> createState() => _TagBodyState();
}

class _TagBodyState extends ConsumerState<_TagBody> {
  final _scrollController = ScrollController();
  final List<Vn> _vns = [];
  int _page = 1;
  bool _hasMore = true;
  bool _loading = false;
  bool _initialLoaded = false;
  Object? _error;
  CancelToken? _cancelToken;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _fetch();
  }

  @override
  void dispose() {
    _cancelToken?.cancel('disposed');
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_loading || !_hasMore || _error != null) return;
    if (_scrollController.hasClients &&
        _scrollController.position.pixels >=
            _scrollController.position.maxScrollExtent - 300) {
      _fetch();
    }
  }

  Future<void> _fetch() async {
    if (_loading) return;
    final token = CancelToken();
    _cancelToken = token;
    final targetPage = _page;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await ref.read(vnEndpointProvider).byTag(
            widget.tag.id,
            page: targetPage,
            results: 20,
            cancelToken: token,
          );
      if (!mounted) return;
      setState(() {
        _vns.addAll(result.results);
        _hasMore = result.more;
        _page = targetPage + 1;
        _initialLoaded = true;
      });
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) return;
      if (mounted) setState(() => _error = e);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cols = ref.watch(
      themeNotifierProvider.select((s) => s.effectiveVnCardColumns),
    );
    return CustomScrollView(
      controller: _scrollController,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    GlassChip(label: VndbZh.tagCategory(widget.tag.category)),
                    GlassChip(label: '${widget.tag.vnCount} VN'),
                    if (!widget.tag.applicable)
                      const GlassChip(label: 'Not applicable'),
                  ],
                ),
                const SizedBox(height: 12),
                if (widget.tag.description != null &&
                    widget.tag.description!.trim().isNotEmpty)
                  TranslatableDescriptionSection(
                    title: '描述',
                    icon: Icons.description,
                    text: widget.tag.description!,
                  )
                else ...[
                  const SectionHeader(
                    title: '描述',
                    icon: Icons.description,
                    padding: EdgeInsets.zero,
                  ),
                  const Text('暂无描述'),
                ],
                const SectionHeader(title: '相关 VN', icon: Icons.book),
              ],
            ),
          ),
        ),
        if (_error != null && _vns.isEmpty && !_loading)
          SliverFillRemaining(
            hasScrollBody: false,
            child: VndbErrorView(error: _error!, onRetry: _fetch),
          )
        else if (_initialLoaded && _vns.isEmpty)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: Text('暂无相关 VN')),
            ),
          )
        else
          SliverVnCardGridList(
            itemCount: _vns.length,
            columns: cols,
            itemBuilder: (context, i) {
              final vn = _vns[i];
              return VnCard(
                vn: vn,
                compactGrid: cols > 1,
                onTap: () => context.push('/vn/${vn.id}'),
              );
            },
          ),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.only(
              top: 12,
              bottom: 24 + MediaQuery.paddingOf(context).bottom,
            ),
            child: _error != null && _vns.isNotEmpty
                ? Center(
                    child: TextButton.icon(
                      onPressed: _fetch,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: Text('${friendlyErrorMessage(_error!)} · 点击重试'),
                    ),
                  )
                : _loading
                    ? const Center(child: CircularProgressIndicator())
                    : const SizedBox.shrink(),
          ),
        ),
      ],
    );
  }
}
