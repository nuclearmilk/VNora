import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/endpoints/list_endpoint.dart';
import '../api/endpoints/user_endpoint.dart';
import '../api/vndb_client.dart';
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

/// Result summary returned after importing a local friends JSON backup.
class FriendBackupImportResult {
  const FriendBackupImportResult({
    required this.added,
    required this.updated,
    required this.skipped,
  });

  final int added;
  final int updated;
  final int skipped;
}

/// Precomputed single-pass summary stats for a followed friend card.
class FriendRosterSummary {
  const FriendRosterSummary({
    this.playing = const [],
    this.latest,
    this.averageVote,
  });

  final List<UlistEntry> playing;
  final UlistEntry? latest;
  final double? averageVote;
}

/// A notification about a new or updated public list activity from a followed friend.
class FriendActivityNotification {
  const FriendActivityNotification({
    required this.id,
    required this.friendId,
    required this.friendName,
    required this.vnId,
    required this.vnTitle,
    required this.kind,
    this.vote,
    this.notes,
    this.activityAt = 0,
    this.createdAt = 0,
    this.read = false,
  });

  final String id;
  final String friendId;
  final String friendName;
  final String vnId;
  final String vnTitle;
  final FriendActivityKind kind;

  /// Vote on VNDB's 10-100 scale, if present.
  final int? vote;

  /// Short note excerpt, if present.
  final String? notes;

  /// Activity timestamp in Unix milliseconds (from VNDB entry lastmod/voted/added).
  final int activityAt;

  /// Detection timestamp in Unix milliseconds.
  final int createdAt;
  final bool read;

  FriendActivityNotification copyWith({
    String? friendName,
    bool? read,
  }) {
    return FriendActivityNotification(
      id: id,
      friendId: friendId,
      friendName: friendName ?? this.friendName,
      vnId: vnId,
      vnTitle: vnTitle,
      kind: kind,
      vote: vote,
      notes: notes,
      activityAt: activityAt,
      createdAt: createdAt,
      read: read ?? this.read,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'friendId': friendId,
        'friendName': friendName,
        'vnId': vnId,
        'vnTitle': vnTitle,
        'kind': kind.name,
        if (vote != null) 'vote': vote,
        if (notes != null && notes!.trim().isNotEmpty) 'notes': notes!.trim(),
        'activityAt': activityAt,
        'createdAt': createdAt,
        'read': read,
      };

  static FriendActivityKind _parseKind(String? raw) {
    for (final k in FriendActivityKind.values) {
      if (k.name == raw) return k;
    }
    return FriendActivityKind.updated;
  }

  factory FriendActivityNotification.fromJson(Map<String, dynamic> json) {
    return FriendActivityNotification(
      id: json['id'] as String? ?? '',
      friendId: json['friendId'] as String? ?? '',
      friendName: json['friendName'] as String? ?? '',
      vnId: json['vnId'] as String? ?? '',
      vnTitle: json['vnTitle'] as String? ?? '',
      kind: _parseKind(json['kind'] as String?),
      vote: (json['vote'] as num?)?.toInt(),
      notes: json['notes'] as String?,
      activityAt: (json['activityAt'] as num?)?.toInt() ?? 0,
      createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      read: json['read'] as bool? ?? false,
    );
  }
}

/// Immutable state for the lightweight friends subsystem.
class FriendsState {
  FriendsState({
    this.friends = const [],
    this.cachedEntries = const {},
    this.notifications = const [],
    this.syncingFriendIds = const {},
    this.isSyncingAll = false,
    this.lastSyncedAt = 0,
    this.cacheLoaded = false,
    Map<String, List<FriendVnRecord>>? vnIndex,
    Map<String, FriendRosterSummary>? rosterSummaries,
  })  : _vnIndex = vnIndex,
        _rosterSummaries = rosterSummaries;

  final List<FollowedFriend> friends;
  final Map<String, List<UlistEntry>> cachedEntries;
  final List<FriendActivityNotification> notifications;
  final Set<String> syncingFriendIds;
  final bool isSyncingAll;
  final int lastSyncedAt;
  final bool cacheLoaded;

  bool get hasUnreadNotifications => notifications.any((n) => !n.read);
  int get unreadNotificationCount =>
      notifications.where((n) => !n.read).length;

  Map<String, List<FriendVnRecord>>? _vnIndex;
  Map<String, FriendRosterSummary>? _rosterSummaries;

  bool isFollowing(String userId) => friends.any((f) => f.id == userId);

  FollowedFriend? findFriend(String userId) {
    for (final f in friends) {
      if (f.id == userId) return f;
    }
    return null;
  }

  List<UlistEntry> entriesForFriend(String userId) =>
      cachedEntries[userId] ?? const [];

  FriendRosterSummary summaryFor(String userId) {
    final map = _rosterSummaries ??= _buildRosterSummaries();
    return map[userId] ?? const FriendRosterSummary();
  }

