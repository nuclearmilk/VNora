import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/api/endpoints/tag_endpoint.dart';
import 'package:vnora/core/api/endpoints/trait_endpoint.dart';
import 'package:vnora/core/api/vndb_client.dart';
import 'package:vnora/core/i18n/vndb_zh.dart';
import 'package:vnora/core/models/vn.dart';
import 'package:vnora/core/providers/prefs_provider.dart';
import 'package:vnora/core/providers/theme_provider.dart';
import 'package:vnora/core/theme/app_theme.dart';
import 'package:vnora/widgets/vn_card.dart';
import 'package:vnora/widgets/vn_card_grid.dart';

class _RecordingClient extends VndbClient {
  _RecordingClient(this._onPost);

  final Future<Map<String, dynamic>> Function(
    String path,
    Map<String, dynamic> body,
  ) _onPost;

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic> body = const {},
    dynamic cancelToken,
  }) =>
      _onPost(path, body);
}

void main() {
  group('Chinese tag & trait search', () {
    test('VndbZh finds tag and trait IDs from expanded zh dictionaries', () {
      final tagIds = VndbZh.searchTagIdsByZh('机甲战斗');
      expect(tagIds, contains('g14'));

      final exactTag = VndbZh.searchTagIdsByZh('乙女游戏');
      expect(exactTag.first, 'g542');

      final traitIds = VndbZh.searchTraitIdsByZh('红发');
      expect(traitIds.first, 'i10');

      final expandedTrait = VndbZh.searchTraitIdsByZh('姬发式');
      expect(expandedTrait.first, 'i21');

      expect(VndbZh.resolveTagFilter('g32'), 'g32');
      expect(VndbZh.resolveTagFilter('乙女游戏'), 'g542');
      expect(VndbZh.resolveTraitFilter('红发'), 'i10');
    });

    test('TagEndpoint.search queries matched IDs for pure Chinese term',
        () async {
      final calls = <Map<String, dynamic>>[];
      final client = _RecordingClient((path, body) async {
        calls.add(body);
        return {
          'more': false,
          'results': [
            {
              'id': 'g542',
              'name': 'Otome Game',
              'category': 'cont',
              'vn_count': 2000,
              'searchable': true,
              'applicable': true,
            },
          ],
        };
      });

      final res = await TagEndpoint(client).search('乙女游戏');
      expect(calls, hasLength(1));
      // Must NOT send `['search', '=', '乙女游戏']` to Kana API.
      expect(calls.first['filters'].toString(), isNot(contains('search')));
      expect(calls.first['filters'].toString(), contains('g542'));
      expect(res.results.single.id, 'g542');
      expect(res.results.single.vnCount, 2000);
    });

    test('TagEndpoint.search returns empty immediately for unmatched Chinese',
        () async {
      var called = false;
      final client = _RecordingClient((path, body) async {
        called = true;
        return {'more': false, 'results': []};
      });

      final res = await TagEndpoint(client).search('绝对不可能存在的中文标签名测试');
      expect(called, isFalse);
      expect(res.results, isEmpty);
    });

    test('TraitEndpoint.search queries matched IDs for pure Chinese term',
        () async {
      final calls = <Map<String, dynamic>>[];
      final client = _RecordingClient((path, body) async {
        calls.add(body);
        return {
          'more': false,
          'results': [
            {
              'id': 'i21',
              'name': 'Hime Cut',
              'group_id': 'i12',
              'group_name': 'Hair',
              'char_count': 1500,
              'searchable': true,
              'applicable': true,
              'sexual': false,
            },
          ],
        };
      });

      final res = await TraitEndpoint(client).search('姬发式');
      expect(calls, hasLength(1));
      expect(calls.first['filters'].toString(), contains('i21'));
      expect(res.results.single.charCount, 1500);
      expect(res.results.single.groupName, 'Hair');
    });
  });

  group('Tablet mode & multi-column VN grid', () {
    test('tabletMode defaults off and locks effectiveVnCardColumns to 1',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);

      expect(notifier.state.tabletMode, isFalse);
      expect(notifier.state.vnCardColumns, 1);
      expect(notifier.state.effectiveVnCardColumns, 1);

      await notifier.setVnCardColumns(4);
      expect(notifier.state.vnCardColumns, 4);
      // Still locked to 1 while tabletMode is off.
      expect(notifier.state.effectiveVnCardColumns, 1);

      await notifier.setTabletMode(true);
      expect(notifier.state.effectiveVnCardColumns, 4);

      await notifier.setVnCardColumns(2);
      expect(notifier.state.effectiveVnCardColumns, 2);

      // Invalid column value falls back to 1.
      await notifier.setVnCardColumns(3);
      expect(notifier.state.vnCardColumns, 1);

      await notifier.setVnCardColumns(4);
      final reloaded = ThemeNotifier(prefs);
      expect(reloaded.state.tabletMode, isTrue);
      expect(reloaded.state.vnCardColumns, 4);
      expect(reloaded.state.effectiveVnCardColumns, 4);

      notifier.dispose();
      reloaded.dispose();
    });

    testWidgets('VnCardGridList renders 4 columns cleanly without overflow',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'tablet_mode': true,
        'vn_card_columns': 4,
      });
      final prefs = await SharedPreferences.getInstance();
      final vns = List.generate(
        6,
        (i) => Vn(
          id: 'v${i + 1}',
          title: 'Visual Novel Title ${i + 1}',
          released: '2024-01-0${i + 1}',
          rating: 85,
          votecount: 500,
        ),
      );

      await tester.binding.setSurfaceSize(const Size(900, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: MaterialApp(
            theme: AppTheme.light(seedColor: const Color(0xFF3B82F6)),
            home: Scaffold(
              body: VnCardGridList(
                itemCount: vns.length,
                columns: 4,
                itemBuilder: (context, i) => VnCard(
                  vn: vns[i],
                  compactGrid: true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Visual Novel Title 1'), findsOneWidget);
      expect(find.text('Visual Novel Title 6'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
