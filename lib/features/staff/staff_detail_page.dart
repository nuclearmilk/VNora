import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/staff.dart';
import '../../core/models/character.dart';
import '../../core/providers/detail_providers.dart';
import '../../core/providers/endpoints_provider.dart';
import '../../widgets/async_value_widget.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/section_header.dart';

final _staffProvider =
    FutureProvider.autoDispose.family<Staff, String>((ref, id) {
  return ref.watch(staffEndpointProvider).getById(id);
});

class StaffDetailPage extends ConsumerWidget {
  const StaffDetailPage({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
    final vns = ref.watch(vnsByStaffProvider(staffId));
    final characters = ref.watch(charactersBySeiyuuProvider(staffId));

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Name header
        GestureDetector(
          onLongPress: () => _copyStaffName(
            context,
            staff.original?.isNotEmpty == true ? staff.original! : staff.name,
          ),
          child: Text(
            staff.original?.isNotEmpty == true ? staff.original! : staff.name,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
        ),
        if (staff.original?.isNotEmpty == true && staff.name != staff.original)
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
        // Info chips
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            if (staff.lang != null) GlassChip(label: staff.lang!),
            GlassChip(label: staff.genderLabel),
            if (staff.ismain) const GlassChip(label: 'Main alias'),
          ],
        ),
        // Aliases
        if (staff.aliases.isNotEmpty) ...[
          const SizedBox(height: 16),
          const SectionHeader(
              title: '别名', icon: Icons.label_outline, padding: EdgeInsets.zero),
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
        // Description
        if (staff.description != null && staff.description!.isNotEmpty) ...[
          const SizedBox(height: 16),
          const SectionHeader(
              title: '简介',
              icon: Icons.description_outlined,
              padding: EdgeInsets.zero),
          const SizedBox(height: 4),
          Text(staff.description!,
              style: Theme.of(context).textTheme.bodyMedium),
        ],
        // Credited works
        const SizedBox(height: 16),
        AsyncValueWidget(
          value: vns,
          data: (list) => _StaffVnsSection(vns: list),
        ),
        const SizedBox(height: 16),
        AsyncValueWidget(
          value: characters,
          data: (list) => _StaffCharactersSection(characters: list),
        ),
        // External links
        if (staff.extlinks.isNotEmpty) ...[
          const SizedBox(height: 16),
          const SectionHeader(
              title: '外部链接', icon: Icons.link, padding: EdgeInsets.zero),
          for (final link in staff.extlinks)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(link.label),
              trailing: const Icon(Icons.open_in_new, size: 18),
              onTap: () => context.push(
                  '/webview?url=${Uri.encodeComponent(link.url)}&title=${Uri.encodeComponent(link.label)}'),
            ),
        ],
        const SizedBox(height: 24),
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

class _StaffCharactersSection extends StatelessWidget {
  const _StaffCharactersSection({required this.characters});
  final List<Character> characters;

  @override
  Widget build(BuildContext context) {
    if (characters.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(
            title: '配音角色',
            icon: Icons.person_outline,
            padding: EdgeInsets.zero),
        for (final character in characters)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(character.original?.isNotEmpty == true
                ? character.original!
                : character.name),
            subtitle: Text(character.vns.map((v) => v.title).join('、')),
            trailing: const Icon(Icons.chevron_right, size: 18),
            onTap: () => context.push('/character/${character.id}'),
          ),
      ],
    );
  }
}

/// Displays the staff member's credited VNs, grouped by role.
class _StaffVnsSection extends StatelessWidget {
  const _StaffVnsSection({required this.vns});
  final List<StaffVn> vns;

  @override
  Widget build(BuildContext context) {
    if (vns.isEmpty) {
      return const SizedBox.shrink();
    }

    // Group by role.
    final byRole = <String, List<StaffVn>>{};
    for (final v in vns) {
      final role = _roleLabel(v.role);
      byRole.putIfAbsent(role, () => []).add(v);
    }
    final roles = byRole.keys.toList()..sort();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          title: '参与作品 (${vns.length})',
          icon: Icons.book_outlined,
          padding: EdgeInsets.zero,
        ),
        const SizedBox(height: 8),
        for (final role in roles) ...[
          // Role header with subtle background
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            margin: const EdgeInsets.only(top: 8, bottom: 4),
            decoration: BoxDecoration(
              color: Theme.of(context)
                  .colorScheme
                  .primaryContainer
                  .withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '$role (${byRole[role]!.length})',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: Theme.of(context).colorScheme.primary,
                  ),
            ),
          ),
          // VN items
          for (final v in byRole[role]!)
            Card(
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
                    ? Text(v.note!,
                        maxLines: 1, overflow: TextOverflow.ellipsis)
                    : null,
                trailing: const Icon(Icons.chevron_right, size: 18),
                onTap: () => context.push('/vn/${v.id}'),
              ),
            ),
        ],
      ],
    );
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
}
