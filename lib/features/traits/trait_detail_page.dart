import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/i18n/vndb_zh.dart';
import '../../core/models/character.dart';
import '../../core/models/trait.dart';
import '../../core/providers/cache_utils.dart';
import '../../core/providers/endpoints_provider.dart';
import '../../widgets/async_value_widget.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/section_header.dart';
import '../../widgets/translatable_description_section.dart';

final _traitProvider =
    FutureProvider.autoDispose.family<Trait, String>((ref, id) {
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return keepAliveOnSuccess(
    ref,
    const Duration(minutes: 5),
    () => ref.watch(traitEndpointProvider).getById(id, cancelToken: token),
  );
});

final _traitCharsProvider =
    FutureProvider.autoDispose.family<List<Character>, String>(
        (ref, traitId) async {
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return keepAliveOnSuccess(ref, const Duration(minutes: 5), () async {
    final result = await ref
        .watch(characterEndpointProvider)
        .byTrait(traitId, results: 30, cancelToken: token);
    return result.results;
  });
});

class TraitDetailPage extends ConsumerWidget {
  const TraitDetailPage({super.key, this.id, this.trait});

  final String? id;
  final Trait? trait;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (trait != null) {
      return Scaffold(
        appBar: AppBar(title: Text(VndbZh.traitTitle(trait!.id, trait!.name))),
        body: _TraitBody(trait: trait!),
      );
    }
    // Prefetch characters in parallel with trait metadata to avoid waterfall.
    ref.listen(_traitCharsProvider(id!), (_, __) {});
    final traitAsync = ref.watch(_traitProvider(id!));
    final titleText = traitAsync.maybeWhen(
      data: (t) => VndbZh.traitTitle(t.id, t.name),
      orElse: () => '特质',
    );
    return Scaffold(
      appBar: AppBar(title: Text(titleText)),
      body: AsyncValueWidget(
        value: traitAsync,
        data: (t) => _TraitBody(trait: t),
        errorRetry: () => ref.invalidate(_traitProvider(id!)),
      ),
    );
  }
}

class _TraitBody extends ConsumerWidget {
  const _TraitBody({required this.trait});
  final Trait trait;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chars = ref.watch(_traitCharsProvider(trait.id));
    return CustomScrollView(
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
                    if (trait.groupName != null)
                      GlassChip(label: VndbZh.traitGroup(trait.groupName)),
                    GlassChip(label: '${trait.charCount} 角色'),
                    if (trait.sexual) const GlassChip(label: '性相关'),
                  ],
                ),
                const SizedBox(height: 12),
                if (trait.description != null &&
                    trait.description!.trim().isNotEmpty)
                  TranslatableDescriptionSection(
                    title: '描述',
                    icon: Icons.description,
                    text: trait.description!,
                  )
                else ...[
                  const SectionHeader(
                    title: '描述',
                    icon: Icons.description,
                    padding: EdgeInsets.zero,
                  ),
                  const Text('暂无描述'),
                ],
                const SectionHeader(title: '相关角色', icon: Icons.face),
              ],
            ),
          ),
        ),
        chars.when(
          loading: () => const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            ),
          ),
          error: (e, _) => SliverToBoxAdapter(
            child: VndbErrorView(
              error: e,
              onRetry: () => ref.invalidate(_traitCharsProvider(trait.id)),
            ),
          ),
          data: (list) => SliverList.builder(
            itemCount: list.length,
            itemBuilder: (context, i) {
              final c = list[i];
              return ListTile(
                title: Text(c.original?.isNotEmpty == true ? c.original! : c.name),
                subtitle: c.original?.isNotEmpty == true && c.name != c.original
                    ? Text(c.name)
                    : null,
                onTap: () => context.push('/character/${c.id}'),
              );
            },
          ),
        ),
        SliverToBoxAdapter(
          child: SizedBox(height: 24 + MediaQuery.paddingOf(context).bottom),
        ),
      ],
    );
  }
}
