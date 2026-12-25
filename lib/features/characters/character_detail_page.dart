import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/vndb_client.dart';
import '../../core/i18n/vndb_zh.dart';
import '../../core/models/character.dart';
import '../../core/providers/cache_utils.dart';
import '../../core/providers/detail_providers.dart';
import '../../core/providers/endpoints_provider.dart';
import '../../core/services/translation_service.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/async_value_widget.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/section_header.dart';
import '../../widgets/vndb_rich_text.dart';

/// Official VNDB trait group display order on character pages.
const List<String> kVndbTraitGroupOrder = <String>[
  'Hair',
  'Eyes',
  'Body',
  'Clothes',
  'Items',
  'Personality',
  'Role',
  'Engages in',
  'Subject of',
  'Engages in (Sexual)',
  'Subject of (Sexual)',
];

/// A single trait category group for [CharacterDetailPage], mirroring VNDB's
/// grouped trait table (e.g. Hair, Eyes, Body, Clothes, Personality...).
class CharacterTraitGroup {
  const CharacterTraitGroup({
    required this.rawName,
    required this.displayName,
    this.groupId,
    required this.traits,
  });

  final String rawName;
  final String displayName;
  final String? groupId;
  final List<CharacterTrait> traits;
}

/// Groups [traits] by their VNDB root category (`groupName`), preserving
/// VNDB's official category ordering and sorting traits cleanly within each
/// category.
List<CharacterTraitGroup> groupCharacterTraits(List<CharacterTrait> traits) {
  if (traits.isEmpty) return const [];

  final grouped = <String, List<CharacterTrait>>{};
  final groupIds = <String, String>{};

  for (final t in traits) {
    final raw = t.groupName?.trim();
    final key = (raw == null || raw.isEmpty) ? 'None' : raw;
    grouped.putIfAbsent(key, () => <CharacterTrait>[]).add(t);
    if (t.groupId != null &&
        t.groupId!.isNotEmpty &&
        !groupIds.containsKey(key)) {
      groupIds[key] = t.groupId!;
    }
  }

  int orderRank(String key) {
    if (key == 'None') return kVndbTraitGroupOrder.length + 1;
    final idx = kVndbTraitGroupOrder.indexOf(key);
    return idx >= 0 ? idx : kVndbTraitGroupOrder.length;
  }

  final keys = grouped.keys.toList()
    ..sort((a, b) {
      final ra = orderRank(a);
      final rb = orderRank(b);
      if (ra != rb) return ra.compareTo(rb);
      return a.compareTo(b);
    });

  return [
    for (final key in keys)
      CharacterTraitGroup(
        rawName: key,
        displayName: VndbZh.traitGroup(key),
        groupId: groupIds[key],
        traits: List<CharacterTrait>.from(grouped[key]!)
          ..sort((a, b) => VndbZh.traitShort(a.id, a.name)
              .compareTo(VndbZh.traitShort(b.id, b.name))),
      ),
  ];
}

final _characterProvider =
    FutureProvider.autoDispose.family<Character, String>((ref, id) {
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return keepAliveOnSuccess(
    ref,
    const Duration(minutes: 5),
    () => ref.watch(characterEndpointProvider).getById(id, cancelToken: token),
  );
});

