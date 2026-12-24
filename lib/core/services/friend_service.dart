import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/endpoints/list_endpoint.dart';
import '../api/endpoints/user_endpoint.dart';
import '../constants/app_constants.dart';
import '../models/list_entry.dart';
import '../models/user_info.dart';
import '../models/vn.dart';
import '../providers/auth_provider.dart';
import '../providers/cache_utils.dart';
import '../providers/endpoints_provider.dart';
import '../providers/prefs_provider.dart';
import 'friend_taste_analyzer.dart';
import 'local_list_service.dart';

/// A VNDB user followed locally as a friend (one-way follow, no backend).
class FollowedFriend {
  const FollowedFriend({
    required this.id,
    required this.username,
    this.alias,
    required this.addedAt,
    this.lengthvotes,
    this.lengthvotesSum,
    this.lastSyncedAt = 0,
    this.labels = const [],
    this.totalPublicCount = 0,
    this.isPrivateOrEmpty = false,
  });

  final String id;
  final String username;
  final String? alias;

  /// Unix milliseconds when the user followed this friend.
  final int addedAt;
  final int? lengthvotes;
  final int? lengthvotesSum;

  /// Unix milliseconds when this friend's public list was last synced.
  final int lastSyncedAt;

  /// Public label definitions with counts from `GET /ulist_labels`.
  final List<UlistLabelDef> labels;

  /// Number of public VN entries cached for this friend.
  final int totalPublicCount;

  /// True when the last sync succeeded but returned 0 public entries/labels.
  final bool isPrivateOrEmpty;

  bool get hasAlias => alias != null && alias!.trim().isNotEmpty;

  String get displayName =>
      hasAlias ? alias!.trim() : (username.isNotEmpty ? username : id);

  String get initial {
    final text = displayName.trim();
    if (text.isEmpty) return 'U';
    return text.substring(0, 1).toUpperCase();
  }