  Map<String, FriendRosterSummary> _buildRosterSummaries() {
    final result = <String, FriendRosterSummary>{};
    for (final entry in cachedEntries.entries) {
      final list = entry.value;
      if (list.isEmpty) continue;
      final playing = <UlistEntry>[];
      UlistEntry? latest;
      var bestTs = -1;
      var voteSum = 0;
      var voteCount = 0;
      for (final e in list) {
        final ts = effectiveEntryTimestamp(e);
        if (latest == null || ts > bestTs) {
          latest = e;
          bestTs = ts;
        }
        if (e.vote != null && e.vote! > 0) {
          voteSum += e.vote!;
          voteCount++;
        }
        for (final l in e.labels) {
          if (l.id == AppConstants.labelPlaying) {
            playing.add(e);
            break;
          }
        }
      }
      if (playing.length > 1) {
        playing.sort(
          (a, b) =>
              effectiveEntryTimestamp(b).compareTo(effectiveEntryTimestamp(a)),
        );
      }
      result[entry.key] = FriendRosterSummary(
        playing: playing.isEmpty ? const [] : List.unmodifiable(playing),
        latest: latest,
        averageVote: voteCount > 0 ? (voteSum / voteCount) / 10.0 : null,
      );
    }
    return result;
  }

  List<UlistEntry> playingFor(String userId) => summaryFor(userId).playing;

  UlistEntry? latestFor(String userId) => summaryFor(userId).latest;

  double? averageVoteFor(String userId) => summaryFor(userId).averageVote;

  Map<String, List<FriendVnRecord>> _buildVnIndex() {
    if (friends.isEmpty || cachedEntries.isEmpty) return const {};
    final temp = <String, List<FriendVnRecord>>{};
    for (final friend in friends) {
      final list = cachedEntries[friend.id];
      if (list == null || list.isEmpty) continue;
      final seenForFriend = <String>{};
      for (final entry in list) {
        if (entry.id.isEmpty || !seenForFriend.add(entry.id)) continue;
        (temp[entry.id] ??= <FriendVnRecord>[]).add(
          FriendVnRecord(friend: friend, entry: entry),
        );
      }
    }
    for (final records in temp.values) {
      if (records.length > 1) {
        records.sort((a, b) {
          final voteCmp = (b.entry.vote ?? -1).compareTo(a.entry.vote ?? -1);
          if (voteCmp != 0) return voteCmp;
          return effectiveEntryTimestamp(b.entry)
              .compareTo(effectiveEntryTimestamp(a.entry));
        });
      }
    }
    return temp.map((k, v) => MapEntry(k, List<FriendVnRecord>.unmodifiable(v)));
  }

  /// O(1) lookup of followed friends who have [vnId] in their cached list.
  /// Returns an identity-stable immutable list so Riverpod `.select()` short-circuits.
  List<FriendVnRecord> recordsForVn(String vnId) {
    if (friends.isEmpty || vnId.isEmpty) return const [];
    final idx = _vnIndex ??= _buildVnIndex();
    return idx[vnId] ?? const [];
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

    final candidates = <({FollowedFriend friend, UlistEntry entry, int ts})>[];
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
        candidates.add((
          friend: friend,
          entry: entry,
          ts: effectiveEntryTimestamp(entry),
        ));
      }
    }

    candidates.sort((a, b) {
      final tsCmp = b.ts.compareTo(a.ts);
      if (tsCmp != 0) return tsCmp;
      return (b.entry.vote ?? -1).compareTo(a.entry.vote ?? -1);
    });

