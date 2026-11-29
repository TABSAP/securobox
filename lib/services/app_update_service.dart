import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:video_player_app/models/app_update_models.dart';

/// Fetches and validates the app update manifest.
///
/// The backend is intentionally a static JSON file (no account, no vault data,
/// no authentication), hosted at the project's GitHub Pages site by default.
/// A deployment can override it at build time:
///
///   flutter build appbundle --release \
///     --dart-define=SECUROBOX_UPDATE_CONFIG_URL=https://example.com/update.json
///
/// Update checks can be disabled entirely with:
///
///   --dart-define=SECUROBOX_UPDATE_ENABLED=false
///
/// Expected payload (Android and iOS sections are independent):
///
///   {
///     "android": {
///       "latest_version": "1.0.2",
///       "minimum_supported_version": "1.0.0",
///       "force_update": false,
///       "store_url": "https://play.google.com/store/apps/details?id=app.securobox.vault",
///       "release_notes": "backend metadata only"
///     },
///     "ios": { ... }
///   }
///
/// The latest version is never hardcoded in Dart source.
class AppUpdateService {
  AppUpdateService({
    String? endpoint,
    bool? enabled,
    http.Client? client,
    Future<String> Function()? installedVersionLoader,
    Future<bool> Function()? connectivityCheck,
    Future<SharedPreferences> Function()? preferencesLoader,
    DateTime Function()? clock,
    UpdatePlatform? platform,
    Future<bool> Function(Uri)? storeLauncher,
    String? iosStoreUrlFallback,
    Duration checkInterval = defaultCheckInterval,
    Duration requestTimeout = defaultRequestTimeout,
  }) : _endpoint = (endpoint ?? defaultConfigUrl).trim(),
       _enabled = enabled ?? updateChecksEnabled,
       _client = client ?? http.Client(),
       _installedVersionLoader =
           installedVersionLoader ?? _loadInstalledVersion,
       _connectivityCheck = connectivityCheck ?? _hasConnectivity,
       _preferencesLoader = preferencesLoader ?? SharedPreferences.getInstance,
       _clock = clock ?? (() => DateTime.now()),
       _platform = platform ?? _detectPlatform(),
       _storeLauncher = storeLauncher ?? _launchExternal,
       _iosStoreUrlFallback = iosStoreUrlFallback ?? defaultIosStoreUrl,
       _checkInterval = checkInterval,
       _requestTimeout = requestTimeout;

  static final AppUpdateService instance = AppUpdateService();

  /// Backend manifest. Override with `--dart-define=SECUROBOX_UPDATE_CONFIG_URL`.
  static const String defaultConfigUrl = String.fromEnvironment(
    'SECUROBOX_UPDATE_CONFIG_URL',
    defaultValue: 'https://tabsap.github.io/securobox/update.json',
  );

  /// Compile-time kill switch, mainly for strictly offline builds.
  static const bool updateChecksEnabled = bool.fromEnvironment(
    'SECUROBOX_UPDATE_ENABLED',
    defaultValue: true,
  );

  static const String androidPackageId = 'app.securobox.vault';
  static const String iosAppStoreId = '6787632685';
  static const String defaultAndroidStoreUrl =
      'https://play.google.com/store/apps/details?id=$androidPackageId';
  static const String defaultIosStoreUrl =
      'https://apps.apple.com/app/id$iosAppStoreId';

  static const Duration defaultCheckInterval = Duration(hours: 6);
  static const Duration defaultRequestTimeout = Duration(seconds: 5);
  static const int maxResponseBytes = 64 * 1024;

  @visibleForTesting
  static const String cacheKey = 'app_update_config_cache_v2';

  static final Uri _defaultAndroidStoreUri = Uri.parse(defaultAndroidStoreUrl);

  final String _endpoint;
  final bool _enabled;
  final http.Client _client;
  final Future<String> Function() _installedVersionLoader;
  final Future<bool> Function() _connectivityCheck;
  final Future<SharedPreferences> Function() _preferencesLoader;
  final DateTime Function() _clock;
  final UpdatePlatform _platform;
  final Future<bool> Function(Uri) _storeLauncher;
  final String _iosStoreUrlFallback;
  final Duration _checkInterval;
  final Duration _requestTimeout;

  Future<UpdateCheckResult>? _inFlight;

  /// Runs one update check. Concurrent callers share the same request.
  Future<UpdateCheckResult> check({bool forceRefresh = false}) {
    final existing = _inFlight;
    if (existing != null) return existing;

    final future = _runCheck(forceRefresh: forceRefresh);
    _inFlight = future;
    unawaited(
      future.whenComplete(() {
        if (identical(_inFlight, future)) _inFlight = null;
      }),
    );
    return future;
  }

  Future<UpdateCheckResult> _runCheck({required bool forceRefresh}) async {
    if (!_enabled) {
      return const UpdateCheckResult.skipped('disabled');
    }
    if (_endpoint.isEmpty) {
      return const UpdateCheckResult.skipped('not-configured');
    }
    if (_platform == UpdatePlatform.other) {
      return const UpdateCheckResult.skipped('unsupported-platform');
    }

    final uri = Uri.tryParse(_endpoint);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      return const UpdateCheckResult.failed('invalid-endpoint');
    }