  FollowedFriend copyWith({
    String? username,
    String? alias,
    bool clearAlias = false,
    int? lengthvotes,
    int? lengthvotesSum,
    int? lastSyncedAt,
    List<UlistLabelDef>? labels,
    int? totalPublicCount,
    bool? isPrivateOrEmpty,
  }) {
    return FollowedFriend(
      id: id,
      username: username ?? this.username,
      alias: clearAlias ? null : (alias ?? this.alias),
      addedAt: addedAt,
      lengthvotes: lengthvotes ?? this.lengthvotes,
      lengthvotesSum: lengthvotesSum ?? this.lengthvotesSum,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      labels: labels ?? this.labels,
      totalPublicCount: totalPublicCount ?? this.totalPublicCount,
      isPrivateOrEmpty: isPrivateOrEmpty ?? this.isPrivateOrEmpty,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'username': username,
        if (alias != null && alias!.trim().isNotEmpty) 'alias': alias!.trim(),
        'addedAt': addedAt,
        if (lengthvotes != null) 'lengthvotes': lengthvotes,
        if (lengthvotesSum != null) 'lengthvotesSum': lengthvotesSum,
        'lastSyncedAt': lastSyncedAt,
        'totalPublicCount': totalPublicCount,
        'isPrivateOrEmpty': isPrivateOrEmpty,
        'labels': [
          for (final l in labels)
            {
              'id': l.id,
              'label': l.label,
              'private': l.private,
              'count': l.count,
            },
        ],
      };

  factory FollowedFriend.fromJson(Map<String, dynamic> json) {
    return FollowedFriend(
      id: json['id'] as String? ?? '',
      username: json['username'] as String? ?? '',
      alias: json['alias'] as String?,
      addedAt: json['addedAt'] as int? ?? 0,
      lengthvotes: json['lengthvotes'] as int?,
      lengthvotesSum: json['lengthvotesSum'] as int?,
      lastSyncedAt: json['lastSyncedAt'] as int? ?? 0,
      totalPublicCount: json['totalPublicCount'] as int? ?? 0,
      isPrivateOrEmpty: json['isPrivateOrEmpty'] as bool? ?? false,
      labels: (json['labels'] as List? ?? [])
          .whereType<Map>()
          .map((e) => UlistLabelDef.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }
}

/// Associates a followed friend with their list entry for a specific VN.
class FriendVnRecord {
  const FriendVnRecord({
    required this.friend,
    required this.entry,
  });

  final FollowedFriend friend;
  final UlistEntry entry;
}

/// One chronological activity item shown in the Friends Feed.
class FriendActivityItem {
  const FriendActivityItem({
    required this.friend,
    required this.entry,
    required this.kind,
    required this.timestampSeconds,
  });

  final FollowedFriend friend;
  final UlistEntry entry;
  final FriendActivityKind kind;
  final int timestampSeconds;
}

/// Immutable state for the lightweight friends subsystem.
class FriendsState {
  const FriendsState({
    this.friends = const [],
    this.cachedEntries = const {},
    this.syncingFriendIds = const {},
    this.isSyncingAll = false,
    this.lastSyncedAt = 0,
    this.cacheLoaded = false,
  });

  final List<FollowedFriend> friends;
  final Map<String, List<UlistEntry>> cachedEntries;
  final Set<String> syncingFriendIds;
  final bool isSyncingAll;
  final int lastSyncedAt;
  final bool cacheLoaded;

  bool isFollowing(String userId) => friends.any((f) => f.id == userId);

  FollowedFriend? findFriend(String userId) {
    for (final f in friends) {
      if (f.id == userId) return f;
    }
    return null;
  }

  List<UlistEntry> entriesForFriend(String userId) =>
      cachedEntries[userId] ?? const [];

  /// Entries currently marked Playing (`label=1`) for [userId].
  List<UlistEntry> playingFor(String userId) {
    final entries = cachedEntries[userId];
    if (entries == null || entries.isEmpty) return const [];
    final playing = entries
        .where((e) => e.labels.any((l) => l.id == AppConstants.labelPlaying))
        .toList()
      ..sort(
        (a, b) =>
            effectiveEntryTimestamp(b).compareTo(effectiveEntryTimestamp(a)),
      );
    return playing;
  }

  /// Most recently updated entry for [userId].
  UlistEntry? latestFor(String userId) {
    final entries = cachedEntries[userId];
    if (entries == null || entries.isEmpty) return null;
    UlistEntry? best;
    var bestTs = -1;
    for (final e in entries) {
      final ts = effectiveEntryTimestamp(e);
      if (best == null || ts > bestTs) {
        best = e;
        bestTs = ts;
      }
    }
    return best;
  }

  /// Average public vote (1.0 - 10.0) for [userId] from cached entries.
  double? averageVoteFor(String userId) {
    final entries = cachedEntries[userId];
    if (entries == null || entries.isEmpty) return null;
    var sum = 0;
    var count = 0;
    for (final e in entries) {
      if (e.vote != null && e.vote! > 0) {
        sum += e.vote!;
        count++;
      }
    }
    if (count == 0) return null;
    return (sum / count) / 10.0;
  }

  /// Returns all followed friends who have [vnId] in their cached public list.
  /// Purely local lookup — 0 network requests.
  List<FriendVnRecord> recordsForVn(String vnId) {
    if (friends.isEmpty || vnId.isEmpty) return const [];
    final records = <FriendVnRecord>[];
    for (final friend in friends) {
      final list = cachedEntries[friend.id];
      if (list == null || list.isEmpty) continue;
      for (final entry in list) {
        if (entry.id == vnId) {
          records.add(FriendVnRecord(friend: friend, entry: entry));
          break;
        }
      }
    }
    records.sort((a, b) {
      final voteCmp = (b.entry.vote ?? -1).compareTo(a.entry.vote ?? -1);
      if (voteCmp != 0) return voteCmp;
      return effectiveEntryTimestamp(b.entry)
          .compareTo(effectiveEntryTimestamp(a.entry));
    });
    return records;
  }

  /// Aggregates recent friend activity across all friends (or one [friendId]).
  List<FriendActivityItem> buildActivityFeed({
    String? friendId,
    FriendActivityFilter filter = FriendActivityFilter.all,
    int limit = 100,
  }) {
    final targetFriends = friendId == null
        ? friends
        : friends.where((f) => f.id == friendId).toList();
    if (targetFriends.isEmpty) return const [];

    final items = <FriendActivityItem>[];
    for (final friend in targetFriends) {
      final list = cachedEntries[friend.id];
      if (list == null || list.isEmpty) continue;
      for (final entry in list) {
        final matches = switch (filter) {
          FriendActivityFilter.all => true,
          FriendActivityFilter.playing =>
            entry.labels.any((l) => l.id == AppConstants.labelPlaying),
          FriendActivityFilter.finished =>
            entry.labels.any((l) => l.id == AppConstants.labelFinished),
          FriendActivityFilter.voted => entry.vote != null,
          FriendActivityFilter.notes =>
            entry.notes != null && entry.notes!.trim().isNotEmpty,
          FriendActivityFilter.wishlist =>
            entry.labels.any((l) => l.id == AppConstants.labelWishlist),
        };
        if (!matches) continue;
        items.add(
          FriendActivityItem(
            friend: friend,
            entry: entry,
            kind: inferActivityKind(entry),
            timestampSeconds: effectiveEntryTimestamp(entry),
          ),
        );
      }
    }

    items.sort((a, b) {
      final tsCmp = b.timestampSeconds.compareTo(a.timestampSeconds);
      if (tsCmp != 0) return tsCmp;
      return (b.entry.vote ?? -1).compareTo(a.entry.vote ?? -1);
    });

    if (items.length > limit) {
      return items.sublist(0, limit);
    }
    return items;
  }

  FriendsState copyWith({
    List<FollowedFriend>? friends,
    Map<String, List<UlistEntry>>? cachedEntries,
    Set<String>? syncingFriendIds,
    bool? isSyncingAll,
    int? lastSyncedAt,
    bool? cacheLoaded,
  }) {
    return FriendsState(
      friends: friends ?? this.friends,
      cachedEntries: cachedEntries ?? this.cachedEntries,
      syncingFriendIds: syncingFriendIds ?? this.syncingFriendIds,
      isSyncingAll: isSyncingAll ?? this.isSyncingAll,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      cacheLoaded: cacheLoaded ?? this.cacheLoaded,
    );
  }
}

/// Manages locally followed VNDB friends, their cached public lists, and
/// rate-limit-friendly background syncing (100% client-side).
class FriendService extends StateNotifier<FriendsState> {
  FriendService(
    this._userEndpoint,
    this._listEndpoint,
    this._prefs, {
    Future<File> Function()? cacheFileResolver,
    bool autoLoadCache = true,
  })  : _cacheFileResolver = cacheFileResolver ?? _defaultCacheFileResolver,
        super(_loadInitialRoster(_prefs)) {
    if (autoLoadCache) {
      Future.microtask(_loadEntriesCache);
    }
  }

  final UserEndpoint _userEndpoint;
  final ListEndpoint _listEndpoint;
  final SharedPreferences _prefs;
  final Future<File> Function() _cacheFileResolver;

  /// Cooldown between automatic full friend syncs to protect VNDB rate limits.
  static const Duration syncCooldown = Duration(minutes: 15);

  /// Cap cached pages per friend during background sync (5 * 100 = 500 entries)
  /// so following power users stays fast and within 200 req / 5 min.
  static const int maxCachedPagesPerFriend = 5;
  static const int pageSize = 100;

  final Map<String, Future<bool>> _inFlightPerFriend = {};
  Future<int>? _inFlightSyncAll;

  static Future<File> _defaultCacheFileResolver() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/friends_ulist_cache.json');
  }

  static FriendsState _loadInitialRoster(SharedPreferences prefs) {
    final raw = prefs.getString(AppConstants.followedFriendsKey);
    final lastSyncedAt = prefs.getInt(AppConstants.friendsLastSyncKey) ?? 0;
    var friends = <FollowedFriend>[];
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw) as List;
        friends = list
            .whereType<Map>()
            .map((e) => FollowedFriend.fromJson(Map<String, dynamic>.from(e)))
            .where((f) => f.id.isNotEmpty)
            .toList();
      } catch (_) {}
    }
    return FriendsState(
      friends: friends,
      lastSyncedAt: lastSyncedAt,
    );
  }

  Future<void> _loadEntriesCache() async {
    try {
      final file = await _cacheFileResolver();
      if (!await file.exists()) {
        if (mounted) state = state.copyWith(cacheLoaded: true);
        return;
      }
      final raw = await file.readAsString(encoding: utf8);
      if (raw.trim().isEmpty) {
        if (mounted) state = state.copyWith(cacheLoaded: true);
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        if (mounted) state = state.copyWith(cacheLoaded: true);
        return;
      }
      final byUser = decoded['byUser'];
      final nextCache = <String, List<UlistEntry>>{};
      if (byUser is Map) {
        final followedIds = state.friends.map((f) => f.id).toSet();
        byUser.forEach((key, value) {
          final uid = key.toString();
          if (!followedIds.contains(uid)) return;
          if (value is List) {
            nextCache[uid] = value
                .whereType<Map>()
                .map((e) => UlistEntry.fromJson(Map<String, dynamic>.from(e)))
                .where((e) => e.id.isNotEmpty)
                .toList();
          }
        });
      }
      if (!mounted) return;
      state = state.copyWith(
        cachedEntries: nextCache,
        cacheLoaded: true,
      );
    } catch (_) {
      if (mounted) state = state.copyWith(cacheLoaded: true);
    }
  }

  Future<void> _persistRoster() async {
    try {
      await _prefs.setString(
        AppConstants.followedFriendsKey,
        jsonEncode(state.friends.map((f) => f.toJson()).toList()),
      );
      await _prefs.setInt(AppConstants.friendsLastSyncKey, state.lastSyncedAt);
    } catch (_) {}
  }

  Future<void> _persistEntriesCache() async {
    try {
      final file = await _cacheFileResolver();
      await file.parent.create(recursive: true);
      final payload = <String, dynamic>{
        'schemaVersion': 1,
        'byUser': {
          for (final entry in state.cachedEntries.entries)
            entry.key: entry.value.map(_entryToCompactJson).toList(),
        },
      };
      await file.writeAsString(jsonEncode(payload), encoding: utf8);
    } catch (_) {}
  }

  bool isFollowing(String userId) => state.isFollowing(userId);

  /// Follows [user] locally (or updates their metadata if already followed)
  /// and starts syncing their public list in the background.
  Future<void> follow(
    UserRecord user, {
    String? alias,
    bool autoSync = true,
  }) async {
    final uid = user.id.trim().toLowerCase();
    if (uid.isEmpty) return;
    final cleanAlias =
        alias != null && alias.trim().isNotEmpty ? alias.trim() : null;

    final existingIdx = state.friends.indexWhere((f) => f.id == uid);
    final updatedFriends = List<FollowedFriend>.from(state.friends);
    if (existingIdx >= 0) {
      updatedFriends[existingIdx] = updatedFriends[existingIdx].copyWith(
        username: user.username.isNotEmpty
            ? user.username
            : updatedFriends[existingIdx].username,
        alias: cleanAlias,
        lengthvotes: user.lengthvotes,
        lengthvotesSum: user.lengthvotesSum,
      );
    } else {
      updatedFriends.insert(
        0,
        FollowedFriend(
          id: uid,
          username: user.username.isNotEmpty ? user.username : uid,
          alias: cleanAlias,
          addedAt: DateTime.now().millisecondsSinceEpoch,
          lengthvotes: user.lengthvotes,
          lengthvotesSum: user.lengthvotesSum,
        ),
      );
    }

    state = state.copyWith(friends: updatedFriends);
    await _persistRoster();

    if (autoSync) {
      // Fire-and-forget initial sync so the UI updates immediately.
      Future.microtask(() => syncFriend(uid, force: true));
    }
  }

  /// Unfollows [userId] and drops their local cached list entries.
  Future<void> unfollow(String userId) async {
    final uid = userId.trim().toLowerCase();
    if (!state.isFollowing(uid)) return;
    final nextFriends = state.friends.where((f) => f.id != uid).toList();
    final nextCache = Map<String, List<UlistEntry>>.from(state.cachedEntries)
      ..remove(uid);
    state = state.copyWith(
      friends: nextFriends,
      cachedEntries: nextCache,
    );
    await _persistRoster();
    await _persistEntriesCache();
  }

  /// Updates or clears the local nickname for a followed friend.
  Future<void> setAlias(String userId, String? alias) async {
    final uid = userId.trim().toLowerCase();
    final idx = state.friends.indexWhere((f) => f.id == uid);
    if (idx < 0) return;
    final clean = alias?.trim() ?? '';
    final updated = List<FollowedFriend>.from(state.friends);
    updated[idx] = clean.isEmpty
        ? updated[idx].copyWith(clearAlias: true)
        : updated[idx].copyWith(alias: clean);
    state = state.copyWith(friends: updated);
    await _persistRoster();
  }

  /// Absorbs fresh public list data loaded on [UserProfilePage] when [userId]
  /// is a followed friend, avoiding redundant network requests.
  Future<void> absorbProfileSnapshot(
    String userId, {
    UserRecord? user,
    List<UlistLabelDef>? labels,
    List<UlistEntry>? entries,
  }) async {
    final uid = userId.trim().toLowerCase();
    final idx = state.friends.indexWhere((f) => f.id == uid);
    if (idx < 0) return;

    final now = DateTime.now().millisecondsSinceEpoch;
    final current = state.friends[idx];
    final nextLabels = labels ?? current.labels;
    final nextEntries = entries ?? state.cachedEntries[uid];
    final nextCount = nextEntries?.length ?? current.totalPublicCount;
    final isPrivateOrEmpty = (nextEntries != null &&
        nextEntries.isEmpty &&
        nextLabels.every((l) => l.count == 0));

    final updatedFriends = List<FollowedFriend>.from(state.friends);
    updatedFriends[idx] = current.copyWith(
      username: (user != null && user.username.isNotEmpty)
          ? user.username
          : current.username,
      lengthvotes: user?.lengthvotes ?? current.lengthvotes,
      lengthvotesSum: user?.lengthvotesSum ?? current.lengthvotesSum,
      labels: nextLabels,
      totalPublicCount: nextCount,
      isPrivateOrEmpty: isPrivateOrEmpty,
      lastSyncedAt: entries != null ? now : current.lastSyncedAt,
    );

    final nextCache = Map<String, List<UlistEntry>>.from(state.cachedEntries);
    if (entries != null) {
      nextCache[uid] = entries;
    }

    state = state.copyWith(
      friends: updatedFriends,
      cachedEntries: nextCache,
    );
    await _persistRoster();
    if (entries != null) {
      await _persistEntriesCache();
    }
  }

  /// Syncs a single followed friend's user info, public labels, and public list.
  Future<bool> syncFriend(
    String userId, {
    bool force = false,
    UserRecord? prefetchedUser,
  }) {
    final uid = userId.trim().toLowerCase();
    final existing = _inFlightPerFriend[uid];
    if (existing != null) return existing;

    final future = _doSyncFriend(
      uid,
      force: force,
      prefetchedUser: prefetchedUser,
    );
    _inFlightPerFriend[uid] = future;
    future.whenComplete(() {
      if (identical(_inFlightPerFriend[uid], future)) {
        _inFlightPerFriend.remove(uid);
      }
    });
    return future;
  }

  Future<bool> _doSyncFriend(
    String uid, {
    required bool force,
    UserRecord? prefetchedUser,
  }) async {
    final friend = state.findFriend(uid);
    if (friend == null) return false;

    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force &&
        friend.lastSyncedAt > 0 &&
        now - friend.lastSyncedAt < syncCooldown.inMilliseconds &&
        state.cachedEntries.containsKey(uid)) {
      return false;
    }

    if (mounted) {
      state = state.copyWith(
        syncingFriendIds: {...state.syncingFriendIds, uid},
      );
    }

    try {
      final userRecord = prefetchedUser ??
          await _userEndpoint
              .get(uid, fields: UserEndpoint.defaultFields)
              .catchError((_) => null);

      List<UlistLabelDef> labels = friend.labels;
      try {
        labels = await _listEndpoint.getLabels(uid);
      } catch (_) {}

      final fetchedEntries = await fetchUserPublicListSnapshot(
        _listEndpoint,
        uid,
        maxPages: maxCachedPagesPerFriend,
        pageSize: pageSize,
      );

      if (!mounted) return false;
      final idx = state.friends.indexWhere((f) => f.id == uid);
      if (idx < 0) return false; // Unfollowed while syncing.

      final syncedAt = DateTime.now().millisecondsSinceEpoch;
      final isPrivateOrEmpty =
          fetchedEntries.isEmpty && labels.every((l) => l.count == 0);
      final updatedFriends = List<FollowedFriend>.from(state.friends);
      updatedFriends[idx] = updatedFriends[idx].copyWith(
        username: (userRecord != null && userRecord.username.isNotEmpty)
            ? userRecord.username
            : updatedFriends[idx].username,
        lengthvotes: userRecord?.lengthvotes ?? updatedFriends[idx].lengthvotes,
        lengthvotesSum:
            userRecord?.lengthvotesSum ?? updatedFriends[idx].lengthvotesSum,
        labels: labels,
        totalPublicCount: fetchedEntries.length,
        isPrivateOrEmpty: isPrivateOrEmpty,
        lastSyncedAt: syncedAt,
      );

      final nextCache = Map<String, List<UlistEntry>>.from(state.cachedEntries)
        ..[uid] = fetchedEntries;

      state = state.copyWith(
        friends: updatedFriends,
        cachedEntries: nextCache,
      );
      await _persistRoster();
      await _persistEntriesCache();
      return true;
    } catch (_) {
      return false;
    } finally {
      if (mounted) {
        final nextSyncing = Set<String>.from(state.syncingFriendIds)
          ..remove(uid);
        state = state.copyWith(syncingFriendIds: nextSyncing);
      }
    }
  }

  /// Syncs all followed friends using batched `GET /user` + throttled per-friend
  /// `POST /ulist` calls. Respects [syncCooldown] unless [force] is true.
  ///
  /// Returns the number of friends successfully synced.
  Future<int> syncAll({bool force = false}) {
    if (_inFlightSyncAll != null) return _inFlightSyncAll!;
    final future = _doSyncAll(force: force);
    _inFlightSyncAll = future;
    future.whenComplete(() {
      if (identical(_inFlightSyncAll, future)) {
        _inFlightSyncAll = null;
      }
    });
    return future;
  }

  Future<int> _doSyncAll({required bool force}) async {
    final roster = List<FollowedFriend>.from(state.friends);
    if (roster.isEmpty) return 0;

    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force &&
        state.lastSyncedAt > 0 &&
        now - state.lastSyncedAt < syncCooldown.inMilliseconds) {
      return 0;
    }

    if (mounted) {
      state = state.copyWith(isSyncingAll: true);
    }

    var syncedCount = 0;
    try {
      // Batch-fetch all user records in a single GET /user call.
      Map<String, UserRecord?> userMap = const {};
      try {
        userMap = await _userEndpoint.lookup(
          roster.map((f) => f.id).toList(),
          fields: UserEndpoint.defaultFields,
        );
      } catch (_) {}

      // Sync at most 2 friends concurrently to stay well under VNDB's
      // 1-second-per-minute execution budget.
      const concurrency = 2;
      for (var i = 0; i < roster.length; i += concurrency) {
        if (!mounted) break;
        final chunk = roster.sublist(
          i,
          (i + concurrency).clamp(0, roster.length),
        );
        final results = await Future.wait(
          chunk.map(
            (f) => syncFriend(
              f.id,
              force: force,
              prefetchedUser: userMap[f.id],
            ),
          ),
        );
        syncedCount += results.where((ok) => ok).length;
      }

      if (mounted) {
        state = state.copyWith(
          lastSyncedAt: DateTime.now().millisecondsSinceEpoch,
        );
        await _persistRoster();
      }
    } finally {
      if (mounted) {
        state = state.copyWith(isSyncingAll: false);
      }
    }
    return syncedCount;
  }

  /// Compact JSON serialization for persisting cached [UlistEntry] records.
  static Map<String, dynamic> _entryToCompactJson(UlistEntry e) {
    final vn = e.vn;
    return {
      'id': e.id,
      if (e.added != null) 'added': e.added,
      if (e.voted != null) 'voted': e.voted,
      if (e.lastmod != null) 'lastmod': e.lastmod,
      if (e.vote != null) 'vote': e.vote,
      if (e.started != null) 'started': e.started,
      if (e.finished != null) 'finished': e.finished,
      if (e.notes != null && e.notes!.isNotEmpty) 'notes': e.notes,
      'labels': [
        for (final l in e.labels) {'id': l.id, 'label': l.label},
      ],
      if (vn != null) 'vn': _vnToCompactJson(vn),
    };
  }

  static Map<String, dynamic> _vnToCompactJson(Vn vn) => {
        'id': vn.id,
        'title': vn.title,
        if (vn.alttitle != null) 'alttitle': vn.alttitle,
        'titles': [
          for (final t in vn.titles)
            {'lang': t.lang, 'title': t.title, 'main': t.main},
        ],
        if (vn.released != null) 'released': vn.released,
        if (vn.image != null)
          'image': {
            'id': vn.image!.id,
            if (vn.image!.url != null) 'url': vn.image!.url,
            if (vn.image!.thumbnail != null) 'thumbnail': vn.image!.thumbnail,
            if (vn.image!.thumbnailDims != null)
              'thumbnail_dims': vn.image!.thumbnailDims,
          },
        if (vn.rating != null) 'rating': vn.rating,
        'votecount': vn.votecount,
        'devstatus': vn.devstatus,
      };
}

