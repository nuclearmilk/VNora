import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/quote.dart';
import '../../core/providers/endpoints_provider.dart';
import '../../core/providers/theme_provider.dart';
import '../../core/theme/title_resolver.dart';
import '../../widgets/async_value_widget.dart';
import '../../widgets/glass_surface.dart';

/// Page that displays a random quote (like the VNDB footer) and lets the user
/// fetch another.
class QuotesPage extends ConsumerWidget {
  const QuotesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final quote = ref.watch(_randomQuoteProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('随机语录'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '下一条',
            onPressed: () => ref.invalidate(_randomQuoteProvider),
          ),
        ],
      ),
      body: AsyncValueWidget(
        value: quote,
        data: (q) => _QuoteCard(quote: q),
        errorRetry: () => ref.invalidate(_randomQuoteProvider),
      ),
    );
  }
}

final _randomQuoteProvider = FutureProvider.autoDispose<Quote>((ref) {
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return ref.watch(quoteEndpointProvider).random(cancelToken: token);
});

class _QuoteCard extends ConsumerWidget {
  const _QuoteCard({required this.quote});
  final Quote quote;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final titleMode = ref.watch(
      themeNotifierProvider.select((s) => s.titleDisplay),
    );
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: GlassCard(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ScallopedBadge(
                size: 56,
                child: Icon(
                  Icons.format_quote_rounded,
                  size: 26,
                  color: Theme.of(context).colorScheme.onPrimary,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                '"${quote.quote}"',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      height: 1.5,
                    ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 18),
              if (quote.character != null || quote.vn != null)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    if (quote.character != null)
                      GlassChip(
                        label: '— ${quote.character!.name}',
                        onTap: () =>
                            context.push('/character/${quote.character!.id}'),
                      ),
                    if (quote.vn != null)
                      GlassChip(
                        label: TitleResolver.resolveTitles(
                          title: quote.vn!.title,
                          alttitle: quote.vn!.alttitle,
                          titles: quote.vn!.titles,
                          mode: titleMode,
                        ),
                        onTap: () => context.push('/vn/${quote.vn!.id}'),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
