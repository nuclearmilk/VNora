import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/providers/prefs_provider.dart';
import 'package:vnora/core/providers/theme_provider.dart';
import 'package:vnora/core/services/translation_service.dart';
import 'package:vnora/core/services/update_checker.dart';
import 'package:vnora/core/services/vndb_web_data_service.dart';
import 'package:vnora/core/theme/app_theme.dart';
import 'package:vnora/features/settings/settings_page.dart';
import 'package:vnora/features/vn_detail/vn_reviews_tab.dart';
import 'package:vnora/widgets/translatable_description_section.dart';

class _FakeTranslationService extends TranslationService {
  _FakeTranslationService(this.translations);

  final Map<String, String> translations;
  final List<String> requestedTexts = [];

  @override
  Future<MachineTranslationResult> translateWithMeta(
    String text, {
    String sourceLang = 'en',
    String targetLang = 'zh',
    TranslationEngine? engine,
    CancelToken? cancelToken,
  }) async {
    requestedTexts.add(text);
    final translated = translations[text];
    if (translated == null) {
      return MachineTranslationResult(text: text, engine: null);
    }
    return MachineTranslationResult(
      text: translated,
      engine: TranslationEngine.google,
    );
  }

  @override
  Future<DescriptionTranslation> translateVnDescription(
    String vnId,
    String description, {
    bool useHumanTranslation = true,
    TranslationEngine? engine,
    CancelToken? cancelToken,
  }) async {
    requestedTexts.add('$vnId:$description');
    final translated = translations[description];
    if (translated == null) {
      return DescriptionTranslation(
        text: description,
        humanTranslated: false,
        engine: null,
      );
    }
    return DescriptionTranslation(
      text: translated,
      humanTranslated: false,
      engine: TranslationEngine.google,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ThemeNotifier autoTranslate setting', () {
    test('defaults to false and persists across restarts', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);

      expect(notifier.state.autoTranslate, isFalse);

      await notifier.setAutoTranslate(true);
      expect(notifier.state.autoTranslate, isTrue);
      expect(prefs.getBool('auto_translate'), isTrue);

      final reloaded = ThemeNotifier(prefs);
      expect(reloaded.state.autoTranslate, isTrue);

      await reloaded.setAutoTranslate(false);
      expect(reloaded.state.autoTranslate, isFalse);
      expect(prefs.getBool('auto_translate'), isFalse);

      notifier.dispose();
      reloaded.dispose();
    });

