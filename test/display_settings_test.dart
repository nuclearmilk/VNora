import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/models/vn.dart';
import 'package:vnora/core/providers/prefs_provider.dart';
import 'package:vnora/core/providers/theme_provider.dart';
import 'package:vnora/core/theme/app_theme.dart';
import 'package:vnora/widgets/vn_card.dart';

void main() {
  group('Display & cover size settings', () {
    test('defaults match spec and disabling custom cover resets to 1.0',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);

      expect(notifier.state.hideListLangPlat, isTrue);
      expect(notifier.state.hideDetailLangPlat, isTrue);
      expect(notifier.state.showListReleaseDateAfterIcons, isTrue);
      expect(notifier.state.enableCustomCoverSize, isFalse);
      expect(notifier.state.coverSizeScale, 1.0);
      expect(notifier.state.effectiveCoverScale, 1.0);

      await notifier.setHideListLangPlat(false);
      await notifier.setHideDetailLangPlat(false);
      await notifier.setShowListReleaseDateAfterIcons(false);
      await notifier.setEnableCustomCoverSize(true);
      await notifier.setCoverSizeScale(1.45);

      expect(notifier.state.hideListLangPlat, isFalse);
      expect(notifier.state.hideDetailLangPlat, isFalse);
      expect(notifier.state.showListReleaseDateAfterIcons, isFalse);
      expect(notifier.state.effectiveCoverScale, closeTo(1.45, 0.001));

      // Clamp bounds check.
      await notifier.setCoverSizeScale(5.0);
      expect(notifier.state.coverSizeScale, 2.5);
      await notifier.setCoverSizeScale(0.1);
      expect(notifier.state.coverSizeScale, 0.6);

      // Reload verifies persistence.
      await notifier.setCoverSizeScale(1.3);
      final reloaded = ThemeNotifier(prefs);
      expect(reloaded.state.hideListLangPlat, isFalse);
      expect(reloaded.state.hideDetailLangPlat, isFalse);
      expect(reloaded.state.enableCustomCoverSize, isTrue);
      expect(reloaded.state.coverSizeScale, closeTo(1.3, 0.001));

      // Disabling custom cover size resets scale back to 1.0 and persists.
      await reloaded.setEnableCustomCoverSize(false);
      expect(reloaded.state.enableCustomCoverSize, isFalse);
      expect(reloaded.state.coverSizeScale, 1.0);
      expect(reloaded.state.effectiveCoverScale, 1.0);
      expect(prefs.getDouble('cover_size_scale'), 1.0);

      notifier.dispose();
      reloaded.dispose();
    });

    testWidgets('VnCard respects hideListLangPlat and custom cover scale',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'hide_list_lang_plat': true,
        'enable_custom_cover_size': true,
        'cover_size_scale': 1.5,
      });
      final prefs = await SharedPreferences.getInstance();

      const vn = Vn(
        id: 'v17',
        title: 'Ever17',
        released: '2002-08-29',
        languages: ['ja', 'en'],
        platforms: ['win', 'psp'],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: MaterialApp(
            theme: AppTheme.light(seedColor: const Color(0xFF3B82F6)),
            home: const Scaffold(
              body: VnCard(vn: vn),
            ),
          ),
        ),
      );
      await tester.pump();

      // Placeholder cover container should be scaled 1.5x (62*1.5=93, 88*1.5=132).
      final iconFinder = find.byIcon(Icons.image_outlined);
      final container = tester.widget<Container>(
        find.ancestor(of: iconFinder, matching: find.byType(Container)).first,
      );
      expect(container.constraints?.maxWidth, closeTo(93.0, 0.1));
      expect(container.constraints?.maxHeight, closeTo(132.0, 0.1));

      // No language/platform asset images rendered when hidden.
      expect(find.byType(Image), findsNothing);
    });

    test('hiddenHomeModules persists removed modules and resets cleanly',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);

      expect(notifier.state.hiddenHomeModules, isEmpty);
      expect(notifier.state.visibleHomeModules.length, HomeModule.values.length);

      await notifier.setHiddenHomeModules({
        HomeModule.stats,
        HomeModule.siteLinks,
      });
      expect(notifier.state.visibleHomeModules, isNot(contains(HomeModule.stats)));
      expect(
        notifier.state.visibleHomeModules,
        isNot(contains(HomeModule.siteLinks)),
      );

      final reloaded = ThemeNotifier(prefs);
      expect(reloaded.state.hiddenHomeModules,
          {HomeModule.stats, HomeModule.siteLinks});
      expect(reloaded.state.visibleHomeModules.length,
          HomeModule.values.length - 2);

      await reloaded.resetHomeModuleOrder();
      expect(reloaded.state.hiddenHomeModules, isEmpty);
      expect(reloaded.state.visibleHomeModules.length, HomeModule.values.length);

      notifier.dispose();
      reloaded.dispose();
    });
  });
}
