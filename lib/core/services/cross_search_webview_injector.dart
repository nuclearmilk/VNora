import 'dart:convert';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'cross_search.dart';

/// Outcome returned by [CrossSearchWebViewInjector.inject].
enum CrossSearchInjectionOutcome {
  submitted,
  alreadyDone,
  cloudflareChallenge,
  timedOut,
  failed,
}

/// Configuration passed into `WebViewPage` when opening a cross-site search
/// target that requires JavaScript-assisted search submission.
class CrossSearchWebViewConfig {
  const CrossSearchWebViewConfig({
    required this.siteId,
    required this.siteName,
    required this.openMode,
    required this.keyword,
    required this.allowedHost,
  });

  final String siteId;
  final String siteName;
  final CrossSearchOpenMode openMode;
  final String keyword;
  final String allowedHost;

  /// Returns whether [uri] belongs to this site or a Cloudflare challenge host
  /// and should remain inside the in-app WebView.
  bool allowsHost(Uri? uri) {
    final host = uri?.host.toLowerCase() ?? '';
    if (host.isEmpty) return false;
    final target = allowedHost.toLowerCase();
    if (host == target || host.endsWith('.$target')) return true;
    // Allow Cloudflare verification frames/redirects to complete inside WebView.
    if (host == 'cloudflare.com' ||
        host.endsWith('.cloudflare.com') ||
        host.endsWith('.cloudflareinsights.com')) {
      return true;
    }
    return false;
  }
}

/// Clean-room JavaScript injectors for sites whose search boxes require client
/// side DOM events (TouchGal React controlled input, SearchGal Enter submit).
class CrossSearchWebViewInjector {
  const CrossSearchWebViewInjector._();

  static const int defaultTimeoutMs = 8000;

  /// Runs the appropriate injection script on [controller] for [config].
  static Future<CrossSearchInjectionOutcome> inject(
    InAppWebViewController controller,
    CrossSearchWebViewConfig config,
  ) async {
    final functionBody = switch (config.openMode) {
      CrossSearchOpenMode.inAppTouchGal => buildTouchGalFunctionBody(
          keyword: config.keyword,
          idempotencyKey: '${config.siteId}:${config.keyword}',
        ),
      CrossSearchOpenMode.inAppSearchGal => buildSearchGalFunctionBody(
          keyword: config.keyword,
          idempotencyKey: '${config.siteId}:${config.keyword}',
        ),
      CrossSearchOpenMode.externalBrowser => null,
    };
    if (functionBody == null) return CrossSearchInjectionOutcome.alreadyDone;

    try {
      final res = await controller.callAsyncJavaScript(
        functionBody: functionBody,
      );
      if (res == null || res.error != null) {
        return CrossSearchInjectionOutcome.failed;
      }
      return parseOutcome(res.value);
    } catch (_) {
      return CrossSearchInjectionOutcome.failed;
    }
  }

  /// Parses the string status returned by the async JS body.
  static CrossSearchInjectionOutcome parseOutcome(dynamic raw) {
    switch (raw?.toString()) {
      case 'submitted':
        return CrossSearchInjectionOutcome.submitted;
      case 'already_done':
        return CrossSearchInjectionOutcome.alreadyDone;
      case 'cloudflare':
        return CrossSearchInjectionOutcome.cloudflareChallenge;
      case 'timeout':
        return CrossSearchInjectionOutcome.timedOut;
      default:
        return CrossSearchInjectionOutcome.failed;
    }
  }

