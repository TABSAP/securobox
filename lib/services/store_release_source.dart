import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'package:video_player_app/config/app_release_config.dart';
import 'package:video_player_app/models/app_update_models.dart';

/// A release read from the public store.
class PublishedRelease {
  const PublishedRelease({
    required this.version,
    this.versionCode,
    this.releaseNotes,
  });

  final AppVersion version;
  final int? versionCode;
  final String? releaseNotes;
}

class StoreLookupResult {
  const StoreLookupResult._({this.release, this.reason});

  const StoreLookupResult.success(PublishedRelease release)
    : this._(release: release);

  const StoreLookupResult.failure(String reason) : this._(reason: reason);

  final PublishedRelease? release;

  /// Diagnostic reason ("timeout", "network", "not-found", ...).
  final String? reason;

  bool get hasRelease => release != null;
}

/// Platform-specific public-store version lookup.
abstract interface class StoreReleaseSource {
  Future<StoreLookupResult> fetch();
}

class UnsupportedStoreReleaseSource implements StoreReleaseSource {
  const UnsupportedStoreReleaseSource();

  @override
  Future<StoreLookupResult> fetch() async =>
      const StoreLookupResult.failure('unsupported-platform');
}

/// Reads the latest version from Apple's public lookup API.
///
/// This is an official, unauthenticated endpoint. It returns the App Store
/// version name; the public response does not include CFBundleVersion, so the
/// installed build number is only compared when an optional policy supplies it.
class AppleStoreReleaseSource implements StoreReleaseSource {
  AppleStoreReleaseSource({
    required http.Client client,
    Duration timeout = const Duration(seconds: 10),
  }) : _client = client,
       _timeout = timeout;

  static const int _maxResponseBytes = 256 * 1024;

  final http.Client _client;
  final Duration _timeout;

  @override
  Future<StoreLookupResult> fetch() async {
    try {
      final response = await _client
          .get(
            Uri.parse(AppReleaseConfig.appleLookupUrl),
            headers: const {
              'Accept': 'application/json',
              'User-Agent': 'SecuroBox-UpdateCheck',
            },
          )
          .timeout(_timeout);

      if (response.statusCode == 404) {
        return const StoreLookupResult.failure('not-found');
      }
      if (response.statusCode != 200) {
        return const StoreLookupResult.failure('http-status');
      }
      if (response.bodyBytes.length > _maxResponseBytes) {
        return const StoreLookupResult.failure('invalid-response');
      }

      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map) {
        return const StoreLookupResult.failure('invalid-response');
      }

      final count = decoded['resultCount'];
      if (count is int && count <= 0) {
        return const StoreLookupResult.failure('not-found');
      }

      final results = decoded['results'];
      if (results is! List || results.isEmpty) {
        return const StoreLookupResult.failure('not-found');
      }
      final first = results.first;
      if (first is! Map) {
        return const StoreLookupResult.failure('invalid-response');
      }

      // Reject a response that belongs to a different app.
      if (first['bundleId'] != AppReleaseConfig.iosPublishedBundleId) {
        return const StoreLookupResult.failure('invalid-response');
      }

      final versionRaw = first['version'];
      if (versionRaw is! String) {
        return const StoreLookupResult.failure('invalid-response');
      }
      final version = AppVersion.tryParse(versionRaw);
      if (version == null) {
        return const StoreLookupResult.failure('invalid-response');
      }

      final codeRaw = first['bundleVersion'];
      final versionCode = codeRaw is int
          ? (codeRaw >= 0 ? codeRaw : null)
          : (codeRaw is String ? int.tryParse(codeRaw.trim()) : null);

      final notesRaw = first['releaseNotes'];
      final releaseNotes = notesRaw is String && notesRaw.trim().isNotEmpty
          ? notesRaw.trim()
          : null;

      return StoreLookupResult.success(
        PublishedRelease(
          version: version,
          versionCode: versionCode,
          releaseNotes: releaseNotes,
        ),
      );
    } on TimeoutException {
      return const StoreLookupResult.failure('timeout');
    } on SocketException {
      return const StoreLookupResult.failure('network');
    } on http.ClientException {
      return const StoreLookupResult.failure('network');
    } catch (_) {
      return const StoreLookupResult.failure('invalid-response');
    }
  }
}

/// Small dedicated reader for the public Google Play listing.
///
/// Google publishes no unauthenticated "latest version" API. The app does not
/// use the Play In-App Updates API as a lookup service. This reader extracts
/// the version name from the listing's embedded data, validates it strictly,
/// and fails closed if the page format changes. The installed versionCode is
/// read from package_info_plus; the public listing does not expose a reliable
/// published versionCode, so an optional policy manifest can supply one.
class PlayStoreReleaseSource implements StoreReleaseSource {
  PlayStoreReleaseSource({
    required http.Client client,
    Duration timeout = const Duration(seconds: 12),
  }) : _client = client,
       _timeout = timeout;

  static const int _maxResponseBytes = 4 * 1024 * 1024;

  static final List<RegExp> _versionPatterns = [
    RegExp(r'"141":\[\[\["([^"]{1,32})"\]\]'),
    RegExp(r'\[\[\["([0-9]+(?:\.[0-9]+){1,3})"\]\],\[\[\[[0-9]+\]\]'),
  ];

  final http.Client _client;
  final Duration _timeout;

  /// Exposed for focused parser tests.
  static AppVersion? extractVersion(String html) {
    for (final pattern in _versionPatterns) {
      final match = pattern.firstMatch(html);
      if (match == null) continue;
      final version = AppVersion.tryParse(match.group(1));
      if (version != null) return version;
    }
    return null;
  }

  @override
  Future<StoreLookupResult> fetch() async {
    try {
      final response = await _client
          .get(
            Uri.parse(AppReleaseConfig.androidPlayLookupUrl),
            headers: const {
              'Accept': 'text/html,application/xhtml+xml',
              'Accept-Language': 'en-US,en;q=0.9',
              'User-Agent':
                  'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
                  '(KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36',
            },
          )
          .timeout(_timeout);

      if (response.statusCode == 404) {
        return const StoreLookupResult.failure('not-found');
      }
      if (response.statusCode != 200) {
        return const StoreLookupResult.failure('http-status');
      }
      if (response.bodyBytes.length > _maxResponseBytes) {
        return const StoreLookupResult.failure('invalid-response');
      }

      final html = utf8.decode(response.bodyBytes, allowMalformed: true);
      if (!html.contains(AppReleaseConfig.androidApplicationId)) {
        return const StoreLookupResult.failure('not-found');
      }

      final version = extractVersion(html);
      if (version == null) {
        return const StoreLookupResult.failure('invalid-response');
      }

      return StoreLookupResult.success(PublishedRelease(version: version));
    } on TimeoutException {
      return const StoreLookupResult.failure('timeout');
    } on SocketException {
      return const StoreLookupResult.failure('network');
    } on http.ClientException {
      return const StoreLookupResult.failure('network');
    } catch (_) {
      return const StoreLookupResult.failure('invalid-response');
    }
  }
}
