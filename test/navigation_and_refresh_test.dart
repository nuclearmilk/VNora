import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vnora/core/providers/prefs_provider.dart';
import 'package:vnora/core/theme/app_theme.dart';
import 'package:vnora/features/home/home_page.dart';
import 'package:vnora/widgets/silent_pull_to_refresh.dart';

void main() {
  group('HomeShell & HomeBranchPageContainer navigation', () {
    Future<({GoRouter router, StatefulNavigationShell Function() shell})>
        pumpShellApp(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({
        'horizontal_swipe_mode': 'mainPages',
      });
      final prefs = await SharedPreferences.getInstance();

      final rootKey = GlobalKey<NavigatorState>();
      final homeKey = GlobalKey<NavigatorState>();
      final searchKey = GlobalKey<NavigatorState>();
      final listKey = GlobalKey<NavigatorState>();
      final profileKey = GlobalKey<NavigatorState>();
      late StatefulNavigationShell capturedShell;

      final router = GoRouter(
        navigatorKey: rootKey,
        initialLocation: '/home',
        routes: [
          StatefulShellRoute(
            builder: (context, state, navigationShell) {
              capturedShell = navigationShell;
              return HomeShell(navigationShell: navigationShell);
            },
            navigatorContainerBuilder: (context, navigationShell, children) =>
                HomeBranchPageContainer(
              navigationShell: navigationShell,
              children: children,
            ),
            branches: [
              StatefulShellBranch(
                navigatorKey: homeKey,
                routes: [
                  GoRoute(
                    path: '/home',
                    builder: (context, _) => Scaffold(
                      body: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text('PAGE_HOME'),
                            TextButton(
                              onPressed: () =>
                                  context.push('/my-list?tab=votes'),
                              child: const Text('OPEN_STANDALONE_LIST'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              StatefulShellBranch(
                navigatorKey: searchKey,
                routes: [
                  GoRoute(
                    path: '/search',
                    builder: (_, __) => const Scaffold(
                      body: Center(child: Text('PAGE_SEARCH')),
                    ),
                  ),
                ],
              ),
              StatefulShellBranch(
                navigatorKey: listKey,
                routes: [
                  GoRoute(
                    path: '/list',
                    builder: (context, _) => Scaffold(
                      body: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text('PAGE_LIST'),
                            TextButton(
                              onPressed: () => context.push('/vns'),
                              child: const Text('OPEN_BROWSE'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              StatefulShellBranch(
                navigatorKey: profileKey,
                routes: [
                  GoRoute(
                    path: '/profile',
                    builder: (context, _) => Scaffold(
                      body: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text('PAGE_PROFILE'),
                            TextButton(
                              onPressed: () => context.push('/my-list'),
                              child: const Text('PROFILE_OPEN_LIST'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          GoRoute(
            path: '/my-list',
            builder: (context, state) => Scaffold(
              appBar: AppBar(title: const Text('STANDALONE_LIST_TITLE')),
              body: Center(
                child: Text(
                  'STANDALONE_LIST_${state.uri.queryParameters['tab'] ?? 'all'}',
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/quick-search',
            builder: (context, _) => Scaffold(
              appBar: AppBar(title: const Text('STANDALONE_SEARCH_TITLE')),
              body: const Center(child: Text('STANDALONE_SEARCH_BODY')),
            ),
          ),
          GoRoute(
            path: '/vns',
            builder: (context, _) => Scaffold(
              appBar: AppBar(title: const Text('VN_BROWSE')),
              body: Center(
                child: TextButton(
                  onPressed: () => context.push('/quick-search'),
                  child: const Text('PUSH_QUICK_SEARCH'),
                ),
              ),
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: MaterialApp.router(
            theme: AppTheme.light(seedColor: const Color(0xFF3B82F6)),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      return (router: router, shell: () => capturedShell);
    }

    testWidgets(
      'pushing standalone /my-list and /quick-search hides bottom nav bar and never corrupts shell branches',
      (tester) async {
        final app = await pumpShellApp(tester);

        // 1. From Home, push standalone /my-list?tab=votes (outside HomeShell).
        await tester.tap(find.text('OPEN_STANDALONE_LIST'));
        await tester.pumpAndSettle();
        expect(find.text('STANDALONE_LIST_votes'), findsOneWidget);
        // Bottom nav bar should not be rendered on standalone secondary screen.
        expect(find.text('首页'), findsNothing);
        expect(find.text('我的'), findsNothing);
        expect(find.byType(BackButton), findsOneWidget);

        // Pop back to Home.
        app.router.pop();
        await tester.pumpAndSettle();
        expect(app.shell().currentIndex, 0);
        expect(find.text('首页'), findsOneWidget);

        // 2. Switch to List -> open /vns -> push /quick-search -> pop twice.
        await tester.tap(find.text('列表'));
        await tester.pumpAndSettle();
        expect(app.shell().currentIndex, 2);

        await tester.tap(find.text('OPEN_BROWSE'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('PUSH_QUICK_SEARCH'));
        await tester.pumpAndSettle();
        expect(find.text('STANDALONE_SEARCH_BODY'), findsOneWidget);
        expect(find.text('首页'), findsNothing);

        app.router.pop();
        await tester.pumpAndSettle();
        app.router.pop();
        await tester.pumpAndSettle();
        expect(app.shell().currentIndex, 2);

        // 3. Verify tapping between Search and List and from Home works reliably.
        await tester.tap(find.text('搜索'));
        await tester.pumpAndSettle();
        expect(app.shell().currentIndex, 1);
        expect(find.text('PAGE_SEARCH'), findsOneWidget);

        await tester.tap(find.text('列表'));
        await tester.pumpAndSettle();
        expect(app.shell().currentIndex, 2);
        expect(find.text('PAGE_LIST'), findsOneWidget);

        await tester.tap(find.text('首页'));
        await tester.pumpAndSettle();
        expect(app.shell().currentIndex, 0);

        await tester.tap(find.text('搜索'));
        await tester.pumpAndSettle();
        expect(app.shell().currentIndex, 1);
        expect(find.text('PAGE_SEARCH'), findsOneWidget);

        // 4. Swipe between Search (1) and List (2), then tap back and forth.
        await tester.drag(find.byType(PageView), const Offset(-500, 0));
        await tester.pumpAndSettle();
        expect(app.shell().currentIndex, 2);

        await tester.tap(find.text('搜索'));
        await tester.pumpAndSettle();
        expect(app.shell().currentIndex, 1);

        await tester.tap(find.text('列表'));
        await tester.pumpAndSettle();
        expect(app.shell().currentIndex, 2);
      },
    );

    testWidgets(
      'tapping an intermediate tab mid-animation cancels the old jump and lands on the tapped tab',
      (tester) async {
        final app = await pumpShellApp(tester);

        // Start Home (0) -> tap Profile (3).
        await tester.tap(find.text('我的'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Mid-flight, redirect tap to Search (1).
        await tester.tap(find.text('搜索'));
        await tester.pumpAndSettle();

        expect(app.shell().currentIndex, 1);
        final pageView = tester.widget<PageView>(find.byType(PageView));
        expect(pageView.controller?.page, closeTo(1.0, 0.01));

        // Subsequent taps to List and back to Search keep working.
        await tester.tap(find.text('列表'));
        await tester.pumpAndSettle();
        expect(app.shell().currentIndex, 2);
        expect(pageView.controller?.page, closeTo(2.0, 0.01));
      },
    );
  });

  group('SilentPullToRefresh', () {
    testWidgets(
      'triggers onRefresh on top overscroll pull without rendering any RefreshIndicator spinner',
      (tester) async {
        var refreshCount = 0;
        final gate = Completer<void>();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SilentPullToRefresh(
                onRefresh: () async {
                  refreshCount++;
                  await gate.future;
                },
                child: ListView.builder(
                  physics: const ClampingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  itemCount: 30,
                  itemBuilder: (_, i) => ListTile(title: Text('Item $i')),
                ),
              ),
            ),
          ),
        );

        // No Material RefreshIndicator or RefreshProgressIndicator is present.
        expect(find.byType(RefreshIndicator), findsNothing);
        expect(find.byType(RefreshProgressIndicator), findsNothing);

        // Small pull below threshold should not trigger refresh.
        await tester.drag(find.byType(ListView), const Offset(0, 24));
        await tester.pumpAndSettle();
        expect(refreshCount, 0);

        // Full pull down from top triggers refresh silently on release.
        await tester.drag(find.byType(ListView), const Offset(0, 120));
        await tester.pump();
        expect(refreshCount, 1);
        expect(find.byType(RefreshProgressIndicator), findsNothing);

        // Another pull while refresh is still in-flight does not double-fire.
        await tester.drag(find.byType(ListView), const Offset(0, 120));
        await tester.pump();
        expect(refreshCount, 1);

        gate.complete();
        await tester.pumpAndSettle();
      },
    );
  });
}