    try {
      // Offline-first: no network path means no check and no prompt. This runs
      // only after the home screen is visible, never before vault unlock.
      if (!await _connectivityCheck()) {
        return const UpdateCheckResult.skipped('offline');
      }

      final installedRaw = await _installedVersionLoader();
      final installed = AppVersion.tryParse(installedRaw);
      if (installed == null) {
        return const UpdateCheckResult.skipped('invalid-installed-version');
      }

      UpdateConfig? config;
      if (!forceRefresh) {
        final cached = await _readCache();
        if (cached != null && cached.forPlatform(_platform) != null) {
          config = cached;
        }
      }
      if (config == null) {
        final fetched = await _fetch(uri);
        config = fetched.config;
        if (config == null) {
          return UpdateCheckResult.failed(fetched.reason ?? 'unavailable');
        }
      }

      final platformConfig = config.forPlatform(_platform);
      if (platformConfig == null) {
        return const UpdateCheckResult.skipped('no-config-for-platform');
      }
      if (platformConfig.latest <= installed) {
        return UpdateCheckResult.upToDate(
          installed: installed,
          platformConfig: platformConfig,
        );
      }

      return UpdateCheckResult.available(
        installed: installed,
        platformConfig: platformConfig,
        mandatory: platformConfig.isMandatoryFor(installed),
      );
    } catch (_) {
      // Any network, parse or storage failure is silent. A failed or invalid
      // check must never force an update or interfere with the vault.
      return const UpdateCheckResult.failed('exception');
    }
  }

  Future<({UpdateConfig? config, String? reason})> _fetch(Uri uri) async {
    try {
      final response = await _client
          .get(
            uri,
            headers: const {
              'Accept': 'application/json',
              'Cache-Control': 'no-cache',
              'User-Agent': 'SecuroBox-UpdateCheck',
            },
          )
          .timeout(_requestTimeout);

      if (response.statusCode == 404) {
        return (config: null, reason: 'not-found');
      }
      if (response.statusCode != 200) {
        return (config: null, reason: 'http-status');
      }
      if (response.bodyBytes.length > maxResponseBytes) {
        return (config: null, reason: 'invalid-response');
      }

      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      final config = UpdateConfig.tryParse(decoded);
      if (config == null) {
        return (config: null, reason: 'invalid-response');
      }

      await _writeCache(decoded);
      return (config: config, reason: null);
    } on TimeoutException {
      return (config: null, reason: 'timeout');
    } on SocketException {
      return (config: null, reason: 'network');
    } on http.ClientException {
      return (config: null, reason: 'network');
    } catch (_) {
      return (config: null, reason: 'invalid-response');
    }
  }

  Future<UpdateConfig?> _readCache() async {
    try {
      final prefs = await _preferencesLoader();
      final raw = prefs.getString(cacheKey);
      if (raw == null || raw.isEmpty) return null;

      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final fetchedAt = decoded['fetched_at'];
      if (fetchedAt is! int) return null;

      final age = _clock().difference(
        DateTime.fromMillisecondsSinceEpoch(fetchedAt),
      );
      if (age.isNegative || age >= _checkInterval) return null;

      return UpdateConfig.tryParse(decoded['config']);
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeCache(Object config) async {
    try {
      final prefs = await _preferencesLoader();
      await prefs.setString(
        cacheKey,
        jsonEncode({
          'fetched_at': _clock().millisecondsSinceEpoch,
          'config': config,
        }),
      );
    } catch (_) {
      // A cache write failure only costs a future network request.
    }
  }

  /// Resolves the store URL for this platform, rejecting hostile or
  /// wrong-app URLs from the backend.
  Uri? resolveStoreUri(PlatformUpdateConfig? config) {
    final configured = _normalizedStoreUri(config?.storeUrl);
    if (configured != null) return configured;
    if (_platform == UpdatePlatform.android) return _defaultAndroidStoreUri;
    if (_platform == UpdatePlatform.ios) {
      return _normalizedStoreUri(_iosStoreUrlFallback) ??
          Uri.parse(defaultIosStoreUrl);
    }
    return null;
  }

  Uri? _normalizedStoreUri(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final uri = Uri.tryParse(raw.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return null;
    }

    final host = uri.host.toLowerCase();
    switch (_platform) {
      case UpdatePlatform.android:
        if (host != 'play.google.com') return null;
        if (uri.queryParameters['id'] != androidPackageId) return null;
        return Uri.https('play.google.com', '/store/apps/details', {
          'id': androidPackageId,
        });
      case UpdatePlatform.ios:
        if (host != 'apps.apple.com' && host != 'itunes.apple.com') {
          return null;
        }
        final match = RegExp(r'/id(\d+)(?:/|$)').firstMatch(uri.path);
        if (match == null || match.group(1) != iosAppStoreId) return null;
        // Drop tracking/review query parameters; open the app listing itself.
        return Uri.https(host, uri.path);
      case UpdatePlatform.other:
        return null;
    }
  }

  /// Opens the official store listing. Returns false when no store could be
  /// opened; the UI reports that gracefully and never claims an update landed.
  Future<bool> openStore(PlatformUpdateConfig? config) async {
    final uri = resolveStoreUri(config);
    if (uri == null) return false;

    if (_platform == UpdatePlatform.android) {
      final marketUri = Uri.parse('market://details?id=$androidPackageId');
      if (await _launch(marketUri)) return true;
    }
    return _launch(uri);
  }

  Future<bool> _launch(Uri uri) async {
    try {
      return await _storeLauncher(uri);
    } catch (_) {
      return false;
    }
  }

  static UpdatePlatform _detectPlatform() {
    try {
      if (Platform.isAndroid) return UpdatePlatform.android;
      if (Platform.isIOS) return UpdatePlatform.ios;
    } catch (_) {}
    return UpdatePlatform.other;
  }

  static Future<String> _loadInstalledVersion() async {
    final info = await PackageInfo.fromPlatform();
    return info.version;
  }

  static Future<bool> _hasConnectivity() async {
    try {
      final results = await Connectivity().checkConnectivity();
      return results.any((result) => result != ConnectivityResult.none);
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _launchExternal(Uri uri) async {
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }
}