/// Fetches up to [maxPages] of a user's public VN list ordered by `lastmod` desc.
Future<List<UlistEntry>> fetchUserPublicListSnapshot(
  ListEndpoint endpoint,
  String userId, {
  int maxPages = FriendService.maxCachedPagesPerFriend,
  int pageSize = FriendService.pageSize,
}) async {
  final all = <UlistEntry>[];
  final seen = <String>{};
  for (var page = 1; page <= maxPages; page++) {
    final res = await endpoint.getList(
      userId,
      sort: 'lastmod',
      reverse: true,
      page: page,
      results: pageSize,
    );
    for (final item in res.results) {
      if (item.id.isNotEmpty && seen.add(item.id)) {
        all.add(item);
      }
    }
    if (!res.more || res.results.isEmpty) break;
  }
  return all;
}

/// Primary provider for followed friends and their locally cached lists.
final friendServiceProvider =
    StateNotifierProvider<FriendService, FriendsState>((ref) {
  return FriendService(
    ref.watch(userEndpointProvider),
    ref.watch(listEndpointProvider),
    ref.watch(sharedPreferencesProvider),
  );
});

/// Zero-request lookup of followed friends who have [vnId] in their cached list.
final friendVnRecordsProvider =
    Provider.autoDispose.family<List<FriendVnRecord>, String>((ref, vnId) {
  return ref.watch(
    friendServiceProvider.select((s) => s.recordsForVn(vnId)),
  );
});