class CharacterDetailPage extends ConsumerWidget {
  const CharacterDetailPage({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final character = ref.watch(_characterProvider(id));
    // Kick off voice actor lookup in parallel with the character detail request
    // so both typically finish together instead of popping in afterward.
    ref.listen(voiceActorsByCharacterProvider(id), (_, __) {});
    return Scaffold(
      appBar: AppBar(title: const Text('角色')),
      body: AsyncValueWidget(
        value: character,
        data: (c) => _CharacterBody(character: c),
        errorRetry: () => ref.invalidate(_characterProvider(id)),
      ),
    );
  }
}

class _CharacterBody extends ConsumerWidget {
  const _CharacterBody({required this.character});
  final Character character;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final voiceActors = ref.watch(voiceActorsByCharacterProvider(character.id));
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (character.image?.url != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: CachedNetworkImage(
                  imageUrl: character.image!.url!,
                  width: 100,
                  height: 140,
                  fit: BoxFit.cover,
                  placeholder: (_, __) => Container(
                    width: 100,
                    height: 140,
                    color: Theme.of(context).colorScheme.surface,
                  ),
                  errorWidget: (_, __, ___) => Container(
                    width: 100,
                    height: 140,
                    color: Theme.of(context).colorScheme.surface,
                    child: const Icon(Icons.person),
                  ),
                ),
              )
            else
              Container(
                width: 100,
                height: 140,
                color: Theme.of(context).colorScheme.surface,
                child: const Icon(Icons.person, size: 40),
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GestureDetector(
                    onLongPress: () => _copyCharacterName(
                      context,
                      character.original?.isNotEmpty == true
                          ? character.original!
                          : character.name,
                    ),
                    child: Text(
                      character.original?.isNotEmpty == true
                          ? character.original!
                          : character.name,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  if (character.original?.isNotEmpty == true &&
                      character.name != character.original)
                    GestureDetector(
                      onLongPress: () => _copyCharacterName(
                        context,
                        character.name,
                      ),
                      child: Text(
                        character.name,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  if (character.aliases.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      '别名: ${character.aliases.join(", ")}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                  ...voiceActors.when(
                    data: (list) => list.isEmpty
                        ? []
                        : [
                            const SizedBox(height: 6),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (var i = 0; i < list.length; i++) ...[
                                  if (i > 0) const SizedBox(height: 2),
                                  _VoiceActorLink(
                                    name: list[i].original?.isNotEmpty == true
                                        ? list[i].original!
                                        : list[i].name,
                                    onTap: list[i].id.isEmpty
                                        ? null
                                        : () => context
                                            .push('/staff/${list[i].id}'),
                                    onLongPress: () => _copyVoiceActorName(
                                      context,
                                      list[i].original?.isNotEmpty == true
                                          ? list[i].original!
                                          : list[i].name,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                    loading: () => [
                      const SizedBox(height: 6),
                      SizedBox(
                        height: 22,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            width: 112,
                            height: 12,
                            decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .surfaceContainerHighest
                                  .withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                        ),
                      ),
                    ],
                    error: (_, __) => [],
                  ),
                  const SizedBox(height: 8),
                  GlassChip(label: character.roleLabel),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        const SectionHeader(
            title: '属性', icon: Icons.info, padding: EdgeInsets.zero),
        _kv(context, '血型', character.bloodType?.toUpperCase()),
        _kv(context, '身高',
            character.height == null ? null : '${character.height} cm'),
        _kv(context, '体重',
            character.weight == null ? null : '${character.weight} kg'),
        _kv(context, '三围', _measures(context)),
        _kv(context, '罩杯', character.cup),
        _kv(context, '年龄', character.age == null ? null : '${character.age}'),
        if (character.birthday != null && character.birthday!.length == 2)
          _kv(context, '生日',
              '${character.birthday![0]}月 ${character.birthday![1]}日'),
        if (character.traits.isNotEmpty) ...[
          const SizedBox(height: 12),
          const SectionHeader(
              title: '特质', icon: Icons.category, padding: EdgeInsets.zero),
          const SizedBox(height: 8),
          _GroupedCharacterTraitsCard(traits: character.traits),
        ],
        if (character.description != null &&
            character.description!.trim().isNotEmpty) ...[
          const SizedBox(height: 12),
          _CharacterDescriptionSection(description: character.description!),
        ],
        if (character.vns.isNotEmpty) ...[
          const SizedBox(height: 12),
          const SectionHeader(
              title: '登场作品', icon: Icons.book, padding: EdgeInsets.zero),
          for (final v in character.vns)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(v.title),
              subtitle: Text(VndbZh.characterRole(v.role)),
              onTap: () => context.push('/vn/${v.id}'),
            ),
        ],
        const SizedBox(height: 24),
      ],
    );
  }

  String _measures(BuildContext context) {
    if (character.bust == null &&
        character.waist == null &&
        character.hips == null) {
      return '';
    }
    return '${character.bust ?? "-"}-${character.waist ?? "-"}-${character.hips ?? "-"}';
  }

  void _copyVoiceActorName(BuildContext context, String name) {
    Clipboard.setData(ClipboardData(text: name));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已复制声优姓名')),
    );
  }

  void _copyCharacterName(BuildContext context, String name) {
    Clipboard.setData(ClipboardData(text: name));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已复制角色姓名')),
    );
  }

  Widget _kv(BuildContext context, String label, String? value) {
    if (value == null || value.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 56,
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(
              child:
                  Text(value, style: Theme.of(context).textTheme.bodyMedium)),
        ],
      ),
    );
  }
}

/// VNDB-style categorized trait rows grouped by root category
/// (Hair / Eyes / Body / Clothes / Items / Personality / Role / ...).
class _GroupedCharacterTraitsCard extends StatelessWidget {
  const _GroupedCharacterTraitsCard({required this.traits});

