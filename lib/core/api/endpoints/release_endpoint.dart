import 'package:dio/dio.dart';

import '../../models/query_result.dart';
import '../../models/release.dart';
import '../vndb_client.dart';
import 'base_endpoint.dart';

/// Encapsulates queries against the `/release` endpoint.
class ReleaseEndpoint extends BaseEndpoint<Release> {
  ReleaseEndpoint(super.client);

  static const String listFields =
      'title, alttitle, released, platforms, languages{lang,title,main}, official, freeware, patch, '
      'images{id,url,thumbnail,type,sexual,violence}, '
      'vns{id,title,alttitle,titles{lang,title,main},rtype,image{id,url,thumbnail,sexual,violence}}';

  /// Lightweight fields used by home release carousels.
  static const String homeFields =
      'title, alttitle, released, platforms, languages{lang,title,main}, official, '
      'images{id,url,thumbnail,type,sexual,violence}, '
      'vns{id,title,alttitle,titles{lang,title,main},rtype,image{id,url,thumbnail,sexual,violence}}';

  /// Lightweight fields used by the VN detail page releases tab & publisher row.
  static const String vnListFields =
      'title, alttitle, released, platforms, official, languages{lang,title,main}, producers{id,name,publisher}';

  static const String detailFields =
      'title, alttitle, languages{lang,title,latin,mtl,main}, platforms,'
      'media{medium,qty}, vns{rtype,id,title,alttitle,titles{lang,title,main},image{id,url,thumbnail,sexual,violence}}, '
      'producers{id,name,original,developer,publisher,type},'
      'images{id,url,thumbnail,dims,type,sexual,violence}, released, minage, patch, freeware,'
      'uncensored, official, has_ero, resolution, engine, voiced, notes, gtin, catalog,'
      'extlinks{url,label}';

  @override
  String get path => '/release';

  @override
  Release fromJson(Map<String, dynamic> json) => Release.fromJson(json);

  @override
  String get defaultSort => 'released';

  Future<Release> getById(String id, {CancelToken? cancelToken}) async {
    final result = await query(
      filters: ['id', '=', id],
      fields: detailFields,
      results: 1,
      cancelToken: cancelToken,
    );
    if (result.results.isEmpty) {
      throw VndbApiException(404, 'Release $id not found');
    }
    return result.results.first;
  }

  Future<QueryResult<Release>> byVn(
    String vnId, {
    int page = 1,
    int results = 100,
    CancelToken? cancelToken,
  }) {
    return query(
      filters: ['vn', '=', ['id', '=', vnId]],
      fields: vnListFields,
      sort: 'released',
      results: results,
      page: page,
      cancelToken: cancelToken,
    );
  }

  Future<QueryResult<Release>> getUpcoming({
    int limit = 5,
    CancelToken? cancelToken,
  }) {
    return query(
      filters: ['released', '>', 'today'],
      fields: homeFields,
      sort: 'released',
      reverse: false,
      results: limit,
      page: 1,
      cancelToken: cancelToken,
    );
  }

  Future<Map<String, dynamic>> getUpcomingRaw({
    int limit = 10,
    CancelToken? cancelToken,
  }) {
    final params = QueryParams(
      filters: const ['released', '>', 'today'],
      fields: homeFields,
      sort: 'released',
      reverse: false,
      results: limit,
      page: 1,
    );
    return client.post(path, body: params.toJson(), cancelToken: cancelToken);
  }

  Future<QueryResult<Release>> getJustReleased({
    int limit = 5,
    CancelToken? cancelToken,
  }) {
    return query(
      filters: ['released', '<=', 'today'],
      fields: homeFields,
      sort: 'released',
      reverse: true,
      results: limit,
      page: 1,
      cancelToken: cancelToken,
    );
  }

  Future<Map<String, dynamic>> getJustReleasedRaw({
    int limit = 10,
    CancelToken? cancelToken,
  }) {
    final params = QueryParams(
      filters: const ['released', '<=', 'today'],
      fields: homeFields,
      sort: 'released',
      reverse: true,
      results: limit,
      page: 1,
    );
    return client.post(path, body: params.toJson(), cancelToken: cancelToken);
  }

  Future<QueryResult<Release>> search(
    String term, {
    int page = 1,
    int results = 20,
    bool upcoming = false,
    CancelToken? cancelToken,
  }) {
    if (term.isEmpty) {
      return list(
        page: page,
        results: results,
        upcoming: upcoming,
        cancelToken: cancelToken,
      );
    }
    return query(
      filters: ['search', '=', term],
      fields: listFields,
      sort: 'searchrank',
      results: results,
      page: page,
      cancelToken: cancelToken,
    );
  }

  Future<QueryResult<Release>> list({
    int page = 1,
    int results = 20,
    bool upcoming = false,
    CancelToken? cancelToken,
  }) {
    return query(
      filters: upcoming
          ? const ['released', '>', 'today']
          : const ['released', '<=', 'today'],
      fields: listFields,
      sort: 'released',
      reverse: !upcoming,
      results: results,
      page: page,
      cancelToken: cancelToken,
    );
  }
}
