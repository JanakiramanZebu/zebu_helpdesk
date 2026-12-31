// In-app APK updates: what the release server says, and the pure decisions
// made from it. No I/O here, so all of it is unit tested
// (test/app_update_test.dart).

/// The latest published APK of this app, from the release server's public
/// endpoint (`GET /api/v1/public/apps/{package}` → `data`).
///
/// The same console that distributes Zebu Echo hosts our APKs. Its phone API
/// (`/app-updates/check`) needs a call-tracker login, which helpdesk staff
/// don't have, so this app reads the public one.
class AppRelease {
  const AppRelease({
    required this.packageName,
    required this.versionName,
    required this.versionCode,
    required this.downloadUrl,
    required this.sha256,
    this.fileSize,
    this.releaseNotes,
    this.isMandatory = false,
    this.minSupportedVersionCode,
  });

  final String packageName;

  /// Shown to staff, e.g. `1.0.1`.
  final String versionName;

  /// Android's `versionCode` (the `+N` in pubspec): what decides "newer".
  final int versionCode;

  /// Host-relative (`/api/v1/public/...`); resolved against the server.
  final String downloadUrl;
  final String sha256;
  final int? fileSize;
  final String? releaseNotes;

  /// The public endpoint doesn't send this or [minSupportedVersionCode] yet.
  /// They are read under the console's own names so that adding them there is
  /// enough; until then the CMS `mandate` flag decides (see [decideUpdate]).
  final bool isMandatory;
  final int? minSupportedVersionCode;

  /// Null when anything needed to download and verify the APK is missing: an
  /// update we cannot deliver is never offered.
  static AppRelease? fromJson(Object? json) {
    if (json is! Map) return null;
    final package = _text(json['package_name']);
    final name = _text(json['version_name']);
    final code = _int(json['version_code']);
    final url = _text(json['download_url']);
    final sha = _text(json['sha256']);
    if (package == null ||
        name == null ||
        code == null ||
        url == null ||
        sha == null) {
      return null;
    }
    return AppRelease(
      packageName: package,
      versionName: name,
      versionCode: code,
      downloadUrl: url,
      sha256: sha,
      fileSize: _int(json['file_size']),
      // Typed in a browser form, so it arrives with CRLF line ends.
      releaseNotes: _text(json['release_notes'])?.replaceAll('\r\n', '\n'),
      isMandatory: json['is_mandatory'] == true,
      minSupportedVersionCode: _int(json['min_supported_version_code']),
    );
  }

  static int? _int(Object? v) => switch (v) {
    final num n => n.toInt(),
    final String s => int.tryParse(s),
    _ => null,
  };

  static String? _text(Object? v) =>
      v is String && v.trim().isNotEmpty ? v.trim() : null;
}

enum UpdateKind {
  none,

  /// A sheet with "Later".
  optional,

  /// The blocking screen: this version may no longer be used.
  mandatory,
}

/// A "Later" tap: the version it was for, and until when it holds.
class UpdateSnooze {
  const UpdateSnooze({required this.versionCode, required this.until});

  final int versionCode;
  final DateTime until;

  bool covers(int code, DateTime now) =>
      code == versionCode && now.isBefore(until);
}

/// How long "Later" keeps an optional update from being offered again.
const updateSnoozeDuration = Duration(hours: 24);

/// How often returning to the app may ask the server again.
const updateCheckInterval = Duration(minutes: 30);

/// Decides between no prompt, an optional prompt and the blocking screen.
///
/// [cmsMandate] is the CMS entry's `mandate: "yes"` for a version newer than
/// the installed one. On its own it blocks nobody: without a newer APK to
/// install there is no way out of the blocking screen, so that is [none].
UpdateKind decideUpdate(
  AppRelease? release, {
  required int installedVersionCode,
  bool cmsMandate = false,
  UpdateSnooze? snooze,
  DateTime? now,
}) {
  if (release == null || release.versionCode <= installedVersionCode) {
    return UpdateKind.none;
  }
  final min = release.minSupportedVersionCode;
  if (cmsMandate ||
      release.isMandatory ||
      (min != null && installedVersionCode < min)) {
    return UpdateKind.mandatory;
  }
  if (snooze != null &&
      snooze.covers(release.versionCode, now ?? DateTime.now())) {
    return UpdateKind.none;
  }
  return UpdateKind.optional;
}

/// The total from a `Content-Range: bytes 100-999/1000` header, or null when
/// it is absent or `*`.
int? totalFromContentRange(String? header) {
  final slash = header?.lastIndexOf('/') ?? -1;
  return slash < 0 ? null : int.tryParse(header!.substring(slash + 1).trim());
}

bool checksumMatches(String a, String b) =>
    a.trim().toLowerCase() == b.trim().toLowerCase();
