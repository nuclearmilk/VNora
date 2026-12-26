import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/l10n/app_localizations.dart';
import '../../core/models/vn.dart';
import '../../core/providers/endpoints_provider.dart';
import '../../core/providers/theme_provider.dart';
import '../../core/services/image_search_history_service.dart';
import '../../core/services/image_search_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/title_resolver.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/nsf_image.dart';

/// In-memory picked image payload passed into recognition.
class PickedSearchImage {
  const PickedSearchImage({
    required this.bytes,
    required this.filename,
  });

  final Uint8List bytes;
  final String filename;
}

enum _SearchPhase {
  idle,
  recognizing,
  matchingVndb,
  done,
  error,
}

class _MatchedWork {
  const _MatchedWork({
    required this.work,
    required this.vns,
    this.lookupFailed = false,
  });

  final RecognizedWork work;
  final List<Vn> vns;
  final bool lookupFailed;
}

/// Reverse image search page powered by AnimeTrace (default model only) and
/// mapped to VNDB entries via `/vn` search, with local recognition history.
class ImageSearchPage extends ConsumerStatefulWidget {
  const ImageSearchPage({
    super.key,
    this.imagePickerOverride,
  });

  /// Optional override used by widget tests to supply an image without invoking
  /// platform channels.
  final Future<PickedSearchImage?> Function()? imagePickerOverride;

  @override
  ConsumerState<ImageSearchPage> createState() => _ImageSearchPageState();
}

class _ImageSearchPageState extends ConsumerState<ImageSearchPage> {
  static const int _maxAutoLookupWorks = 8;
  static const int _lookupBatchSize = 4;

  final ImagePicker _picker = ImagePicker();

  _SearchPhase _phase = _SearchPhase.idle;
  Uint8List? _imageBytes;
  String _imageFilename = 'image.jpg';
  String? _errorText;
  bool _aiGenerated = false;
  List<_MatchedWork> _matches = const [];
  DateTime? _viewingHistoryTime;

  int _generation = 0;
  CancelToken? _cancelToken;

  @override
  void dispose() {
    _invalidateActiveTask();
    super.dispose();
  }

  void _invalidateActiveTask() {
    _generation += 1;
    _cancelToken?.cancel('cancelled');
    _cancelToken = null;
  }

  bool _isCurrent(int gen, CancelToken token) =>
      mounted && _generation == gen && !token.isCancelled;

  void _reset() {
    _invalidateActiveTask();
    setState(() {
      _phase = _SearchPhase.idle;
      _imageBytes = null;
      _imageFilename = 'image.jpg';
      _errorText = null;
      _aiGenerated = false;
      _matches = const [];
      _viewingHistoryTime = null;
    });
  }

  Future<void> _pickImage() async {
    try {
      final PickedSearchImage? picked;
      if (widget.imagePickerOverride != null) {
        picked = await widget.imagePickerOverride!();
      } else {
        final xFile = await _picker.pickImage(
          source: ImageSource.gallery,
          maxWidth: ImageSearchService.maxUploadEdge,
          maxHeight: ImageSearchService.maxUploadEdge,
          imageQuality: ImageSearchService.jpegQuality,
        );
        if (xFile == null) return;
        final length = await xFile.length();
        if (length <= 0) {
          throw const ImageSearchException(
            kind: ImageSearchErrorKind.notImage,
            message: 'Selected image is empty',
          );
        }
        if (length > ImageSearchService.maxImageBytes) {
          throw const ImageSearchException(
            kind: ImageSearchErrorKind.tooLarge,
            message: 'Selected image exceeds 20 MiB',
          );
        }
        final bytes = await xFile.readAsBytes();
        picked = PickedSearchImage(
          bytes: bytes,
          filename: xFile.name.isNotEmpty ? xFile.name : 'image.jpg',
        );
      }
      if (picked == null || !mounted) return;
      await _runRecognition(picked.bytes, picked.filename);
    } on ImageSearchException catch (e) {
      if (!mounted) return;
      final l10n = ref.read(l10nProvider);
      setState(() {
        _phase = _SearchPhase.error;
        _errorText = l10n.tr(e.l10nKey);
      });
    } catch (_) {
      if (!mounted) return;
      final l10n = ref.read(l10nProvider);
      setState(() {
        _phase = _SearchPhase.error;
        _errorText = l10n.tr('imageSearchErrorGeneric');
      });
    }
  }

