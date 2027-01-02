import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/character.dart';
import '../../core/models/staff.dart';
import '../../core/providers/cache_utils.dart';
import '../../core/providers/detail_providers.dart';
import '../../core/providers/endpoints_provider.dart';
import '../../core/providers/theme_provider.dart';
import '../../core/theme/title_resolver.dart';
import '../../widgets/async_value_widget.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/section_header.dart';
import '../../widgets/translatable_description_section.dart';

final _staffProvider =
    FutureProvider.autoDispose.family<Staff, String>((ref, id) {
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return keepAliveOnSuccess(
    ref,
    const Duration(minutes: 5),
    () => ref.watch(staffEndpointProvider).getById(id, cancelToken: token),
  );
});

/// Flattened item for virtualized role-grouped staff credits.
sealed class _StaffCreditRow {
  const _StaffCreditRow();
}

class _RoleHeaderRow extends _StaffCreditRow {
  const _RoleHeaderRow(this.role, this.count);
  final String role;
  final int count;
}

class _StaffVnRow extends _StaffCreditRow {
  const _StaffVnRow(this.vn);
  final StaffVn vn;
}

String _roleLabel(String role) {
  switch (role) {
    case 'songs':
      return '歌曲';
    case 'seiyuu':
      return '配音';
    case 'scenario':
      return '剧本';
    case 'director':
      return '导演';
    case 'chardesign':
      return '人设';
    case 'art':
      return '原画 / 美术';
    case 'music':
      return '作曲';
    case 'translator':
      return '翻译';
    case 'editor':
      return '编辑';
    case 'qa':
      return '质检';
    case 'staff':
      return '制作人员';
    default:
      return role.isEmpty ? '其他' : role;
  }
}

final _staffCreditRowsProvider =
    Provider.autoDispose.family<AsyncValue<List<_StaffCreditRow>>, String>(
  (ref, staffId) {
    final vnsAsync = ref.watch(vnsByStaffProvider(staffId));
    return vnsAsync.whenData((vns) {
      if (vns.isEmpty) return const [];
      final byRole = <String, List<StaffVn>>{};
      for (final v in vns) {
        byRole.putIfAbsent(_roleLabel(v.role), () => []).add(v);
      }
      final roles = byRole.keys.toList()..sort();
      final rows = <_StaffCreditRow>[];
      for (final role in roles) {
        final items = byRole[role]!;
        rows.add(_RoleHeaderRow(role, items.length));
        for (final v in items) {
          rows.add(_StaffVnRow(v));
        }
      }
      return rows;
    });
  },
);

