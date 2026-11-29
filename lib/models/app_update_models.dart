/// Models for the app-update subsystem.
///
/// These types are deliberately free of Flutter/plugin imports so version and
/// backend validation can be unit-tested without a device or bindings.
library;

/// The stores and platform-specific update configuration we support.
enum UpdatePlatform { android, ios, other }

/// A parsed, comparable app version.
///
/// Accepts an optional leading `v`, one to four numeric components
/// (`1`, `1.2`, `1.2.3`, `1.2.3.4`) and an optional SemVer pre-release suffix
/// (`1.2.3-beta.1`). Build metadata after `+` is ignored, matching SemVer
/// precedence rules, so the pubspec's `1.0.1+7` compares as `1.0.1`.
class AppVersion implements Comparable<AppVersion> {
  AppVersion._({
    required this.major,
    required this.minor,
    required this.patch,
    required this.revision,
    required this.preRelease,
  });

  final int major;
  final int minor;
  final int patch;

  /// Optional fourth numeric component. Zero when absent.
  final int revision;

  /// SemVer pre-release identifiers. Empty for a normal release.
  final List<String> preRelease;

  static final RegExp _corePattern = RegExp(r'^[0-9]+(?:\.[0-9]+){0,3}$');
  static final RegExp _identifierPattern = RegExp(r'^[0-9A-Za-z-]+$');

  /// Parses [raw], returning `null` for anything that is not a usable version.
  static AppVersion? tryParse(String? raw) {
    if (raw == null) return null;
    var value = raw.trim();
    if (value.isEmpty) return null;
    if (value.startsWith('v') || value.startsWith('V')) {
      value = value.substring(1);
    }

    final buildSeparator = value.indexOf('+');
    if (buildSeparator != -1) {
      value = value.substring(0, buildSeparator);
    }

    final preSeparator = value.indexOf('-');
    final String core;
    final List<String> preRelease;
    if (preSeparator == -1) {
      core = value;
      preRelease = const [];
    } else {
      core = value.substring(0, preSeparator);
      final preRaw = value.substring(preSeparator + 1);
      if (preRaw.isEmpty) return null;
      preRelease = preRaw.split('.');
      if (preRelease.any(
        (part) => part.isEmpty || !_identifierPattern.hasMatch(part),
      )) {
        return null;
      }
    }

    if (!_corePattern.hasMatch(core)) return null;
    final parts = core.split('.').map(int.parse).toList(growable: false);
    if (parts.isEmpty) return null;

    return AppVersion._(
      major: parts[0],
      minor: parts.length > 1 ? parts[1] : 0,
      patch: parts.length > 2 ? parts[2] : 0,
      revision: parts.length > 3 ? parts[3] : 0,
      preRelease: List<String>.unmodifiable(preRelease),
    );
  }

  @override
  int compareTo(AppVersion other) {
    var result = major.compareTo(other.major);
    if (result != 0) return result;
    result = minor.compareTo(other.minor);
    if (result != 0) return result;
    result = patch.compareTo(other.patch);
    if (result != 0) return result;
    result = revision.compareTo(other.revision);
    if (result != 0) return result;
    return _comparePreRelease(preRelease, other.preRelease);
  }

  static int _comparePreRelease(List<String> a, List<String> b) {
    if (a.isEmpty && b.isEmpty) return 0;
    // A release outranks any pre-release of the same core version.
    if (a.isEmpty) return 1;
    if (b.isEmpty) return -1;

    final length = a.length < b.length ? a.length : b.length;
    for (var i = 0; i < length; i++) {
      final left = a[i];
      final right = b[i];
      final leftNumber = int.tryParse(left);
      final rightNumber = int.tryParse(right);

      final int comparison;
      if (leftNumber != null && rightNumber != null) {
        comparison = leftNumber.compareTo(rightNumber);
      } else if (leftNumber != null) {
        // Numeric identifiers have lower precedence than alphanumeric ones.
        comparison = -1;
      } else if (rightNumber != null) {
        comparison = 1;
      } else {
        comparison = left.compareTo(right);
      }
      if (comparison != 0) return comparison;
    }
    return a.length.compareTo(b.length);
  }

  bool operator >(AppVersion other) => compareTo(other) > 0;
  bool operator >=(AppVersion other) => compareTo(other) >= 0;
  bool operator <(AppVersion other) => compareTo(other) < 0;
  bool operator <=(AppVersion other) => compareTo(other) <= 0;

  @override
  bool operator ==(Object other) =>
      other is AppVersion && compareTo(other) == 0;

  @override
  int get hashCode =>
      Object.hash(major, minor, patch, revision, Object.hashAll(preRelease));

  @override
  String toString() {
    final buffer = StringBuffer('$major.$minor.$patch');
    if (revision != 0) buffer.write('.$revision');
    if (preRelease.isNotEmpty) buffer.write('-${preRelease.join('.')}');
    return buffer.toString();
  }
}

