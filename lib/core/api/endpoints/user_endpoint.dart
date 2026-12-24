import 'package:dio/dio.dart';

import '../../models/user_info.dart';
import '../vndb_client.dart';

/// Encapsulates the `GET /user` lookup endpoint.
class UserEndpoint {
  UserEndpoint(this.client);

  final VndbClient client;

  /// Default extra fields requested when looking up users.
  static const String defaultFields = 'lengthvotes,lengthvotes_sum';

  static final RegExp _vndbUserUrlPattern = RegExp(
    r'(?:https?://)?(?:www\.)?vndb\.org/(u\d+)(?:[/?#].*)?$',
    caseSensitive: false,
  );
  static final RegExp _userIdPattern = RegExp(
    r'^u\d+$',
    caseSensitive: false,
  );

  /// Normalizes a raw user lookup input.
  static String normalizeQuery(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final urlMatch = _vndbUserUrlPattern.firstMatch(trimmed);
    if (urlMatch != null) {
      return urlMatch.group(1)!.toLowerCase();
    }
    if (_userIdPattern.hasMatch(trimmed)) {
      return trimmed.toLowerCase();
    }
    return trimmed;
  }

  /// Looks up one or more users by id or username, automatically chunking
  /// large rosters into batches of 50 to avoid GET query-string limits.
  Future<Map<String, UserRecord?>> lookup(
    List<String> queries, {
    String fields = '',
    CancelToken? cancelToken,
  }) async {
    final cleaned = queries
        .map(normalizeQuery)
        .where((q) => q.isNotEmpty)
        .toSet()
        .toList();
    if (cleaned.isEmpty) return {};

    const batchSize = 50;
    final merged = <String, UserRecord?>{};
    for (var i = 0; i < cleaned.length; i += batchSize) {
      final chunk = cleaned.sublist(
        i,
        (i + batchSize).clamp(0, cleaned.length),
      );
      final params = <String, dynamic>{
        'q': chunk.length == 1 ? chunk.first : chunk,
        if (fields.isNotEmpty) 'fields': fields,
      };
      final json = await client.get(
        '/user',
        queryParameters: params,
        cancelToken: cancelToken,
      );
      for (final entry in json.entries) {
        merged[entry.key] = entry.value == null
            ? null
            : UserRecord.fromJson(entry.value as Map<String, dynamic>);
      }
    }
    return merged;
  }

  /// Convenience: look up a single user.
  Future<UserRecord?> get(
    String idOrUsername, {
    String fields = defaultFields,
    CancelToken? cancelToken,
  }) async {
    final normalized = normalizeQuery(idOrUsername);
    if (normalized.isEmpty) return null;
    final result = await lookup(
      [normalized],
      fields: fields,
      cancelToken: cancelToken,
    );
    if (result.containsKey(normalized)) {
      return result[normalized];
    }
    return result.values.isEmpty ? null : result.values.first;
  }
}