class StaffDetailPage extends ConsumerWidget {
  const StaffDetailPage({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Prefetch credited VNs and voiced characters in parallel (avoid waterfall).
    ref.listen(vnsByStaffProvider(id), (_, __) {});
    ref.listen(charactersBySeiyuuProvider(id), (_, __) {});
    final staff = ref.watch(_staffProvider(id));
    return Scaffold(
      appBar: AppBar(title: const Text('制作人员')),
      body: AsyncValueWidget(
        value: staff,
        data: (s) => _StaffBody(staff: s, staffId: id),
        errorRetry: () => ref.invalidate(_staffProvider(id)),
      ),
    );
  }
}

class _StaffBody extends ConsumerWidget {
  const _StaffBody({required this.staff, required this.staffId});
  final Staff staff;
  final String staffId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rowsAsync = ref.watch(_staffCreditRowsProvider(staffId));
    final vnCount = ref.watch(
      vnsByStaffProvider(staffId).select((v) => v.valueOrNull?.length ?? 0),
    );
    final charsAsync = ref.watch(charactersBySeiyuuProvider(staffId));
    final scheme = Theme.of(context).colorScheme;

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GestureDetector(
                  onLongPress: () => _copyStaffName(
                    context,
                    staff.original?.isNotEmpty == true
                        ? staff.original!
                        : staff.name,
                  ),
                  child: Text(
                    staff.original?.isNotEmpty == true
                        ? staff.original!
                        : staff.name,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ),
                if (staff.original?.isNotEmpty == true &&
                    staff.name != staff.original)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: GestureDetector(
                      onLongPress: () => _copyStaffName(context, staff.name),
                      child: Text(
                        staff.name,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    if (staff.lang != null) GlassChip(label: staff.lang!),
                    GlassChip(label: staff.genderLabel),
                    if (staff.ismain) const GlassChip(label: 'Main alias'),
                  ],
                ),
                if (staff.aliases.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const SectionHeader(
                    title: '别名',
                    icon: Icons.label_outline,
                    padding: EdgeInsets.zero,
                  ),
                  const SizedBox(height: 4),
                  for (final a in staff.aliases)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(a.name),
                      subtitle: Text(a.latin ?? ''),
                      trailing: a.ismain ? const GlassChip(label: 'main') : null,
                    ),
                ],
                if (staff.description != null &&
                    staff.description!.trim().isNotEmpty) ...[
                  const SizedBox(height: 16),
                  TranslatableDescriptionSection(
                    title: '简介',
                    icon: Icons.description_outlined,
                    text: staff.description!,
                    headerSpacing: 6,
                  ),
                ],
                if (vnCount > 0) ...[
                  const SizedBox(height: 16),
                  SectionHeader(
                    title: '参与作品 ($vnCount)',
                    icon: Icons.book_outlined,
                    padding: EdgeInsets.zero,
                  ),
                  const SizedBox(height: 4),
                ],
              ],
            ),
          ),
        ),
        rowsAsync.when(
          loading: () => const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(20),
              child: Center(child: CircularProgressIndicator()),
            ),
          ),
          error: (e, _) => SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: VndbErrorView(
                error: e,
                compact: true,
                onRetry: () => ref.invalidate(vnsByStaffProvider(staffId)),
              ),
            ),
          ),
          data: (rows) => SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverList.builder(
              itemCount: rows.length,
              itemBuilder: (context, i) {
                final row = rows[i];
                if (row is _RoleHeaderRow) {
                  return Container(
                    width: double.infinity,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    margin: const EdgeInsets.only(top: 8, bottom: 4),
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer.withValues(alpha: 0.3),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${row.role} (${row.count})',
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: scheme.primary,
                          ),
                    ),
                  );
                }
                final v = (row as _StaffVnRow).vn;
                return Card(
                  margin: const EdgeInsets.only(bottom: 4),
                  child: ListTile(
                    dense: true,
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                    title: Text(
                      v.titleZh ?? v.titleJp ?? v.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14),
                    ),
                    subtitle: v.note != null && v.note!.isNotEmpty
                        ? Text(
                            v.note!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          )
                        : null,
                    trailing: const Icon(Icons.chevron_right, size: 18),
                    onTap: () => context.push('/vn/${v.id}'),
                  ),
                );
              },
            ),
          ),
        ),
        charsAsync.when(
          loading: () => const SliverToBoxAdapter(child: SizedBox.shrink()),
          error: (_, __) => const SliverToBoxAdapter(child: SizedBox.shrink()),
          data: (List<Character> list) {
            if (list.isEmpty) {
              return const SliverToBoxAdapter(child: SizedBox.shrink());
            }
            return SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              sliver: SliverList.builder(
                itemCount: list.length + 1,
                itemBuilder: (context, i) {
                  if (i == 0) {
                    return const SectionHeader(
                      title: '配音角色',
                      icon: Icons.person_outline,
                      padding: EdgeInsets.zero,
                    );
                  }
                  final character = list[i - 1];
                  return ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      character.original?.isNotEmpty == true
                          ? character.original!
                          : character.name,
                    ),
                    subtitle: Text(
                      character.vns
                          .map(
                            (v) => TitleResolver.resolveTitles(
                              title: v.title,
                              alttitle: v.alttitle,
                              titles: v.titles,
                              mode: ref.watch(
                                themeNotifierProvider
                                    .select((s) => s.titleDisplay),
                              ),
                            ),
                          )
                          .join('、'),
                    ),
                    trailing: const Icon(Icons.chevron_right, size: 18),
                    onTap: () => context.push('/character/${character.id}'),
                  );
                },
              ),
            );
          },
        ),
        if (staff.extlinks.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                const SectionHeader(
                  title: '外部链接',
                  icon: Icons.link,
                  padding: EdgeInsets.zero,
                ),
                for (final link in staff.extlinks)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(link.label),
                    trailing: const Icon(Icons.open_in_new, size: 18),
                    onTap: () => context.push(
                      '/webview?url=${Uri.encodeComponent(link.url)}&title=${Uri.encodeComponent(link.label)}',
                    ),
                  ),
              ]),
            ),
          ),
        SliverToBoxAdapter(
          child: SizedBox(height: 24 + MediaQuery.paddingOf(context).bottom),
        ),
      ],
    );
  }

  void _copyStaffName(BuildContext context, String name) {
    Clipboard.setData(ClipboardData(text: name));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已复制姓名')),
    );
  }
}
