import 'dart:math' as math;

import 'package:dio/dio.dart';

import '../../models/query_result.dart';
import '../../models/staff.dart';
import '../../models/vn.dart';
import '../vndb_client.dart';
import 'base_endpoint.dart';

/// Encapsulates queries against the `/vn` endpoint.
class VnEndpoint extends BaseEndpoint<Vn> {
  VnEndpoint(super.client);

  /// Fields used for list/search views.
  static const String listFields =
      'title, alttitle, titles{lang,title,main}, released, image{id,url,thumbnail,sexual,violence},'
      'languages, platforms, devstatus, rating, votecount, length, length_minutes';

  /// Slim fields used by Home compact carousels and recommendation cards.
  static const String homeCompactFields =
      'title, alttitle, titles{lang,title,main}, released, image{id,url,thumbnail,sexual,violence}, rating';

  /// Full set of fields used on the VN detail page (unused `va` & `editions`
  /// arrays omitted to cut payload size and JSON parsing overhead).
  static const String detailFields =
      'title, alttitle, titles{lang,title,latin,main}, aliases, olang, devstatus,'
      'released, languages, platforms, image{id,url,thumbnail,sexual,violence},'
      'length, length_minutes, length_votes, description, rating, votecount,'
      'screenshots{id,url,thumbnail,sexual,violence},'
      'relations{id,relation,title,alttitle,titles{lang,title,main},released},'
      'tags{id,name,rating,spoiler,lie,category},'
      'developers{id,name},'
      'staff{id,name,role,note},'
      'extlinks{url,label}';

  @override
  String get path => '/vn';

  @override
  Vn fromJson(Map<String, dynamic> json) => Vn.fromJson(json);

  @override
  String get defaultSort => 'title';

  /// Fetches a single VN by its vndbid (e.g. `v17`).
  Future<Vn> getById(String id, {CancelToken? cancelToken}) async {
    final result = await query(
      filters: ['id', '=', id],
      fields: detailFields,
      results: 1,
      cancelToken: cancelToken,
    );
    if (result.results.isEmpty) {
      throw VndbApiException(404, 'Visual novel $id not found');
    }
    return result.results.first;
  }

  /// Free-text search across VN titles, aliases and release titles.
  Future<QueryResult<Vn>> search(
    String term, {
    int page = 1,
    int results = 20,
    String sort = 'searchrank',
    CancelToken? cancelToken,
  }) {
    return query(
      filters: term.isEmpty ? [] : ['search', '=', term],
      fields: listFields,
      sort: sort,
      results: results,
      page: page,
      cancelToken: cancelToken,
    );
  }

  /// Returns a random VN using the documented id-gap algorithm.
  ///
  /// First the highest id is fetched (cached implicitly by the caller), then
  /// a random id is chosen and the nearest increasing entry is returned.
  Future<Vn> random() async {
    // 1. Determine the highest VN id.
    final maxResult = await query(
      fields: 'id',
      sort: 'id',
      reverse: true,
      results: 1,
    );
    if (maxResult.results.isEmpty) {
      throw VndbApiException(404, 'No visual novels found');
    }
    final maxId = maxResult.results.first.id;
    final maxNum = int.tryParse(maxId.replaceAll(RegExp(r'^v'), '')) ?? 1;
    final randomNum = _random.nextInt(maxNum) + 1;
    final candidate = 'v$randomNum';

    // 2. Fetch the nearest VN with id >= candidate.
    final result = await query(
      filters: ['id', '>=', candidate],
      fields: listFields,
      sort: 'id',
      results: 1,
    );
    if (result.results.isNotEmpty) return result.results.first;

    // 3. Fallback: nearest VN with id <= candidate (handles tail edge case).
    final fallback = await query(
      filters: ['id', '<=', candidate],
      fields: listFields,
      sort: 'id',
      reverse: true,
      results: 1,
    );
    if (fallback.results.isNotEmpty) return fallback.results.first;
    throw VndbApiException(404, 'Random visual novel not available');
  }

  /// Returns VNs tagged with the given tag id.
  Future<QueryResult<Vn>> byTag(
    String tagId, {
    int page = 1,
    int results = 20,
    String sort = 'rating',
    CancelToken? cancelToken,
  }) {
    return query(
      filters: ['tag', '=', tagId],
      fields: listFields,
      sort: sort,
      reverse: true,
      results: results,
      page: page,
      cancelToken: cancelToken,
    );
  }

  /// Returns VNs developed by the given producer (identified by producer id,
  /// e.g. `p8`), paginated and sorted by [sort] (rating / released / title).
  Future<QueryResult<Vn>> byDeveloper(
    String producerId, {
    int page = 1,
    int results = 20,
    String sort = 'rating',
    CancelToken? cancelToken,
  }) {
    return query(
      filters: ['developer', '=', ['id', '=', producerId]],
      fields: listFields,
      sort: sort,
      reverse: true,
      results: results,
      page: page,
      cancelToken: cancelToken,
    );
  }

  /// Total number of VNs developed by [producerId] (for the header chip).
  Future<int> countByDeveloper(
    String producerId, {
    CancelToken? cancelToken,
  }) async {
    final result = await query(
      filters: ['developer', '=', ['id', '=', producerId]],
      fields: 'id',
      sort: 'rating',
      reverse: true,
      results: 1,
      count: true,
      cancelToken: cancelToken,
    );
    return result.count ?? 0;
  }

