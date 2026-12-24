import '../../i18n/vndb_zh.dart';
import '../../models/query_result.dart';
import '../../models/tag.dart';
import '../vndb_client.dart';
import 'base_endpoint.dart';

/// Encapsulates queries against the `/tag` endpoint.
class TagEndpoint extends BaseEndpoint<Tag> {
  TagEndpoint(super.client);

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

  Future<Tag> getById(String id) async {
    final result = await query(
      filters: ['id', '=', id],
      fields: detailFields,
      results: 1,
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
      );
    }

    // Direct VNDB tag ID (e.g. g32).
    if (RegExp(r'^g\d+$', caseSensitive: false).hasMatch(trimmed)) {
      if (page > 1) return QueryResult(results: const [], more: false);
      return query(
        filters: ['id', '=', trimmed.toLowerCase()],
        fields: useFields,
        sort: 'id',
        results: 1,
        page: 1,
      );
    }

    final zhIds = VndbZh.searchTagIdsByZh(trimmed, limit: 200);
    final hasAscii = VndbZh.hasAsciiSearchToken(trimmed);

    // Pure non-ASCII (Chinese) query: resolve strictly via local zh dictionary
    // because VNDB Kana `search` ignores non-ASCII tokens and matches all tags.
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

    // ASCII / mixed query: query VNDB English search AND merge Chinese dict hits
    // on page 1 (covers abbreviations like "3P", "ADV", "Meta", "NTR", etc.).
    final apiRes = await query(
      filters: ['search', '=', trimmed],
      fields: useFields,
      sort: 'searchrank',
      results: results,
      page: page,
    );
    if (page != 1 || zhIds.isEmpty) return apiRes;

    final existingIds = apiRes.results.map((t) => t.id).toSet();
    final extraIds =
        zhIds.where((id) => !existingIds.contains(id)).take(40).toList();
    if (extraIds.isEmpty) return apiRes;

    try {
      final Object extraFilters = extraIds.length == 1
          ? ['id', '=', extraIds.first]
          : ['or', ...extraIds.map((id) => ['id', '=', id])];
      final extraRes = await query(
        filters: extraFilters,
        fields: useFields,
        sort: 'vn_count',
        reverse: true,
        results: extraIds.length,
        page: 1,
      );
      return QueryResult(
        results: [...apiRes.results, ...extraRes.results],
        more: apiRes.more,
      );
    } catch (_) {
      return apiRes;
    }
  }

  Future<QueryResult<Tag>> list({
    int page = 1,
    int results = 50,
    String sort = 'name',
    String? category,
  }) {
    final filters = category == null ? [] : ['category', '=', category];
    return query(
      filters: filters,
      fields: listFields,
      sort: sort,
      results: results,
      page: page,
    );
  }
}