/// Fetches basic public info (`GET /user`) for an arbitrary VNDB user id.
final userRecordProvider =
    FutureProvider.autoDispose.family<UserRecord?, String>((ref, userId) {
  keepAliveFor(ref, const Duration(minutes: 10));
  return ref
      .watch(userEndpointProvider)
      .get(userId, fields: UserEndpoint.defaultFields);
});

/// Fetches public list labels (`GET /ulist_labels`) for an arbitrary VNDB user id.
final otherUserLabelsProvider = FutureProvider.autoDispose
    .family<List<UlistLabelDef>, String>((ref, userId) {
  keepAliveFor(ref, const Duration(minutes: 10));
  return ref.watch(listEndpointProvider).getLabels(userId);
});

/// Fetches (or reuses local friend cache for) an arbitrary user's recent public
/// list snapshot used for their Activity & Taste tabs.
final otherUserSnapshotProvider = FutureProvider.autoDispose
    .family<List<UlistEntry>, String>((ref, userId) async {
  keepAliveFor(ref, const Duration(minutes: 10));
  final uid = userId.trim().toLowerCase();
  final cached = ref.read(friendServiceProvider).entriesForFriend(uid);
  if (cached.isNotEmpty) {
    return cached;
  }
  final entries = await fetchUserPublicListSnapshot(
    ref.watch(listEndpointProvider),
    uid,
  );
  // If this user is followed, absorb the freshly fetched snapshot into cache.
  if (ref.read(friendServiceProvider).isFollowing(uid)) {
    Future.microtask(
      () => ref
          .read(friendServiceProvider.notifier)
          .absorbProfileSnapshot(uid, entries: entries),
    );
  }
  return entries;
});

/// Loads the current user's own list entries for client-side taste comparison.
/// Uses the local guest list when unauthenticated (0 network requests), or
/// fetches up to 5 pages of the authenticated user's list (cached 10 minutes).
final myTasteEntriesProvider =
    FutureProvider.autoDispose<List<UlistEntry>>((ref) async {
  keepAliveFor(ref, const Duration(minutes: 10));
  final authUserId = ref.watch(authNotifierProvider.select((s) => s.user?.id));
  if (authUserId == null || authUserId.isEmpty) {
    final local = ref.watch(localListServiceProvider);
    if (!local.loaded) {
      await ref.read(localListServiceProvider.notifier).ensureLoaded();
    }
    final latest = ref.read(localListServiceProvider);
    return latest.queryEntries(sort: 'vote', reverse: true);
  }
  return fetchUserPublicListSnapshot(
    ref.watch(listEndpointProvider),
    authUserId,
  );
});
