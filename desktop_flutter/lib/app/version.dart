/// This build's version: mDNS's TXT `version` (P11-08), and About (M7).
const appVersion = '0.5.0';

/// The commit, passed by tool/pkg/build-deb.sh (`--dart-define`); empty in
/// dev builds. Flutter's version is defined by the Flutter tool in every build.
const buildCommit = String.fromEnvironment('CLIPPY_COMMIT');
const flutterVersion = String.fromEnvironment('FLUTTER_VERSION');
