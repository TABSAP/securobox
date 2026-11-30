import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:video_player_app/config/app_release_config.dart';
import 'package:video_player_app/models/app_update_models.dart';
import 'package:video_player_app/services/store_release_source.dart';

/// Production update checker.
///
/// Version discovery comes from the public stores, not from a bespoke backend:
///  * iOS: Apple's public Lookup API (`country=pk`, no App Store Connect key).
///  * Android: a small, validated reader for the public Play listing.
///
/// The optional policy manifest only supplies minimum-supported/force policy
/// and optional version codes. If it is unavailable or invalid, store-based
/// checks still work normally and nothing is forced.
///
/// Install-time identity is read dynamically from package_info_plus:
///  * Android `versionName` + `versionCode`.
///  * iOS `CFBundleShortVersionString` + `CFBundleVersion`.
///
/// The compiled fallback URLs live in AppReleaseConfig only. Update checks are
/// started after the home screen is visible and are skipped entirely offline;
/// this class does not import or touch vault, PIN, biometric or key storage.
class AppUpdateService {
  AppUpdateService({
    String? endpoint,
    bool? enabled,
    http.Client? client,
    StoreReleaseSource? storeSource,
    Future<String> Function()? installedVersionLoader,
    Future<int?> Function()? installedVersionCodeLoader,
    Future<bool> Function()? connectivityCheck,
    Future<SharedPreferences> Function()? preferencesLoader,
    DateTime Function()? clock,
    UpdatePlatform? platform,
    Future<bool> Function(Uri)? storeLauncher,
    Duration checkInterval = defaultCheckInterval,
    Duration requestTimeout = defaultRequestTimeout,
  }) : _endpoint = (endpoint ?? defaultConfigUrl).trim(),
       _enabled = enabled ?? updateChecksEnabled,
       _client = client ?? http.Client(),
       _installedVersionLoader =
           installedVersionLoader ?? _loadInstalledVersion,
       _installedVersionCodeLoader =
           installedVersionCodeLoader ?? _loadInstalledVersionCode,
       _connectivityCheck = connectivityCheck ?? _hasConnectivity,
       _preferencesLoader = preferencesLoader ?? SharedPreferences.getInstance,
       _clock = clock ?? (() => DateTime.now()),
       _platform = platform ?? _detectPlatform(),
       _storeLauncher = storeLauncher ?? _launchExternal,
       _checkInterval = checkInterval,
       _requestTimeout = requestTimeout {
    _storeSource =
        storeSource ?? _defaultStoreSource(_platform, _client, _requestTimeout);
  }

  static final AppUpdateService instance = AppUpdateService();

  /// Optional force-update policy. Also accepts a compile-time override:
  ///   --dart-define=SECUROBOX_UPDATE_CONFIG_URL=https://...
  /// Set it to an empty string to disable policy fetching while retaining
  /// public-store version checks.
  static const String defaultConfigUrl = String.fromEnvironment(
    'SECUROBOX_UPDATE_CONFIG_URL',
    defaultValue: 'https://tabsap.github.io/securobox/update.json',
  );

  /// Compile-time kill switch, mainly for strictly offline builds.
  static const bool updateChecksEnabled = bool.fromEnvironment(
    'SECUROBOX_UPDATE_ENABLED',
    defaultValue: true,
  );

  static const String androidPackageId = AppReleaseConfig.androidApplicationId;
  static const String iosAppStoreId = AppReleaseConfig.iosAppId;
  static const String defaultAndroidStoreUrl = AppReleaseConfig.androidStoreUrl;
  static const String defaultIosStoreUrl = AppReleaseConfig.iosStoreUrl;

  static const Duration defaultCheckInterval = Duration(hours: 6);
  static const Duration defaultRequestTimeout = Duration(seconds: 10);
  static const int maxPolicyResponseBytes = 64 * 1024;

  static const String policyCacheKey = 'app_update_config_cache_v2';
  static const String storeCacheKey = 'app_store_release_cache_v2';

  /// Backwards-compatible alias for the policy cache.
  static const String cacheKey = policyCacheKey;

  final String _endpoint;
  final bool _enabled;
  final http.Client _client;
  final Future<String> Function() _installedVersionLoader;
  final Future<int?> Function() _installedVersionCodeLoader;
  final Future<bool> Function() _connectivityCheck;
  final Future<SharedPreferences> Function() _preferencesLoader;
  final DateTime Function() _clock;
  final UpdatePlatform _platform;
  final Future<bool> Function(Uri) _storeLauncher;
  final Duration _checkInterval;
  final Duration _requestTimeout;

