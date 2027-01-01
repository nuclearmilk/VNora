import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/models/vn.dart';
import 'package:vnora/core/models/vndb_export_data.dart';
import 'package:vnora/core/providers/prefs_provider.dart';
import 'package:vnora/core/providers/theme_provider.dart';
import 'package:vnora/core/services/local_list_service.dart';
import 'package:vnora/core/theme/app_theme.dart';
import 'package:vnora/features/lists/user_list_page.dart';
import 'package:vnora/features/settings/settings_page.dart';
import 'package:vnora/widgets/vn_card.dart';

class _FakeLocalListNotifier extends LocalListNotifier {
  _FakeLocalListNotifier() : super(autoLoad: false) {
    state = LocalListState(
      loaded: true,
      labels: kDefaultVndbLabels,
      entries: {
        'v17': LocalGuestEntry(
          entry: const VndbExportVn(
            id: 'v17',
            title: 'Ever17 -the out of infinity-',
            vote: 90,
            labels: [VndbExportLabel(id: 1, label: 'Playing')],
          ),
        ),
        'v24': LocalGuestEntry(
          entry: const VndbExportVn(
            id: 'v24',
            title: 'Saya no Uta',
            vote: 85,
            labels: [VndbExportLabel(id: 2, label: 'Finished')],
          ),
        ),
      },
    );
  }
}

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

    test('listImageOnlyMode and listImageOnlyColumns persist and normalize',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);

      expect(notifier.state.listImageOnlyMode, isFalse);
      expect(notifier.state.listImageOnlyColumns, 3);

      await notifier.setListImageOnlyMode(true);
      await notifier.setListImageOnlyColumns(4);
      expect(notifier.state.listImageOnlyMode, isTrue);
      expect(notifier.state.listImageOnlyColumns, 4);

      // Invalid column counts fall back to 3.
      await notifier.setListImageOnlyColumns(9);
      expect(notifier.state.listImageOnlyColumns, 3);

      await notifier.setListImageOnlyColumns(2);
      final reloaded = ThemeNotifier(prefs);
      expect(reloaded.state.listImageOnlyMode, isTrue);
      expect(reloaded.state.listImageOnlyColumns, 2);

      notifier.dispose();
      reloaded.dispose();
    });

    testWidgets(
        'SettingsPage toggles 列表仅图片模式 and reveals 每行封面列数 selector',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      late ProviderContainer container;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              final s = ref.watch(themeNotifierProvider);
              return MaterialApp(
                theme: AppTheme.light(seedColor: s.effectiveSeedColor),
                home: const SettingsPage(),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('列表仅图片模式'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('每行封面列数'), findsNothing);

      await tester.tap(find.text('列表仅图片模式'));
      await tester.pumpAndSettle();

      expect(container.read(themeNotifierProvider).listImageOnlyMode, isTrue);
      expect(find.text('每行封面列数'), findsOneWidget);
      expect(find.text('3 列'), findsOneWidget);
    });

    testWidgets(
        'UserListPage renders clean poster grid without edit button or long-press edit in image-only mode',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'theme_aurora_flow': false,
        'list_image_only_mode': true,
        'list_image_only_columns': 3,
      });
      final prefs = await SharedPreferences.getInstance();
      final localNotifier = _FakeLocalListNotifier();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            localListServiceProvider.overrideWith((_) => localNotifier),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const UserListPage(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Pure poster tiles with fallback titles for coverless entries; no edit
      // buttons, no vote pills, and poster InkWells have no onLongPress edit.
      expect(find.byIcon(Icons.edit_outlined), findsNothing);
      expect(find.text('Ever17 -the out of infinity-'), findsOneWidget);
      expect(find.text('Saya no Uta'), findsOneWidget);
      expect(find.text('★ 9.0'), findsNothing);

      final posterAspect = find.byType(AspectRatio);
      expect(posterAspect, findsNWidgets(2));
      for (final inkWell in tester.widgetList<InkWell>(
        find.descendant(of: posterAspect, matching: find.byType(InkWell)),
      )) {
        expect(inkWell.onLongPress, isNull);
        expect(inkWell.onTap, isNotNull);
      }
    });
  });
}
