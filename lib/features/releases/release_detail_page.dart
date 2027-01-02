import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/release.dart';
import '../../core/providers/cache_utils.dart';
import '../../core/providers/endpoints_provider.dart';
import '../../core/providers/theme_provider.dart';
import '../../core/theme/title_resolver.dart';
import '../../widgets/async_value_widget.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/nsf_image.dart';
import '../../widgets/section_header.dart';
import '../../widgets/translatable_description_section.dart';

final _releaseProvider =
    FutureProvider.autoDispose.family<Release, String>((ref, id) {
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return keepAliveOnSuccess(
    ref,
    const Duration(minutes: 5),
    () => ref.watch(releaseEndpointProvider).getById(id, cancelToken: token),
  );
});

class ReleaseDetailPage extends ConsumerWidget {
  const ReleaseDetailPage({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final release = ref.watch(_releaseProvider(id));
    return Scaffold(
      appBar: AppBar(title: const Text('发行版本')),
      body: AsyncValueWidget(
        value: release,
        data: (r) => _ReleaseBody(release: r),
        errorRetry: () => ref.invalidate(_releaseProvider(id)),
      ),
    );
  }
}

class _ReleaseBody extends ConsumerWidget {
  const _ReleaseBody({required this.release});
  final Release release;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final titleMode = ref.watch(
      themeNotifierProvider.select((s) => s.titleDisplay),
    );
    final primaryTitle = TitleResolver.resolveRelease(release, titleMode);
    final secondaryTitle = TitleResolver.secondaryRelease(release, titleMode);
    final cover = release.primaryImage;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final fallbackBg = Theme.of(context).colorScheme.surfaceContainerHighest;

    return ListView(
      padding: EdgeInsets.fromLTRB(12, 10, 12, bottomInset + 24),
      children: [
        GlassCard(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: SizedBox(
                  width: 88,
                  height: 124,
                  child: cover != null
                      ? nsfImageFromRef(
                          cover,
                          width: 88,
                          height: 124,
                          fit: BoxFit.cover,
                          borderRadius: BorderRadius.circular(14),
                          placeholder: Container(color: fallbackBg),
                          errorWidget: Container(
                            color: fallbackBg,
                            child: const Icon(Icons.album_outlined, size: 30),
                          ),
                        )
                      : Container(
                          color: fallbackBg,
                          child: const Icon(Icons.album_outlined, size: 30),
                        ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      primaryTitle,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            height: 1.25,
                          ),
                    ),
                    if (secondaryTitle != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        secondaryTitle,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        if (release.released != null)
                          GlassChip(label: release.released!),
                        GlassChip(
                          label: release.official ? 'Official' : '非官方',
                        ),
                        GlassChip(label: release.freeware ? '免费' : '收费'),
                        if (release.patch) const GlassChip(label: 'Patch'),
                        if (release.minage != null)
                          GlassChip(label: '${release.minage}+'),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        GlassCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionHeader(
                title: '详情',
                icon: Icons.info_outline_rounded,
                padding: EdgeInsets.zero,
              ),
              const SizedBox(height: 8),
              _KV('平台', release.platforms.isEmpty ? '未知' : release.platforms.join(', ')),
              _KV('价格', release.freeware ? '免费' : '收费'),
              _KV('引擎', release.engine ?? '未知'),
              _KV('语音', release.voicedLabel),
              _KV('目录号', release.catalog ?? '未知'),
              _KV('GTIN', release.gtin ?? '未知'),
              _KV(
                '分辨率',
                release.resolution == null
                    ? '未知'
                    : (release.resolution is List
                        ? '${(release.resolution as List)[0]}x${(release.resolution as List)[1]}'
                        : release.resolution.toString()),
              ),
              _KV('成人内容', release.hasEro ? '是' : '否'),
              if (release.media.isNotEmpty)
                _KV(
                  '介质',
                  release.media
                      .map((m) => m.qty > 0 ? '${m.qty}× ${m.medium}' : m.medium)
                      .join(', '),
                ),
            ],
          ),
        ),
        if (release.notes != null && release.notes!.trim().isNotEmpty) ...[
          const SizedBox(height: 12),
          GlassCard(
            padding: const EdgeInsets.all(14),
            child: TranslatableDescriptionSection(
              title: '备注',
              icon: Icons.notes,
              text: release.notes!,
            ),
          ),
        ],
        if (release.languages.isNotEmpty) ...[
          const SizedBox(height: 12),
          GlassCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SectionHeader(
                  title: '语言',
                  icon: Icons.translate,
                  padding: EdgeInsets.zero,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: release.languages
                      .map(
                        (l) => GlassChip(
                          label: l.lang +
                              (l.mtl ? ' (MTL)' : '') +
                              (l.main ? ' · main' : ''),
                        ),
                      )
                      .toList(),
                ),
              ],
            ),
          ),
        ],
        if (release.producers.isNotEmpty) ...[
          const SizedBox(height: 12),
          GlassCard(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SectionHeader(
                  title: '制作方',
                  icon: Icons.business,
                  padding: EdgeInsets.zero,
                ),
                const SizedBox(height: 4),
                for (final p in release.producers)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(p.name),
                    subtitle: Text(
                      [
                        if (p.developer) 'Developer',
                        if (p.publisher) 'Publisher',
                        if (p.type != null) p.type!,
                      ].join(' · '),
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                    onTap: () => context.push('/producer/${p.id}'),
                  ),
              ],
            ),
          ),
        ],
        if (release.vns.isNotEmpty) ...[
          const SizedBox(height: 12),
          GlassCard(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SectionHeader(
                  title: '关联 VN',
                  icon: Icons.book,
                  padding: EdgeInsets.zero,
                ),
                const SizedBox(height: 4),
                for (final v in release.vns)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      TitleResolver.resolveTitles(
                        title: v.title,
                        alttitle: v.alttitle,
                        titles: v.titles,
                        mode: titleMode,
                      ),
                    ),
                    subtitle: Text(v.rtype),
                    trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                    onTap: () => context.push('/vn/${v.id}'),
                  ),
              ],
            ),
          ),
        ],
        if (release.extlinks.isNotEmpty) ...[
          const SizedBox(height: 12),
          GlassCard(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SectionHeader(
                  title: '外部链接',
                  icon: Icons.link,
                  padding: EdgeInsets.zero,
                ),
                const SizedBox(height: 4),
                for (final link in release.extlinks)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(link.label),
                    trailing: const Icon(Icons.open_in_new, size: 18),
                    onTap: () => context.push(
                      '/webview?url=${Uri.encodeComponent(link.url)}&title=${Uri.encodeComponent(link.label)}',
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _KV extends StatelessWidget {
  const _KV(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 72,
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(
            child: Text(value, style: Theme.of(context).textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }
}
