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
  ///
  /// Accepts usernames (`yorhel`), user IDs (`u2` / `U2`), or VNDB profile
  /// URLs (`https://vndb.org/u2`, `vndb.org/u2/ulist`).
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

  /// Looks up one or more users by id or username.
  ///
  /// Returns a map keyed by the original query strings, with `null` values
  /// when no user matches.
  Future<Map<String, UserRecord?>> lookup(
    List<String> queries, {
    String fields = '',
  }) async {
    final cleaned = queries
        .map(normalizeQuery)
        .where((q) => q.isNotEmpty)
        .toSet()
        .toList();
    if (cleaned.isEmpty) return {};
    final params = <String, dynamic>{
      'q': cleaned.length == 1 ? cleaned.first : cleaned,
      if (fields.isNotEmpty) 'fields': fields,
    };
    final json = await client.get('/user', queryParameters: params);
    return json.map(
      (key, value) => MapEntry(
        key,
        value == null
            ? null
            : UserRecord.fromJson(value as Map<String, dynamic>),
      ),
    );
  }

  /// Convenience: look up a single user.
  Future<UserRecord?> get(
    String idOrUsername, {
    String fields = defaultFields,
  }) async {
    final normalized = normalizeQuery(idOrUsername);
    if (normalized.isEmpty) return null;
    final result = await lookup([normalized], fields: fields);
    if (result.containsKey(normalized)) {
      return result[normalized];
    }
    return result.values.isEmpty ? null : result.values.first;
  }
}
