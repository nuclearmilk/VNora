import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/vndb_client.dart';
import '../../core/models/producer.dart';
import '../../core/models/vn.dart';
import '../../core/providers/cache_utils.dart';
import '../../core/providers/endpoints_provider.dart';
import '../../core/providers/theme_provider.dart';
import '../../core/services/follow_service.dart';
import '../../widgets/async_value_widget.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/section_header.dart';
import '../../widgets/vn_card.dart';
import '../../widgets/vn_card_grid.dart';
import '../../widgets/vndb_rich_text.dart';

final _producerProvider =
    FutureProvider.autoDispose.family<Producer, String>((ref, id) {
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return keepAliveOnSuccess(
    ref,
    const Duration(minutes: 5),
    () => ref.watch(producerEndpointProvider).getById(id, cancelToken: token),
  );
});

class ProducerDetailPage extends ConsumerWidget {
  const ProducerDetailPage({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final producer = ref.watch(_producerProvider(id));
    return Scaffold(
      appBar: AppBar(title: const Text('制作方')),
      body: AsyncValueWidget(
        value: producer,
        data: (p) => _ProducerBody(producer: p),
        errorRetry: () => ref.invalidate(_producerProvider(id)),
      ),
    );
  }
}

class _ProducerBody extends ConsumerStatefulWidget {
  const _ProducerBody({required this.producer});
  final Producer producer;

  @override
  ConsumerState<_ProducerBody> createState() => _ProducerBodyState();
}

class _ProducerBodyState extends ConsumerState<_ProducerBody> {
  final _scrollController = ScrollController();
  final _items = <Vn>[];
  int _page = 1;
  bool _hasMore = true;
  bool _loading = false;
  Object? _error;
  int _epoch = 0;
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
      _loadMore();
    }
  }

  Future<void> _fetch() async {
    if (_loading) return;
    final epoch = _epoch;
    final token = CancelToken();
    _cancelToken = token;
    final targetPage = _page;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await ref.read(vnEndpointProvider).byDeveloper(
            widget.producer.id,
            page: targetPage,
            results: 20,
            cancelToken: token,
          );
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _items.addAll(result.results);
        _hasMore = result.more;
        _page = targetPage + 1;
        _loading = false;
      });
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) return;
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (!_hasMore || _loading || _error != null) return;
    await _fetch();
  }

  @override
  Widget build(BuildContext context) {
    final producer = widget.producer;
    final isFollowing = ref.watch(
      followServiceProvider
          .select((s) => s.followed.any((p) => p.id == producer.id)),
    );
    final cols = ref.watch(
      themeNotifierProvider.select((s) => s.effectiveVnCardColumns),
    );

    return CustomScrollView(
      controller: _scrollController,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              Text(producer.name,
                  style: Theme.of(context).textTheme.titleLarge),
              if (producer.original != null)
                Text(producer.original!,
                    style: Theme.of(context).textTheme.bodyMedium),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (producer.lang != null) GlassChip(label: producer.lang!),
                  GlassChip(label: producer.typeLabel),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () {
                    final svc = ref.read(followServiceProvider.notifier);
                    if (isFollowing) {
                      svc.unfollow(producer.id);
                    } else {
                      svc.follow(producer.id, producer.name);
                    }
                  },
                  icon: Icon(isFollowing
                      ? Icons.notifications_active
                      : Icons.notifications_none),
                  label: Text(isFollowing ? '已关注' : '关注制作方'),
                  style: isFollowing
                      ? FilledButton.styleFrom(
                          backgroundColor: Theme.of(context)
                              .colorScheme
                              .secondaryContainer,
                          foregroundColor: Theme.of(context)
                              .colorScheme
                              .onSecondaryContainer,
                        )
                      : null,
                ),
              ),
              if (producer.aliases.isNotEmpty) ...[
                const SizedBox(height: 12),
                const SectionHeader(
                  title: '别名',
                  icon: Icons.label,
                  padding: EdgeInsets.zero,
                ),
                SelectableText(
                  producer.aliases.join(', '),
                  scrollPhysics: const NeverScrollableScrollPhysics(),
                ),
              ],
              if (producer.description != null) ...[
                const SizedBox(height: 12),
                const SectionHeader(
                  title: '简介',
                  icon: Icons.description,
                  padding: EdgeInsets.zero,
                ),
                VndbRichText(
                  text: producer.description!,
                  style: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(height: 1.55),
                ),
              ],
              const SizedBox(height: 12),
              const SectionHeader(
                title: '作品',
                icon: Icons.library_books,
                padding: EdgeInsets.zero,
              ),
            ]),
          ),
        ),
        if (_items.isEmpty && _loading)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            ),
          )
        else if (_items.isEmpty && _error != null)
          SliverToBoxAdapter(
            child: VndbErrorView(
              error: _error!,
              compact: true,
              onRetry: () {
                _epoch++;
                _fetch();
              },
            ),
          )
        else if (_items.isEmpty)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(12),
              child: Text('暂无作品'),
            ),
          )
        else
          SliverVnCardGridList(
            itemCount: _items.length,
            columns: cols,
            itemBuilder: (context, i) {
              final vn = _items[i];
              return VnCard(
                vn: vn,
                compactGrid: cols > 1,
                onTap: () => context.push('/vn/${vn.id}'),
              );
            },
          ),
        if (_error != null && _items.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Center(
                child: TextButton.icon(
                  onPressed: _fetch,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: Text('${friendlyErrorMessage(_error!)} · 点击重试'),
                ),
              ),
            ),
          )
        else if (_loading && _items.isNotEmpty)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(12),
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
          ),
        if (producer.extlinks.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                const SizedBox(height: 12),
                const SectionHeader(
                  title: '外部链接',
                  icon: Icons.link,
                  padding: EdgeInsets.zero,
                ),
                for (final link in producer.extlinks)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(link.label),
                    trailing: const Icon(Icons.open_in_new, size: 18),
                    onTap: () => context.push(
                        '/webview?url=${Uri.encodeComponent(link.url)}&title=${Uri.encodeComponent(link.label)}'),
                  ),
              ]),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }
}
