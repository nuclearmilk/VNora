import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api/vndb_client.dart';
import '../core/providers/theme_provider.dart';
import '../core/services/translation_service.dart';
import '../core/theme/app_theme.dart';
import 'glass_surface.dart';
import 'section_header.dart';
import 'vndb_rich_text.dart';

/// A reusable titled text/rich-text section with a machine-translation toggle
/// button that respects [ThemeSettings.autoTranslate].
///
/// Used for character, producer, staff, tag, trait descriptions and release
/// notes so every description surface shares identical translation UX and
/// default auto-translation behavior.
class TranslatableDescriptionSection extends ConsumerStatefulWidget {
  const TranslatableDescriptionSection({
    super.key,
    required this.title,
    required this.icon,
    required this.text,
    this.richText = true,
    this.headerSpacing = 8,
  });

  final String title;
  final IconData icon;
  final String text;
  final bool richText;
  final double headerSpacing;

  @override
  ConsumerState<TranslatableDescriptionSection> createState() =>
      _TranslatableDescriptionSectionState();
}

class _TranslatableDescriptionSectionState
    extends ConsumerState<TranslatableDescriptionSection> {
  CancelToken? _cancelToken;
  String? _translated;
  String? _sourceLabel;
  bool _translating = false;
  bool _showTranslated = false;
  bool _autoAttempted = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scheduleAutoTranslateIfEnabled();
  }

  @override
  void didUpdateWidget(TranslatableDescriptionSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _cancelToken?.cancel();
      _cancelToken = null;
      _translated = null;
      _sourceLabel = null;
      _translating = false;
      _showTranslated = false;
      _autoAttempted = false;
      _error = null;
      _scheduleAutoTranslateIfEnabled();
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  void _scheduleAutoTranslateIfEnabled() {
    if (_autoAttempted || widget.text.trim().isEmpty) return;
    if (!ref.read(autoTranslateEnabledProvider)) return;
    _autoAttempted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!ref.read(autoTranslateEnabledProvider)) return;
      if (_translated != null || _translating) return;
      _translate();
    });
  }

  Future<void> _translate() async {
    final source = widget.text;
    if (source.trim().isEmpty) return;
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
                source,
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
    ref.listen<bool>(
      autoTranslateEnabledProvider,
      (prev, next) {
        if (next && prev != true) {
          if (_translated != null) {
            if (!_showTranslated) {
              setState(() => _showTranslated = true);
            }
          } else if (!_translating && !_autoAttempted) {
            _autoAttempted = true;
            _translate();
          }
        }
      },
    );

    final glass = AppGlassTheme.of(context);
    final scheme = Theme.of(context).colorScheme;
    final bodyStyle =
        Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.55);
    final hasText = widget.text.trim().isNotEmpty;

    Widget buildBody(String content) {
      if (widget.richText) {
        return VndbRichText(
          text: content,
          style: bodyStyle,
        );
      }
      return Text(content, style: bodyStyle);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          title: widget.title,
          icon: widget.icon,
          padding: EdgeInsets.zero,
          trailing: hasText
              ? TranslatePillButton(
                  translating: _translating,
                  showingTranslated: _showTranslated && _translated != null,
                  onTap: () {
                    _autoAttempted = true;
                    if (_showTranslated && _translated != null) {
                      setState(() => _showTranslated = false);
                    } else if (_translated != null) {
                      setState(() => _showTranslated = true);
                    } else {
                      _translate();
                    }
                  },
                )
              : null,
        ),
        SizedBox(height: widget.headerSpacing),
        if (_showTranslated && _translated != null) ...[
          buildBody(_translated!),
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
          buildBody(widget.text),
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
