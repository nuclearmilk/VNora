import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../core/router/app_router.dart';

/// Selectable rich text widget that parses common VNDB BBCode markup
/// (`[url=...]`, `[b]`, `[i]`, `[u]`, `[s]`, `[code]`, `[quote]`, `[spoiler]`)
/// while preserving native long-press selection and copy.
class VndbRichText extends StatefulWidget {
  const VndbRichText({
    super.key,
    required this.text,
    this.style,
    this.onLinkTap,
  });

  final String text;
  final TextStyle? style;
  final void Function(String url, String label)? onLinkTap;

  @override
  State<VndbRichText> createState() => _VndbRichTextState();
}

class _VndbRichTextState extends State<VndbRichText> {
  final Set<int> _revealedSpoilers = {};
  final List<TapGestureRecognizer> _recognizers = [];
  // Isolate SelectableText's internal EditableText Scrollable from any
  // ancestor ListView/CustomScrollView PageStorageKey so remounting after a
  // scroll never restores the parent's offset into this non-scrolling text.
  final PageStorageBucket _isolatedPageStorageBucket = PageStorageBucket();
  late List<_MarkupNode> _nodes;

  @override
  void initState() {
    super.initState();
    _nodes = _parseVndbMarkup(widget.text);
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void didUpdateWidget(VndbRichText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _revealedSpoilers.clear();
      _nodes = _parseVndbMarkup(widget.text);
    }
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final scheme = Theme.of(context).colorScheme;
    final baseStyle =
        widget.style ?? Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.55);
    final nodes = _nodes;
    var spoilerIndex = 0;

    List<InlineSpan> buildSpans(
      List<_MarkupNode> list,
      TextStyle? currentStyle, {
      String? linkUrl,
      String? linkLabel,
    }) {
      final spans = <InlineSpan>[];
      for (final node in list) {
        switch (node.type) {
          case _NodeType.text:
            TapGestureRecognizer? recognizer;
            if (linkUrl != null) {
              recognizer = TapGestureRecognizer()
                ..onTap = () {
                  if (widget.onLinkTap != null) {
                    widget.onLinkTap!(linkUrl, linkLabel ?? linkUrl);
                  } else {
                    openWebView(context, linkUrl, title: linkLabel ?? linkUrl);
                  }
                };
              _recognizers.add(recognizer);
            }
            spans.add(
              TextSpan(
                text: node.text,
                style: currentStyle,
                recognizer: recognizer,
              ),
            );
          case _NodeType.bold:
            spans.addAll(
              buildSpans(
                node.children,
                (currentStyle ?? const TextStyle())
                    .copyWith(fontWeight: FontWeight.w700),
                linkUrl: linkUrl,
                linkLabel: linkLabel,
              ),
            );
          case _NodeType.italic:
            spans.addAll(
              buildSpans(
                node.children,
                (currentStyle ?? const TextStyle())
                    .copyWith(fontStyle: FontStyle.italic),
                linkUrl: linkUrl,
                linkLabel: linkLabel,
              ),
            );
          case _NodeType.underline:
            spans.addAll(
              buildSpans(
                node.children,
                (currentStyle ?? const TextStyle())
                    .copyWith(decoration: TextDecoration.underline),
                linkUrl: linkUrl,
                linkLabel: linkLabel,
              ),
            );
          case _NodeType.strike:
            spans.addAll(
              buildSpans(
                node.children,
                (currentStyle ?? const TextStyle())
                    .copyWith(decoration: TextDecoration.lineThrough),
                linkUrl: linkUrl,
                linkLabel: linkLabel,
              ),
            );
          case _NodeType.code:
            spans.addAll(
              buildSpans(
                node.children,
                (currentStyle ?? const TextStyle()).copyWith(
                  fontFamily: 'monospace',
                  backgroundColor:
                      scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                ),
                linkUrl: linkUrl,
                linkLabel: linkLabel,
              ),
            );
          case _NodeType.quote:
            spans.addAll(
              buildSpans(
                node.children,
                (currentStyle ?? const TextStyle()).copyWith(
                  fontStyle: FontStyle.italic,
                  color: scheme.onSurfaceVariant,
                ),
                linkUrl: linkUrl,
                linkLabel: linkLabel,
              ),
            );
          case _NodeType.url:
            final url = node.attr?.trim() ?? '';
            final plainLabel = node.plainText.trim();
            final effectiveUrl = url.isNotEmpty ? url : plainLabel;
            final isValidUrl = effectiveUrl.startsWith('http://') ||
                effectiveUrl.startsWith('https://');
            if (!isValidUrl) {
              spans.addAll(buildSpans(node.children, currentStyle));
            } else {
              final urlStyle = (currentStyle ?? const TextStyle()).copyWith(
                color: scheme.primary,
                decoration: TextDecoration.underline,
                decorationColor: scheme.primary.withValues(alpha: 0.6),
              );
              if (node.children.isEmpty) {
                final recognizer = TapGestureRecognizer()
                  ..onTap = () {
                    if (widget.onLinkTap != null) {
                      widget.onLinkTap!(effectiveUrl, effectiveUrl);
                    } else {
                      openWebView(context, effectiveUrl, title: effectiveUrl);
                    }
                  };
                _recognizers.add(recognizer);
                spans.add(
                  TextSpan(
                    text: effectiveUrl,
                    style: urlStyle,
                    recognizer: recognizer,
                  ),
                );
              } else {
                spans.addAll(
                  buildSpans(
                    node.children,
                    urlStyle,
                    linkUrl: effectiveUrl,
                    linkLabel: plainLabel.isNotEmpty ? plainLabel : effectiveUrl,
                  ),
                );
              }
            }
          case _NodeType.spoiler:
            final id = spoilerIndex++;
            final revealed = _revealedSpoilers.contains(id);
            final recognizer = TapGestureRecognizer()
              ..onTap = () {
                setState(() {
                  if (revealed) {
                    _revealedSpoilers.remove(id);
                  } else {
                    _revealedSpoilers.add(id);
                  }
                });
              };
            _recognizers.add(recognizer);
            if (!revealed) {
              spans.add(
                TextSpan(
                  text: '【剧透，点击显示】',
                  style: (currentStyle ?? const TextStyle()).copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                  recognizer: recognizer,
                ),
              );
            } else {
              spans.add(
                TextSpan(
                  text: '[剧透] ',
                  style: (currentStyle ?? const TextStyle()).copyWith(
                    color: scheme.primary,
                    fontSize: (currentStyle?.fontSize ?? 14) - 1,
                    fontWeight: FontWeight.w600,
                  ),
                  recognizer: recognizer,
                ),
              );
              spans.addAll(
                buildSpans(
                  node.children,
                  currentStyle,
                  linkUrl: linkUrl,
                  linkLabel: linkLabel,
                ),
              );
            }
        }
      }
      return spans;
    }

