import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/providers/detail_providers.dart';
import '../../core/providers/endpoints_provider.dart';
import '../../widgets/glass_surface.dart';

/// 编辑/新增列表条目对话框。打开时会预填当前 VN 已有的
/// notes / started / finished / labels，并在标题处显示已有标签。
class ListEditDialog extends ConsumerStatefulWidget {
  const ListEditDialog({super.key, required this.vnId});

  final String vnId;

  @override
  ConsumerState<ListEditDialog> createState() => _ListEditDialogState();
}

class _ListEditDialogState extends ConsumerState<ListEditDialog> {
  final _notesController = TextEditingController();
  final _startedController = TextEditingController();
  final _finishedController = TextEditingController();
  final Set<int> _selectedLabels = {};
  final Set<int> _initialLabels = {};
  String _initialNotes = '';
  String _initialStarted = '';
  String _initialFinished = '';
  bool _saving = false;
  bool _loaded = false; // 是否已从服务器预填

  String _formatDate(DateTime date) {
    final year = date.year.toString().padLeft(4, '0');
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    return '$year-$month-$day';
  }

  void _prefillDate(TextEditingController controller, String? value) {
    if (value == null || value.trim().isEmpty) return;
    final date = DateTime.tryParse(value.trim());
    if (date != null) controller.text = _formatDate(date);
  }

  Future<void> _pickDate(TextEditingController controller) async {
    final current = DateTime.tryParse(controller.text);
    final today = DateTime.now();
    final initialDate = current ?? today;
    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: DateTime(1900),
      lastDate: DateTime(today.year + 10, 12, 31),
      helpText: '选择日期',
      cancelText: '取消',
      confirmText: '确定',
    );
    if (picked != null && mounted) {
      setState(() => controller.text = _formatDate(picked));
    }
  }

  @override
  void dispose() {
    _notesController.dispose();
    _startedController.dispose();
    _finishedController.dispose();
    super.dispose();
  }

  /// 从服务器读取该 VN 当前的列表记录并预填表单。
  Future<void> _prefill() async {
    if (_loaded) return;
    final entry = await ref.read(userVnListEntryProvider(widget.vnId).future);
    if (!mounted || entry == null) {
      _loaded = true;
      return;
    }
    setState(() {
      _loaded = true;
      if (entry.notes != null) {
        _notesController.text = entry.notes!;
        _initialNotes = entry.notes!.trim();
      }
      _prefillDate(_startedController, entry.started);
      _initialStarted = _startedController.text.trim();
      _prefillDate(_finishedController, entry.finished);
      _initialFinished = _finishedController.text.trim();
      _selectedLabels
        ..clear()
        ..addAll(entry.labels.where((l) => l.id != 0).map((l) => l.id));
      _initialLabels
        ..clear()
        ..addAll(_selectedLabels);
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final endpoint = ref.read(listEndpointProvider);
    
    final toSet = _selectedLabels.difference(_initialLabels).toList();
    final toUnset = _initialLabels.difference(_selectedLabels).toList();
    final notesText = _notesController.text.trim();
    final startedText = _startedController.text.trim();
    final finishedText = _finishedController.text.trim();

    try {
      await endpoint.patchList(
        widget.vnId,
        notes: notesText.isEmpty ? null : notesText,
        clearNotes: _initialNotes.isNotEmpty && notesText.isEmpty,
        started: startedText.isEmpty ? null : startedText,
        clearStarted: _initialStarted.isNotEmpty && startedText.isEmpty,
        finished: finishedText.isEmpty ? null : finishedText,
        clearFinished: _initialFinished.isNotEmpty && finishedText.isEmpty,
        labelsSet: toSet.isNotEmpty ? toSet : null,
        labelsUnset: toUnset.isNotEmpty ? toUnset : null,
      );
      // 刷新当前 VN 的列表记录缓存及各栏计数。
      ref.invalidate(userVnListEntryProvider(widget.vnId));
      ref.invalidate(userLabelsProvider);
      ref.invalidate(userListTotalCountProvider);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('保存失败: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('移除'),
        content: const Text('确定从列表中移除这个 VN 吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _saving = true);
    try {
      await ref.read(listEndpointProvider).deleteList(widget.vnId);
      ref.invalidate(userVnListEntryProvider(widget.vnId));
      ref.invalidate(userLabelsProvider);
      ref.invalidate(userListTotalCountProvider);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('删除失败: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final labels = ref.watch(userLabelsProvider);
    final entryAsync = ref.watch(userVnListEntryProvider(widget.vnId));
    // 首次构建时拉取已有记录。
    entryAsync.whenData((_) => _prefill());

    return AlertDialog(
      title: const Text('编辑列表条目'),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 若该 VN 已加入列表，显示已有标签摘要。
              entryAsync.when(
                data: (entry) => entry == null
                    ? const SizedBox.shrink()
                    : Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color:
                              Theme.of(context).colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '已在列表中',
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
                            if (entry.labels.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Wrap(
                                  spacing: 4,
                                  children: entry.labels
                                      .where((l) => l.id != 0)
                                      .map((l) => GlassChip(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 8, vertical: 3),
                                            fontSize: 10,
                                            label: l.label,
                                          ))
                                      .toList(),
                                ),
                              ),
                          ],
                        ),
                      ),
                loading: () => const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: LinearProgressIndicator(),
                ),
                error: (_, __) => const SizedBox.shrink(),
              ),
              TextField(
                controller: _notesController,
                decoration: const InputDecoration(
                  labelText: '笔记',
                  isDense: true,
                ),
                maxLines: 3,
              ),
              const SizedBox(height: 8),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _startedController,
                builder: (context, value, _) => TextField(
                  controller: _startedController,
                  readOnly: true,
                  onTap: () => _pickDate(_startedController),
                  decoration: InputDecoration(
                    labelText: '开始日期',
                    hintText: '点击选择日期',
                    isDense: true,
                    suffixIcon: value.text.isEmpty
                        ? const Icon(Icons.calendar_today)
                        : IconButton(
                            icon: const Icon(Icons.clear_rounded, size: 18),
                            tooltip: '清除日期',
                            onPressed: () =>
                                setState(() => _startedController.clear()),
                          ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _finishedController,
                builder: (context, value, _) => TextField(
                  controller: _finishedController,
                  readOnly: true,
                  onTap: () => _pickDate(_finishedController),
                  decoration: InputDecoration(
                    labelText: '完成日期',
                    hintText: '点击选择日期',
                    isDense: true,
                    suffixIcon: value.text.isEmpty
                        ? const Icon(Icons.calendar_today)
                        : IconButton(
                            icon: const Icon(Icons.clear_rounded, size: 18),
                            tooltip: '清除日期',
                            onPressed: () =>
                                setState(() => _finishedController.clear()),
                          ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const Text('标签'),
              labels.when(
                data: (list) => Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: list
                      .where((l) => l.id != 0 && l.id != AppConstants.labelVoted)
                      .map((l) {
                    final selected = _selectedLabels.contains(l.id);
                    return GlassChip(
                      label: l.label,
                      selected: selected,
                      showCheckmark: true,
                      onTap: () => setState(() {
                        if (!selected) {
                          _selectedLabels.add(l.id);
                        } else {
                          _selectedLabels.remove(l.id);
                        }
                      }),
                    );
                  }).toList(),
                ),
                loading: () => const SizedBox(
                  height: 24,
                  width: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                error: (_, __) => const Text('标签加载失败'),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : _delete,
          child: const Text('移除'),
        ),
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  height: 18,
                  width: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('保存'),
        ),
      ],
    );
  }
}