  late final StoreReleaseSource _storeSource;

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
    if (_platform == UpdatePlatform.other) {
      return const UpdateCheckResult.skipped('unsupported-platform');
    }

    try {
      // Never touch the network or vault when offline. This runs only after
      // the home screen is visible (i.e. after unlock when a lock is enabled).
      if (!await _connectivityCheck()) {
        return const UpdateCheckResult.skipped('offline');
      }

      final installedRaw = await _installedVersionLoader();
      final installed = AppVersion.tryParse(installedRaw);
      if (installed == null) {
        return const UpdateCheckResult.skipped('invalid-installed-version');
      }
      final installedCode = await _readInstalledVersionCode();

      // Store lookup is authoritative for what is actually published. The
      // policy manifest runs in parallel but can never fail the check.
      final storeFuture = _storeRelease(forceRefresh: forceRefresh);
      final policyFuture = _policyForPlatform(forceRefresh: forceRefresh);

      final storeResult = await storeFuture;
      final release = storeResult.release;
      if (release == null) {
        if (kDebugMode) {
          debugPrint(
            '[SecuroBox update] store lookup failed: ${storeResult.reason}',
          );
        }
        return UpdateCheckResult.failed(storeResult.reason ?? 'unavailable');
      }

      final policy = await policyFuture;
      final config = _mergeStoreAndPolicy(release, policy);

      if (!config.isNewerThan(installed, installedCode: installedCode)) {
        return UpdateCheckResult.upToDate(
          installed: installed,
          platformConfig: config,
        );
      }

      return UpdateCheckResult.available(
        installed: installed,
        platformConfig: config,
        mandatory: config.isMandatoryFor(
          installed,
          installedCode: installedCode,
        ),
      );
    } catch (_) {
      return const UpdateCheckResult.failed('exception');
    }
  }

  PlatformUpdateConfig _mergeStoreAndPolicy(
    PublishedRelease release,
    PlatformUpdateConfig? policy,
  ) {
    var latestCode = release.versionCode;
    AppVersion? minimum;
    int? minimumCode;

    if (policy != null) {
      // A backend version code only applies to the same published version.
      if (latestCode == null && policy.latest == release.version) {
        latestCode = policy.latestVersionCode;
      }

      final candidateMinimum = policy.minimumSupported;
      // Never demand a minimum that is newer than what the store offers.
      if (candidateMinimum != null && candidateMinimum <= release.version) {
        minimum = candidateMinimum;
        minimumCode = policy.minimumSupportedVersionCode;
      }
    }

    return PlatformUpdateConfig(
      latest: release.version,
      latestVersionCode: latestCode,
      minimumSupported: minimum,
      minimumSupportedVersionCode: minimumCode,
      forceUpdate: policy?.forceUpdate ?? false,
      storeUrl: null,
      releaseNotes: release.releaseNotes ?? policy?.releaseNotes,
    );
  }

  Future<StoreLookupResult> _storeRelease({required bool forceRefresh}) async {
    if (!forceRefresh) {
      final cached = await _readStoreCache();
      if (cached != null) return StoreLookupResult.success(cached);
    }

    final result = await _storeSource.fetch();
    final release = result.release;
    if (release != null) {
      await _writeStoreCache(release);
    }
    return result;
  }

  Future<PublishedRelease?> _readStoreCache() async {
    try {
      final prefs = await _preferencesLoader();
      final raw = prefs.getString(storeCacheKey);
      if (raw == null || raw.isEmpty) return null;

      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      if (decoded['platform'] != _platform.name) return null;

      final fetchedAt = decoded['fetched_at'];
      if (fetchedAt is! int) return null;
      final age = _clock().difference(
        DateTime.fromMillisecondsSinceEpoch(fetchedAt),
      );
      if (age.isNegative || age >= _checkInterval) return null;

      final versionRaw = decoded['version'];
      if (versionRaw is! String) return null;
      final version = AppVersion.tryParse(versionRaw);
      if (version == null) return null;

      final codeRaw = decoded['code'];
      final versionCode = codeRaw is int && codeRaw >= 0 ? codeRaw : null;
      final notesRaw = decoded['notes'];
      final releaseNotes = notesRaw is String ? notesRaw : null;

      return PublishedRelease(
        version: version,
        versionCode: versionCode,
        releaseNotes: releaseNotes,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeStoreCache(PublishedRelease release) async {
    try {
      final prefs = await _preferencesLoader();
      await prefs.setString(
        storeCacheKey,
        jsonEncode({
          'fetched_at': _clock().millisecondsSinceEpoch,
          'platform': _platform.name,
          'version': release.version.toString(),
          'code': release.versionCode,
          'notes': release.releaseNotes,
        }),
      );
    } catch (_) {
      // A cache write failure only costs a future store request.
    }
  }

  Future<PlatformUpdateConfig?> _policyForPlatform({
    required bool forceRefresh,
  }) async {
    if (_endpoint.isEmpty) return null;

    final uri = Uri.tryParse(_endpoint);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      return null;
    }

    try {
      UpdateConfig? config;
      if (!forceRefresh) {
        config = await _readPolicyCache();
      }

      if (config == null) {
        final fetched = await _fetchPolicy(uri);
        config = fetched.config;
        if (config == null) {
          if (kDebugMode) {
            debugPrint(
              '[SecuroBox update] policy unavailable: ${fetched.reason}',
            );
          }
          return null;
        }
        final raw = fetched.raw;
        if (raw != null) await _writePolicyCache(raw);
      }

      return config.forPlatform(_platform);
    } catch (_) {
      // The policy is optional; a failure must never block a store-based
      // update or force anything.
      return null;
    }
  }

  Future<({UpdateConfig? config, Object? raw, String? reason})> _fetchPolicy(
    Uri uri,
  ) async {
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
        return (config: null, raw: null, reason: 'not-found');
      }
      if (response.statusCode != 200) {
        return (config: null, raw: null, reason: 'http-status');
      }
      if (response.bodyBytes.length > maxPolicyResponseBytes) {
        return (config: null, raw: null, reason: 'invalid-response');
      }

      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      final config = UpdateConfig.tryParse(decoded);
      if (config == null) {
        return (config: null, raw: null, reason: 'invalid-response');
      }
      return (config: config, raw: decoded, reason: null);
    } on TimeoutException {
      return (config: null, raw: null, reason: 'timeout');
    } on SocketException {
      return (config: null, raw: null, reason: 'network');
    } on http.ClientException {
      return (config: null, raw: null, reason: 'network');
    } catch (_) {
      return (config: null, raw: null, reason: 'invalid-response');
    }
  }

  Future<UpdateConfig?> _readPolicyCache() async {
    try {
      final prefs = await _preferencesLoader();
      final raw = prefs.getString(policyCacheKey);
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

  Future<void> _writePolicyCache(Object config) async {
    try {
      final prefs = await _preferencesLoader();
      await prefs.setString(
        policyCacheKey,
        jsonEncode({
          'fetched_at': _clock().millisecondsSinceEpoch,
          'config': config,
        }),
      );
    } catch (_) {
      // A cache write failure only costs a future policy request.
    }
  }

  /// Exact official store URL for this platform. The optional policy manifest
  /// cannot redirect users to a different listing.
  Uri? resolveStoreUri(PlatformUpdateConfig? config) {
    return switch (_platform) {
      UpdatePlatform.android => Uri.parse(AppReleaseConfig.androidStoreUrl),
      UpdatePlatform.ios => Uri.parse(AppReleaseConfig.iosStoreUrl),
      UpdatePlatform.other => null,
    };
  }

  /// Opens the exact official store listing. Returns false on failure; callers
  /// must not claim that an update was installed.
  Future<bool> openStore(PlatformUpdateConfig? config) async {
    if (_platform == UpdatePlatform.android) {
      final market = Uri.parse(AppReleaseConfig.androidMarketUrl);
      if (await _launch(market)) return true;
      return _launch(Uri.parse(AppReleaseConfig.androidStoreUrl));
    }
    if (_platform == UpdatePlatform.ios) {
      return _launch(Uri.parse(AppReleaseConfig.iosStoreUrl));
    }
    return false;
  }

  Future<bool> _launch(Uri uri) async {
    try {
      return await _storeLauncher(uri);
    } catch (_) {
      return false;
    }
  }

  Future<int?> _readInstalledVersionCode() async {
    try {
      return await _installedVersionCodeLoader();
    } catch (_) {
      // A non-numeric iOS CFBundleVersion must not break name comparison.
      return null;
    }
  }

  static StoreReleaseSource _defaultStoreSource(
    UpdatePlatform platform,
    http.Client client,
    Duration timeout,
  ) {
    return switch (platform) {
      UpdatePlatform.android => PlayStoreReleaseSource(
        client: client,
        timeout: timeout,
      ),
      UpdatePlatform.ios => AppleStoreReleaseSource(
        client: client,
        timeout: timeout,
      ),
      UpdatePlatform.other => const UnsupportedStoreReleaseSource(),
    };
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

  static Future<int?> _loadInstalledVersionCode() async {
    final info = await PackageInfo.fromPlatform();
    return int.tryParse(info.buildNumber);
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
