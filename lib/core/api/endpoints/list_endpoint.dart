import 'package:dio/dio.dart';

import '../../models/list_entry.dart';
import '../../models/query_result.dart';
import '../../models/vn.dart';
import 'base_endpoint.dart';

/// Encapsulates the `/ulist` query endpoint plus the `PATCH`/`DELETE` mutations
/// and the `GET /ulist_labels` label list.
class ListEndpoint extends BaseEndpoint<UlistEntry> {
  ListEndpoint(super.client);

  static const String listFields =
      'id, added, voted, lastmod, vote, started, finished, notes,'
      'labels{id,label},'
      'vn{title, alttitle, titles{lang,title,main}, released, image{id,url,thumbnail,thumbnail_dims},'
      'languages, platforms, devstatus, rating, votecount}';

  static const String exportFields =
      'id, added, voted, lastmod, vote, started, finished, notes,'
      'labels{id,label}, releases{id, list_status},'
      'vn{title, alttitle}';

  static const String entryFields =
      'id, vote, started, finished, notes, labels{id,label}';

  static const String tagProfileFields = 'id, vn{tags{id}}';

  @override
  String get path => '/ulist';

  @override
  UlistEntry fromJson(Map<String, dynamic> json) => UlistEntry.fromJson(json);

  /// Fetches a user's list.
  ///
  /// [labelId] optionally restricts results to a single label (e.g. `7` for
  /// voted entries, `5` for the wishlist).
  Future<QueryResult<UlistEntry>> getList(
    String userId, {
    int? labelId,
    String sort = 'vote',
    bool reverse = true,
    int page = 1,
    int results = 50,
    Object? extraFilters,
    String? fields,
    CancelToken? cancelToken,
  }) {
    Object filters;
    if (labelId != null) {
      filters = extraFilters == null
          ? ['label', '=', labelId]
          : [
              'and',
              ['label', '=', labelId],
              extraFilters
            ];
    } else {
      filters = extraFilters ?? [];
    }
    return query(
      filters: filters,
      fields: fields ?? listFields,
      sort: sort,
      reverse: reverse,
      results: results,
      page: page,
      user: userId,
      cancelToken: cancelToken,
    );
  }

  /// 查询某 VN 在当前用户列表中的记录 (无则返回空 results)。
  Future<QueryResult<UlistEntry>> getEntry(
    String userId,
    String vnId,
  ) {
    return query(
      filters: ['id', '=', vnId],
      fields: entryFields,
      sort: 'vote',
      results: 1,
      page: 1,
      user: userId,
    );
  }

  /// Fetches minimal VN tag IDs across the specified labels in a single request
  /// for building recommendation tag profiles.
  Future<QueryResult<UlistEntry>> getTagProfile(
    String userId, {
    required List<int> labelIds,
    int results = 100,
  }) {
    final Object filters = labelIds.isEmpty
        ? []
        : labelIds.length == 1
            ? ['label', '=', labelIds.first]
            : ['or', ...labelIds.map((id) => ['label', '=', id])];
    return query(
      filters: filters,
      fields: tagProfileFields,
      sort: 'lastmod',
      reverse: true,
      results: results,
      page: 1,
      user: userId,
    );
  }

  /// 查询用户列表条目总数(用于"我的列表"各栏数量显示)。
  /// [labelId] 为空时统计全部条目。
  Future<int> getCount(String userId, {int? labelId}) async {
    final result = await query(
      filters: labelId == null ? [] : ['label', '=', labelId],
      fields: 'id',
      sort: 'vote',
      results: 1,
      page: 1,
      user: userId,
      count: true,
    );
    return result.count ?? 0;
  }

  /// Fetches raw JSON for `/ulist_labels` (used for SWR caching).
  Future<Map<String, dynamic>> getLabelsRaw(String? userId) {
    final params = <String, dynamic>{
      if (userId != null) 'user': userId,
      'fields': 'count',
    };
    return client.get('/ulist_labels', queryParameters: params);
  }

  /// Fetches the user's list labels.
  Future<List<UlistLabelDef>> getLabels(String? userId) async {
    final json = await getLabelsRaw(userId);
    final list = (json['labels'] as List? ?? [])
        .map((e) => UlistLabelDef.fromJson(e as Map<String, dynamic>))
        .toList();
    return list;
  }

  /// Creates or updates a list entry for [vnId].
  Future<void> patchList(
    String vnId, {
    int? vote,
    bool removeVote = false,
    String? notes,
    bool clearNotes = false,
    String? started,
    bool clearStarted = false,
    String? finished,
    bool clearFinished = false,
    List<int>? labels,
    List<int>? labelsSet,
    List<int>? labelsUnset,
  }) async {
    final body = <String, dynamic>{};
    // A missing field means "leave unchanged" in VNDB's PATCH API.
    // Send an explicit null when the user chooses to clear a field.
    if (removeVote) {
      body['vote'] = null;
    } else if (vote != null) {
      body['vote'] = vote;
    }
    if (clearNotes) {
      body['notes'] = null;
    } else if (notes != null) {
      body['notes'] = notes;
    }
    if (clearStarted) {
      body['started'] = null;
    } else if (started != null) {
      body['started'] = started;
    }
    if (clearFinished) {
      body['finished'] = null;
    } else if (finished != null) {
      body['finished'] = finished;
    }
    if (labels != null) body['labels'] = labels;
    if (labelsSet != null) body['labels_set'] = labelsSet;
    if (labelsUnset != null) body['labels_unset'] = labelsUnset;
    await client.patch('/ulist/$vnId', body: body);
  }

  /// Removes [vnId] from the user's list.
  Future<void> deleteList(String vnId) async {
    await client.delete('/ulist/$vnId');
  }

  /// Updates a release's status in the user's release list.
  Future<void> patchRelease(String releaseId, {int status = 0}) async {
    await client.patch('/rlist/$releaseId', body: {'status': status});
  }

  /// Removes a release from the user's release list.
  Future<void> deleteRelease(String releaseId) async {
    await client.delete('/rlist/$releaseId');
  }
}

/// Re-export so callers can construct the endpoint with the shared client.
typedef VnListEntry = UlistEntry;

/// Stand-alone helper exposing the type to callers that import [Vn] too.
typedef VnListResult = QueryResult<Vn>;