  /// Builds an async JS function body (compatible with `callAsyncJavaScript`)
  /// that waits for TouchGal's React search input, fills [keyword] via the
  /// native `HTMLInputElement.prototype` value setter, dispatches `input` /
  /// `change`, and submits with an Enter key event.
  static String buildTouchGalFunctionBody({
    required String keyword,
    required String idempotencyKey,
    int timeoutMs = defaultTimeoutMs,
  }) {
    final kwJson = jsonEncode(keyword);
    final keyJson = jsonEncode(idempotencyKey);
    return '''
return await new Promise((resolve) => {
  const keyword = $kwJson;
  const doneKey = $keyJson;
  const timeoutMs = $timeoutMs;

  const isCloudflareChallenge = () => {
    const title = (document.title || '').toLowerCase();
    if (title.includes('just a moment') || title.includes('attention required')) {
      return true;
    }
    return Boolean(
      document.querySelector(
        '#challenge-running, #challenge-form, iframe[src*="challenges.cloudflare.com"], meta[name="cf-turnstile"]'
      )
    );
  };

  if (isCloudflareChallenge()) {
    resolve('cloudflare');
    return;
  }

  if (window.__vnoraCrossSearchDone === doneKey) {
    resolve('already_done');
    return;
  }

  const isVisible = (el) => {
    if (!el) return false;
    const style = window.getComputedStyle(el);
    if (style.display === 'none' || style.visibility === 'hidden') return false;
    const rect = el.getBoundingClientRect();
    return rect.width > 0 && rect.height > 0;
  };

  const findSearchInput = () => {
    const selectors = [
      'input[type="search"]',
      'input[placeholder*="搜索"]',
      'input[placeholder*="search" i]',
      'input[name="keyword"]',
      'input[name="q"]',
      'input[type="text"]'
    ];
    for (const sel of selectors) {
      const nodes = document.querySelectorAll(sel);
      for (const el of nodes) {
        if (!el.disabled && !el.readOnly && isVisible(el)) {
          return el;
        }
      }
    }
    return null;
  };

  const applyAndSubmit = (input) => {
    const descriptor = Object.getOwnPropertyDescriptor(
      window.HTMLInputElement.prototype,
      'value'
    );
    if (descriptor && typeof descriptor.set === 'function') {
      descriptor.set.call(input, keyword);
    } else {
      input.value = keyword;
    }
    input.focus();
    input.dispatchEvent(new Event('input', { bubbles: true }));
    input.dispatchEvent(new Event('change', { bubbles: true }));

    const keyOpts = {
      key: 'Enter',
      code: 'Enter',
      keyCode: 13,
      which: 13,
      bubbles: true,
      cancelable: true
    };
    input.dispatchEvent(new KeyboardEvent('keydown', keyOpts));
    input.dispatchEvent(new KeyboardEvent('keypress', keyOpts));
    input.dispatchEvent(new KeyboardEvent('keyup', keyOpts));

    if (input.form) {
      if (typeof input.form.requestSubmit === 'function') {
        try { input.form.requestSubmit(); } catch (_) {}
      } else {
        input.form.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
      }
    }
    window.__vnoraCrossSearchDone = doneKey;
  };

  let settled = false;
  let observer = null;
  let pollTimer = null;
  let deadlineTimer = null;

  const finish = (status) => {
    if (settled) return;
    settled = true;
    if (observer) observer.disconnect();
    if (pollTimer) clearInterval(pollTimer);
    if (deadlineTimer) clearTimeout(deadlineTimer);
    resolve(status);
  };

  const tryOnce = () => {
    if (isCloudflareChallenge()) {
      finish('cloudflare');
      return;
    }
    const input = findSearchInput();
    if (input) {
      applyAndSubmit(input);
      finish('submitted');
    }
  };

  tryOnce();
  if (settled) return;

  observer = new MutationObserver(() => tryOnce());
  if (document.documentElement) {
    observer.observe(document.documentElement, { childList: true, subtree: true });
  }
  pollTimer = setInterval(tryOnce, 250);
  deadlineTimer = setTimeout(() => finish('timeout'), timeoutMs);
});
''';
  }

