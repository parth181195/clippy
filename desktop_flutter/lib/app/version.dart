/// This build's version: mDNS's TXT `version` (P11-08), and About (M7).
const appVersion = '0.5.0';

/// Passed by tool/pkg/build-deb.sh (`--dart-define`); empty in dev builds.
const buildCommit = String.fromEnvironment('CLIPPY_COMMIT');
const flutterVersion = String.fromEnvironment('FLUTTER_VERSION');
