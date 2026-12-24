import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/vndb_client.dart';
import '../../core/providers/auth_provider.dart';
import '../../core/providers/detail_providers.dart';
import '../../core/providers/endpoints_provider.dart';
import '../../core/services/local_list_service.dart';

/// A lightweight dialog for casting or updating a rating on a single VN.
///
/// VNDB implements per-entry ratings through `PATCH /ulist/<vnId>` with the
/// `vote` field (an integer 10–100). Casting a vote automatically adds the
/// "Voted" label and the VN to the user's list if it isn't there already.
class VoteDialog extends ConsumerStatefulWidget {
  const VoteDialog({super.key, required this.vnId, required this.vnTitle});

  final String vnId;
  final String vnTitle;

  @override
  ConsumerState<VoteDialog> createState() => _VoteDialogState();
}

class _VoteDialogState extends ConsumerState<VoteDialog> {
  double _vote = 0.0;
  double? _myVote;
  bool _saving = false;
  bool _userEdited = false;

  @override
  void initState() {
    super.initState();
    _loadExistingVote();
  }

  Future<void> _loadExistingVote() async {
    final entry = await ref
        .read(userVnListEntryProvider(widget.vnId).future)
        .catchError((_) => null);
    if (!mounted || entry?.vote == null || entry!.vote! <= 0) return;
    final rating = entry.vote! / 10.0;
    setState(() {
      _myVote = rating;
      if (!_userEdited) _vote = rating;
    });
  }

  Future<void> _submit() async {
    setState(() => _saving = true);
    final voteInt = (_vote * 10).round();
    final isGuest = !ref.read(authNotifierProvider).isAuthenticated;
    try {
      if (isGuest) {
        final vnSnapshot =
            ref.read(vnDetailProvider(widget.vnId)).valueOrNull;
        await ref.read(localListServiceProvider.notifier).upsertEntry(
              widget.vnId,
              vote: voteInt,
              vnSnapshot: vnSnapshot,
            );
      } else {
        await ref.read(listEndpointProvider).patchList(
              widget.vnId,
              vote: voteInt,
            );
      }
      ref.invalidate(userVnListEntryProvider(widget.vnId));
      ref.invalidate(userLabelsProvider);
      ref.invalidate(userListTotalCountProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isGuest
                  ? '已保存到本地评分 ${_vote.toStringAsFixed(1)} 分'
                  : '已投票 ${_vote.toStringAsFixed(1)} 分',
            ),
          ),
        );
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('投票失败：${friendlyErrorMessage(e)}')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _removeVote() async {
    setState(() => _saving = true);
    final isGuest = !ref.read(authNotifierProvider).isAuthenticated;
    try {
      if (isGuest) {
        await ref.read(localListServiceProvider.notifier).upsertEntry(
              widget.vnId,
              removeVote: true,
            );
      } else {
        await ref.read(listEndpointProvider).patchList(
              widget.vnId,
              removeVote: true,
            );
      }
      ref.invalidate(userVnListEntryProvider(widget.vnId));
      ref.invalidate(userLabelsProvider);
      ref.invalidate(userListTotalCountProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(isGuest ? '已清除本地评分' : '已撤销投票')),
        );
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('撤销失败：${friendlyErrorMessage(e)}')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isGuest = !ref.watch(
      authNotifierProvider.select((s) => s.isAuthenticated),
    );
    return AlertDialog(
      title: Text(isGuest ? '本地评分' : '投票评分'),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.vnTitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Center(
              child: Text(
                _vote <= 0 ? '0' : _vote.toStringAsFixed(1),
                style: const TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Center(
              child: Text(
                _myVote == null
                    ? '我的投票：未投票'
                    : '我的投票：${_myVote!.toStringAsFixed(1)} / 10',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
            Slider(
              value: _vote,
              min: 0,
              max: 10,
              divisions: 100,
              label: _vote <= 0 ? '0' : _vote.toStringAsFixed(1),
              onChanged: (v) {
                setState(() {
                  _userEdited = true;
                  if (v < 0.5) {
                    _vote = 0.0;
                  } else if (v < 1.0) {
                    _vote = 1.0;
                  } else {
                    _vote = v;
                  }
                });
              },
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('0', style: Theme.of(context).textTheme.bodySmall),
                Text('10', style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              _vote < 1.0
                  ? '请滑动选择 1.0 ~ 10.0 分后提交投票。'
                  : '投票会将该作品加入你的列表并自动添加「已投票」标签。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : _removeVote,
          child: const Text('撤销投票'),
        ),
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: (_saving || _vote < 1.0) ? null : _submit,
          child: _saving
              ? const SizedBox(
                  height: 18,
                  width: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('投票'),
        ),
      ],
    );
  }
}
