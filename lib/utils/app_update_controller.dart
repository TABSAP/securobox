import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:video_player_app/models/app_update_models.dart';
import 'package:video_player_app/services/app_update_service.dart';

/// Coordinates update checks, the once-per-session prompt guard and the
/// "Later" reminder window.
///
/// This controller is independent of the vault, session, network guard and
/// encryption code. It never locks, logs out, clears data or touches keys.
class AppUpdateController {
  AppUpdateController({
    required AppUpdateService service,
    Future<SharedPreferences> Function()? preferencesLoader,
    DateTime Function()? clock,
    Duration reminderInterval = const Duration(hours: 24),
  }) : _service = service,
       _preferencesLoader = preferencesLoader ?? SharedPreferences.getInstance,
       _clock = clock ?? (() => DateTime.now()),
       _reminderInterval = reminderInterval;

  static final AppUpdateController instance = AppUpdateController(
    service: AppUpdateService.instance,
  );

  @visibleForTesting
  static const String dismissalKey = 'app_update_dismissed_v2';

  final AppUpdateService _service;
  final Future<SharedPreferences> Function() _preferencesLoader;
  final DateTime Function() _clock;
  final Duration _reminderInterval;

  /// Versions already offered in this app process. Rebuilds, tab switches and
  /// repeated calls cannot show the same prompt twice.
  final Set<String> _shownVersions = <String>{};

  Future<AppUpdatePrompt?>? _inFlight;

  /// Returns a prompt at most once per session for a given version, unless the
  /// user dismissed it recently or is on a supported version.
  Future<AppUpdatePrompt?> checkForPrompt({bool forceRefresh = false}) {
    final existing = _inFlight;
    if (existing != null) return existing;

    final future = _check(forceRefresh: forceRefresh);
    _inFlight = future;
    unawaited(
      future.whenComplete(() {
        if (identical(_inFlight, future)) _inFlight = null;
      }),
    );
    return future;
  }

  Future<AppUpdatePrompt?> _check({required bool forceRefresh}) async {
    try {
      final result = await _service.check(forceRefresh: forceRefresh);
      if (!result.hasUpdate) return null;

      final config = result.platformConfig;
      if (config == null) return null;

      final version = config.latest;
      final key = version.toString();
      if (_shownVersions.contains(key)) return null;

      if (!result.mandatory && await _wasDismissedRecently(version)) {
        return null;
      }

      _shownVersions.add(key);
      return AppUpdatePrompt(
        version: version,
        mandatory: result.mandatory,
        config: config,
      );
    } catch (_) {
      return null;
    }
  }

  /// Explicit user-triggered check from Settings → About.
  ///
  /// Unlike the automatic check this bypasses the session and "Later" guards:
  /// the user explicitly asked, so the prompt should appear. It still records
  /// the version as shown to prevent a duplicate automatic prompt.
  Future<ManualUpdateCheckResult> checkManually() async {
    try {
      final result = await _service.check(forceRefresh: true);
      if (result.status != UpdateCheckStatus.updateAvailable) {
        return ManualUpdateCheckResult._(
          status: result.status,
          reason: result.reason,
        );
      }

      final config = result.platformConfig;
      if (config == null) {
        return const ManualUpdateCheckResult._(
          status: UpdateCheckStatus.failed,
          reason: 'unavailable',
        );
      }

      final prompt = AppUpdatePrompt(
        version: config.latest,
        mandatory: result.mandatory,
        config: config,
      );
      _shownVersions.add(prompt.versionKey);
      return ManualUpdateCheckResult._(status: result.status, prompt: prompt);
    } catch (_) {
      return const ManualUpdateCheckResult._(
        status: UpdateCheckStatus.failed,
        reason: 'exception',
      );
    }
  }

  /// Opens the official store. The dialog keeps itself open on failure.
  Future<bool> openStore(AppUpdatePrompt prompt) =>
      _service.openStore(prompt.config);

  /// Remembers the "Later" choice for this exact version. A newer release, or
  /// the reminder interval elapsing, allows the prompt again.
  Future<void> rememberLater(AppUpdatePrompt prompt) async {
    try {
      final prefs = await _preferencesLoader();
      await prefs.setString(
        dismissalKey,
        jsonEncode({
          'version': prompt.versionKey,
          'at': _clock().millisecondsSinceEpoch,
        }),
      );
    } catch (_) {
      // Session-level suppression still prevents duplicate prompts.
    }
  }

  Future<bool> _wasDismissedRecently(AppVersion latest) async {
    try {
      final prefs = await _preferencesLoader();
      final raw = prefs.getString(dismissalKey);
      if (raw == null || raw.isEmpty) return false;

      final decoded = jsonDecode(raw);
      if (decoded is! Map) return false;
      final rawVersion = decoded['version'];
      final rawAt = decoded['at'];
      if (rawVersion is! String || rawAt is! int) return false;

      final dismissed = AppVersion.tryParse(rawVersion);
      if (dismissed == null || dismissed.compareTo(latest) != 0) {
        return false;
      }

      final age = _clock().difference(
        DateTime.fromMillisecondsSinceEpoch(rawAt),
      );
      if (age.isNegative) return false;
      return age < _reminderInterval;
    } catch (_) {
      return false;
    }
  }
}

/// Result of an explicit "Check for updates" action.
class ManualUpdateCheckResult {
  const ManualUpdateCheckResult._({
    required this.status,
    this.prompt,
    this.reason,
  });

  final UpdateCheckStatus status;
  final AppUpdatePrompt? prompt;

  /// Diagnostic reason for skipped/failed checks; the UI maps it to copy.
  final String? reason;

  bool get hasUpdate => prompt != null;
}
