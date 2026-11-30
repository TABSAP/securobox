/// Single source of truth for store identifiers and public store endpoints.
///
/// The update subsystem must not duplicate these values elsewhere in Dart.
/// Android and iOS signing identifiers in Gradle/Xcode are intentionally not
/// changed by this file.
class AppReleaseConfig {
  AppReleaseConfig._();

  // ---------------------------------------------------------------------------
  // Android
  // ---------------------------------------------------------------------------

  static const String androidApplicationId = 'app.securobox.vault';

  static const String androidStoreUrl =
      'https://play.google.com/store/apps/details?id=$androidApplicationId';

  static const String androidMarketUrl =
      'market://details?id=$androidApplicationId';

  /// Public listing used by the small Play Store version reader. The official
  /// user-facing URL above stays free of tracking/query parameters.
  static const String androidPlayLookupUrl =
      'https://play.google.com/store/apps/details'
      '?id=$androidApplicationId&hl=en&gl=US';

  // ---------------------------------------------------------------------------
  // iOS
  // ---------------------------------------------------------------------------

  /// Bundle identifier configured in the Xcode project.
  ///
  /// This now matches the live App Store record for numeric ID 6787632685
  /// (verified through Apple's public lookup), so the app identity and the
  /// update-check target are consistent.
  static const String iosApplicationBundleId = 'app.securobox.vault';

  /// Bundle identifier of the published App Store record. It matches the
  /// Xcode identity and is used to validate Apple lookup responses.
  static const String iosPublishedBundleId = 'app.securobox.vault';

  static const String iosAppId = '6787632685';
  static const String iosCountry = 'pk';

  /// Exact official Pakistan App Store listing.
  static const String iosStoreUrl =
      'https://apps.apple.com/pk/app/securobox-private-vault/id$iosAppId';

  /// Public Apple lookup API. No App Store Connect key is required.
  static const String appleLookupUrl =
      'https://itunes.apple.com/lookup?id=$iosAppId&country=$iosCountry';
}
