import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../constants/app_constants.dart';
import '../providers/auth_provider.dart';
import '../providers/theme_provider.dart';
import '../services/cross_search_webview_injector.dart';
import '../../features/about/about_page.dart';
import '../../features/follows/follow_list_page.dart';
import '../../features/friends/friends_page.dart';
import '../../features/friends/user_profile_page.dart';
import '../../features/characters/character_detail_page.dart';
import '../../features/characters/character_list_page.dart';
import '../../features/history/browsing_history_page.dart';
import '../../features/home/home_page.dart';
import '../../features/lists/list_import_export_page.dart';
import '../../features/lists/user_list_page.dart';
import '../../features/login/login_page.dart';
import '../../features/notifications/notifications_page.dart';
import '../../features/random/random_page.dart';
import '../../features/producers/producer_detail_page.dart';
import '../../features/producers/producer_list_page.dart';
import '../../features/quotes/quotes_page.dart';
import '../../features/releases/release_detail_page.dart';
import '../../features/releases/release_list_page.dart';
import '../../features/reviews/latest_reviews_page.dart';
import '../../features/search/image_search_page.dart';
import '../../features/search/search_page.dart';
import '../../features/settings/settings_page.dart';
import '../../features/staff/staff_detail_page.dart';
import '../../features/staff/staff_list_page.dart';
import '../../features/tags/tag_detail_page.dart';
import '../../features/tags/tag_list_page.dart';
import '../../features/traits/trait_detail_page.dart';
import '../../features/traits/trait_list_page.dart';
import '../../features/users/user_search_page.dart';
import '../../features/vn_browse/vn_browse_page.dart';
import '../../core/models/list_entry.dart';
import '../../features/vn_detail/length_votes_view_page.dart';
import '../../features/vn_detail/vn_all_votes_page.dart';
import '../../features/vn_detail/vn_detail_page.dart';
import '../../features/webview/webview_page.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>();
final _shellNavigatorHome = GlobalKey<NavigatorState>();
final _shellNavigatorSearch = GlobalKey<NavigatorState>();
final _shellNavigatorList = GlobalKey<NavigatorState>();
final _shellNavigatorProfile = GlobalKey<NavigatorState>();

/// Routes that previously required authentication; left empty so list,
/// profile, and settings remain accessible without login interception.
const _protectedPrefixes = <String>[];

/// Notifies [GoRouter] to re-evaluate `redirect` when auth changes without
/// recreating the router instance.
class _RouterRefreshNotifier extends ChangeNotifier {
  void notify() => notifyListeners();
}

