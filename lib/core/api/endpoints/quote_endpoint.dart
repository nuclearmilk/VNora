import 'package:dio/dio.dart';

import '../../models/query_result.dart';
import '../../models/quote.dart';
import '../vndb_client.dart';
import 'base_endpoint.dart';

/// Encapsulates queries against the `/quote` endpoint.
class QuoteEndpoint extends BaseEndpoint<Quote> {
  QuoteEndpoint(super.client);

  static const String listFields =
      'quote, score, vn{id,title,alttitle,titles{lang,title,main}}, character{id,name}';

  @override
  String get path => '/quote';

  @override
  Quote fromJson(Map<String, dynamic> json) => Quote.fromJson(json);

  Future<Quote> random({CancelToken? cancelToken}) async {
    final result = await query(
      filters: ['random', '=', 1],
      fields: listFields,
      results: 1,
      cancelToken: cancelToken,
    );
    if (result.results.isEmpty) {
      throw VndbApiException(404, 'No quotes available');
    }
    return result.results.first;
  }

  Future<QueryResult<Quote>> byVn(String vnId, {CancelToken? cancelToken}) {
    return query(
      filters: ['vn', '=', ['id', '=', vnId]],
      fields: listFields,
      sort: 'score',
      reverse: true,
      cancelToken: cancelToken,
    );
  }
}
