import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/endpoints/vn_endpoint.dart';
import '../constants/app_constants.dart';
import '../models/character.dart';
import '../models/list_entry.dart';
import '../models/query_result.dart';
import '../models/release.dart';
import '../models/staff.dart';
import '../models/vn.dart';
import '../services/local_list_service.dart';
import 'auth_provider.dart';
import 'cache_utils.dart';
import 'endpoints_provider.dart';
import 'prefs_provider.dart';

String _todayDateKey() {
  final now = DateTime.now();
  final y = now.year.toString();
  final m = now.month.toString().padLeft(2, '0');
  final d = now.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

/// Fetches a single VN by id.
final vnDetailProvider =
    FutureProvider.autoDispose.family<Vn, String>((ref, id) {
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return keepAliveOnSuccess(
    ref,
    const Duration(minutes: 5),
    () => ref.watch(vnEndpointProvider).getById(id, cancelToken: token),
  );
});

/// Computes the Bayesian rating rank of a VN: the number of VNs with a
/// higher rating plus one. Returns null when the VN has no rating.
final vnRatingRankProvider =
    FutureProvider.autoDispose.family<int?, String>((ref, vnId) async {
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return keepAliveOnSuccess(ref, const Duration(minutes: 5), () async {
    final vn = await ref.watch(vnDetailProvider(vnId).future);
    if (vn.rating == null) return null;
    final ratingInt = vn.rating!.round().clamp(10, 100);
    final result = await ref.watch(vnEndpointProvider).query(
          filters: ['rating', '>', ratingInt],
          fields: 'id',
          sort: 'id',
          results: 1,
          count: true,
          cancelToken: token,
        );
    return (result.count ?? 0) + 1;
  });
});

/// 当前用户在某 VN 上的列表记录：
/// - 已登录：从 VNDB API 读取
/// - 未登录（游客模式）：从本地访客列表读取（仅订阅该 VN 条目变化）
final userVnListEntryProvider =
    FutureProvider.autoDispose.family<UlistEntry?, String>((ref, vnId) async {
  final userId = ref.watch(authNotifierProvider.select((s) => s.user?.id));
  if (userId == null) {
    final slice = ref.watch(
      localListServiceProvider.select((s) => (s.loaded, s.entries[vnId])),
    );
    if (!slice.$1) {
      await ref.read(localListServiceProvider.notifier).ensureLoaded();
      return ref.read(localListServiceProvider).getUlistEntry(vnId);
    }
    return ref.read(localListServiceProvider).getUlistEntry(vnId);
  }
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return keepAliveOnSuccess(ref, const Duration(minutes: 5), () async {
    final result = await ref
        .watch(listEndpointProvider)
        .getEntry(userId, vnId, cancelToken: token);
    return result.results.isEmpty ? null : result.results.first;
  });
});

/// 今日生日的角色列表（按日缓存，同一自然日冷启动跳过重复请求）。
final todayBirthdaysProvider = StateNotifierProvider.autoDispose<
    SwrNotifier<List<Character>>, AsyncValue<List<Character>>>((ref) {
  keepAliveFor(ref, const Duration(minutes: 15));
  final prefs = ref.watch(sharedPreferencesProvider);
  final endpoint = ref.watch(characterEndpointProvider);
  return SwrNotifier<List<Character>>(
    prefs: prefs,
    cacheKey: AppConstants.cacheTodayBirthdaysKey,
    fetcher: () {
      final now = DateTime.now();
      return endpoint.byBirthdayRaw(now.month, now.day, results: 30);
    },
    parser: (json) => QueryResult.fromJson(json, Character.fromJson).results,
    shouldSkipInitialRefresh: (p) =>
        p.getString(AppConstants.cacheTodayBirthdaysDateKey) == _todayDateKey(),
    onCacheSaved: (p) {
      p.setString(AppConstants.cacheTodayBirthdaysDateKey, _todayDateKey());
    },
  );
});

/// Releases linked to a VN.
final releasesByVnProvider =
    FutureProvider.autoDispose.family<List<Release>, String>((ref, vnId) {
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return keepAliveOnSuccess(ref, const Duration(minutes: 5), () async {
    final result =
        await ref.watch(releaseEndpointProvider).byVn(vnId, cancelToken: token);
    return result.results;
  });
});

/// Characters linked to a VN.
final charactersByVnProvider =
    FutureProvider.autoDispose.family<List<Character>, String>((ref, vnId) {
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return keepAliveOnSuccess(ref, const Duration(minutes: 5), () async {
    final result = await ref
        .watch(characterEndpointProvider)
        .byVn(vnId, cancelToken: token);
    return result.results;
  });
});

/// VNs credited to a staff member (used on the staff detail page).
final vnsByStaffProvider =
    FutureProvider.autoDispose.family<List<StaffVn>, String>((ref, staffId) {
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return keepAliveOnSuccess(
    ref,
    const Duration(minutes: 5),
    () => ref.watch(vnEndpointProvider).byStaff(staffId, cancelToken: token),
  );
});

final charactersBySeiyuuProvider =
    FutureProvider.autoDispose.family<List<Character>, String>((ref, staffId) {
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return keepAliveOnSuccess(ref, const Duration(minutes: 5), () async {
    final result = await ref
        .watch(characterEndpointProvider)
        .bySeiyuu(staffId, cancelToken: token);
    return result.results;
  });
});

final voiceActorsByCharacterProvider = FutureProvider.autoDispose
    .family<List<VnVaStaff>, String>((ref, characterId) {
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return keepAliveOnSuccess(
    ref,
    const Duration(minutes: 5),
    () => ref
        .watch(vnEndpointProvider)
        .voiceActorsByCharacter(characterId, cancelToken: token),
  );
});

/// The labels available to the current user (SWR cached per user).
final userLabelsProvider = StateNotifierProvider.autoDispose<
    SwrNotifier<List<UlistLabelDef>>, AsyncValue<List<UlistLabelDef>>>((ref) {
  keepAliveFor(ref, const Duration(minutes: 10));
  final prefs = ref.watch(sharedPreferencesProvider);
  final userId = ref.watch(authNotifierProvider.select((s) => s.user?.id));
  final endpoint = ref.watch(listEndpointProvider);

  if (userId == null) {
    final localLabels = ref.watch(
      localListServiceProvider.select((s) => s.labelDefsWithCounts),
    );
    return SwrNotifier<List<UlistLabelDef>>(
      prefs: prefs,
      cacheKey: '${AppConstants.cacheUserLabelsPrefix}guest',
      initialData: localLabels,
      fetcher: () async => const <String, dynamic>{'labels': []},
      parser: (_) => localLabels,
      shouldSkipInitialRefresh: (_) => true,
    );
  }

  return SwrNotifier<List<UlistLabelDef>>(
    prefs: prefs,
    cacheKey: '${AppConstants.cacheUserLabelsPrefix}$userId',
    staleAfter: const Duration(minutes: 10),
    fetcher: () => endpoint.getLabelsRaw(userId),
    parser: (json) => (json['labels'] as List? ?? [])
        .map((e) => UlistLabelDef.fromJson(e as Map<String, dynamic>))
        .toList(),
  );
});

/// Total number of entries in the current user's VN list (all labels).
final userListTotalCountProvider =
    FutureProvider.autoDispose<int?>((ref) async {
  final userId = ref.watch(authNotifierProvider.select((s) => s.user?.id));
  if (userId == null) {
    final slice = ref.watch(
      localListServiceProvider.select((s) => (s.loaded, s.totalCount)),
    );
    if (!slice.$1) {
      await ref.read(localListServiceProvider.notifier).ensureLoaded();
      return ref.read(localListServiceProvider).totalCount;
    }
    return slice.$2;
  }
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return keepAliveOnSuccess(ref, const Duration(minutes: 10), () async {
    try {
      return await ref
          .watch(listEndpointProvider)
          .getCount(userId, cancelToken: token);
    } catch (_) {
      return null;
    }
  });
});

/// Fetches the current user's list with an optional label filter.
final userListProvider = FutureProvider.autoDispose
    .family<QueryResult<UlistEntry>, UserListQuery>((ref, query) {
  final userId = ref.watch(authNotifierProvider.select((s) => s.user?.id));
  if (userId == null) {
    throw StateError('Not authenticated');
  }
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return ref.watch(listEndpointProvider).getList(
        userId,
        labelId: query.labelId,
        sort: query.sort,
        reverse: query.reverse,
        page: query.page,
        results: query.results,
        cancelToken: token,
      );
});

/// Parameters for [userListProvider].
class UserListQuery {
  const UserListQuery({
    this.labelId,
    this.sort = 'vote',
    this.reverse = true,
    this.page = 1,
    this.results = 50,
  });

  final int? labelId;
  final String sort;
  final bool reverse;
  final int page;
  final int results;

  @override
  bool operator ==(Object other) =>
      other is UserListQuery &&
      other.labelId == labelId &&
      other.sort == sort &&
      other.reverse == reverse &&
      other.page == page &&
      other.results == results;

  @override
  int get hashCode => Object.hash(labelId, sort, reverse, page, results);
}

/// Generic paginated VN search provider for the search page.
final vnSearchProvider = FutureProvider.autoDispose
    .family<QueryResult<Vn>, VnSearchQuery>((ref, query) {
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return ref.watch(vnEndpointProvider).query(
        filters: query.filters,
        fields: VnEndpoint.listFields,
        sort: query.sort,
        reverse: query.reverse,
        results: query.results,
        page: query.page,
        compactFilters: query.compactFilters,
        normalizedFilters: query.normalizedFilters,
        cancelToken: token,
      );
});

class VnSearchQuery {
  VnSearchQuery({
    this.filters,
    this.sort = 'searchrank',
    this.reverse = false,
    this.results = 20,
    this.page = 1,
    this.compactFilters = false,
    this.normalizedFilters = false,
  }) : _filtersKey = filters == null ? null : jsonEncode(filters);

  final Object? filters;
  final String? _filtersKey;
  final String sort;
  final bool reverse;
  final int results;
  final int page;
  final bool compactFilters;
  final bool normalizedFilters;

  @override
  bool operator ==(Object other) =>
      other is VnSearchQuery &&
      other.sort == sort &&
      other.reverse == reverse &&
      other.results == results &&
      other.page == page &&
      other.compactFilters == compactFilters &&
      other.normalizedFilters == normalizedFilters &&
      other._filtersKey == _filtersKey;

  @override
  int get hashCode => Object.hash(
        _filtersKey,
        sort,
        reverse,
        results,
        page,
        compactFilters,
        normalizedFilters,
      );
}