    testWidgets('SettingsPage shows and toggles 默认翻译 switch', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            appVersionProvider.overrideWith((_) async => '2.5.4'),
          ],
          child: MaterialApp(
            theme: AppTheme.light(seedColor: const Color(0xFF3B82F6)),
            home: const SettingsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final switchTile = find.widgetWithText(SwitchListTile, '默认翻译');
      await tester.scrollUntilVisible(
        switchTile,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(switchTile, findsOneWidget);
      expect(tester.widget<SwitchListTile>(switchTile).value, isFalse);

      await tester.tap(switchTile);
      await tester.pumpAndSettle();

      expect(tester.widget<SwitchListTile>(switchTile).value, isTrue);
      expect(prefs.getBool('auto_translate'), isTrue);
      expect(tester.takeException(), isNull);
    });
  });

  group('TranslatableDescriptionSection autoTranslate behavior', () {
    testWidgets('does not translate automatically when autoTranslate is false',
        (tester) async {
      SharedPreferences.setMockInitialValues({'auto_translate': false});
      final prefs = await SharedPreferences.getInstance();
      final fakeTranslation = _FakeTranslationService({
        'A mysterious transfer student.': '一名神秘的转校生。',
      });
      addTearDown(fakeTranslation.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            translationServiceProvider.overrideWithValue(fakeTranslation),
          ],
          child: MaterialApp(
            theme: AppTheme.light(seedColor: const Color(0xFF3B82F6)),
            home: const Scaffold(
              body: TranslatableDescriptionSection(
                title: '简介',
                icon: Icons.description,
                text: 'A mysterious transfer student.',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(fakeTranslation.requestedTexts, isEmpty);
      expect(find.text('A mysterious transfer student.'), findsOneWidget);
      expect(find.text('翻译'), findsOneWidget);
    });

    testWidgets(
        'automatically translates when autoTranslate is true and allows toggling back to original',
        (tester) async {
      SharedPreferences.setMockInitialValues({'auto_translate': true});
      final prefs = await SharedPreferences.getInstance();
      final fakeTranslation = _FakeTranslationService({
        'A mysterious transfer student.': '一名神秘的转校生。',
      });
      addTearDown(fakeTranslation.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            translationServiceProvider.overrideWithValue(fakeTranslation),
          ],
          child: MaterialApp(
            theme: AppTheme.light(seedColor: const Color(0xFF3B82F6)),
            home: const Scaffold(
              body: TranslatableDescriptionSection(
                title: '简介',
                icon: Icons.description,
                text: 'A mysterious transfer student.',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(fakeTranslation.requestedTexts, ['A mysterious transfer student.']);
      expect(find.text('一名神秘的转校生。'), findsOneWidget);
      expect(find.text('原文'), findsOneWidget);

      // Tapping 原文 switches back to original and must NOT re-trigger auto-translate.
      await tester.tap(find.text('原文'));
      await tester.pumpAndSettle();

      expect(find.text('A mysterious transfer student.'), findsOneWidget);
      expect(find.text('翻译'), findsOneWidget);
      expect(fakeTranslation.requestedTexts, hasLength(1));
    });
  });

  group('VnReviewsTab autoTranslate behavior', () {
    const normalReview = VnReviewItem(
      reviewId: 'w1001',
      lengthLabel: 'Short',
      username: 'alice',
      userId: 'u1',
      date: '2026-01-01',
      scoreText: '9/10',
      hasSpoilers: false,
      isTruncated: true,
      excerpt: 'Great story and soundtrack!',
      commentCount: 3,
      points: 12,
    );

    const spoilerReview = VnReviewItem(
      reviewId: 'w1002',
      lengthLabel: 'Medium',
      username: 'bob',
      userId: 'u2',
      date: '2026-01-02',
      scoreText: '8/10',
      hasSpoilers: true,
      isTruncated: false,
      excerpt: 'The true ending twist was unforgettable.',
      commentCount: 1,
      points: 5,
    );

    const pageData = VnReviewsPageData(
      reviews: [normalReview, spoilerReview],
      shortCount: 1,
      mediumCount: 1,
      longCount: 0,
      allCount: 2,
    );

    const fullReview = VnFullReview(
      reviewId: 'w1001',
      username: 'alice',
      userId: 'u1',
      date: '2026-01-01',
      voteText: '9/10',
      helpfulness: 12,
      body: 'Full review body with deep analysis.',
    );

    testWidgets(
        'auto-translates visible non-spoiler reviews, waits for spoiler reveal, and auto-translates full review sheet',
        (tester) async {
      SharedPreferences.setMockInitialValues({'auto_translate': true});
      final prefs = await SharedPreferences.getInstance();
      final fakeTranslation = _FakeTranslationService({
        'Great story and soundtrack!': '剧情和配乐都很棒！',
        'The true ending twist was unforgettable.': '真结局的反转令人难忘。',
        'Full review body with deep analysis.': '包含深度分析的完整评论正文。',
      });
      addTearDown(fakeTranslation.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            translationServiceProvider.overrideWithValue(fakeTranslation),
            vnReviewsProvider((vnId: 'v17', filter: ReviewLengthFilter.all))
                .overrideWith((_) async => pageData),
            vnFullReviewProvider('w1001').overrideWith((_) async => fullReview),
          ],
          child: MaterialApp(
            theme: AppTheme.light(seedColor: const Color(0xFF3B82F6)),
            home: const Scaffold(
              body: VnReviewsTab(vnId: 'v17'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Normal review is translated automatically; hidden spoiler review is NOT translated yet.
      expect(find.text('剧情和配乐都很棒！'), findsOneWidget);
      expect(find.text('该评论包含剧透，点击查看'), findsOneWidget);
      expect(fakeTranslation.requestedTexts, ['Great story and soundtrack!']);

      // User can toggle the translated review back to original without reverting.
      await tester.tap(find.text('原文').first);
      await tester.pumpAndSettle();
      expect(find.text('Great story and soundtrack!'), findsOneWidget);
      expect(fakeTranslation.requestedTexts, hasLength(1));

      // Revealing the spoiler review triggers auto-translation for it.
      await tester.tap(find.text('该评论包含剧透，点击查看'));
      await tester.pumpAndSettle();
      expect(find.text('真结局的反转令人难忘。'), findsOneWidget);
      expect(
        fakeTranslation.requestedTexts,
        [
          'Great story and soundtrack!',
          'The true ending twist was unforgettable.',
        ],
      );

      // Opening the full review sheet auto-translates the full body.
      await tester.tap(find.text('阅读全文'));
      await tester.pumpAndSettle();
      expect(find.text('包含深度分析的完整评论正文。'), findsOneWidget);
      expect(
        fakeTranslation.requestedTexts,
        contains('Full review body with deep analysis.'),
      );
      expect(tester.takeException(), isNull);
    });
  });
}