/// The application router.
final appRouterProvider = Provider<GoRouter>((ref) {
  final startupPage = ref.read(themeNotifierProvider).startupPage;
  final refreshNotifier = _RouterRefreshNotifier();

  ref.listen<AuthState>(authNotifierProvider, (prev, next) {
    if (prev?.isAuthenticated != next.isAuthenticated ||
        prev?.status != next.status) {
      refreshNotifier.notify();
    }
  });

  final router = GoRouter(
    navigatorKey: rootNavigatorKey,
    refreshListenable: refreshNotifier,
    initialLocation: switch (startupPage) {
      StartupPage.search => '/search',
      StartupPage.list => '/list',
      StartupPage.profile => '/profile',
      StartupPage.home => '/home',
    },
    redirect: (context, state) {
      final auth = ref.read(authNotifierProvider);
      final loggedIn = auth.isAuthenticated;
      final goingToLogin = state.matchedLocation == '/login';
      final isProtected =
          _protectedPrefixes.any((p) => state.matchedLocation.startsWith(p));

      if (isProtected && !loggedIn) {
        return '/login?from=${state.matchedLocation}';
      }
      if (goingToLogin && loggedIn) {
        return '/home';
      }
      return null;
    },
    routes: [
      GoRoute(
        path: '/login',
        builder: (context, state) => LoginPage(),
      ),
      StatefulShellRoute(
        builder: (context, state, navigationShell) =>
            HomeShell(navigationShell: navigationShell),
        navigatorContainerBuilder: (context, navigationShell, children) =>
            HomeBranchPageContainer(
          navigationShell: navigationShell,
          children: children,
        ),
        branches: [
          StatefulShellBranch(
            navigatorKey: _shellNavigatorHome,
            routes: [
              GoRoute(
                path: '/home',
                builder: (context, state) => const HomePage(),
              ),
            ],
          ),
          StatefulShellBranch(
            navigatorKey: _shellNavigatorSearch,
            routes: [
              GoRoute(
                path: '/search',
                builder: (context, state) {
                  final devId = state.uri.queryParameters['developerId'];
                  final devName = state.uri.queryParameters['developerName'];
                  final q = state.uri.queryParameters['q'];
                  return SearchPage(
                    initialTarget: SearchTarget.vn,
                    initialDeveloperId: devId,
                    initialDeveloperName: devName,
                    initialQuery: q,
                  );
                },
              ),
            ],
          ),
          StatefulShellBranch(
            navigatorKey: _shellNavigatorList,
            routes: [
              GoRoute(
                path: '/list',
                builder: (context, state) {
                  final tab = state.uri.queryParameters['tab'];
                  return UserListPage(initialTab: tab);
                },
              ),
            ],
          ),
          StatefulShellBranch(
            navigatorKey: _shellNavigatorProfile,
            routes: [
              GoRoute(
                path: '/profile',
                builder: (context, state) => const ProfilePage(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/my-list',
        builder: (context, state) {
          final tab = state.uri.queryParameters['tab'];
          return UserListPage(initialTab: tab, standalone: true);
        },
      ),
      GoRoute(
        path: '/quick-search',
        builder: (context, state) {
          final devId = state.uri.queryParameters['developerId'];
          final devName = state.uri.queryParameters['developerName'];
          final q = state.uri.queryParameters['q'];
          return SearchPage(
            initialTarget: SearchTarget.vn,
            initialDeveloperId: devId,
            initialDeveloperName: devName,
            initialQuery: q,
            standalone: true,
          );
        },
      ),
      GoRoute(
        path: '/image-search',
        builder: (context, state) => const ImageSearchPage(),
      ),
      GoRoute(
        path: '/vns',
        builder: (context, state) {
          final sort = state.uri.queryParameters['sort'];
          final reverseParam = state.uri.queryParameters['reverse'];
          final reverse = reverseParam == null
              ? null
              : (reverseParam == 'true' || reverseParam == '1');
          return VnBrowsePage(
            initialSort: sort,
            initialReverse: reverse,
          );
        },
      ),
      GoRoute(
        path: '/vn/:id',
        builder: (context, state) => VnDetailPage(
          id: state.pathParameters['id']!,
          initialListEntry:
              state.extra is UlistEntry ? state.extra as UlistEntry : null,
        ),
      ),
      GoRoute(
        path: '/vn/:id/lengthvotes',
        builder: (context, state) => LengthVotesViewPage(
          vnId: state.pathParameters['id']!,
          vnTitle: state.uri.queryParameters['title'],
        ),
      ),
      GoRoute(
        path: '/vn/:id/votes',
        builder: (context, state) => VnAllVotesPage(
          vnId: state.pathParameters['id']!,
          vnTitle: state.uri.queryParameters['title'],
        ),
      ),
      GoRoute(
        path: '/release/:id',
        builder: (context, state) =>
            ReleaseDetailPage(id: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/character/:id',
        builder: (context, state) =>
            CharacterDetailPage(id: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/staff/:id',
        builder: (context, state) =>
            StaffDetailPage(id: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/producer/:id',
        builder: (context, state) =>
            ProducerDetailPage(id: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/tag/:id',
        builder: (context, state) =>
            TagDetailPage(id: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/tags',
        builder: (context, state) => const TagListPage(),
      ),
      GoRoute(
        path: '/releases',
        builder: (context, state) => ReleaseListPage(
          initialUpcoming: state.uri.queryParameters['filter'] == 'upcoming',
        ),
      ),
      GoRoute(
        path: '/reviews',
        builder: (context, state) => const LatestReviewsPage(),
      ),
      GoRoute(
        path: '/producers',
        builder: (context, state) => const ProducerListPage(),
      ),
      GoRoute(
        path: '/staff',
        builder: (context, state) => const StaffListPage(),
      ),
      GoRoute(
        path: '/characters',
        builder: (context, state) => const CharacterListPage(),
      ),
      GoRoute(
        path: '/users',
        builder: (context, state) => const UserSearchPage(),
      ),
      GoRoute(
        path: '/trait/:id',
        builder: (context, state) =>
            TraitDetailPage(id: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/traits',
        builder: (context, state) => const TraitListPage(),
      ),
      GoRoute(
        path: '/quotes',
        builder: (context, state) => const QuotesPage(),
      ),
      GoRoute(
        path: '/user/:id',
        builder: (context, state) => UserProfilePage(
          userId: state.pathParameters['id']!,
        ),
      ),
      GoRoute(
        path: '/friends',
        builder: (context, state) => FriendsPage(
          initialTab: state.uri.queryParameters['tab'] == 'feed' ? 1 : 0,
        ),
      ),
      GoRoute(
        path: '/settings',
        builder: (context, state) => const SettingsPage(),
      ),
      GoRoute(
        path: '/about',
        builder: (context, state) => const AboutPage(),
      ),
      GoRoute(
        path: '/notifications',
        builder: (context, state) => const NotificationsPage(),
      ),
      GoRoute(
        path: '/followed-producers',
        builder: (context, state) => const FollowListPage(),
      ),
      GoRoute(
        path: '/history',
        builder: (context, state) => const BrowsingHistoryPage(),
      ),
      GoRoute(
        path: '/list-backup',
        builder: (context, state) => const ListImportExportPage(),
      ),
      GoRoute(
        path: '/random',
        builder: (context, state) => const RandomPage(),
      ),
      GoRoute(
        path: '/webview',
        builder: (context, state) {
          final url = state.uri.queryParameters['url'] ?? AppConstants.siteBaseUrl;
          final title = state.uri.queryParameters['title'];
          final crossConfig = state.extra is CrossSearchWebViewConfig
              ? state.extra as CrossSearchWebViewConfig
              : null;
          return WebViewPage(
            url: url,
            title: title,
            crossSearchConfig: crossConfig,
          );
        },
      ),
    ],
    errorBuilder: (context, state) => Scaffold(
      appBar: AppBar(title: const Text('页面未找到')),
      body: Center(child: Text(state.error?.toString() ?? '404')),
    ),
  );

  ref.onDispose(() {
    refreshNotifier.dispose();
    router.dispose();
  });

  return router;
});

/// Convenience helper: navigate to the in-app WebView.
void openWebView(BuildContext context, String url, {String? title}) {
  final encoded = Uri.encodeComponent(url);
  final t = title == null ? '' : '&title=${Uri.encodeComponent(title)}';
  context.push('/webview?url=$encoded$t');
}

/// Convenience helper for opening a user profile webview.
void openUserProfile(BuildContext context, String userId) {
  openWebView(context, 'https://vndb.org/$userId', title: 'User');
}
