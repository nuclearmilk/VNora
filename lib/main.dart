import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'core/constants/app_constants.dart';
import 'core/models/user_info.dart';
import 'core/providers/cache_utils.dart';
import 'core/providers/prefs_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  // Keep decoded thumbnail covers warm in RAM so scrolling back is instant.
  PaintingBinding.instance.imageCache.maximumSize = 500;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 128 * 1024 * 1024;

  final startup = await Future.wait<dynamic>([
    SharedPreferences.getInstance(),
    getApplicationSupportDirectory().then<Directory?>(
      (d) => d,
      onError: (_, __) => null,
    ),
  ]);
  final prefs = startup[0] as SharedPreferences;
  SwrFileStore.cacheDir = startup[1] as Directory?;
  final preloadedAuth = await _loadPreloadedAuth(prefs);

  runApp(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        preloadedAuthProvider.overrideWithValue(preloadedAuth),
      ],
      child: const VndbApp(),
    ),
  );
}

Future<PreloadedAuth> _loadPreloadedAuth(SharedPreferences prefs) async {
  final hasSavedFlag = prefs.getBool(AppConstants.hasSavedTokenKey);
  final uid = prefs.getString(AppConstants.userIdKey);
  final uname = prefs.getString(AppConstants.usernameKey);
  final perms = prefs.getStringList(AppConstants.userPermissionsKey);

  // Fast path #1: known guest (never signed in or explicitly signed out).
  // Completely skips Android KeyStore initialization on cold start!
  if (hasSavedFlag == false) {
    return const PreloadedAuth();
  }

  // Fast path #2: already have cached non-sensitive user metadata from a
  // previous session -> render immediately and hydrate API token in background.
  if (uid != null && uid.isNotEmpty) {
    if (hasSavedFlag == null) {
      await prefs.setBool(AppConstants.hasSavedTokenKey, true);
    }
    return PreloadedAuth(
      user: UserInfo(
        id: uid,
        username: uname ?? '',
        permissions: perms ?? const [],
      ),
      hasDeferredToken: true,
    );
  }

  // One-time upgrade migration path (v1.3.10 or first launch before flag existed).
  const storage = FlutterSecureStorage();
  final token = await storage
      .read(key: AppConstants.tokenKey)
      .then<String?>((v) => v, onError: (_, __) => null);
  if (token == null || token.isEmpty) {
    await prefs.setBool(AppConstants.hasSavedTokenKey, false);
    return const PreloadedAuth();
  }

  await prefs.setBool(AppConstants.hasSavedTokenKey, true);
  final legacy = await Future.wait<String?>([
    storage
        .read(key: AppConstants.userIdKey)
        .then<String?>((v) => v, onError: (_, __) => null),
    storage
        .read(key: AppConstants.usernameKey)
        .then<String?>((v) => v, onError: (_, __) => null),
  ]);
  final legacyUid = legacy[0];
  final legacyName = legacy[1];
  if (legacyUid != null && legacyUid.isNotEmpty) {
    await prefs.setString(AppConstants.userIdKey, legacyUid);
    if (legacyName != null && legacyName.isNotEmpty) {
      await prefs.setString(AppConstants.usernameKey, legacyName);
    }
  }

  final user = (legacyUid != null && legacyUid.isNotEmpty)
      ? UserInfo(
          id: legacyUid,
          username: legacyName ?? '',
          permissions: perms ?? const [],
        )
      : null;

  return PreloadedAuth(token: token, user: user);
}
