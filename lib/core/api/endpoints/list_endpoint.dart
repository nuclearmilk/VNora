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
      'vn{title, alttitle, titles{lang,title,main}, released, image{id,url,thumbnail,sexual,violence},'
      'languages, platforms, devstatus, rating, votecount}';

  /// Slimmer snapshot fields for friend list caching (drops unused languages/platforms).
  static const String friendSnapshotFields =
      'id, added, voted, lastmod, vote, started, finished, notes,'
      'labels{id,label},'
      'vn{title, alttitle, titles{lang,title,main}, released, image{id,url,thumbnail},'
      'rating, votecount}';

  /// Minimal fields for computing taste similarity against the current user's votes.
  static const String tasteFields = 'id, vote';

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

  Future<QueryResult<UlistEntry>> getEntry(
    String userId,
    String vnId, {
    CancelToken? cancelToken,
  }) {
    return query(
      filters: ['id', '=', vnId],
      fields: entryFields,
      sort: 'vote',
      results: 1,
      page: 1,
      user: userId,
      cancelToken: cancelToken,
    );
  }

  Future<QueryResult<UlistEntry>> getTagProfile(
    String userId, {
    required List<int> labelIds,
    int results = 100,
    CancelToken? cancelToken,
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
      cancelToken: cancelToken,
    );
  }

  Future<int> getCount(
    String userId, {
    int? labelId,
    CancelToken? cancelToken,
  }) async {
    final result = await query(
      filters: labelId == null ? [] : ['label', '=', labelId],
      fields: 'id',
      sort: 'vote',
      results: 1,
      page: 1,
      user: userId,
      count: true,
      cancelToken: cancelToken,
    );
    return result.count ?? 0;
  }

  Future<Map<String, dynamic>> getLabelsRaw(
    String? userId, {
    CancelToken? cancelToken,
  }) {
    final params = <String, dynamic>{
      if (userId != null) 'user': userId,
      'fields': 'count',
    };
    return client.get(
      '/ulist_labels',
      queryParameters: params,
      cancelToken: cancelToken,
    );
  }

  Future<List<UlistLabelDef>> getLabels(
    String? userId, {
    CancelToken? cancelToken,
  }) async {
    final json = await getLabelsRaw(userId, cancelToken: cancelToken);
    final list = (json['labels'] as List? ?? [])
        .map((e) => UlistLabelDef.fromJson(e as Map<String, dynamic>))
        .toList();
    return list;
  }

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
    CancelToken? cancelToken,
  }) async {
    final body = <String, dynamic>{};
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
    await client.patch('/ulist/$vnId', body: body, cancelToken: cancelToken);
  }

  Future<void> deleteList(String vnId, {CancelToken? cancelToken}) async {
    await client.delete('/ulist/$vnId', cancelToken: cancelToken);
  }

  Future<void> patchRelease(
    String releaseId, {
    int status = 0,
    CancelToken? cancelToken,
  }) async {
    await client.patch(
      '/rlist/$releaseId',
      body: {'status': status},
      cancelToken: cancelToken,
    );
  }

  Future<void> deleteRelease(
    String releaseId, {
    CancelToken? cancelToken,
  }) async {
    await client.delete('/rlist/$releaseId', cancelToken: cancelToken);
  }
}

typedef VnListEntry = UlistEntry;
typedef VnListResult = QueryResult<Vn>;
