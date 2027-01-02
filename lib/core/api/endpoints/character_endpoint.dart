import 'package:dio/dio.dart';

import '../../models/character.dart';
import '../../models/query_result.dart';
import '../vndb_client.dart';
import 'base_endpoint.dart';

/// Encapsulates queries against the `/character` endpoint.
class CharacterEndpoint extends BaseEndpoint<Character> {
  CharacterEndpoint(super.client);

  static const String listFields =
      'name, original, image{id,url,sexual,violence},'
      'vns{role,id,title,alttitle,titles{lang,title,main}}';

  /// Minimal fields for staff detail voiced-characters section.
  static const String seiyuuListFields =
      'name, original, vns{id,title,alttitle,titles{lang,title,main}}';

  /// Minimal fields for trait detail character listing (only name/original rendered).
  static const String traitListFields = 'name, original';

  /// Minimal fields for the home page today's-birthdays strip.
  static const String birthdayFields =
      'name, original, image{id,url,sexual,violence}';

  static const String detailFields =
      'name, original, aliases, description, image{id,url,dims,sexual,violence},'
      'blood_type, height, weight, bust, waist, hips, cup, age, birthday, sex, gender,'
      'vns{spoiler,role,id,title,alttitle,titles{lang,title,main},release{id,title}},'
      'traits{id,name,spoiler,lie,group_id,group_name,sexual}';

  @override
  String get path => '/character';

  @override
  Character fromJson(Map<String, dynamic> json) => Character.fromJson(json);

  @override
  String get defaultSort => 'name';

  Future<Character> getById(String id, {CancelToken? cancelToken}) async {
    final result = await query(
      filters: ['id', '=', id],
      fields: detailFields,
      results: 1,
      cancelToken: cancelToken,
    );
    if (result.results.isEmpty) {
      throw VndbApiException(404, 'Character $id not found');
    }
    return result.results.first;
  }

  Future<QueryResult<Character>> byVn(
    String vnId, {
    int results = 50,
    CancelToken? cancelToken,
  }) {
    return query(
      filters: ['vn', '=', ['id', '=', vnId]],
      fields: listFields,
      results: results,
      cancelToken: cancelToken,
    );
  }

  Future<QueryResult<Character>> bySeiyuu(
    String staffId, {
    int results = 100,
    CancelToken? cancelToken,
  }) {
    return query(
      filters: ['seiyuu', '=', ['id', '=', staffId]],
      fields: seiyuuListFields,
      sort: 'name',
      results: results,
      cancelToken: cancelToken,
    );
  }

  Future<QueryResult<Character>> byTrait(
    String traitId, {
    int page = 1,
    int results = 20,
    CancelToken? cancelToken,
  }) {
    return query(
      filters: ['trait', '=', traitId],
      fields: traitListFields,
      sort: 'name',
      results: results,
      page: page,
      cancelToken: cancelToken,
    );
  }

  Future<QueryResult<Character>> search(
    String term, {
    int page = 1,
    CancelToken? cancelToken,
  }) {
    if (term.isEmpty) return list(page: page, cancelToken: cancelToken);
    return query(
      filters: ['search', '=', term],
      fields: listFields,
      sort: 'searchrank',
      page: page,
      cancelToken: cancelToken,
    );
  }

  /// Browse all characters, sorted by name.
  Future<QueryResult<Character>> list({
    int page = 1,
    int results = 50,
    CancelToken? cancelToken,
  }) {
    return query(
      fields: listFields,
      sort: 'name',
      results: results,
      page: page,
      cancelToken: cancelToken,
    );
  }

  /// 查询今天生日的角色，使用 VNDB birthday 过滤器 [month, day]。
  Future<QueryResult<Character>> byBirthday(
    int month,
    int day, {
    int results = 50,
    CancelToken? cancelToken,
  }) {
    return query(
      filters: ['birthday', '=', [month, day]],
      fields: birthdayFields,
      sort: 'name',
      results: results,
      page: 1,
      cancelToken: cancelToken,
    );
  }

  /// Raw response for today's birthday characters (for SWR caching).
  Future<Map<String, dynamic>> byBirthdayRaw(
    int month,
    int day, {
    int results = 30,
    CancelToken? cancelToken,
  }) {
    final params = QueryParams(
      filters: ['birthday', '=', [month, day]],
      fields: birthdayFields,
      sort: 'name',
      results: results,
      page: 1,
    );
    return client.post(path, body: params.toJson(), cancelToken: cancelToken);
  }
}
