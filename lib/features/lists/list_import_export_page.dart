import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/models/vndb_export_data.dart';
import '../../core/providers/auth_provider.dart';
import '../../core/providers/detail_providers.dart';
import '../../core/providers/endpoints_provider.dart';
import '../../core/services/friend_service.dart';
import '../../core/services/local_list_service.dart';
import '../../core/services/vndb_import_service.dart';
import '../../core/services/vndb_web_length_service.dart';
import '../../core/services/vndb_xml_service.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/section_header.dart';

enum _ImportTarget { localGuest, vndbAccount }

enum _ExportSource { localGuest, vndbAccount }

/// Page for importing and exporting VNDB standard XML lists (`<vndb-export>`),
/// supporting both offline local guest lists and authenticated VNDB account sync
/// (including optional play time / length-vote sync via web session).
class ListImportExportPage extends ConsumerStatefulWidget {
  const ListImportExportPage({super.key});

  @override
  ConsumerState<ListImportExportPage> createState() =>
      _ListImportExportPageState();
}

class _ListImportExportPageState extends ConsumerState<ListImportExportPage> {
  // --- Import state ---
  VndbExportDocument? _pickedDoc;
  String? _pickedFileName;
  String? _pickError;
  _ImportTarget _importTarget = _ImportTarget.localGuest;
  ImportConflictStrategy _strategy = ImportConflictStrategy.merge;
  bool _syncReleases = true;
  bool _syncLengthVotes = false;
  bool _skipPrivate = false;
  bool _importing = false;
  bool _cancelRequested = false;
  bool _lastImportCompleted = false;
  bool _localImportFailed = false;
  final ValueNotifier<VndbImportProgress?> _progressNotifier =
      ValueNotifier<VndbImportProgress?>(null);
  String? _localImportMessage;

  // --- Export state ---
  _ExportSource _exportSource = _ExportSource.localGuest;
  bool _exportIncludeUser = false;
  bool _exportIncludePrivate = true;
  bool _exportIncludeNotes = true;
  bool _exportIncludeLengthVotes = true;
  bool _exportIncludeReviews = true;
  bool _exporting = false;
  String? _exportStatus;

  // --- Friends backup state ---
  bool _friendsBusy = false;
  String? _friendsStatus;
  bool _friendsStatusIsError = false;

  // --- Local metadata refresh ---
  bool _refreshingMeta = false;

  @override
  void initState() {
    super.initState();
    final auth = ref.read(authNotifierProvider);
    if (auth.canWriteList) {
      _importTarget = _ImportTarget.vndbAccount;
    }
    if (auth.isAuthenticated) {
      _exportSource = _ExportSource.vndbAccount;
    }
    Future.microtask(
      () => ref.read(localListServiceProvider.notifier).ensureLoaded(),
    );
  }

  @override
  void dispose() {
    _cancelRequested = true;
    _progressNotifier.dispose();
    super.dispose();
  }

  Future<void> _pickXmlFile() async {
    _progressNotifier.value = null;
    setState(() {
      _pickError = null;
      _localImportMessage = null;
      _localImportFailed = false;
      _lastImportCompleted = false;
    });
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['xml'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final file = result.files.first;
      String content;
      if (file.bytes != null) {
        content = utf8.decode(file.bytes!, allowMalformed: true);
      } else if (file.path != null) {
        content = await File(file.path!).readAsString(encoding: utf8);
      } else {
        if (mounted) setState(() => _pickError = '无法读取所选文件内容');
        return;
      }

      final doc = await parseVndbExportXmlAsync(content);
      if (!mounted) return;
      setState(() {
        _pickedDoc = doc;
        _pickedFileName = file.name;
        _syncLengthVotes = false;
      });
    } on FormatException catch (e) {
      if (mounted) setState(() => _pickError = e.message);
    } catch (e) {
      if (mounted) setState(() => _pickError = '选择或读取文件失败：$e');
    }
  }