/// Per-platform release configuration returned by the update backend.
class PlatformUpdateConfig {
  PlatformUpdateConfig({
    required this.latest,
    required this.minimumSupported,
    required this.forceUpdate,
    required this.storeUrl,
    required this.releaseNotes,
  });

  final AppVersion latest;

  /// Releases below this version are mandatory. `null` means no forced update.
  final AppVersion? minimumSupported;

  /// Parsed for backend parity. It never forces an update on its own: the
  /// client only blocks dismissal when [isMandatoryFor] says the installed
  /// version is below [minimumSupported]. This prevents an invalid or
  /// over-eager flag from locking out users who are still supported.
  final bool forceUpdate;

  /// Optional store URL. The service validates and normalises it before use.
  final String? storeUrl;

  /// Backend metadata only; never rendered in the prompt.
  final String? releaseNotes;

  bool isMandatoryFor(AppVersion installed) {
    final minimum = minimumSupported;
    return minimum != null && installed < minimum;
  }

  /// Returns `null` when [raw] cannot provide a trustworthy latest version.
  static PlatformUpdateConfig? tryParse(Object? raw) {
    if (raw is! Map) return null;

    final latestRaw = raw['latest_version'];
    if (latestRaw is! String) return null;
    final latest = AppVersion.tryParse(latestRaw);
    if (latest == null) return null;

    AppVersion? minimum;
    final minimumRaw = raw['minimum_supported_version'];
    if (minimumRaw is String) {
      final parsed = AppVersion.tryParse(minimumRaw);
      // A minimum above the latest release is inconsistent. Ignoring it is
      // safer than demanding a version that cannot be installed yet.
      if (parsed != null && parsed <= latest) {
        minimum = parsed;
      }
    }

    final storeRaw = raw['store_url'];
    final storeUrl = storeRaw is String && storeRaw.trim().isNotEmpty
        ? storeRaw.trim()
        : null;

    final notesRaw = raw['release_notes'];
    final releaseNotes = notesRaw is String && notesRaw.trim().isNotEmpty
        ? notesRaw.trim()
        : null;

    return PlatformUpdateConfig(
      latest: latest,
      minimumSupported: minimum,
      forceUpdate: raw['force_update'] == true,
      storeUrl: storeUrl,
      releaseNotes: releaseNotes,
    );
  }
}

/// Root backend payload, with independent Android and iOS configuration.
class UpdateConfig {
  UpdateConfig({this.android, this.ios});

  final PlatformUpdateConfig? android;
  final PlatformUpdateConfig? ios;

  PlatformUpdateConfig? forPlatform(UpdatePlatform platform) {
    return switch (platform) {
      UpdatePlatform.android => android,
      UpdatePlatform.ios => ios,
      UpdatePlatform.other => null,
    };
  }

  static UpdateConfig? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final android = PlatformUpdateConfig.tryParse(raw['android']);
    final ios = PlatformUpdateConfig.tryParse(raw['ios']);
    if (android == null && ios == null) return null;
    return UpdateConfig(android: android, ios: ios);
  }
}

enum UpdateCheckStatus { updateAvailable, upToDate, skipped, failed }

/// Result of one update check. [reason] is for diagnostics/tests only and is
/// never shown in the UI.
class UpdateCheckResult {
  const UpdateCheckResult._({
    required this.status,
    this.platformConfig,
    this.installed,
    this.mandatory = false,
    this.reason,
  });

  const UpdateCheckResult.skipped(String reason)
    : this._(status: UpdateCheckStatus.skipped, reason: reason);

  const UpdateCheckResult.failed(String reason)
    : this._(status: UpdateCheckStatus.failed, reason: reason);

  const UpdateCheckResult.upToDate({
    required AppVersion installed,
    required PlatformUpdateConfig platformConfig,
  }) : this._(
         status: UpdateCheckStatus.upToDate,
         installed: installed,
         platformConfig: platformConfig,
       );

  const UpdateCheckResult.available({
    required AppVersion installed,
    required PlatformUpdateConfig platformConfig,
    required bool mandatory,
  }) : this._(
         status: UpdateCheckStatus.updateAvailable,
         installed: installed,
         platformConfig: platformConfig,
         mandatory: mandatory,
       );

  final UpdateCheckStatus status;
  final PlatformUpdateConfig? platformConfig;
  final AppVersion? installed;
  final bool mandatory;
  final String? reason;

  bool get hasUpdate => status == UpdateCheckStatus.updateAvailable;

  AppVersion? get latest => platformConfig?.latest;
}

/// A prompt that has passed the check, session and dismissal policies and is
/// ready to display.
class AppUpdatePrompt {
  const AppUpdatePrompt({
    required this.version,
    required this.mandatory,
    required this.config,
  });

  final AppVersion version;
  final bool mandatory;
  final PlatformUpdateConfig config;

  String get versionKey => version.toString();
}
