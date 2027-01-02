import 'package:dio/dio.dart';

import '../../i18n/vndb_zh.dart';
import '../../models/query_result.dart';
import '../../models/tag.dart';
import '../vndb_client.dart';
import 'base_endpoint.dart';

/// Encapsulates queries against the `/tag` endpoint.
class TagEndpoint extends BaseEndpoint<Tag> {
  TagEndpoint(super.client);

  static final _tagIdRe = RegExp(r'^g\d+$', caseSensitive: false);

  static const String listFields =
      'name, category, searchable, applicable, vn_count';
  static const String detailFields =
      'name, aliases, description, category, searchable, applicable, vn_count';

  @override
  String get path => '/tag';

  @override
  Tag fromJson(Map<String, dynamic> json) => Tag.fromJson(json);

  @override
  String get defaultSort => 'name';

  Future<Tag> getById(String id, {CancelToken? cancelToken}) async {
    final result = await query(
      filters: ['id', '=', id],
      fields: detailFields,
      results: 1,
      cancelToken: cancelToken,
    );
    if (result.results.isEmpty) {
      throw VndbApiException(404, 'Tag $id not found');
    }
    return result.results.first;
  }

  Future<QueryResult<Tag>> search(
    String term, {
    int page = 1,
    int results = 20,
    String? fields,
    CancelToken? cancelToken,
  }) async {
    final trimmed = term.trim();
    final useFields = fields ?? listFields;
    if (trimmed.isEmpty) {
      return query(
        filters: [],
        fields: useFields,
        sort: 'vn_count',
        reverse: true,
        results: results,
        page: page,
        cancelToken: cancelToken,
      );
    }

    if (_tagIdRe.hasMatch(trimmed)) {
      if (page > 1) return QueryResult(results: const [], more: false);
      return query(
        filters: ['id', '=', trimmed.toLowerCase()],
        fields: useFields,
        sort: 'id',
        results: 1,
        page: 1,
        cancelToken: cancelToken,
      );
    }

    final zhIds = VndbZh.searchTagIdsByZh(trimmed, limit: 200);
    final hasAscii = VndbZh.hasAsciiSearchToken(trimmed);

    if (!hasAscii) {
      if (zhIds.isEmpty) {
        return QueryResult(results: const [], more: false);
      }
      final start = (page - 1) * results;
      if (start >= zhIds.length) {
        return QueryResult(results: const [], more: false);
      }
      final end = (start + results).clamp(0, zhIds.length);
      final slice = zhIds.sublist(start, end);
      final Object filters = slice.length == 1
          ? ['id', '=', slice.first]
          : ['or', ...slice.map((id) => ['id', '=', id])];
      final res = await query(
        filters: filters,
        fields: useFields,
        sort: 'vn_count',
        reverse: true,
        results: slice.length,
        page: 1,
        cancelToken: cancelToken,
      );
      final rankById = {for (var i = 0; i < slice.length; i++) slice[i]: i};
      final sorted = List<Tag>.from(res.results)
        ..sort((a, b) {
          final ra = rankById[a.id] ?? 9999;
          final rb = rankById[b.id] ?? 9999;
          if (ra != rb) return ra.compareTo(rb);
          return b.vnCount.compareTo(a.vnCount);
        });
      return QueryResult(results: sorted, more: end < zhIds.length);
    }

    // ASCII / mixed query: parallelize English search & page-1 Chinese dict hits.
    final apiFuture = query(
      filters: ['search', '=', trimmed],
      fields: useFields,
      sort: 'searchrank',
      results: results,
      page: page,
      cancelToken: cancelToken,
    );
    if (page != 1 || zhIds.isEmpty) return apiFuture;

    final candidateExtra = zhIds.take(40).toList();
    final Object extraFilters = candidateExtra.length == 1
        ? ['id', '=', candidateExtra.first]
        : ['or', ...candidateExtra.map((id) => ['id', '=', id])];
    final extraFuture = query(
      filters: extraFilters,
      fields: useFields,
      sort: 'vn_count',
      reverse: true,
      results: candidateExtra.length,
      page: 1,
      cancelToken: cancelToken,
    ).then<QueryResult<Tag>?>((r) => r, onError: (_, __) => null);

    final apiRes = await apiFuture;
    final extraRes = await extraFuture;
    if (extraRes == null || extraRes.results.isEmpty) return apiRes;

    final existingIds = apiRes.results.map((t) => t.id).toSet();
    final dedupExtra =
        extraRes.results.where((t) => !existingIds.contains(t.id));
    return QueryResult(
      results: [...apiRes.results, ...dedupExtra],
      more: apiRes.more,
    );
  }

  Future<QueryResult<Tag>> list({
    int page = 1,
    int results = 50,
    String sort = 'name',
    bool reverse = false,
    String? category,
    CancelToken? cancelToken,
  }) {
    final filters = category == null ? [] : ['category', '=', category];
    return query(
      filters: filters,
      fields: listFields,
      sort: sort,
      reverse: reverse,
      results: results,
      page: page,
      cancelToken: cancelToken,
    );
  }
}