  Future<void> _runImport() async {
    final doc = _pickedDoc;
    if (doc == null || _importing) return;

    if (_importTarget == _ImportTarget.localGuest) {
      setState(() {
        _importing = true;
        _localImportMessage = null;
        _localImportFailed = false;
        _lastImportCompleted = false;
      });
      try {
        final notifier = ref.read(localListServiceProvider.notifier);
        final res = await notifier.importDocument(
          doc,
          strategy: _strategy,
          importLengthVotes: true,
          importReviews: true,
        );
        if (!mounted) return;
        ref.invalidate(userLabelsProvider);
        ref.invalidate(userListTotalCountProvider);

        // Best-effort anonymous batch fetch of cover art & metadata.
        int metaFetched = 0;
        try {
          metaFetched = await notifier.fetchMissingMetadata(
            ref.read(vnEndpointProvider),
          );
        } catch (_) {
          // Offline or API temporarily unavailable; metadata can be refreshed later.
        }

        if (!mounted) return;
        final msg =
            '导入成功！新增 ${res.added}，更新 ${res.updated}，跳过 ${res.skipped}'
            '${res.lengthVotesImported > 0 ? '，游玩时长 +${res.lengthVotesImported}' : ''}'
            '${res.reviewsImported > 0 ? '，评测 +${res.reviewsImported}' : ''}'
            '${metaFetched > 0 ? '，已补全 $metaFetched 部作品封面/资料' : ''}。';
        setState(() {
          _localImportMessage = msg;
          _localImportFailed = false;
          _lastImportCompleted = true;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(msg),
          ),
        );
        await _showResultDialog(
          title: '本地列表导入成功',
          body: msg,
          icon: Icons.check_circle_rounded,
        );
      } catch (e) {
        if (mounted) {
          setState(() {
            _localImportMessage = '本地导入失败：$e';
            _localImportFailed = true;
          });
        }
      } finally {
        if (mounted) setState(() => _importing = false);
      }
      return;
    }

    // Remote VNDB account import.
    final auth = ref.read(authNotifierProvider);
    final userId = auth.user?.id;
    if (userId == null || !auth.canWriteList) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先使用具备 listwrite 权限的 Token 登录')),
      );
      return;
    }

    _progressNotifier.value = null;
    setState(() {
      _importing = true;
      _cancelRequested = false;
      _lastImportCompleted = false;
    });

    final service = VndbImportService(
      listEndpoint: ref.read(listEndpointProvider),
      webLengthService: ref.read(vndbWebLengthServiceProvider),
    );

    final finalProgress = await service.importToAccount(
      userId: userId,
      doc: doc,
      options: VndbImportOptions(
        conflictStrategy: _strategy,
        syncReleases: _syncReleases,
        syncLengthVotes: _syncLengthVotes,
        skipPrivate: _skipPrivate,
      ),
      onProgress: (p) {
        if (mounted) _progressNotifier.value = p;
      },
      isCancelled: () => _cancelRequested,
    );

    if (!mounted) return;
    ref.invalidate(userLabelsProvider);
    ref.invalidate(userListTotalCountProvider);

    _progressNotifier.value = finalProgress;
    final cleanSuccess =
        !finalProgress.cancelled && finalProgress.errors.isEmpty;
    setState(() {
      _importing = false;
      _lastImportCompleted = cleanSuccess;
    });

    final summaryText =
        '作品：成功 ${finalProgress.vnSucceeded} / 跳过 ${finalProgress.vnSkipped} / 失败 ${finalProgress.vnFailed}\n'
        '版本：成功 ${finalProgress.releaseSucceeded} / 失败 ${finalProgress.releaseFailed}\n'
        '时长：成功 ${finalProgress.lengthSucceeded} / 跳过 ${finalProgress.lengthSkipped} / 失败 ${finalProgress.lengthFailed}';
    final dialogTitle = finalProgress.cancelled
        ? '同步已取消'
        : (finalProgress.errors.isEmpty ? 'VNDB 账号导入成功' : '导入完成（含部分失败）');
    final dialogIcon = finalProgress.cancelled
        ? Icons.cancel_outlined
        : (finalProgress.errors.isEmpty
            ? Icons.check_circle_rounded
            : Icons.warning_amber_rounded);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(
          '$dialogTitle · 作品成功 ${finalProgress.vnSucceeded} / 跳过 ${finalProgress.vnSkipped} / 失败 ${finalProgress.vnFailed}',
        ),
      ),
    );
    await _showResultDialog(
      title: dialogTitle,
      body: finalProgress.cancelled
          ? '已按你的操作中止同步。\n\n$summaryText'
          : '本次同步已结束，无需重复点击导入。\n\n$summaryText',
      icon: dialogIcon,
      isWarning: finalProgress.cancelled || finalProgress.errors.isNotEmpty,
    );
  }

  Future<void> _showResultDialog({
    required String title,
    required String body,
    required IconData icon,
    bool isWarning = false,
  }) async {
    if (!mounted) return;
    final scheme = Theme.of(context).colorScheme;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(
          icon,
          size: 36,
          color: isWarning ? scheme.tertiary : scheme.primary,
        ),
        title: Text(title),
        content: Text(body, style: const TextStyle(height: 1.5)),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  String _defaultFriendsBackupFileName() {
    final now = DateTime.now();
    final ts =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}'
        '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
    return 'vnora-friends-backup-$ts.json';
  }

  Future<void> _saveFriendsBackup() async {
    if (_friendsBusy) return;
    final friends = ref.read(friendServiceProvider).friends;
    if (friends.isEmpty) {
      setState(() {
        _friendsStatus = '当前没有已关注的本地好友，无需导出';
        _friendsStatusIsError = true;
      });
      return;
    }
    setState(() {
      _friendsBusy = true;
      _friendsStatus = '正在生成好友备份…';
      _friendsStatusIsError = false;
    });
    try {
      final jsonStr =
          ref.read(friendServiceProvider.notifier).exportFriendsBackupJson();
      final fileName = _defaultFriendsBackupFileName();
      final bytes = utf8.encode(jsonStr);
      final savedPath = await FilePicker.saveFile(
        dialogTitle: '保存本地好友备份文件',
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: const ['json'],
        bytes: bytes,
      );
      if (!mounted) return;
      if (savedPath == null) {
        setState(() => _friendsStatus = '已取消保存');
        return;
      }
      if (!Platform.isAndroid && !Platform.isIOS) {
        await File(savedPath).writeAsBytes(bytes);
      }
      if (!mounted) return;
      final msg = '已导出 ${friends.length} 位好友到：$savedPath';
      setState(() {
        _friendsStatus = msg;
        _friendsStatusIsError = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('好友备份已保存：$fileName'),
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _friendsStatus = '导出好友失败：$e';
          _friendsStatusIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _friendsBusy = false);
    }
  }

  Future<void> _shareFriendsBackup() async {
    if (_friendsBusy) return;
    final friends = ref.read(friendServiceProvider).friends;
    if (friends.isEmpty) {
      setState(() {
        _friendsStatus = '当前没有已关注的本地好友，无需分享';
        _friendsStatusIsError = true;
      });
      return;
    }
    setState(() {
      _friendsBusy = true;
      _friendsStatus = '正在生成分享文件…';
      _friendsStatusIsError = false;
    });
    try {
      final jsonStr =
          ref.read(friendServiceProvider.notifier).exportFriendsBackupJson();
      final dir = await getTemporaryDirectory();
      final fileName = _defaultFriendsBackupFileName();
      final tempFile = File('${dir.path}/vnora-friends-backup-latest.json');
      await tempFile.writeAsString(jsonStr, encoding: utf8);
      if (!mounted) return;
      setState(() => _friendsStatus = '正在调起系统分享…');
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile(tempFile.path, mimeType: 'application/json', name: fileName),
          ],
          subject: fileName,
        ),
      );
      if (mounted) {
        setState(() {
          _friendsStatus = '已生成 ${friends.length} 位好友备份分享文件：$fileName';
          _friendsStatusIsError = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _friendsStatus = '分享好友备份失败：$e';
          _friendsStatusIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _friendsBusy = false);
    }
  }

  Future<void> _importFriendsBackup() async {
    if (_friendsBusy) return;
    setState(() {
      _friendsBusy = true;
      _friendsStatus = null;
      _friendsStatusIsError = false;
    });
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['json'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final file = result.files.first;
      String content;
      if (file.bytes != null) {
        content = utf8.decode(file.bytes!, allowMalformed: true);
      } else if (file.path != null) {
        content = await File(file.path!).readAsString(encoding: utf8);
      } else {
        if (mounted) {
          setState(() {
            _friendsStatus = '无法读取所选文件内容';
            _friendsStatusIsError = true;
          });
        }
        return;
      }

      final res = await ref
          .read(friendServiceProvider.notifier)
          .importFriendsBackupJson(content, syncAfter: true);
      if (!mounted) return;
      final msg =
          '好友导入成功！新增 ${res.added} 位，补全备注 ${res.updated} 位，跳过已有 ${res.skipped} 位。'
          '${res.added > 0 ? '\n正在后台自动同步新导入好友的最新动态。' : ''}';
      setState(() {
        _friendsStatus = msg;
        _friendsStatusIsError = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            '好友导入成功：新增 ${res.added}，补全备注 ${res.updated}，跳过 ${res.skipped}',
          ),
        ),
      );
      await _showResultDialog(
        title: '本地好友导入成功',
        body: msg,
        icon: Icons.check_circle_rounded,
      );
    } on FormatException catch (e) {
      if (mounted) {
        setState(() {
          _friendsStatus = e.message;
          _friendsStatusIsError = true;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _friendsStatus = '导入好友失败：$e';
          _friendsStatusIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _friendsBusy = false);
    }
  }

  Future<String?> _buildExportXmlContent() async {
    VndbExportDocument doc;
    if (_exportSource == _ExportSource.localGuest) {
      await ref.read(localListServiceProvider.notifier).ensureLoaded();
      final local = ref.read(localListServiceProvider);
      if (local.totalCount == 0 && local.lengthVoteCount == 0) {
        throw StateError('本地访客列表为空，请先收藏作品或导入 XML');
      }
      doc = ref.read(localListServiceProvider.notifier).toExportDocument(
        userName: _exportIncludeUser ? local.sourceUserName : null,
        userUrl: _exportIncludeUser ? local.sourceUserUrl : null,
      );
    } else {
      final auth = ref.read(authNotifierProvider);
      final userId = auth.user?.id;
      if (userId == null) {
        throw StateError('请先登录 VNDB 账号');
      }
      final service = VndbImportService(
        listEndpoint: ref.read(listEndpointProvider),
        webLengthService: ref.read(vndbWebLengthServiceProvider),
      );
      final localLv = ref.read(localListServiceProvider).lengthVotes;
      doc = await service.exportFromAccount(
        userId: userId,
        userName: auth.user?.username,
        localLengthVotes: _exportIncludeLengthVotes ? localLv : null,
        onStatus: (s) {
          if (mounted) setState(() => _exportStatus = s);
        },
      );
    }

    return buildVndbExportXmlAsync(
      doc,
      includeUser: _exportIncludeUser,
      includePrivate: _exportIncludePrivate,
      includeNotes: _exportIncludeNotes,
      includeLengthVotes: _exportIncludeLengthVotes,
      includeReviews: _exportIncludeReviews,
    );
  }

  String _defaultExportFileName() {
    final now = DateTime.now();
    final ts =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}'
        '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
    final prefix = _exportSource == _ExportSource.localGuest
        ? 'vnora-local-export'
        : 'vnora-vndb-export';
    return '$prefix-$ts.xml';
  }

  Future<void> _saveExportFile() async {
    if (_exporting) return;
    setState(() {
      _exporting = true;
      _exportStatus = '正在生成 XML…';
    });
    try {
      final xml = await _buildExportXmlContent();
      if (xml == null) return;
      final fileName = _defaultExportFileName();
      final bytes = utf8.encode(xml);
      final savedPath = await FilePicker.saveFile(
        dialogTitle: '保存 VNDB XML 导出文件',
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: const ['xml'],
        bytes: bytes,
      );
      if (!mounted) return;
      if (savedPath == null) {
        setState(() => _exportStatus = '已取消保存');
        return;
      }
      // On desktop platforms where saveFile may return path without writing bytes.
      if (!Platform.isAndroid && !Platform.isIOS) {
        await File(savedPath).writeAsBytes(bytes);
      }
      if (!mounted) return;
      setState(() => _exportStatus = '已导出到：$savedPath');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已导出 XML：$fileName')),
      );
    } catch (e) {
      if (mounted) setState(() => _exportStatus = '导出失败：$e');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _shareExportFile() async {
    if (_exporting) return;
    setState(() {
      _exporting = true;
      _exportStatus = '正在生成分享文件…';
    });
    try {
      final xml = await _buildExportXmlContent();
      if (xml == null) return;
      final dir = await getTemporaryDirectory();
      final fileName = _defaultExportFileName();
      final tempFile = File('${dir.path}/vnora-export-latest.xml');
      await tempFile.writeAsString(xml, encoding: utf8);
      if (!mounted) return;
      setState(() => _exportStatus = '正在调起系统分享…');
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile(tempFile.path, mimeType: 'application/xml', name: fileName),
          ],
          subject: fileName,
        ),
      );
      if (mounted) setState(() => _exportStatus = '已生成分享文件：$fileName');
    } catch (e) {
      if (mounted) setState(() => _exportStatus = '分享失败：$e');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _refreshLocalMetadata() async {
    if (_refreshingMeta) return;
    setState(() => _refreshingMeta = true);
    try {
      final count = await ref
          .read(localListServiceProvider.notifier)
          .fetchMissingMetadata(ref.read(vnEndpointProvider), forceRefresh: false);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(count > 0 ? '已补全 $count 部作品的封面与资料' : '所有本地作品已有资料'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('拉取资料失败：$e')),
      );
    } finally {
      if (mounted) setState(() => _refreshingMeta = false);
    }
  }

  Future<void> _clearLocalList() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空本地访客列表'),
        content: const Text('确定清空本地保存的所有作品、游玩时长和评测缓存吗？建议先导出备份 XML。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(localListServiceProvider.notifier).clearAll();
    if (!mounted) return;
    ref.invalidate(userLabelsProvider);
    ref.invalidate(userListTotalCountProvider);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已清空本地访客列表')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authNotifierProvider);
    final local = ref.watch(localListServiceProvider);
    final scheme = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      appBar: AppBar(title: const Text('列表导入 / 导出 (测试版)')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(12, 8, 12, bottomInset + 40),
        children: [
          GlassCard(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.science_outlined, color: scheme.primary, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '兼容 VNDB 官方 XML 导出格式（<vndb-export version="1.0">）。'
                    '未登录用户可保存至本地并导出脱敏 XML；已登录用户可同步至 VNDB 账号，并可选通过网页会话同步游玩时长。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),

          // ==================== IMPORT ====================
          const SectionHeader(title: '从 VNDB XML 导入', icon: Icons.file_upload_outlined),
          GlassCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: _importing ? null : _pickXmlFile,
                        icon: const Icon(Icons.folder_open_rounded, size: 18),
                        label: Text(_pickedFileName == null ? '选择 XML 文件' : '重新选择'),
                      ),
                    ),
                    if (_pickedFileName != null) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _pickedFileName!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ],
                ),
                if (_pickError != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _pickError!,
                    style: TextStyle(color: scheme.error, fontSize: 12),
                  ),
                ],
                if (_pickedDoc != null) ...[
                  const SizedBox(height: 12),
                  _buildDocSummary(_pickedDoc!, scheme),
                  const SizedBox(height: 12),
                  const Text('导入目标', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                  const SizedBox(height: 6),
                  SegmentedButton<_ImportTarget>(
                    segments: [
                      const ButtonSegment(
                        value: _ImportTarget.localGuest,
                        label: Text('本地访客列表'),
                        icon: Icon(Icons.phone_android_rounded, size: 16),
                      ),
                      ButtonSegment(
                        value: _ImportTarget.vndbAccount,
                        enabled: auth.canWriteList,
                        label: const Text('VNDB 账号'),
                        icon: const Icon(Icons.cloud_upload_outlined, size: 16),
                      ),
                    ],
                    selected: {_importTarget},
                    onSelectionChanged: _importing
                        ? null
                        : (set) => setState(() {
                              _importTarget = set.first;
                              _lastImportCompleted = false;
                            }),
                  ),
                  if (!auth.canWriteList)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        '提示：当前未登录或 Token 缺少 listwrite 权限，可先导入至本地访客列表。',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  const SizedBox(height: 12),
                  const Text('冲突策略', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                  const SizedBox(height: 6),
                  SegmentedButton<ImportConflictStrategy>(
                    segments: const [
                      ButtonSegment(
                        value: ImportConflictStrategy.merge,
                        label: Text('合并'),
                      ),
                      ButtonSegment(
                        value: ImportConflictStrategy.skipExisting,
                        label: Text('跳过已有'),
                      ),
                      ButtonSegment(
                        value: ImportConflictStrategy.overwrite,
                        label: Text('覆盖'),
                      ),
                    ],
                    selected: {_strategy},
                    onSelectionChanged: _importing
                        ? null
                        : (set) => setState(() {
                              _strategy = set.first;
                              _lastImportCompleted = false;
                            }),
                  ),
                  if (_importTarget == _ImportTarget.vndbAccount) ...[
                    const SizedBox(height: 8),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('同步发售版本状态 (/rlist)'),
                      subtitle: Text('共 ${_pickedDoc!.releaseCount} 条版本记录'),
                      value: _syncReleases,
                      onChanged: _importing
                          ? null
                          : (v) => setState(() => _syncReleases = v),
                    ),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('同步游玩时长（网页会话）'),
                      subtitle: Text(
                        _pickedDoc!.lengthVotes.isEmpty
                            ? '文件内无游玩时长记录'
                            : '共 ${_pickedDoc!.lengthVotes.length} 条；需先在作品详情「游玩时长」页登录网页会话，易受 429/503 限流影响',
                      ),
                      value: _syncLengthVotes,
                      onChanged: (_importing || _pickedDoc!.lengthVotes.isEmpty)
                          ? null
                          : (v) => setState(() => _syncLengthVotes = v),
                    ),
                    if (_pickedDoc!.privateVnCount > 0)
                      SwitchListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: const Text('跳过私密条目 (private="true")'),
                        subtitle: Text('文件内含 ${_pickedDoc!.privateVnCount} 条私密作品'),
                        value: _skipPrivate,
                        onChanged: _importing
                            ? null
                            : (v) => setState(() => _skipPrivate = v),
                      ),
                    const SizedBox(height: 6),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.tertiaryContainer.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.warning_amber_rounded,
                            size: 16,
                            color: scheme.onTertiaryContainer,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '实验性功能：建议先从 VNDB 官网导出备份，或选择「跳过已有」策略避免意外修改现有数据。',
                              style: TextStyle(
                                fontSize: 11.5,
                                height: 1.35,
                                color: scheme.onTertiaryContainer,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _importing ? null : _runImport,
                          icon: _importing
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : Icon(
                                  _lastImportCompleted
                                      ? Icons.check_circle_rounded
                                      : Icons.play_arrow_rounded,
                                  size: 18,
                                ),
                          label: Text(
                            _importing
                                ? '导入中…'
                                : _lastImportCompleted
                                    ? (_importTarget == _ImportTarget.localGuest
                                        ? '本次已导入成功（重新导入）'
                                        : '本次已同步成功（再次同步）')
                                    : (_importTarget == _ImportTarget.localGuest
                                        ? '导入到本地列表'
                                        : '开始同步到 VNDB'),
                          ),
                        ),
                      ),
                      if (_importing && _importTarget == _ImportTarget.vndbAccount) ...[
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: () => setState(() => _cancelRequested = true),
                          child: const Text('停止'),
                        ),
                      ],
                    ],
                  ),
                ],
                if (_localImportMessage != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: (_localImportFailed
                              ? scheme.errorContainer
                              : scheme.primaryContainer)
                          .withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          _localImportFailed
                              ? Icons.error_outline_rounded
                              : Icons.check_circle_rounded,
                          size: 18,
                          color: _localImportFailed
                              ? scheme.error
                              : scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _localImportMessage!,
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.4,
                              color: _localImportFailed
                                  ? scheme.onErrorContainer
                                  : scheme.onPrimaryContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                ValueListenableBuilder<VndbImportProgress?>(
                  valueListenable: _progressNotifier,
                  builder: (context, progress, _) {
                    if (progress == null) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: _buildProgressCard(progress, scheme),
                    );
                  },
                ),
              ],
            ),
          ),

          // ==================== EXPORT ====================
          const SectionHeader(title: '导出为 VNDB XML', icon: Icons.file_download_outlined),
          GlassCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('导出数据源', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                const SizedBox(height: 6),
                SegmentedButton<_ExportSource>(
                  segments: [
                    ButtonSegment(
                      value: _ExportSource.localGuest,
                      label: Text('本地 (${local.totalCount})'),
                      icon: const Icon(Icons.phone_android_rounded, size: 16),
                    ),
                    ButtonSegment(
                      value: _ExportSource.vndbAccount,
                      enabled: auth.isAuthenticated,
                      label: const Text('VNDB 账号'),
                      icon: const Icon(Icons.cloud_download_outlined, size: 16),
                    ),
                  ],
                  selected: {_exportSource},
                  onSelectionChanged: _exporting
                      ? null
                      : (set) => setState(() {
                            _exportSource = set.first;
                            if (_exportSource == _ExportSource.localGuest) {
                              _exportIncludeUser = false;
                            }
                          }),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('包含账号信息 (<user>)'),
                  subtitle: const Text('关闭即可脱敏导出，便于分享片单'),
                  value: _exportIncludeUser,
                  onChanged: _exporting
                      ? null
                      : (v) => setState(() => _exportIncludeUser = v),
                ),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('包含私密条目 (private="true")'),
                  value: _exportIncludePrivate,
                  onChanged: _exporting
                      ? null
                      : (v) => setState(() => _exportIncludePrivate = v),
                ),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('包含个人备注 (<notes>)'),
                  value: _exportIncludeNotes,
                  onChanged: _exporting
                      ? null
                      : (v) => setState(() => _exportIncludeNotes = v),
                ),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('包含游玩时长 (<length-votes>)'),
                  subtitle: Text('本地记录共 ${local.lengthVoteCount} 条'),
                  value: _exportIncludeLengthVotes,
                  onChanged: _exporting
                      ? null
                      : (v) => setState(() => _exportIncludeLengthVotes = v),
                ),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('保留评测节点 (<reviews>)'),
                  value: _exportIncludeReviews,
                  onChanged: _exporting
                      ? null
                      : (v) => setState(() => _exportIncludeReviews = v),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _exporting ? null : _saveExportFile,
                        icon: const Icon(Icons.save_alt_rounded, size: 18),
                        label: const Text('保存 XML'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _exporting ? null : _shareExportFile,
                        icon: const Icon(Icons.share_rounded, size: 18),
                        label: const Text('分享 XML'),
                      ),
                    ),
                  ],
                ),
                if (_exportStatus != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _exportStatus!,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                const SizedBox(height: 6),
                Text(
                  '说明：VNDB 官网目前不提供 XML 导入功能；导出的 XML 可用于备份、迁移或在 VNora 的游客/账号模式间互导。',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontSize: 11,
                        color: scheme.onSurfaceVariant,
                      ),
                ),
              ],
            ),
          ),

          // ==================== LOCAL FRIENDS BACKUP ====================
          const SectionHeader(
            title: '本地好友备份与恢复 (JSON)',
            icon: Icons.people_outline_rounded,
          ),
          Consumer(
            builder: (context, cRef, _) {
              final friendCount = cRef.watch(
                friendServiceProvider.select((s) => s.friends.length),
              );
              return GlassCard(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '当前已关注 $friendCount 位本地好友（包含 UID、用户名与本地备注名）。'
                      '换设备或重装前导出备份，新设备一键导入即可恢复好友列表并自动同步动态。',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            height: 1.45,
                          ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: (_friendsBusy || friendCount == 0)
                                ? null
                                : _saveFriendsBackup,
                            icon: const Icon(Icons.save_alt_rounded, size: 18),
                            label: const Text('导出好友'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: (_friendsBusy || friendCount == 0)
                                ? null
                                : _shareFriendsBackup,
                            icon: const Icon(Icons.share_rounded, size: 18),
                            label: const Text('分享备份'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonalIcon(
                        onPressed: _friendsBusy ? null : _importFriendsBackup,
                        icon: _friendsBusy
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.file_upload_outlined, size: 18),
                        label: const Text('从 JSON 备份恢复好友'),
                      ),
                    ),
                    if (_friendsStatus != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: (_friendsStatusIsError
                                  ? scheme.errorContainer
                                  : scheme.primaryContainer)
                              .withValues(alpha: 0.42),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              _friendsStatusIsError
                                  ? Icons.error_outline_rounded
                                  : Icons.check_circle_rounded,
                              size: 16,
                              color: _friendsStatusIsError
                                  ? scheme.error
                                  : scheme.primary,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                _friendsStatus!,
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.4,
                                  color: _friendsStatusIsError
                                      ? scheme.onErrorContainer
                                      : scheme.onPrimaryContainer,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),

          // ==================== LOCAL MANAGEMENT ====================
          const SectionHeader(title: '本地访客列表管理', icon: Icons.storage_rounded),
          GlassGroupCard(
            children: [
              ListTile(
                leading: const Icon(Icons.inventory_2_outlined),
                title: const Text('本地存储统计'),
                subtitle: Text(
                  '作品 ${local.totalCount} 部 · 游玩时长 ${local.lengthVoteCount} 条 · 评测缓存 ${local.reviewsRawXml.length} 条',
                ),
              ),
              ListTile(
                leading: _refreshingMeta
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.image_search_rounded),
                title: const Text('匿名拉取缺失封面与资料'),
                subtitle: const Text('使用公开 POST /vn 批量补全，无需登录'),
                onTap: _refreshingMeta ? null : _refreshLocalMetadata,
              ),
              ListTile(
                leading: Icon(Icons.delete_outline_rounded, color: scheme.error),
                title: Text('清空本地访客列表', style: TextStyle(color: scheme.error)),
                onTap: local.totalCount == 0 && local.lengthVoteCount == 0
                    ? null
                    : _clearLocalList,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDocSummary(VndbExportDocument doc, ColorScheme scheme) {
    final hasUser = doc.hasUserData;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.description_outlined, size: 16),
              const SizedBox(width: 6),
              Text(
                '解析预览 (vndb-export v${doc.version})',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '作品：${doc.vns.length} 部（私密 ${doc.privateVnCount}）\n'
            '评分：${doc.votedCount} · 开始日期：${doc.startedCount} · 完成日期：${doc.finishedCount}\n'
            '发售版本：${doc.releaseCount} · 游玩时长：${doc.lengthVotes.length} · 评测：${doc.reviewsRawXml.length}\n'
            '备注：${doc.notesCount} · 自定义标签：${doc.customLabels.length}',
            style: const TextStyle(fontSize: 12, height: 1.45),
          ),
          if (hasUser) ...[
            const SizedBox(height: 6),
            Text(
              '⚠️ 文件包含用户数据：${doc.userName ?? ''}${doc.userUrl != null ? ' (${doc.userUrl})' : ''}',
              style: TextStyle(fontSize: 11, color: scheme.tertiary),
            ),
          ] else ...[
            const SizedBox(height: 6),
            Text(
              '✓ 未包含 <user> 账号信息（脱敏/访客文件）',
              style: TextStyle(fontSize: 11, color: scheme.primary),
            ),
          ],
          if (doc.customLabels.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              '自定义标签：${doc.customLabels.map((l) => '${l.id}:${l.label}').join('、')}',
              style: const TextStyle(fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildProgressCard(VndbImportProgress p, ColorScheme scheme) {
    final isCleanSuccess = p.done && !p.cancelled && p.errors.isEmpty;
    final statusIcon = !p.done
        ? null
        : p.cancelled
            ? Icons.cancel_outlined
            : (p.errors.isEmpty
                ? Icons.check_circle_rounded
                : Icons.warning_amber_rounded);
    final statusColor = p.cancelled
        ? scheme.tertiary
        : (p.errors.isEmpty ? scheme.primary : scheme.tertiary);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(
          alpha: isCleanSuccess ? 0.55 : 0.4,
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (statusIcon != null) ...[
                Icon(statusIcon, size: 18, color: statusColor),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  isCleanSuccess ? '${p.phase} · 导入成功' : p.phase,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: isCleanSuccess ? scheme.primary : null,
                  ),
                ),
              ),
            ],
          ),
          if (p.currentLabel.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              p.currentLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ],
          const SizedBox(height: 8),
          LinearProgressIndicator(value: p.total == 0 ? null : p.fraction),
          const SizedBox(height: 8),
          Text(
            '作品：成功 ${p.vnSucceeded} / 跳过 ${p.vnSkipped} / 失败 ${p.vnFailed}\n'
            '版本：成功 ${p.releaseSucceeded} / 失败 ${p.releaseFailed}\n'
            '时长：成功 ${p.lengthSucceeded} / 跳过 ${p.lengthSkipped} / 失败 ${p.lengthFailed}',
            style: const TextStyle(fontSize: 12, height: 1.4),
          ),
          if (p.warnings.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              '提示 (${p.warnings.length})：\n${p.warnings.take(8).map((w) => '• $w').join('\n')}'
              '${p.warnings.length > 8 ? '\n…（其余 ${p.warnings.length - 8} 条已折叠）' : ''}',
              style: TextStyle(fontSize: 11, color: scheme.tertiary),
            ),
          ],
          if (p.errors.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              '错误 (${p.errors.length})：\n${p.errors.take(8).map((e) => '• $e').join('\n')}'
              '${p.errors.length > 8 ? '\n…（其余 ${p.errors.length - 8} 条已折叠）' : ''}',
              style: TextStyle(fontSize: 11, color: scheme.error),
            ),
          ],
        ],
      ),
    );
  }
}
