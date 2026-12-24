import 'package:dio/dio.dart';

import '../../i18n/vndb_zh.dart';
import '../../models/query_result.dart';
import '../../models/trait.dart';
import '../vndb_client.dart';
import 'base_endpoint.dart';

/// Encapsulates queries against the `/trait` endpoint.
class TraitEndpoint extends BaseEndpoint<Trait> {
  TraitEndpoint(super.client);

  static final _traitIdRe = RegExp(r'^i\d+$', caseSensitive: false);

  static const String listFields =
      'name, group_id, group_name, searchable, applicable, sexual, char_count';
  static const String detailFields =
      'name, aliases, description, searchable, applicable, sexual, group_id,'
      'group_name, char_count';

  @override
  String get path => '/trait';

  @override
  Trait fromJson(Map<String, dynamic> json) => Trait.fromJson(json);

  @override
  String get defaultSort => 'name';

  Future<Trait> getById(String id, {CancelToken? cancelToken}) async {
    final result = await query(
      filters: ['id', '=', id],
      fields: detailFields,
      results: 1,
      cancelToken: cancelToken,
    );
    if (result.results.isEmpty) {
      throw VndbApiException(404, 'Trait $id not found');
    }
    return result.results.first;
  }

  Future<QueryResult<Trait>> search(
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
        sort: 'char_count',
        reverse: true,
        results: results,
        page: page,
        cancelToken: cancelToken,
      );
    }

    if (_traitIdRe.hasMatch(trimmed)) {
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

    final zhIds = VndbZh.searchTraitIdsByZh(trimmed, limit: 200);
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
        sort: 'char_count',
        reverse: true,
        results: slice.length,
        page: 1,
        cancelToken: cancelToken,
      );
      final rankById = {for (var i = 0; i < slice.length; i++) slice[i]: i};
      final sorted = List<Trait>.from(res.results)
        ..sort((a, b) {
          final ra = rankById[a.id] ?? 9999;
          final rb = rankById[b.id] ?? 9999;
          if (ra != rb) return ra.compareTo(rb);
          return b.charCount.compareTo(a.charCount);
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
      sort: 'char_count',
      reverse: true,
      results: candidateExtra.length,
      page: 1,
      cancelToken: cancelToken,
    ).then<QueryResult<Trait>?>((r) => r, onError: (_, __) => null);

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

  Future<QueryResult<Trait>> list({
    int page = 1,
    int results = 50,
    String sort = 'name',
    CancelToken? cancelToken,
  }) {
    return query(
      fields: listFields,
      sort: sort,
      results: results,
      page: page,
      cancelToken: cancelToken,
    );
  }
}
