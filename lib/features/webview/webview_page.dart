import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/services/cross_search_webview_injector.dart';

/// A reusable WebView page used for every non-API feature (forums, edits,
/// profile, FAQ, etc.) as well as cross-site search targets that require
/// client-side search injection.
///
/// Cookies are persisted to [FlutterSecureStorage] and restored before loading
/// the initial URL so a single login in the WebView keeps the user signed in
/// across all WebView screens.
class WebViewPage extends ConsumerStatefulWidget {
  const WebViewPage({
    super.key,
    required this.url,
    this.title,
    this.crossSearchConfig,
  });

  final String url;
  final String? title;
  final CrossSearchWebViewConfig? crossSearchConfig;

  @override
  ConsumerState<WebViewPage> createState() => _WebViewPageState();
}

class _WebViewPageState extends ConsumerState<WebViewPage> {
  InAppWebViewController? _controller;
  String _title = '';
  bool _loading = true;
  bool _cookiesReady = false;
  bool _canGoBack = false;
  bool _canGoForward = false;
  bool _crossSearchInjected = false;
  bool _crossSearchFallbackCopied = false;
  final ValueNotifier<double> _progress = ValueNotifier<double>(0);

  static const _storage = FlutterSecureStorage();
  static const _cookieKey = 'vndb_web_cookies';
  static bool _cookiesRestoredInProcess = false;
  static String? _lastPersistedCookies;

  @override
  void initState() {
    super.initState();
    _title = widget.title ?? '加载中…';
    if (_cookiesRestoredInProcess || !_isVndbHost(Uri.tryParse(widget.url))) {
      _cookiesReady = true;
    } else {
      _restoreCookies();
    }
  }

  @override
  void dispose() {
    _controller?.stopLoading();
    _controller = null;
    _progress.dispose();
    super.dispose();
  }

  static bool _isVndbHost(Uri? uri) {
    final host = uri?.host.toLowerCase() ?? '';
    return host == 'vndb.org' || host.endsWith('.vndb.org');
  }

  bool _shouldStayInWebView(Uri? uri) {
    final crossConfig = widget.crossSearchConfig;
    if (crossConfig != null) {
      return crossConfig.allowsHost(uri);
    }
    return _isVndbHost(uri);
  }

  Future<void> _runCrossSearchInjection(
    InAppWebViewController controller,
  ) async {
    final config = widget.crossSearchConfig;
    if (config == null || _crossSearchInjected) return;
    final outcome = await CrossSearchWebViewInjector.inject(controller, config);
    if (!mounted) return;
    switch (outcome) {
      case CrossSearchInjectionOutcome.submitted:
      case CrossSearchInjectionOutcome.alreadyDone:
        _crossSearchInjected = true;
        break;
      case CrossSearchInjectionOutcome.cloudflareChallenge:
        // Do not mark done: let the post-challenge page reload trigger again.
        break;
      case CrossSearchInjectionOutcome.timedOut:
      case CrossSearchInjectionOutcome.failed:
        if (!_crossSearchFallbackCopied && config.keyword.isNotEmpty) {
          _crossSearchFallbackCopied = true;
          await Clipboard.setData(ClipboardData(text: config.keyword));
          if (!mounted) return;
          final l10n = ref.read(l10nProvider);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(l10n.tr('crossSearchCopiedFallback'))),
          );
        }
        break;
    }
  }

  Future<void> _restoreCookies() async {
    try {
      final raw = await _storage.read(key: _cookieKey);
      if (raw != null && raw.isNotEmpty) {
        final cm = CookieManager.instance();
        final cookies =
            raw.split(';').map((c) => c.trim()).where((c) => c.isNotEmpty);
        final uriStr = WebUri(AppConstants.siteBaseUrl);
        await Future.wait([
          for (final c in cookies)
            if (c.indexOf('=') > 0)
              cm.setCookie(
                url: uriStr,
                name: c.substring(0, c.indexOf('=')),
                value: c.substring(c.indexOf('=') + 1),
                domain: '.vndb.org',
                isSecure: true,
              ),
        ]);
        _lastPersistedCookies = raw;
      }
      _cookiesRestoredInProcess = true;
    } catch (_) {
      // Cookie restoration is best-effort.
    } finally {
      if (mounted) {
        setState(() => _cookiesReady = true);
      }
    }
  }

  Future<void> _persistCookies() async {
    try {
      final cm = CookieManager.instance();
      final cookies = await cm.getCookies(
        url: WebUri(AppConstants.siteBaseUrl),
      );
      if (cookies.isEmpty) return;
      final raw = cookies.map((c) => '${c.name}=${c.value}').join('; ');
      if (raw == _lastPersistedCookies) return;
      _lastPersistedCookies = raw;
      await _storage.write(key: _cookieKey, value: raw);
    } catch (_) {
      // Best-effort persistence.
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () {
            final ctrl = _controller;
            if (_canGoBack && ctrl != null) {
              ctrl.goBack();
            } else {
              Navigator.of(context).maybePop();
            }
          },
        ),
        title: Text(
          _title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.arrow_forward),
            onPressed: _canGoForward && _controller != null
                ? () => _controller?.goForward()
                : null,
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _controller != null ? () => _controller?.reload() : null,
          ),
          IconButton(
            icon: const Icon(Icons.open_in_browser_rounded),
            tooltip: '在浏览器中打开',
            onPressed: _shareCurrent,
          ),
        ],
        bottom: _loading
            ? PreferredSize(
                preferredSize: const Size.fromHeight(2),
                child: ValueListenableBuilder<double>(
                  valueListenable: _progress,
                  builder: (_, val, __) => LinearProgressIndicator(
                    value: val <= 0 ? null : val,
                  ),
                ),
              )
            : null,
      ),
      body: !_cookiesReady
          ? const Center(child: CircularProgressIndicator())
          : InAppWebView(
              initialUrlRequest: URLRequest(url: WebUri(widget.url)),
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: true,
                domStorageEnabled: true,
                useShouldOverrideUrlLoading: true,
              ),
              onWebViewCreated: (controller) {
                _controller = controller;
                if (mounted) setState(() {});
              },
              shouldOverrideUrlLoading: (controller, action) async {
                final url = action.request.url;
                if (url != null && !_shouldStayInWebView(url)) {
                  await launchUrl(url, mode: LaunchMode.externalApplication);
                  return NavigationActionPolicy.CANCEL;
                }
                return NavigationActionPolicy.ALLOW;
              },
              onLoadStart: (controller, url) {
                if (!mounted) return;
                setState(() => _loading = true);
              },
              onLoadStop: (controller, url) async {
                if (_isVndbHost(url)) {
                  unawaited(_persistCookies());
                }
                if (widget.crossSearchConfig != null &&
                    !_crossSearchInjected &&
                    widget.crossSearchConfig!.allowsHost(url)) {
                  unawaited(_runCrossSearchInjection(controller));
                }
                final t = await controller.getTitle();
                final back = await controller.canGoBack();
                final fwd = await controller.canGoForward();
                if (!mounted) return;
                setState(() {
                  _loading = false;
                  if (t != null && t.isNotEmpty) _title = t;
                  _canGoBack = back;
                  _canGoForward = fwd;
                });
              },
              onProgressChanged: (controller, progress) {
                _progress.value = progress / 100;
              },
              onTitleChanged: (controller, title) {
                if (!mounted) return;
                if (title != null && title.isNotEmpty) {
                  setState(() => _title = title);
                }
              },
            ),
    );
  }

  Future<void> _shareCurrent() async {
    final uri = await _controller?.getUrl() ?? Uri.tryParse(widget.url);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }
}