  Future<void> _runRecognition(Uint8List bytes, String filename) async {
    _invalidateActiveTask();
    final gen = _generation;
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _imageBytes = bytes;
      _imageFilename = filename;
      _phase = _SearchPhase.recognizing;
      _errorText = null;
      _aiGenerated = false;
      _matches = const [];
      _viewingHistoryTime = null;
    });

    try {
      final service = ref.read(imageSearchServiceProvider);
      final result = await service.searchByBytes(
        bytes,
        filename: filename,
        cancelToken: token,
      );
      if (!_isCurrent(gen, token)) return;

      if (result.works.isEmpty) {
        setState(() {
          _aiGenerated = result.aiGenerated;
          _matches = const [];
          _phase = _SearchPhase.done;
        });
        unawaited(
          ref.read(imageSearchHistoryProvider.notifier).record(
                imageBytes: bytes,
                filename: filename,
                result: result,
                matchedWorks: const [],
              ),
        );
        return;
      }

      setState(() {
        _aiGenerated = result.aiGenerated;
        _phase = _SearchPhase.matchingVndb;
      });

      final matched = await _lookupVndbMatches(result.works, gen, token);
      if (!_isCurrent(gen, token)) return;

      setState(() {
        _matches = matched;
        _phase = _SearchPhase.done;
      });

      unawaited(
        ref.read(imageSearchHistoryProvider.notifier).record(
              imageBytes: bytes,
              filename: filename,
              result: result,
              matchedWorks: [
                for (final m in matched) (work: m.work, vns: m.vns),
              ],
            ),
      );
    } on DioException catch (e) {
      if (CancelToken.isCancel(e) || e.type == DioExceptionType.cancel) {
        return;
      }
      if (!_isCurrent(gen, token)) return;
      final l10n = ref.read(l10nProvider);
      setState(() {
        _phase = _SearchPhase.error;
        _errorText = l10n.tr('imageSearchErrorNetwork');
      });
    } on ImageSearchException catch (e) {
      if (!_isCurrent(gen, token)) return;
      final l10n = ref.read(l10nProvider);
      setState(() {
        _phase = _SearchPhase.error;
        _errorText = l10n.tr(e.l10nKey);
      });
    } catch (_) {
      if (!_isCurrent(gen, token)) return;
      final l10n = ref.read(l10nProvider);
      setState(() {
        _phase = _SearchPhase.error;
        _errorText = l10n.tr('imageSearchErrorGeneric');
      });
    }
  }

  Future<void> _restoreHistoryEntry(ImageSearchHistoryEntry entry) async {
    _invalidateActiveTask();
    final gen = _generation;
    final bytes = await ImageSearchHistoryNotifier.readImageBytes(entry);
    if (!mounted || _generation != gen) return;
    setState(() {
      _imageBytes = bytes;
      _imageFilename = entry.filename;
      _aiGenerated = entry.aiGenerated;
      _errorText = null;
      _viewingHistoryTime = entry.createdAt;
      _matches = [
        for (final w in entry.works)
          _MatchedWork(
            work: w.toRecognizedWork(),
            vns: [for (final v in w.vns) v.toVn()],
          ),
      ];
      _phase = _SearchPhase.done;
    });
  }

  Future<void> _openHistorySheet() async {
    final selected = await showModalBottomSheet<ImageSearchHistoryEntry>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _ImageSearchHistorySheet(),
    );
    if (selected != null && mounted) {
      await _restoreHistoryEntry(selected);
    }
  }

  Future<List<_MatchedWork>> _lookupVndbMatches(
    List<RecognizedWork> works,
    int gen,
    CancelToken token,
  ) async {
    final vnEndpoint = ref.read(vnEndpointProvider);
    final results = List<_MatchedWork?>.filled(works.length, null);

    final lookupLimit = works.length < _maxAutoLookupWorks
        ? works.length
        : _maxAutoLookupWorks;

    for (var start = 0; start < lookupLimit; start += _lookupBatchSize) {
      if (!_isCurrent(gen, token)) return const [];
      final end = (start + _lookupBatchSize) < lookupLimit
          ? (start + _lookupBatchSize)
          : lookupLimit;
      await Future.wait([
        for (var i = start; i < end; i++)
          () async {
            final work = works[i];
            try {
              final res = await vnEndpoint.search(
                work.name,
                results: 3,
                cancelToken: token,
              );
              results[i] = _MatchedWork(
                work: work,
                vns: res.results,
              );
            } on DioException catch (e) {
              if (CancelToken.isCancel(e) ||
                  e.type == DioExceptionType.cancel) {
                return;
              }
              results[i] = _MatchedWork(
                work: work,
                vns: const [],
                lookupFailed: true,
              );
            } catch (_) {
              results[i] = _MatchedWork(
                work: work,
                vns: const [],
                lookupFailed: true,
              );
            }
          }(),
      ]);
    }

    for (var i = lookupLimit; i < works.length; i++) {
      results[i] = _MatchedWork(work: works[i], vns: const []);
    }

    return [
      for (final item in results)
        if (item != null) item,
    ];
  }

  void _openFullPreview() {
    final bytes = _imageBytes;
    if (bytes == null) return;
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.92),
      builder: (ctx) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              onTap: () => Navigator.of(ctx).pop(),
              child: InteractiveViewer(
                minScale: 0.8,
                maxScale: 4.0,
                child: Center(
                  child: Image.memory(bytes, fit: BoxFit.contain),
                ),
              ),
            ),
          ),
          Positioned(
            top: MediaQuery.paddingOf(ctx).top + 12,
            right: 12,
            child: IconButton.filled(
              style: IconButton.styleFrom(
                backgroundColor: Colors.white.withValues(alpha: 0.16),
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.close_rounded),
              onPressed: () => Navigator.of(ctx).pop(),
            ),
          ),
        ],
      ),
    );
  }

  void _searchInVndb(String name) {
    final encoded = Uri.encodeQueryComponent(name);
    context.push('/quick-search?q=$encoded');
  }

  bool get _isBusy =>
      _phase == _SearchPhase.recognizing || _phase == _SearchPhase.matchingVndb;

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final titleMode =
        ref.watch(themeNotifierProvider.select((s) => s.titleDisplay));
    final historyCount =
        ref.watch(imageSearchHistoryProvider.select((list) => list.length));
    final scheme = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.tr('imageSearch')),
        actions: [
          IconButton(
            tooltip: l10n.tr('imageSearchHistory'),
            onPressed: _openHistorySheet,
            icon: historyCount > 0
                ? Badge.count(
                    count: historyCount,
                    child: const Icon(Icons.history_rounded),
                  )
                : const Icon(Icons.history_rounded),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, 12, 16, bottomInset + 28),
        children: [
          Text(
            l10n.tr('imageSearchSubtitle'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
          ),
          if (_viewingHistoryTime != null) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(Icons.history_rounded,
                    size: 15, color: scheme.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    l10n.tr(
                      'imageSearchHistoryViewing',
                      params: {'time': _formatHistoryTime(_viewingHistoryTime!)},
                    ),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
                if (_imageBytes != null)
                  TextButton.icon(
                    onPressed: _isBusy
                        ? null
                        : () => _runRecognition(_imageBytes!, _imageFilename),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: Text(l10n.tr('imageSearchReRecognize')),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          if (_imageBytes == null)
            _buildPickZone(context, l10n)
          else
            _buildPreviewCard(context, l10n),
          if (_phase == _SearchPhase.error && _errorText != null) ...[
            const SizedBox(height: 14),
            _buildErrorCard(context, l10n),
          ],
          if (_phase == _SearchPhase.done) ...[
            const SizedBox(height: 18),
            _buildResultsSection(context, l10n, titleMode),
          ],
          const SizedBox(height: 20),
          Text(
            l10n.tr('imageSearchCredits'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
                ),
          ),
        ],
      ),
    );
  }

  Widget _buildPickZone(BuildContext context, L10n l10n) {
    final scheme = Theme.of(context).colorScheme;
    return GlassCard(
      onTap: _pickImage,
      borderRadius: 24,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: scheme.primaryContainer.withValues(alpha: 0.75),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.add_photo_alternate_outlined,
              size: 28,
              color: scheme.onPrimaryContainer,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            l10n.tr('imageSearchPick'),
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
          ),
          const SizedBox(height: 6),
          Text(
            l10n.tr('imageSearchPickHint'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
          ),
        ],
      ),
    );
  }

  Widget _buildPreviewCard(BuildContext context, L10n l10n) {
    final scheme = Theme.of(context).colorScheme;
    final bytes = _imageBytes!;
    final statusLabel = _phase == _SearchPhase.matchingVndb
        ? l10n.tr('imageSearchMatchingVndb')
        : l10n.tr('imageSearchRecognizing');

    return GlassCard(
      borderRadius: 22,
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Stack(
          children: [
            GestureDetector(
              onTap: _openFullPreview,
              child: Container(
                width: double.infinity,
                constraints: const BoxConstraints(
                  minHeight: 180,
                  maxHeight: 360,
                ),
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
                child: Image.memory(
                  bytes,
                  fit: BoxFit.contain,
                ),
              ),
            ),
            Positioned(
              top: 10,
              right: 10,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _OverlayPillButton(
                    icon: Icons.photo_library_outlined,
                    label: l10n.tr('imageSearchChange'),
                    onTap: _pickImage,
                  ),
                  const SizedBox(width: 8),
                  _OverlayPillButton(
                    icon: Icons.close_rounded,
                    label: l10n.tr('imageSearchClear'),
                    onTap: _reset,
                  ),
                ],
              ),
            ),
            if (_isBusy)
              Positioned.fill(
                child: Container(
                  color: Colors.black.withValues(alpha: 0.52),
                  alignment: Alignment.center,
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 28,
                        height: 28,
                        child: CircularProgressIndicator(
                          strokeWidth: 3,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        statusLabel,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorCard(BuildContext context, L10n l10n) {
    final scheme = Theme.of(context).colorScheme;
    return GlassCard(
      borderRadius: 20,
      borderColor: scheme.error.withValues(alpha: 0.45),
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, color: scheme.error, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _errorText!,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: scheme.error,
                      ),
                ),
                if (_imageBytes != null) ...[
                  const SizedBox(height: 10),
                  FilledButton.tonalIcon(
                    onPressed: _isBusy
                        ? null
                        : () => _runRecognition(_imageBytes!, _imageFilename),
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: Text(l10n.tr('retry')),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResultsSection(
    BuildContext context,
    L10n l10n,
    TitleDisplayMode titleMode,
  ) {
    final scheme = Theme.of(context).colorScheme;
    if (_matches.isEmpty) {
      return GlassCard(
        borderRadius: 20,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 30),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.image_not_supported_outlined,
              size: 36,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(height: 10),
            Text(
              l10n.tr('imageSearchNoResult'),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              l10n.tr(
                'imageSearchWorksFound',
                params: {'count': '${_matches.length}'},
              ),
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            if (_aiGenerated)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: scheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  l10n.tr('imageSearchAiGenerated'),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: scheme.onTertiaryContainer,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        for (var i = 0; i < _matches.length; i++) ...[
          if (i > 0) const SizedBox(height: 12),
          _buildWorkCard(context, l10n, _matches[i], titleMode),
        ],
      ],
    );
  }

  Widget _buildWorkCard(
    BuildContext context,
    L10n l10n,
    _MatchedWork matched,
    TitleDisplayMode titleMode,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);
    final work = matched.work;

    return GlassCard(
      enableBlur: false,
      borderRadius: 20,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      work.name,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    if (work.characters.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        l10n.tr(
                          'imageSearchCharacters',
                          params: {'names': work.characters.join('、')},
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ],
                ),
              ),
              if (!work.confident) ...[
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    l10n.tr('imageSearchNotConfident'),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSecondaryContainer,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          if (matched.vns.isNotEmpty) ...[
            Text(
              l10n.tr('imageSearchVndbMatches'),
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    letterSpacing: 0.4,
                  ),
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < matched.vns.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _buildVnMatchRow(context, matched.vns[i], titleMode, glass),
            ],
          ] else
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => _searchInVndb(work.name),
                icon: const Icon(Icons.search_rounded, size: 18),
                label: Text(
                  l10n.tr(
                    'imageSearchSearchInVndb',
                    params: {'name': work.name},
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildVnMatchRow(
    BuildContext context,
    Vn vn,
    TitleDisplayMode titleMode,
    AppGlassTheme glass,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final primaryTitle = TitleResolver.resolve(vn, titleMode);
    final secondaryTitle = TitleResolver.secondary(vn, titleMode);
    final year = vn.released != null && vn.released!.length >= 4
        ? vn.released!.substring(0, 4)
        : null;
    final rating =
        vn.rating != null ? (vn.rating! / 10).toStringAsFixed(2) : null;

    return Material(
      color: glass.pillBg.withValues(alpha: 0.55),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => context.push('/vn/${vn.id}'),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 44,
                  height: 60,
                  child: NsfImage(
                    imageUrl: vn.image?.displayUrl,
                    sexual: vn.image?.sexual,
                    violence: vn.image?.violence,
                    width: 44,
                    height: 60,
                    fit: BoxFit.cover,
                    placeholder: Container(
                      color: scheme.surfaceContainerHighest,
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.book_outlined,
                        size: 18,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      primaryTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                    if (secondaryTitle != null &&
                        secondaryTitle.isNotEmpty &&
                        secondaryTitle != primaryTitle) ...[
                      const SizedBox(height: 2),
                      Text(
                        secondaryTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                      ),
                    ],
                    if (year != null || rating != null) ...[
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          if (year != null)
                            Text(
                              year,
                              style: Theme.of(context)
                                  .textTheme
                                  .labelSmall
                                  ?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          if (year != null && rating != null)
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 6),
                              child: Text(
                                '·',
                                style: Theme.of(context)
                                    .textTheme
                                    .labelSmall
                                    ?.copyWith(color: scheme.onSurfaceVariant),
                              ),
                            ),
                          if (rating != null) ...[
                            Icon(
                              Icons.star_rounded,
                              size: 13,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: 2),
                            Text(
                              rating,
                              style: Theme.of(context)
                                  .textTheme
                                  .labelSmall
                                  ?.copyWith(
                                    color: scheme.primary,
                                    fontWeight: FontWeight.w600,
                                  ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ImageSearchHistorySheet extends ConsumerWidget {
  const _ImageSearchHistorySheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = ref.watch(l10nProvider);
    final history = ref.watch(imageSearchHistoryProvider);
    final scheme = Theme.of(context).colorScheme;
    final glass = AppGlassTheme.of(context);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.78;

    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: BoxDecoration(
        color: scheme.surface.withValues(alpha: glass.isLight ? 0.96 : 0.94),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(
          top: BorderSide(color: glass.controlBorder, width: 1),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 10),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: scheme.onSurfaceVariant.withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(999),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 10, 8),
            child: Row(
              children: [
                Icon(Icons.history_rounded, size: 20, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l10n.tr('imageSearchHistory'),
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                if (history.isNotEmpty)
                  TextButton(
                    onPressed: () =>
                        ref.read(imageSearchHistoryProvider.notifier).clear(),
                    child: Text(l10n.tr('imageSearchHistoryClear')),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          if (history.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.history_toggle_off_rounded,
                    size: 40,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.65),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    l10n.tr('imageSearchHistoryEmpty'),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            )
          else
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: EdgeInsets.fromLTRB(
                  14,
                  10,
                  14,
                  MediaQuery.paddingOf(context).bottom + 18,
                ),
                itemCount: history.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (context, index) {
                  final entry = history[index];
                  final primaryWork = entry.works.isNotEmpty
                      ? entry.works.first.name
                      : l10n.tr('imageSearchNoResult');
                  final subtitle = entry.works.isNotEmpty
                      ? [
                          l10n.tr(
                            'imageSearchWorksFound',
                            params: {'count': '${entry.works.length}'},
                          ),
                          if (entry.works.first.characters.isNotEmpty)
                            entry.works.first.characters.join('、'),
                        ].join(' · ')
                      : entry.filename;

                  return GlassCard(
                    enableBlur: false,
                    borderRadius: 16,
                    padding: const EdgeInsets.all(10),
                    onTap: () => Navigator.of(context).pop(entry),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: SizedBox(
                            width: 56,
                            height: 56,
                            child: entry.imagePath.isNotEmpty
                                ? Image.file(
                                    File(entry.imagePath),
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) =>
                                        _HistoryThumbFallback(scheme: scheme),
                                  )
                                : _HistoryThumbFallback(scheme: scheme),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                primaryWork,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodyMedium
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(color: scheme.onSurfaceVariant),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                _formatHistoryTime(entry.createdAt),
                                style: Theme.of(context)
                                    .textTheme
                                    .labelSmall
                                    ?.copyWith(
                                      color: scheme.onSurfaceVariant
                                          .withValues(alpha: 0.8),
                                    ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            size: 20,
                            color: scheme.onSurfaceVariant,
                          ),
                          onPressed: () => ref
                              .read(imageSearchHistoryProvider.notifier)
                              .remove(entry.id),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _HistoryThumbFallback extends StatelessWidget {
  const _HistoryThumbFallback({required this.scheme});

  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: scheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(
        Icons.image_outlined,
        size: 22,
        color: scheme.onSurfaceVariant,
      ),
    );
  }
}

String _formatHistoryTime(DateTime dt) {
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  return '$m-$d $hh:$mm';
}

class _OverlayPillButton extends StatelessWidget {
  const _OverlayPillButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.58),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: Colors.white),
              const SizedBox(width: 4),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