    final takeCount = candidates.length > limit ? limit : candidates.length;
    return [
      for (var i = 0; i < takeCount; i++)
        FriendActivityItem(
          friend: candidates[i].friend,
          entry: candidates[i].entry,
          kind: inferActivityKind(candidates[i].entry),
          timestampSeconds: candidates[i].ts,
        ),
    ];
  }

  FriendsState copyWith({
    List<FollowedFriend>? friends,
    Map<String, List<UlistEntry>>? cachedEntries,
    List<FriendActivityNotification>? notifications,
    Set<String>? syncingFriendIds,
    bool? isSyncingAll,
    int? lastSyncedAt,
    bool? cacheLoaded,
  }) {
    final dataChanged = friends != null || cachedEntries != null;
    final entriesChanged = cachedEntries != null;
    return FriendsState(
      friends: friends ?? this.friends,
      cachedEntries: cachedEntries ?? this.cachedEntries,
      notifications: notifications ?? this.notifications,
      syncingFriendIds: syncingFriendIds ?? this.syncingFriendIds,
      isSyncingAll: isSyncingAll ?? this.isSyncingAll,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      cacheLoaded: cacheLoaded ?? this.cacheLoaded,
      vnIndex: dataChanged ? null : _vnIndex,
      rosterSummaries: entriesChanged ? null : _rosterSummaries,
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
  })  : _customCacheFileResolver = cacheFileResolver,
        _cacheFileResolver = cacheFileResolver ?? _defaultCacheFileResolver,
        super(_loadInitialRoster(_prefs)) {
    _loadFuture = autoLoadCache
        ? Future.microtask(_loadEntriesCache)
        : Future<void>.value();
  }

  final UserEndpoint _userEndpoint;
  final ListEndpoint _listEndpoint;
  final SharedPreferences _prefs;
  final Future<File> Function()? _customCacheFileResolver;
  final Future<File> Function() _cacheFileResolver;
  late final Future<void> _loadFuture;
  Future<void> _writeChain = Future<void>.value();

  /// Awaits initial disk cache hydration so callers opened right after startup
  /// reuse cached friend snapshots instead of hitting the network.
  Future<void> ensureCacheLoaded() => _loadFuture;

  /// Cooldown between automatic full friend syncs to protect VNDB rate limits.
  static const Duration syncCooldown = Duration(minutes: 15);

  /// Cap cached pages per friend during background sync (5 * 100 = 500 entries)
  /// so following power users stays fast and within 200 req / 5 min.
  static const int maxCachedPagesPerFriend = 5;
  static const int pageSize = 100;
  static const int _maxNotifications = 150;
  static const int _maxNotificationsPerFriendPerSync = 10;

  final Map<String, Future<bool>> _inFlightPerFriend = {};
  Future<int>? _inFlightSyncAll;

  static Future<File> _defaultCacheFileResolver() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/friends_ulist_cache.json');
  }

  static Future<Directory> _defaultShardDir() async {
    final dir = await getApplicationDocumentsDirectory();
    return Directory('${dir.path}${Platform.pathSeparator}friends_cache');
  }

  static FriendsState _loadInitialRoster(SharedPreferences prefs) {
    final raw = SwrFileStore.readSync(AppConstants.followedFriendsKey, prefs);
    final notifRaw =
        SwrFileStore.readSync(AppConstants.friendNotificationsKey, prefs);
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
    var notifications = <FriendActivityNotification>[];
    if (notifRaw != null && notifRaw.isNotEmpty) {
      try {
        final list = jsonDecode(notifRaw) as List;
        notifications = list
            .whereType<Map>()
            .map(
              (e) => FriendActivityNotification.fromJson(
                Map<String, dynamic>.from(e),
              ),
            )
            .where((n) => n.id.isNotEmpty && n.vnId.isNotEmpty)
            .toList();
      } catch (_) {}
    }
    return FriendsState(
      friends: friends,
      notifications: notifications,
      lastSyncedAt: lastSyncedAt,
    );
  }

  static Map<String, List<UlistEntry>> _decodeMonolithicCache(
    ({String raw, Set<String> followedIds}) args,
  ) {
    final decoded = jsonDecode(args.raw);
    if (decoded is! Map) return const {};
    final byUser = decoded['byUser'];
    final nextCache = <String, List<UlistEntry>>{};
    if (byUser is Map) {
      byUser.forEach((key, value) {
        final uid = key.toString();
        if (!args.followedIds.contains(uid)) return;
        if (value is List) {
          nextCache[uid] = value
              .whereType<Map>()
              .map((e) => UlistEntry.fromJson(Map<String, dynamic>.from(e)))
              .where((e) => e.id.isNotEmpty)
              .toList();
        }
      });
    }
    return nextCache;
  }

  static List<UlistEntry> _decodeSingleShard(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return decoded
        .whereType<Map>()
        .map((e) => UlistEntry.fromJson(Map<String, dynamic>.from(e)))
        .where((e) => e.id.isNotEmpty)
        .toList();
  }

  static Future<List<UlistEntry>> _decodeSingleShardOffMain(String raw) {
    if (raw.length <= 32768) {
      return Future<List<UlistEntry>>.value(_decodeSingleShard(raw));
    }
    return Isolate.run(() => _decodeSingleShard(raw));
  }

  static Future<Map<String, List<UlistEntry>>> _decodeMonolithicCacheOffMain(
    String raw,
    Set<String> followedIds,
  ) {
    final args = (raw: raw, followedIds: followedIds);
    if (raw.length <= 32768) {
      return Future<Map<String, List<UlistEntry>>>.value(
        _decodeMonolithicCache(args),
      );
    }
    return Isolate.run(() => _decodeMonolithicCache(args));
  }

  static Future<String> _encodeJsonOffMain(
    Object payload, {
    required bool offload,
  }) {
    if (!offload) return Future<String>.value(jsonEncode(payload));
    return Isolate.run(() => jsonEncode(payload));
  }

  Future<void> _loadEntriesCache() async {
    try {
      final followedIds = state.friends.map((f) => f.id).toSet();
      if (followedIds.isEmpty) {
        if (mounted) state = state.copyWith(cacheLoaded: true);
        return;
      }

      if (_customCacheFileResolver == null) {
        final shardDir = await _defaultShardDir();
        final nextCache = <String, List<UlistEntry>>{};
        if (await shardDir.exists()) {
          await Future.wait(
            followedIds.map((uid) async {
              final f = File('${shardDir.path}${Platform.pathSeparator}$uid.json');
              if (!await f.exists()) return;
              try {
                final raw = await f.readAsString(encoding: utf8);
                if (raw.trim().isEmpty) return;
                final parsed = await _decodeSingleShardOffMain(raw);
                if (parsed.isNotEmpty) nextCache[uid] = parsed;
              } catch (_) {}
            }),
          );
        }
        if (nextCache.isEmpty) {
          final legacyFile = await _cacheFileResolver();
          if (await legacyFile.exists()) {
            final raw = await legacyFile.readAsString(encoding: utf8);
            if (raw.trim().isNotEmpty) {
              final migrated =
                  await _decodeMonolithicCacheOffMain(raw, followedIds);
              nextCache.addAll(migrated);
              if (migrated.isNotEmpty) {
                unawaited(_persistShards(migrated));
              }
            }
          }
        }
        if (!mounted) return;
        state = state.copyWith(cachedEntries: nextCache, cacheLoaded: true);
        return;
      }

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
      final nextCache = await _decodeMonolithicCacheOffMain(raw, followedIds);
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
      await SwrFileStore.writeAsync(
        AppConstants.followedFriendsKey,
        jsonEncode(state.friends.map((f) => f.toJson()).toList()),
        _prefs,
      );
      await _prefs.setInt(AppConstants.friendsLastSyncKey, state.lastSyncedAt);
    } catch (_) {}
  }

  Future<void> _persistNotifications() async {
    try {
      await SwrFileStore.writeAsync(
        AppConstants.friendNotificationsKey,
        jsonEncode(state.notifications.map((n) => n.toJson()).toList()),
        _prefs,
      );
    } catch (_) {}
  }

  static int _stableHash(String input) {
    var hash = 0x811c9dc5;
    for (final unit in input.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return hash;
  }

  static bool _sameLabelIds(List<UlistLabel> a, List<UlistLabel> b) {
    if (a.length != b.length) return false;
    final setA = {for (final l in a) l.id};
    for (final l in b) {
      if (!setA.contains(l.id)) return false;
    }
    return true;
  }

  static bool _hasMeaningfulActivityChange(UlistEntry prev, UlistEntry next) {
    if (effectiveEntryTimestamp(next) > effectiveEntryTimestamp(prev)) {
      return true;
    }
    if (next.vote != prev.vote) return true;
    if ((next.notes ?? '').trim() != (prev.notes ?? '').trim()) return true;
    if (!_sameLabelIds(prev.labels, next.labels)) return true;
    if (next.started != prev.started || next.finished != prev.finished) {
      return true;
    }
    return false;
  }

  static List<FriendActivityNotification> _detectActivityNotifications({
    required FollowedFriend friend,
    required List<UlistEntry> previous,
    required List<UlistEntry> current,
    required int detectedAtMs,
  }) {
    final prevById = <String, UlistEntry>{
      for (final e in previous) e.id: e,
    };
    var prevMaxTs = 0;
    for (final e in previous) {
      final ts = effectiveEntryTimestamp(e);
      if (ts > prevMaxTs) prevMaxTs = ts;
    }
    final atCap = previous.length >= maxCachedPagesPerFriend * pageSize;

    final detected = <FriendActivityNotification>[];
    for (final entry in current) {
      if (entry.id.isEmpty) continue;
      final prev = prevById[entry.id];
      final ts = effectiveEntryTimestamp(entry);
      if (prev == null) {
        if (atCap && ts <= prevMaxTs) continue;
      } else {
        if (!_hasMeaningfulActivityChange(prev, entry)) continue;
      }

      final kind = inferActivityKind(entry);
      final cleanNotes = entry.notes?.trim();
      final notesSig =
          (cleanNotes != null && cleanNotes.isNotEmpty) ? _stableHash(cleanNotes) : 0;
      final vnTitle =
          (entry.vn != null && entry.vn!.title.trim().isNotEmpty)
              ? entry.vn!.title
              : entry.id;
      final activityAtMs = ts > 0 ? ts * 1000 : detectedAtMs;
      final notifId =
          'fnotif_${friend.id}_${entry.id}_${ts}_${kind.name}_${entry.vote ?? 0}_$notesSig';
      detected.add(
        FriendActivityNotification(
          id: notifId,
          friendId: friend.id,
          friendName: friend.displayName,
          vnId: entry.id,
          vnTitle: vnTitle,
          kind: kind,
          vote: entry.vote,
          notes: (cleanNotes != null && cleanNotes.isNotEmpty) ? cleanNotes : null,
          activityAt: activityAtMs,
          createdAt: detectedAtMs,
        ),
      );
    }

    if (detected.length > 1) {
      detected.sort((a, b) => b.activityAt.compareTo(a.activityAt));
    }
    if (detected.length > _maxNotificationsPerFriendPerSync) {
      return detected.sublist(0, _maxNotificationsPerFriendPerSync);
    }
    return detected;
  }

  static List<FriendActivityNotification> _mergeNotifications(
    List<FriendActivityNotification> existing,
    List<FriendActivityNotification> incoming,
  ) {
    if (incoming.isEmpty) return existing;
    final existingIds = {for (final n in existing) n.id};
    final toAdd =
        incoming.where((n) => !existingIds.contains(n.id)).toList();
    if (toAdd.isEmpty) return existing;
    var merged = [...toAdd, ...existing]
      ..sort((a, b) {
        final createdCmp = b.createdAt.compareTo(a.createdAt);
        if (createdCmp != 0) return createdCmp;
        return b.activityAt.compareTo(a.activityAt);
      });
    if (merged.length > _maxNotifications) {
      merged = merged.sublist(0, _maxNotifications);
    }
    return merged;
  }

  Future<void> markNotificationRead(String notificationId) async {
    var changed = false;
    final next = [
      for (final n in state.notifications)
        if (n.id == notificationId && !n.read)
          (() {
            changed = true;
            return n.copyWith(read: true);
          })()
        else
          n,
    ];
    if (!changed) return;
    state = state.copyWith(notifications: next);
    await _persistNotifications();
  }

  Future<void> markAllNotificationsRead() async {
    if (state.notifications.every((n) => n.read)) return;
    state = state.copyWith(
      notifications:
          state.notifications.map((n) => n.copyWith(read: true)).toList(),
    );
    await _persistNotifications();
  }

  Future<void> dismissNotification(String notificationId) async {
    final next =
        state.notifications.where((n) => n.id != notificationId).toList();
    if (next.length == state.notifications.length) return;
    state = state.copyWith(notifications: next);
    await _persistNotifications();
  }

  Future<void> clearAllNotifications() async {
    if (state.notifications.isEmpty) return;
    state = state.copyWith(notifications: const []);
    await _persistNotifications();
  }

  Future<void> _atomicWriteFile(File file, String content) async {
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(content, encoding: utf8);
    await tmp.rename(file.path);
  }

  Future<void> _persistSingleFriendShard(
    String uid,
    List<UlistEntry>? entries,
  ) async {
    if (_customCacheFileResolver != null) {
      await _persistEntriesCache();
      return;
    }
    try {
      final dir = await _defaultShardDir();
      final file = File('${dir.path}${Platform.pathSeparator}$uid.json');
      if (entries == null) {
        if (await file.exists()) await file.delete();
        return;
      }
      final compact = entries.map(_entryToCompactJson).toList();
      final encoded = await _encodeJsonOffMain(
        compact,
        offload: compact.length > 80,
      );
      await _atomicWriteFile(file, encoded);
    } catch (_) {}
  }

  Future<void> _persistShards(Map<String, List<UlistEntry>> map) async {
    for (final e in map.entries) {
      await _persistSingleFriendShard(e.key, e.value);
    }
  }

  Future<void> _persistEntriesCache() {
    if (_customCacheFileResolver == null) {
      return _persistShards(state.cachedEntries);
    }
    final snapshot = Map<String, List<UlistEntry>>.from(state.cachedEntries);
    _writeChain = _writeChain.then((_) async {
      try {
        final file = await _cacheFileResolver();
        final payload = <String, dynamic>{
          'schemaVersion': 1,
          'byUser': {
            for (final entry in snapshot.entries)
              entry.key: entry.value.map(_entryToCompactJson).toList(),
          },
        };
        final encoded = await _encodeJsonOffMain(
          payload,
          offload: snapshot.length > 3,
        );
        await _atomicWriteFile(file, encoded);
      } catch (_) {}
    });
    return _writeChain;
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
    final nextNotifs =
        state.notifications.where((n) => n.friendId != uid).toList();
    final notifsChanged = nextNotifs.length != state.notifications.length;
    state = state.copyWith(
      friends: nextFriends,
      cachedEntries: nextCache,
      notifications: nextNotifs,
    );
    await _persistRoster();
    await _persistSingleFriendShard(uid, null);
    if (notifsChanged) {
      await _persistNotifications();
    }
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
    final previousEntries = state.cachedEntries[uid];
    final hadPriorBaseline =
        current.lastSyncedAt > 0 && previousEntries != null;
    final nextLabels = labels ?? current.labels;
    final nextEntries = entries ?? previousEntries;
    final nextCount = nextEntries?.length ?? current.totalPublicCount;
    final isPrivateOrEmpty = (nextEntries != null &&
        nextEntries.isEmpty &&
        nextLabels.every((l) => l.count == 0));

    final updatedFriends = List<FollowedFriend>.from(state.friends);
    final updatedFriend = current.copyWith(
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
    updatedFriends[idx] = updatedFriend;

    final nextCache = Map<String, List<UlistEntry>>.from(state.cachedEntries);
    var nextNotifs = state.notifications;
    var notifsChanged = false;
    if (entries != null) {
      nextCache[uid] = entries;
      if (hadPriorBaseline) {
        final detected = _detectActivityNotifications(
          friend: updatedFriend,
          previous: previousEntries,
          current: entries,
          detectedAtMs: now,
        );
        final merged = _mergeNotifications(state.notifications, detected);
        if (!identical(merged, state.notifications)) {
          nextNotifs = merged;
          notifsChanged = true;
        }
      }
    }

    state = state.copyWith(
      friends: updatedFriends,
      cachedEntries: nextCache,
      notifications: nextNotifs,
    );
    await _persistRoster();
    if (entries != null) {
      await _persistSingleFriendShard(uid, entries);
    }
    if (notifsChanged) {
      await _persistNotifications();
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
      persistRosterNow: true,
      persistShardNow: true,
      rethrowThrottle: false,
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
    required bool persistRosterNow,
    required bool persistShardNow,
    required bool rethrowThrottle,
  }) async {
    if (!state.cacheLoaded) {
      await ensureCacheLoaded();
    }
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
      final existingCached = state.cachedEntries[uid];
      final hadPriorBaseline =
          friend.lastSyncedAt > 0 && existingCached != null;
      final canIncremental = !force &&
          existingCached != null &&
          existingCached.isNotEmpty &&
          friend.lastSyncedAt > 0 &&
          (now - friend.lastSyncedAt) < const Duration(hours: 24).inMilliseconds;
      final sinceEpochSec = canIncremental
          ? ((friend.lastSyncedAt ~/ 1000) - 300).clamp(0, 1 << 31)
          : null;

      final userFuture = prefetchedUser != null
          ? Future<UserRecord?>.value(prefetchedUser)
          : _userEndpoint
              .get(uid, fields: UserEndpoint.defaultFields)
              .then<UserRecord?>((u) => u, onError: (Object err) {
                if (rethrowThrottle &&
                    err is VndbApiException &&
                    err.isThrottled) {
                  throw err;
                }
                return null;
              });
      final labelsFuture = _listEndpoint
          .getLabels(uid)
          .then<List<UlistLabelDef>>((l) => l, onError: (Object err) {
            if (rethrowThrottle &&
                err is VndbApiException &&
                err.isThrottled) {
              throw err;
            }
            return friend.labels;
          });
      final entriesFuture = fetchUserPublicListSnapshot(
        _listEndpoint,
        uid,
        maxPages: maxCachedPagesPerFriend,
        pageSize: pageSize,
        sinceEpochSec: sinceEpochSec,
        existingEntries: canIncremental ? existingCached : null,
      );

      final results = await Future.wait<dynamic>([
        userFuture,
        labelsFuture,
        entriesFuture,
      ]);
      final userRecord = results[0] as UserRecord?;
      final labels = results[1] as List<UlistLabelDef>;
      final fetchedEntries = results[2] as List<UlistEntry>;

      if (!mounted) return false;
      final idx = state.friends.indexWhere((f) => f.id == uid);
      if (idx < 0) return false;

      final syncedAt = DateTime.now().millisecondsSinceEpoch;
      final isPrivateOrEmpty =
          fetchedEntries.isEmpty && labels.every((l) => l.count == 0);
      final updatedFriends = List<FollowedFriend>.from(state.friends);
      final updatedFriend = updatedFriends[idx].copyWith(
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
      updatedFriends[idx] = updatedFriend;

      final nextCache = Map<String, List<UlistEntry>>.from(state.cachedEntries)
        ..[uid] = fetchedEntries;

      var nextNotifs = state.notifications;
      var notifsChanged = false;
      if (hadPriorBaseline) {
        final detected = _detectActivityNotifications(
          friend: updatedFriend,
          previous: existingCached,
          current: fetchedEntries,
          detectedAtMs: syncedAt,
        );
        final merged = _mergeNotifications(state.notifications, detected);
        if (!identical(merged, state.notifications)) {
          nextNotifs = merged;
          notifsChanged = true;
        }
      }

      state = state.copyWith(
        friends: updatedFriends,
        cachedEntries: nextCache,
        notifications: nextNotifs,
      );
      if (persistRosterNow) {
        await _persistRoster();
      }
      if (persistShardNow) {
        await _persistSingleFriendShard(uid, fetchedEntries);
      }
      if (notifsChanged) {
        await _persistNotifications();
      }
      return true;
    } on VndbApiException catch (e) {
      if (rethrowThrottle && e.isThrottled) rethrow;
      return false;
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
    if (!state.cacheLoaded) {
      await ensureCacheLoaded();
    }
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
    var throttled = false;
    try {
      Map<String, UserRecord?> userMap = const {};
      try {
        userMap = await _userEndpoint.lookup(
          roster.map((f) => f.id).toList(),
          fields: UserEndpoint.defaultFields,
        );
      } on VndbApiException catch (e) {
        if (e.isThrottled) throttled = true;
      } catch (_) {}

      const concurrency = 2;
      for (var i = 0; i < roster.length && !throttled; i += concurrency) {
        if (!mounted) break;
        final chunk = roster.sublist(
          i,
          (i + concurrency).clamp(0, roster.length),
        );
        final results = await Future.wait(
          chunk.map((f) async {
            try {
              return await _doSyncFriend(
                f.id,
                force: force,
                prefetchedUser: userMap[f.id],
                persistRosterNow: false,
                persistShardNow: _customCacheFileResolver == null,
                rethrowThrottle: true,
              );
            } on VndbApiException catch (e) {
              if (e.isThrottled) throttled = true;
              return false;
            }
          }),
        );
        syncedCount += results.where((ok) => ok).length;
        if (!throttled && i + concurrency < roster.length) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      }

      if (mounted) {
        if (!throttled && syncedCount > 0) {
          state = state.copyWith(
            lastSyncedAt: DateTime.now().millisecondsSinceEpoch,
          );
        }
        await _persistRoster();
        if (_customCacheFileResolver != null && syncedCount > 0) {
          await _persistEntriesCache();
        }
      }
    } finally {
      if (mounted) {
        state = state.copyWith(isSyncingAll: false);
      }
    }
    return syncedCount;
  }

  static final _friendUidRe = RegExp(r'^u\d+$');

  /// Exports the local followed friends roster (UID, username, local alias,
  /// addedAt) as a portable, human-readable JSON backup string.
  String exportFriendsBackupJson() {
    final nowIso =
        '${DateTime.now().toUtc().toIso8601String().split('.').first}Z';
    final payload = <String, dynamic>{
      'format': 'vnora-friends-backup',
      'version': 1,
      'exportedAt': nowIso,
      'friends': [
        for (final f in state.friends)
          {
            'id': f.id,
            'username': f.username,
            if (f.hasAlias) 'alias': f.alias!.trim(),
            'addedAt': f.addedAt,
          },
      ],
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// Imports a local friends JSON backup exported by [exportFriendsBackupJson],
  /// merging new friends and filling missing local aliases without duplicating
  /// existing follows.
  Future<FriendBackupImportResult> importFriendsBackupJson(
    String rawJson, {
    bool syncAfter = true,
  }) async {
    final dynamic decoded;
    try {
      decoded = jsonDecode(rawJson);
    } catch (_) {
      throw const FormatException('所选文件不是有效的 JSON 格式');
    }

    List<dynamic>? rawList;
    if (decoded is Map && decoded['friends'] is List) {
      rawList = decoded['friends'] as List;
    } else if (decoded is List) {
      rawList = decoded;
    }
    if (rawList == null) {
      throw const FormatException('无法识别的好友备份文件格式（缺少 friends 列表）');
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final nextFriends = List<FollowedFriend>.from(state.friends);
    final indexById = <String, int>{
      for (var i = 0; i < nextFriends.length; i++) nextFriends[i].id: i,
    };

    var added = 0;
    var updated = 0;
    var skipped = 0;

    for (final item in rawList) {
      if (item is! Map) {
        skipped++;
        continue;
      }
      final rawId = item['id']?.toString() ?? '';
      final uid = UserEndpoint.normalizeQuery(rawId);
      if (!_friendUidRe.hasMatch(uid)) {
        skipped++;
        continue;
      }
      final rawName = item['username']?.toString().trim() ?? '';
      final rawAlias = item['alias']?.toString().trim();
      final cleanAlias =
          (rawAlias != null && rawAlias.isNotEmpty) ? rawAlias : null;
      final addedAt = (item['addedAt'] as num?)?.toInt() ?? now;

      final existingIdx = indexById[uid];
      if (existingIdx != null) {
        final existing = nextFriends[existingIdx];
        if (!existing.hasAlias && cleanAlias != null) {
          nextFriends[existingIdx] = existing.copyWith(alias: cleanAlias);
          updated++;
        } else {
          skipped++;
        }
        continue;
      }

      final created = FollowedFriend(
        id: uid,
        username: rawName.isNotEmpty ? rawName : uid,
        alias: cleanAlias,
        addedAt: addedAt > 0 ? addedAt : now,
      );
      indexById[uid] = nextFriends.length;
      nextFriends.add(created);
      added++;
    }

    if (added > 0 || updated > 0) {
      state = state.copyWith(friends: nextFriends);
      await _persistRoster();
      if (syncAfter && added > 0) {
        unawaited(syncAll(force: true));
      }
    }

    return FriendBackupImportResult(
      added: added,
      updated: updated,
      skipped: skipped,
    );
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
  String? fields,
  int? sinceEpochSec,
  List<UlistEntry>? existingEntries,
  CancelToken? cancelToken,
}) async {
  final fresh = <UlistEntry>[];
  final seen = <String>{};
  var stoppedEarly = false;

  for (var page = 1; page <= maxPages; page++) {
    final res = await endpoint.getList(
      userId,
      sort: 'lastmod',
      reverse: true,
      page: page,
      results: pageSize,
      fields: fields ?? ListEndpoint.friendSnapshotFields,
      cancelToken: cancelToken,
    );
    var reachedOlder = false;
    for (final item in res.results) {
      if (item.id.isNotEmpty && seen.add(item.id)) {
        fresh.add(item);
      }
      if (sinceEpochSec != null &&
          effectiveEntryTimestamp(item) < sinceEpochSec) {
        reachedOlder = true;
      }
    }
    if (reachedOlder) {
      stoppedEarly = true;
      break;
    }
    if (!res.more || res.results.isEmpty) break;
  }

  if (stoppedEarly && existingEntries != null && existingEntries.isNotEmpty) {
    final maxTotal = maxPages * pageSize;
    for (final old in existingEntries) {
      if (fresh.length >= maxTotal) break;
      if (old.id.isNotEmpty && seen.add(old.id)) {
        fresh.add(old);
      }
    }
  }
  return fresh;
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

/// Memoized activity feed query key.
typedef FriendFeedQuery = ({
  String? friendId,
  FriendActivityFilter filter,
  int limit,
});

/// Derived activity feed provider — rebuilds ONLY when `friends` or
/// `cachedEntries` changes, never during `syncingFriendIds` ticks or tab swipes.
final friendActivityFeedProvider = Provider.autoDispose
    .family<List<FriendActivityItem>, FriendFeedQuery>((ref, query) {
  ref.watch(
    friendServiceProvider.select((s) => (s.friends, s.cachedEntries)),
  );
  return ref.read(friendServiceProvider).buildActivityFeed(
        friendId: query.friendId,
        filter: query.filter,
        limit: query.limit,
      );
});

/// Fetches basic public info (`GET /user`) for an arbitrary VNDB user id.
final userRecordProvider =
    FutureProvider.autoDispose.family<UserRecord?, String>((ref, userId) {
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return keepAliveOnSuccess(
    ref,
    const Duration(minutes: 10),
    () => ref.watch(userEndpointProvider).get(
          userId,
          fields: UserEndpoint.defaultFields,
          cancelToken: token,
        ),
  );
});

/// Fetches public list labels (`GET /ulist_labels`) for an arbitrary VNDB user id.
final otherUserLabelsProvider = FutureProvider.autoDispose
    .family<List<UlistLabelDef>, String>((ref, userId) {
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return keepAliveOnSuccess(
    ref,
    const Duration(minutes: 10),
    () => ref.watch(listEndpointProvider).getLabels(userId, cancelToken: token),
  );
});

/// Fetches (or reuses local friend cache for) an arbitrary user's recent public
/// list snapshot used for their Activity & Taste tabs.
final otherUserSnapshotProvider = FutureProvider.autoDispose
    .family<List<UlistEntry>, String>((ref, userId) async {
  final uid = userId.trim().toLowerCase();
  final notifier = ref.read(friendServiceProvider.notifier);
  if (!ref.read(friendServiceProvider).cacheLoaded) {
    await notifier.ensureCacheLoaded();
  }
  final cached = ref.read(friendServiceProvider).entriesForFriend(uid);
  if (cached.isNotEmpty) {
    keepAliveFor(ref, const Duration(minutes: 10));
    return cached;
  }
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return keepAliveOnSuccess(ref, const Duration(minutes: 10), () async {
    final entries = await fetchUserPublicListSnapshot(
      ref.watch(listEndpointProvider),
      uid,
      cancelToken: token,
    );
    if (ref.read(friendServiceProvider).isFollowing(uid)) {
      Future.microtask(
        () => ref
            .read(friendServiceProvider.notifier)
            .absorbProfileSnapshot(uid, entries: entries),
      );
    }
    return entries;
  });
});

/// Loads the current user's own list entries for client-side taste comparison.
final myTasteEntriesProvider =
    FutureProvider.autoDispose<List<UlistEntry>>((ref) async {
  final authUserId = ref.watch(authNotifierProvider.select((s) => s.user?.id));
  if (authUserId == null || authUserId.isEmpty) {
    final slice = ref.watch(
      localListServiceProvider.select((s) => (s.loaded, s.entries)),
    );
    if (!slice.$1) {
      await ref.read(localListServiceProvider.notifier).ensureLoaded();
    }
    final entries = ref.read(localListServiceProvider).entries;
    return [
      for (final item in entries.values)
        UlistEntry(id: item.entry.id, vote: item.entry.vote),
    ];
  }
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return keepAliveOnSuccess(
    ref,
    const Duration(minutes: 10),
    () => fetchUserPublicListSnapshot(
      ref.watch(listEndpointProvider),
      authUserId,
      fields: ListEndpoint.tasteFields,
      cancelToken: token,
    ),
  );
});

/// Memoized taste analysis provider so `_UserTasteTab` never re-runs
/// `FriendTasteAnalyzer.analyze` on expand/collapse or tab-switch rebuilds.
final friendTasteSummaryProvider = Provider.autoDispose
    .family<AsyncValue<FriendTasteSummary>, ({String userId, bool isSelf})>(
  (ref, args) {
    final friendAsync = ref.watch(otherUserSnapshotProvider(args.userId));
    final myAsync = args.isSelf
        ? const AsyncValue<List<UlistEntry>>.data([])
        : ref.watch(myTasteEntriesProvider);

    return friendAsync.when(
      loading: () => const AsyncValue.loading(),
      error: (e, st) => AsyncValue.error(e, st),
      data: (friendEntries) {
        final myEntries =
            args.isSelf ? const <UlistEntry>[] : (myAsync.valueOrNull ?? const []);
        return AsyncValue.data(
          FriendTasteAnalyzer.analyze(
            friendEntries: friendEntries,
            myEntries: myEntries,
          ),
        );
      },
    );
  },
);