  /// Returns a random VN matching the supplied filter tree.
  ///
  /// Requests only `'id'` (~98% smaller than `listFields`) since callers open
  /// `/vn/<id>` directly.
  Future<Vn?> randomWithFilters({
    Object? filters,
    CancelToken? cancelToken,
  }) async {
    final countResult = await query(
      filters: filters ?? [],
      fields: 'id',
      sort: 'id',
      results: 1,
      count: true,
      cancelToken: cancelToken,
    );
    final totalCount = countResult.count ?? 0;
    if (totalCount == 0) return null;

    const resultsPerPage = 100;
    final totalPages = (totalCount / resultsPerPage).ceil().clamp(1, 10000);
    final randomPage = _random.nextInt(totalPages) + 1;

    final result = await query(
      filters: filters ?? [],
      fields: 'id',
      sort: 'id',
      results: resultsPerPage,
      page: randomPage,
      cancelToken: cancelToken,
    );
    if (result.results.isEmpty) return null;
    return result.results[_random.nextInt(result.results.length)];
  }

  /// Returns VNs matching ANY of the given tag ids, sorted by rating.
  /// Used for the "猜你喜欢" recommendation feature.
  Future<QueryResult<Vn>> byTags(
    List<String> tagIds, {
    int results = 20,
    int page = 1,
    String? fields,
    CancelToken? cancelToken,
  }) {
    final useFields = fields ?? homeCompactFields;
    if (tagIds.isEmpty) {
      return query(
        filters: [],
        fields: useFields,
        sort: 'rating',
        reverse: true,
        results: results,
        page: page,
        cancelToken: cancelToken,
      );
    }
    final orFilters = ['or', ...tagIds.map((id) => ['tag', '=', id])];
    return query(
      filters: orFilters,
      fields: useFields,
      sort: 'rating',
      reverse: true,
      results: results,
      page: page,
      cancelToken: cancelToken,
    );
  }

  /// Recently added VNs (highest id first) — represents database changes.
  Future<QueryResult<Vn>> getRecent({
    int limit = 10,
    CancelToken? cancelToken,
  }) {
    return query(
      fields: homeCompactFields,
      sort: 'id',
      reverse: true,
      results: limit,
      page: 1,
      cancelToken: cancelToken,
    );
  }

  /// Raw response for recently added VNs (for SWR caching).
  Future<Map<String, dynamic>> getRecentRaw({
    int limit = 10,
    CancelToken? cancelToken,
  }) {
    final params = QueryParams(
      fields: homeCompactFields,
      sort: 'id',
      reverse: true,
      results: limit,
      page: 1,
    );
    return client.post(path, body: params.toJson(), cancelToken: cancelToken);
  }

  /// Returns VNs credited to a given staff member (identified by staff id
  /// `sid`, e.g. `s81`), with the staff's role extracted from each VN's
  /// `staff` array.
  Future<List<StaffVn>> byStaff(
    String staffId, {
    CancelToken? cancelToken,
  }) async {
    const fields =
        'title, titles{lang,title}, staff{id,aid,role,note}, va{staff{id},note,character{name,original}}';
    final result = await query(
      filters: ['staff', '=', ['id', '=', staffId]],
      fields: fields,
      sort: 'rating',
      reverse: true,
      results: 100,
      page: 1,
      cancelToken: cancelToken,
    );
    return result.results.map((vn) {
      String role = '';
      String? note;
      for (final s in vn.staff) {
        if (s.id == staffId) {
          role = s.role;
          note = s.note;
          break;
        }
      }
      if (role.isEmpty) {
        final chars = <String>[];
        var matchedVa = false;
        for (final entry in vn.va) {
          if (entry.staff?.id == staffId) {
            matchedVa = true;
            final cName = entry.character?.original?.isNotEmpty == true
                ? entry.character!.original!
                : entry.character?.name ?? '';
            if (cName.isNotEmpty && !chars.contains(cName)) {
              chars.add(cName);
            }
          }
        }
        if (matchedVa) {
          role = 'seiyuu';
          if (chars.isNotEmpty) {
            note = chars.join('、');
          }
        }
      }
      String? titleZh;
      String? titleJp;
      for (final t in vn.titles) {
        if (titleZh == null &&
            (t.lang == 'zh-Hans' || t.lang == 'zh-Hant' || t.lang == 'zh')) {
          titleZh = t.title;
        } else if (titleJp == null && t.lang == 'ja') {
          titleJp = t.title;
        }
        if (titleZh != null && titleJp != null) break;
      }
      return StaffVn(
        id: vn.id,
        role: role,
        title: vn.title,
        titleZh: titleZh,
        titleJp: titleJp,
        note: note,
      );
    }).toList();
  }

  Future<List<VnVaStaff>> voiceActorsByCharacter(
    String characterId, {
    CancelToken? cancelToken,
  }) async {
    const fields = 'va{staff{id,name,original},character{id}}';
    final result = await query(
      filters: ['character', '=', ['id', '=', characterId]],
      fields: fields,
      results: 100,
      cancelToken: cancelToken,
    );
    final actors = <String, VnVaStaff>{};
    for (final vn in result.results) {
      for (final entry in vn.va) {
        if (entry.character?.id == characterId && entry.staff != null) {
          actors[entry.staff!.id] = entry.staff!;
        }
      }
    }
    return actors.values.toList();
  }

  static final _random = math.Random();
}
