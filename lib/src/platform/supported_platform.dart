import 'dart:io' show Platform;

/// Throws [UnsupportedError] when running outside iOS or Android.
void ensureSupportedPlatform() {
  if (!(Platform.isIOS || Platform.isAndroid)) {
    throw UnsupportedError('Platform not supported');
  }
}
