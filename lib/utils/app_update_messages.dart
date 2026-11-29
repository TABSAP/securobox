/// User-facing copy for the manual update check in Settings → About.
///
/// The service returns stable diagnostic reasons ("not-found", "timeout",
/// etc.); this file is the single place that turns them into copy so the UI
/// and tests agree.
String manualUpdateErrorMessage(String? reason) {
  return switch (reason) {
    'offline' => 'You’re offline. Connect to the internet and try again.',
    'timeout' => 'The update server took too long to respond. Try again.',
    'network' =>
      'Couldn’t reach the update server. Check your connection and try again.',
    'not-found' =>
      'The update service isn’t available right now. Try again later.',
    'http-status' => 'The update server returned an error. Try again later.',
    'invalid-response' =>
      'The update server sent an invalid response. Try again later.',
    'disabled' ||
    'not-configured' ||
    'unsupported-platform' => 'Update checks aren’t available in this build.',
    'invalid-installed-version' => 'Couldn’t read the installed app version.',
    'invalid-endpoint' => 'Update checks aren’t configured correctly.',
    'no-config-for-platform' =>
      'No update information is available for this platform.',
    _ => 'Couldn’t check for updates. Please try again.',
  };
}

/// Retrying only helps for transient conditions. Build/configuration problems
/// and an unreadable installed version need a new build or a store update.
bool manualUpdateCanRetry(String? reason) {
  return switch (reason) {
    'disabled' ||
    'not-configured' ||
    'unsupported-platform' ||
    'invalid-installed-version' ||
    'invalid-endpoint' ||
    'no-config-for-platform' => false,
    _ => true,
  };
}