  /// Builds an async JS function body that waits for SearchGal's search input
  /// (already pre-populated via `?s=`) and dispatches Enter / form submit once.
  static String buildSearchGalFunctionBody({
    required String keyword,
    required String idempotencyKey,
    int timeoutMs = defaultTimeoutMs,
  }) {
    final kwJson = jsonEncode(keyword);
    final keyJson = jsonEncode(idempotencyKey);
    return '''
return await new Promise((resolve) => {
  const keyword = $kwJson;
  const doneKey = $keyJson;
  const timeoutMs = $timeoutMs;

  const isCloudflareChallenge = () => {
    const title = (document.title || '').toLowerCase();
    if (title.includes('just a moment') || title.includes('attention required')) {
      return true;
    }
    return Boolean(
      document.querySelector(
        '#challenge-running, #challenge-form, iframe[src*="challenges.cloudflare.com"], meta[name="cf-turnstile"]'
      )
    );
  };

  if (isCloudflareChallenge()) {
    resolve('cloudflare');
    return;
  }

  if (window.__vnoraCrossSearchDone === doneKey) {
    resolve('already_done');
    return;
  }

  const isVisible = (el) => {
    if (!el) return false;
    const style = window.getComputedStyle(el);
    if (style.display === 'none' || style.visibility === 'hidden') return false;
    const rect = el.getBoundingClientRect();
    return rect.width > 0 && rect.height > 0;
  };

  const findSearchInput = () => {
    const selectors = [
      'input[type="search"]',
      'input[name="s"]',
      'input[placeholder*="搜索"]',
      'input[placeholder*="search" i]',
      'input[type="text"]'
    ];
    for (const sel of selectors) {
      const nodes = document.querySelectorAll(sel);
      for (const el of nodes) {
        if (!el.disabled && !el.readOnly && isVisible(el)) {
          return el;
        }
      }
    }
    return null;
  };

  const submitSearch = (input) => {
    if (!input.value || input.value.trim().length === 0) {
      const descriptor = Object.getOwnPropertyDescriptor(
        window.HTMLInputElement.prototype,
        'value'
      );
      if (descriptor && typeof descriptor.set === 'function') {
        descriptor.set.call(input, keyword);
      } else {
        input.value = keyword;
      }
      input.dispatchEvent(new Event('input', { bubbles: true }));
    }

    input.focus();
    const keyOpts = {
      key: 'Enter',
      code: 'Enter',
      keyCode: 13,
      which: 13,
      bubbles: true,
      cancelable: true
    };
    input.dispatchEvent(new KeyboardEvent('keydown', keyOpts));
    input.dispatchEvent(new KeyboardEvent('keypress', keyOpts));
    input.dispatchEvent(new KeyboardEvent('keyup', keyOpts));

    if (input.form) {
      if (typeof input.form.requestSubmit === 'function') {
        try { input.form.requestSubmit(); } catch (_) {}
      } else {
        input.form.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
      }
    } else {
      const btn = document.querySelector('button[type="submit"], button[aria-label*="搜索"], button[aria-label*="search" i]');
      if (btn && isVisible(btn)) {
        btn.click();
      }
    }
    window.__vnoraCrossSearchDone = doneKey;
  };

  let settled = false;
  let observer = null;
  let pollTimer = null;
  let deadlineTimer = null;

  const finish = (status) => {
    if (settled) return;
    settled = true;
    if (observer) observer.disconnect();
    if (pollTimer) clearInterval(pollTimer);
    if (deadlineTimer) clearTimeout(deadlineTimer);
    resolve(status);
  };

  const tryOnce = () => {
    if (isCloudflareChallenge()) {
      finish('cloudflare');
      return;
    }
    const input = findSearchInput();
    if (input) {
      submitSearch(input);
      finish('submitted');
    }
  };

  tryOnce();
  if (settled) return;

  observer = new MutationObserver(() => tryOnce());
  if (document.documentElement) {
    observer.observe(document.documentElement, { childList: true, subtree: true });
  }
  pollTimer = setInterval(tryOnce, 250);
  deadlineTimer = setTimeout(() => finish('timeout'), timeoutMs);
});
''';
  }
}