  final List<CharacterTrait> traits;

  @override
  Widget build(BuildContext context) {
    final groups = groupCharacterTraits(traits);
    if (groups.isEmpty) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);

    return GlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      borderRadius: 18,
      enableBlur: false,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < groups.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 14,
                  thickness: 1,
                  color: glass.hairlineDivider,
                ),
              _TraitGroupRow(
                group: groups[i],
                primaryColor: scheme.primary,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TraitGroupRow extends StatelessWidget {
  const _TraitGroupRow({
    required this.group,
    required this.primaryColor,
  });

  final CharacterTraitGroup group;
  final Color primaryColor;

  @override
  Widget build(BuildContext context) {
    final labelText = Text(
      group.displayName,
      style: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w700,
        color: primaryColor,
        height: 1.35,
      ),
    );

    final labelWidget = group.groupId != null
        ? InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => context.push('/trait/${group.groupId}'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
              child: labelText,
            ),
          )
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
            child: labelText,
          );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 80,
          child: labelWidget,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final t in group.traits)
                GlassChip(
                  label: VndbZh.traitShort(t.id, t.name),
                  fontSize: 12,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  onTap: () => context.push('/trait/${t.id}'),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Character introduction section with machine translation toggle matching
/// the VN description translation UX.
class _CharacterDescriptionSection extends ConsumerStatefulWidget {
  const _CharacterDescriptionSection({required this.description});

  final String description;

  @override
  ConsumerState<_CharacterDescriptionSection> createState() =>
      _CharacterDescriptionSectionState();
}

class _CharacterDescriptionSectionState
    extends ConsumerState<_CharacterDescriptionSection> {
  CancelToken? _cancelToken;
  String? _translated;
  String? _sourceLabel;
  bool _translating = false;
  bool _showTranslated = false;
  String? _error;

  @override
  void didUpdateWidget(_CharacterDescriptionSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.description != widget.description) {
      _cancelToken?.cancel();
      _cancelToken = null;
      _translated = null;
      _sourceLabel = null;
      _translating = false;
      _showTranslated = false;
      _error = null;
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  Future<void> _translate() async {
    final desc = widget.description;
    if (desc.trim().isEmpty) return;
    _cancelToken?.cancel();
    final cancelToken = CancelToken();
    _cancelToken = cancelToken;
    setState(() {
      _translating = true;
      _error = null;
    });
    try {
      final result =
          await ref.read(translationServiceProvider).translateWithMeta(
                desc,
                sourceLang: 'en',
                targetLang: 'zh',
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
    final glass = AppGlassTheme.of(context);
    final scheme = Theme.of(context).colorScheme;
    final bodyStyle =
        Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.55);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          title: '简介',
          icon: Icons.description,
          padding: EdgeInsets.zero,
          trailing: TranslatePillButton(
            translating: _translating,
            showingTranslated: _showTranslated && _translated != null,
            onTap: () {
              if (_showTranslated && _translated != null) {
                setState(() => _showTranslated = false);
              } else if (_translated != null) {
                setState(() => _showTranslated = true);
              } else {
                _translate();
              }
            },
          ),
        ),
        const SizedBox(height: 8),
        if (_showTranslated && _translated != null) ...[
          VndbRichText(
            text: _translated!,
            style: bodyStyle,
          ),
          if (_sourceLabel != null) ...[
            const SizedBox(height: 8),
            Divider(height: 1, color: glass.hairlineDivider),
            const SizedBox(height: 6),
            Text(
              '— 由 $_sourceLabel',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontStyle: FontStyle.italic,
                  ),
            ),
          ],
        ] else
          VndbRichText(
            text: widget.description,
            style: bodyStyle,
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
    );
  }
}

/// Flush-left voice actor link aligned with the character title and alias rows.
class _VoiceActorLink extends StatelessWidget {
  const _VoiceActorLink({
    required this.name,
    this.onTap,
    this.onLongPress,
  });

  final String name;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            '声优：$name',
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
            size: 15,
            color: primary.withValues(alpha: 0.8),
          ),
      ],
    );
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: content,
        ),
      ),
    );
  }
}
