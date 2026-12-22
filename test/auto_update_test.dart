import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/constants/app_constants.dart';
import 'package:vnora/core/services/update_checker.dart';
import 'package:vnora/widgets/update_dialog.dart';

void main() {
  group('AutoUpdatePrefsNotifier', () {
    test('defaults to enabled and shouldAutoCheck true', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = AutoUpdatePrefsNotifier(prefs);

      expect(notifier.state.enabled, isTrue);
      expect(notifier.state.isSnoozed(), isFalse);
      expect(notifier.state.shouldAutoCheck(), isTrue);
      notifier.dispose();
    });

    test('snoozeForDays suppresses auto-check until expiry', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = AutoUpdatePrefsNotifier(prefs);
      final base = DateTime(2026, 12, 22, 12, 0);

      await notifier.snoozeForDays(7, now: base);
      expect(notifier.state.enabled, isTrue);
      expect(notifier.state.shouldAutoCheck(base.add(const Duration(days: 6))), isFalse);
      expect(notifier.state.shouldAutoCheck(base.add(const Duration(days: 7))), isTrue);

      // Re-enabling clears snooze.
      await notifier.setEnabled(false);
      expect(notifier.state.shouldAutoCheck(base.add(const Duration(days: 10))), isFalse);
      expect(prefs.getBool(AppConstants.autoCheckUpdateKey), isFalse);

      await notifier.setEnabled(true);
      expect(notifier.state.enabled, isTrue);
      expect(notifier.state.snoozeUntilMs, isNull);
      expect(notifier.state.shouldAutoCheck(base), isTrue);
      notifier.dispose();
    });
  });

  group('showUpdateAvailableDialog', () {
    const sampleResult = UpdateResult(
      hasUpdate: true,
      currentVersion: '2.1.0',
      latestVersion: '2.2.0',
      releaseNotes: '新增 XML 导入导出与词典补全',
    );

    testWidgets('shows all three dismiss options in auto prompt mode',
        (tester) async {
      bool snoozed = false;
      bool never = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showUpdateAvailableDialog(
                  context,
                  sampleResult,
                  isAutoPrompt: true,
                  onSnooze7Days: () async => snoozed = true,
                  onNeverRemind: () async => never = true,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('仅本次关闭'), findsOneWidget);
      expect(find.text('7天内不提醒'), findsOneWidget);
      expect(find.text('永不提醒'), findsOneWidget);
      expect(find.text('前往下载'), findsOneWidget);

      await tester.tap(find.text('7天内不提醒'));
      await tester.pumpAndSettle();
      expect(snoozed, isTrue);
      expect(never, isFalse);

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('永不提醒'));
      await tester.pumpAndSettle();
      expect(never, isTrue);
    });
  });
}
