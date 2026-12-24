import 'package:dio/dio.dart';

import '../../models/stats.dart';
import '../vndb_client.dart';

/// Encapsulates the `GET /stats` endpoint.
class StatsEndpoint {
  StatsEndpoint(this.client);

  final VndbClient client;

  Future<Map<String, dynamic>> getStatsRaw({CancelToken? cancelToken}) {
    return client.get('/stats', cancelToken: cancelToken);
  }

  Future<Stats> getStats({CancelToken? cancelToken}) async {
    final json = await getStatsRaw(cancelToken: cancelToken);
    return Stats.fromJson(json);
  }
}
