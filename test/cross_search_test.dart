import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/models/vn.dart';
import 'package:vnora/core/providers/prefs_provider.dart';
import 'package:vnora/core/services/cross_search.dart';
import 'package:vnora/core/services/cross_search_webview_injector.dart';
import 'package:vnora/core/theme/app_theme.dart';
import 'package:vnora/features/vn_detail/cross_search_sheet.dart';

void main() {
  group('CrossSearch pure logic', () {
    test('exposes exactly 12 sites in the fixed order with expected modes', () {
      expect(CrossSearch.sites, hasLength(12));
      expect(
        CrossSearch.sites.map((s) => s.name).toList(),
        [
          '鲲galgame',
          '失落小站',
          '一起萌',
          '稻荷',
          'SearchGal',
          'TouchGal',
          '2DFan',
          'Moyu',
          'Bangumi',
          'eHentai',
          'ExHentai',
          'Hitomi',
        ],
      );
      expect(CrossSearch.sites[0].requiresInjection, isFalse);
      expect(CrossSearch.sites[1].requiresInjection, isFalse);
      expect(CrossSearch.sites[2].requiresInjection, isFalse);
      expect(CrossSearch.sites[3].requiresInjection, isFalse);
      expect(CrossSearch.sites[4].requiresInjection, isTrue);
      expect(CrossSearch.sites[5].requiresInjection, isFalse);
      expect(CrossSearch.sites[6].requiresInjection, isFalse);
      expect(CrossSearch.sites[7].requiresInjection, isFalse);
      expect(CrossSearch.sites[8].requiresInjection, isFalse);
      expect(CrossSearch.sites[9].requiresInjection, isFalse);
      expect(CrossSearch.sites[10].requiresInjection, isFalse);
      expect(CrossSearch.sites[11].requiresInjection, isFalse);
    });

    test('default keyword picks Japanese title with kana > alttitle > title',
        () {
      const vnWithKana = Vn(
        id: 'v562',
        title: 'Sakura no Uta',
        alttitle: '櫻之詩',
        titles: [
          VnTitle(lang: 'en', title: 'Sakura no Uta'),
          VnTitle(lang: 'ja', title: '漢字のみ'),
          VnTitle(
            lang: 'ja',
            title: 'サクラノ詩 -櫻の森の上を舞う-',
            latin: 'Sakura no Uta -Sakura no Mori no Ue o Mau-',
            main: true,
          ),
        ],
      );
      expect(
        CrossSearch.pickDefaultKeyword(vnWithKana),
        'サクラノ詩 -櫻の森の上を舞う-',
      );

      const vnNoKanaHasAlt = Vn(
        id: 'v100',
        title: 'Kanji Work',
        alttitle: '漢字作品',
        titles: [
          VnTitle(lang: 'ja', title: '漢字作品'),
          VnTitle(lang: 'en', title: 'Kanji Work'),
        ],
      );
      expect(CrossSearch.pickDefaultKeyword(vnNoKanaHasAlt), '漢字作品');

      const vnOnlyPrimary = Vn(
        id: 'v200',
        title: 'English Only VN',
      );
      expect(CrossSearch.pickDefaultKeyword(vnOnlyPrimary), 'English Only VN');

      const vnEmptyTitles = Vn(id: 'v66374');
      expect(CrossSearch.pickDefaultKeyword(vnEmptyTitles), 'v66374');
    });

    test('collects unique candidate titles including latin and caps at 8', () {
      const vn = Vn(
        id: 'v66374',
        title: 'Main Title',
        alttitle: '原名タイトル',
        olang: 'ja',
        titles: [
          VnTitle(
            lang: 'ja',
            title: '原名タイトル', // duplicate of alttitle
            latin: 'Genmei Title',
            main: true,
          ),
          VnTitle(lang: 'zh-Hans', title: '简体中文名', latin: 'Jianti'),
          VnTitle(lang: 'zh-Hant', title: '繁體中文名'),
          VnTitle(lang: 'en', title: 'English Title'),
          VnTitle(lang: 'ko', title: '한국어 제목'),
          VnTitle(lang: 'ru', title: 'Русское название'),
          VnTitle(lang: 'fr', title: 'Titre français'),
          VnTitle(lang: 'de', title: 'Deutscher Titel'),
        ],
      );

      final candidates = CrossSearch.collectTitleCandidates(vn);
      expect(candidates, hasLength(8));
      expect(candidates.first.text, '原名タイトル');
      expect(candidates.first.isDefault, isTrue);

      final uniqueTexts = candidates.map((c) => c.text).toSet();
      expect(uniqueTexts, hasLength(candidates.length));
      expect(candidates.any((c) => c.text == 'Genmei Title'), isTrue);
    });

    test('encodes query keywords with encodeQueryComponent and Bangumi/ExHentai/Hitomi with encodeComponent',
        () {
      const kw = 'サクラノ詩 & A+B?';
      final encodedQuery = Uri.encodeQueryComponent(kw);
      final encodedPath = Uri.encodeComponent(kw);

      expect(
        CrossSearch.sites[0].buildUrl(kw),
        'https://www.kungal.com/search?keywords=$encodedQuery',
      );
      expect(
        CrossSearch.sites[1].buildUrl(kw),
        'https://www.shinnku.com/search?q=$encodedQuery',
      );
      expect(
        CrossSearch.sites[2].buildUrl(kw),
        'https://www.letmoe.com/search?q=$encodedQuery',
      );
      expect(
        CrossSearch.sites[3].buildUrl(kw),
        'https://inarigal.com/?search=$encodedQuery',
      );
      expect(
        CrossSearch.sites[4].buildUrl(kw),
        'https://www.searchgal.top/?s=$encodedQuery',
      );
      expect(
        CrossSearch.sites[5].buildUrl(kw),
        'https://www.touchgal.pro/search',
      );
      expect(
        CrossSearch.sites[6].buildUrl(kw),
        'https://2dfan.com/subjects/search?keyword=$encodedQuery',
      );
      expect(
        CrossSearch.sites[7].buildUrl(kw),
        'https://www.moyu.moe/search?q=$encodedQuery',
      );
      expect(
        CrossSearch.sites[8].buildUrl(kw),
        'https://bangumi.tv/subject_search/$encodedPath?cat=4',
      );
      // Verify spaces in Bangumi path are encoded as %20, not +.
      expect(
        CrossSearch.sites[8].buildUrl('Da Capo 2'),
        'https://bangumi.tv/subject_search/Da%20Capo%202?cat=4',
      );
      expect(
        CrossSearch.sites[9].buildUrl(kw),
        'https://e-hentai.org/?f_search=$encodedQuery',
      );
      expect(
        CrossSearch.sites[10].buildUrl(kw),
        'https://ex.moonchan.xyz/?f_search=$encodedPath',
      );
      // Verify spaces in ExHentai mirror query are encoded as %20, not +.
      expect(
        CrossSearch.sites[10].buildUrl('Da Capo 2'),
        'https://ex.moonchan.xyz/?f_search=Da%20Capo%202',
      );
      expect(
        CrossSearch.sites[11].buildUrl(kw),
        'https://hitomi.la/search.html?$encodedPath',
      );
      // Verify spaces in Hitomi query are encoded as %20, not +.
      expect(
        CrossSearch.sites[11].buildUrl('Da Capo 2'),
        'https://hitomi.la/search.html?Da%20Capo%202',
      );
    });

    test('resolves keyword accurately when switching title and VN ID modes',
        () {
      const vn = Vn(
        id: 'v66374',
        title: 'Primary',
        alttitle: 'テスト作品',
      );

      expect(
        CrossSearch.resolveKeyword(vn, mode: CrossSearchMode.title),
        'テスト作品',
      );
      expect(
        CrossSearch.resolveKeyword(
          vn,
          mode: CrossSearchMode.title,
          selectedTitle: 'Primary',
        ),
        'Primary',
      );
      expect(
        CrossSearch.resolveKeyword(
          vn,
          mode: CrossSearchMode.vnId,
          selectedTitle: 'Primary',
        ),
        'v66374',
      );
    });
  });

  group('CrossSearchWebViewInjector', () {
    test('allows target host and Cloudflare hosts while rejecting others', () {
      const config = CrossSearchWebViewConfig(
        siteId: 'searchgal',
        siteName: 'SearchGal',
        openMode: CrossSearchOpenMode.inAppSearchGal,
        keyword: 'サクラノ詩',
        allowedHost: 'www.searchgal.top',
      );

      expect(
        config.allowsHost(Uri.parse('https://www.searchgal.top/?s=test')),
        isTrue,
      );
      expect(
        config.allowsHost(Uri.parse('https://challenges.cloudflare.com/cdn')),
        isTrue,
      );
      expect(
        config.allowsHost(Uri.parse('https://example.com/ad')),
        isFalse,
      );
    });

    test('generates escaped, idempotent script with Cloudflare detection', () {
      final searchGalJs = CrossSearchWebViewInjector.buildSearchGalFunctionBody(
        keyword: 'A "quote" & \'サクラノ詩\'',
        idempotencyKey: 'searchgal:k2',
      );
      expect(searchGalJs, contains('__vnoraCrossSearchDone'));
      expect(searchGalJs, contains('MutationObserver'));
      expect(searchGalJs, contains('Enter'));
      expect(searchGalJs, contains('cloudflare'));
    });
  });

  group('CrossSearchSheet widget', () {
    testWidgets('switches mode, selects candidate titles, and dispatches sites',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      const vn = Vn(
        id: 'v66374',
        title: 'Sakura no Uta',
        alttitle: 'サクラノ詩',
        titles: [
          VnTitle(lang: 'ja', title: 'サクラノ詩', main: true),
          VnTitle(lang: 'zh-Hans', title: '樱之诗'),
        ],
      );

      final externalUris = <Uri>[];
      final webViewCalls = <(String, CrossSearchWebViewConfig)>[];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: CrossSearchSheet(
                vn: vn,
                onLaunchExternalOverride: (uri) async => externalUris.add(uri),
                onOpenWebViewOverride: (url, config) =>
                    webViewCalls.add((url, config)),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default keyword is Japanese kana title.
      await tester.tap(find.text('失落小站'));
      await tester.pump();
      expect(
        externalUris.last.toString(),
        'https://www.shinnku.com/search?q=${Uri.encodeQueryComponent('サクラノ詩')}',
      );

      // Tap Chinese candidate chip and verify TouchGal opens in external browser.
      await tester.tap(find.text('樱之诗'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('TouchGal'));
      await tester.pump();
      expect(externalUris.last.toString(), 'https://www.touchgal.pro/search');
      expect(webViewCalls, isEmpty);

      // Switch to VN ID mode and tap SearchGal -> opens in-app WebView.
      await tester.tap(find.text('按 VN 编号搜 (v66374)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('SearchGal'));
      await tester.pump();
      expect(webViewCalls.last.$1, 'https://www.searchgal.top/?s=v66374');
      expect(webViewCalls.last.$2.keyword, 'v66374');
      expect(
        webViewCalls.last.$2.openMode,
        CrossSearchOpenMode.inAppSearchGal,
      );
    });
  });
}
