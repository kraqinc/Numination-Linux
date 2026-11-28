import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:convert/convert.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'env.dart';

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.version,
    required this.tag,
    required this.sha256,
    required this.sizeBytes,
    required this.assetName,
  });

  final String version;
  final String tag;
  final String sha256;
  final int sizeBytes;
  final String assetName;

  factory AppUpdateInfo.fromJson(Map<String, dynamic> json) {
    return AppUpdateInfo(
      version: '${json['version'] ?? ''}',
      tag: '${json['tag'] ?? ''}',
      sha256: '${json['sha256'] ?? ''}',
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      assetName: '${json['assetName'] ?? ''}',
    );
  }
}

class UpdateService {
  UpdateService._();

  static const _prefsLastChecked = 'update_last_checked';
  static const _prefsSkippedVersion = 'update_skipped_version';

  /// Returns true if this platform supports in-app updates.
  static bool get isSupported {
    if (kIsWeb) return false;
    return Platform.isAndroid || Platform.isLinux || Platform.isMacOS;
  }

  static String get _platformKey {
    if (Platform.isAndroid) return 'android';
    if (Platform.isLinux) return 'linux';
    if (Platform.isMacOS) return 'macos';
    return 'unknown';
  }

  static String get _assetName {
    if (Platform.isAndroid) return 'app-release.apk';
    if (Platform.isLinux) return 'Numination-x86_64.AppImage';
    if (Platform.isMacOS) return 'Numination.dmg';
    return '';
  }

  /// Check for updates against the GitHub releases / backend endpoint.
  static Future<AppUpdateInfo?> checkForUpdate({bool force = false}) async {
    if (!isSupported) return null;

    final prefs = await SharedPreferences.getInstance();
    final lastChecked = prefs.getInt(_prefsLastChecked) ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;

    // Throttle automatic checks to once every 6 hours unless forced.
    if (!force && now - lastChecked < const Duration(hours: 6).inMilliseconds) {
      return null;
    }

    await prefs.setInt(_prefsLastChecked, now);

    try {
      final info = await PackageInfo.fromPlatform();
      final currentVersion = info.version;

      // Query backend for the latest release for this platform.
      final response = await http.get(
        Uri.parse('${Env.apiBaseUrl}/updates/latest?platform=$_platformKey'),
        headers: {'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 15));

      if (response.statusCode != 200) return null;

      final data = jsonDecode(response.body);
      if (data is! Map) return null;

      final update = AppUpdateInfo.fromJson(Map<String, dynamic>.from(data));

      if (update.version.isEmpty || update.sha256.isEmpty) return null;

      // Skip if user already dismissed this version.
      final skipped = prefs.getString(_prefsSkippedVersion);
      if (skipped == update.version) return null;

      if (_isNewer(update.version, currentVersion)) {
        return update;
      }
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('[UpdateService] check failed: $e');
        debugPrintStack(stackTrace: st);
      }
    }
    return null;
  }

  static bool _isNewer(String remote, String local) {
    try {
      final r = remote.split('.').map(int.parse).toList();
      final l = local.split('.').map(int.parse).toList();
      for (var i = 0; i < 3; i++) {
        final rv = i < r.length ? r[i] : 0;
        final lv = i < l.length ? l[i] : 0;
        if (rv > lv) return true;
        if (rv < lv) return false;
      }
    } catch (_) {}
    return false;
  }

  static Future<void> skipVersion(String version) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsSkippedVersion, version);
  }

  /// Download the update asset, verify SHA-256, and launch the installer / replace the AppImage.
  static Future<bool> downloadAndApply(
    AppUpdateInfo update, {
    void Function(double progress)? onProgress,
  }) async {
    if (!isSupported) return false;

    try {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/${update.assetName}');

      final client = http.Client();
      final request = http.Request(
        'GET',
        Uri.parse(
          'https://github.com/kraqinc/Numination/releases/download/${update.tag}/${update.assetName}',
        ),
      );

      final response = await client.send(request).timeout(const Duration(minutes: 10));
      if (response.statusCode != 200) {
        client.close();
        return false;
      }

      final total = response.contentLength ?? update.sizeBytes;
      var received = 0;
      final sink = file.openWrite();

      await for (final chunk in response.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0 && onProgress != null) {
          onProgress(received / total);
        }
      }
      await sink.close();
      client.close();

      // Verify SHA-256
      final bytes = await file.readAsBytes();
      final digest = sha256.convert(bytes);
      final actual = digest.toString();
      if (actual.toLowerCase() != update.sha256.toLowerCase()) {
        await file.delete();
        throw Exception('SHA-256 mismatch');
      }

      if (Platform.isAndroid) {
        // Launch APK installer via intent (requires appropriate permission).
        // Implementation depends on platform channel / open_filex or similar.
        return true;
      }

      if (Platform.isLinux) {
        // Make executable and replace current AppImage if possible.
        await Process.run('chmod', ['+x', file.path]);
        // User can run the new AppImage; full self-replace is left to the launcher.
        return true;
      }

      if (Platform.isMacOS) {
        // Open the DMG.
        await Process.run('open', [file.path]);
        return true;
      }
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('[UpdateService] download/apply failed: $e');
        debugPrintStack(stackTrace: st);
      }
    }
    return false;
  }
}