    return PageStorage(
      bucket: _isolatedPageStorageBucket,
      child: SelectableText.rich(
        TextSpan(
          style: baseStyle,
          children: buildSpans(nodes, baseStyle),
        ),
        scrollPhysics: const NeverScrollableScrollPhysics(),
      ),
    );
  }
}

enum _NodeType {
  text,
  bold,
  italic,
  underline,
  strike,
  code,
  quote,
  url,
  spoiler,
}

class _MarkupNode {
  _MarkupNode({
    required this.type,
    this.text = '',
    this.attr,
    List<_MarkupNode>? children,
  }) : children = children ?? [];

  final _NodeType type;
  final String text;
  final String? attr;
  final List<_MarkupNode> children;

  String get plainText {
    if (type == _NodeType.text) return text;
    return children.map((c) => c.plainText).join();
  }
}

final _tagPattern = RegExp(r'\[(/?)(url|b|i|u|s|code|quote|spoiler)(?:=([^\]]*))?\]', caseSensitive: false);

List<_MarkupNode> _parseVndbMarkup(String input) {
  final root = _MarkupNode(type: _NodeType.text);
  final stack = <_MarkupNode>[root];
  final tagStack = <String>[];
  var cursor = 0;

  void appendText(String value) {
    if (value.isEmpty) return;
    stack.last.children.add(_MarkupNode(type: _NodeType.text, text: value));
  }

  for (final match in _tagPattern.allMatches(input)) {
    if (match.start > cursor) {
      appendText(input.substring(cursor, match.start));
    }
    cursor = match.end;

    final isClosing = match.group(1) == '/';
    final name = (match.group(2) ?? '').toLowerCase();
    final attr = match.group(3);

    if (!isClosing) {
      final type = switch (name) {
        'b' => _NodeType.bold,
        'i' => _NodeType.italic,
        'u' => _NodeType.underline,
        's' => _NodeType.strike,
        'code' => _NodeType.code,
        'quote' => _NodeType.quote,
        'url' => _NodeType.url,
        'spoiler' => _NodeType.spoiler,
        _ => null,
      };
      if (type == null) {
        appendText(match.group(0) ?? '');
        continue;
      }
      final node = _MarkupNode(type: type, attr: attr);
      stack.last.children.add(node);
      stack.add(node);
      tagStack.add(name);
    } else {
      final idx = tagStack.lastIndexOf(name);
      if (idx == -1) {
        // Unmatched closing tag — keep literally so nothing vanishes.
        appendText(match.group(0) ?? '');
        continue;
      }
      // Close up through the matched opening tag.
      while (tagStack.length > idx) {
        tagStack.removeLast();
        stack.removeLast();
      }
    }
  }

  if (cursor < input.length) {
    appendText(input.substring(cursor));
  }
  return root.children;
}
