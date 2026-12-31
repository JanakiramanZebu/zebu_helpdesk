import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../config.dart';
import 'app_release.dart';

/// Why a download did not produce an installable APK.
enum DownloadFailure {
  /// The release was withdrawn or replaced since the check: ask again.
  withdrawn,

  /// 410: the file is gone from the server.
  missing,

  /// 429: too many downloads from this network in the last hour.
  busy,

  /// The bytes did not match the published SHA-256.
  checksum,

  /// Network, storage or anything else; worth another try.
  other,
}

class AppUpdateDownloadException implements Exception {
  const AppUpdateDownloadException(this.failure, this.message);

  final DownloadFailure failure;
  final String message;

  @override
  String toString() => 'AppUpdateDownloadException(${failure.name}: $message)';
}

/// Reads the release server and keeps the downloaded APK in
/// `<cache>/app_update/`, the one folder the native FileProvider may share.
class AppUpdateRepository {
  AppUpdateRepository(
    this._dio, {
    Future<Directory> Function()? cacheDir,
    this.retryDelay = const Duration(seconds: 2),
  }) : _cacheDir = cacheDir ?? getApplicationCacheDirectory;

  final Dio _dio;
  final Future<Directory> Function() _cacheDir;

  /// Doubles after each failed attempt.
  final Duration retryDelay;

  static const _maxAttempts = 3;

  /// The latest published release, or null when the server has nothing to say:
  /// 404 (app not registered, public page off, nothing published) and 429
  /// (rate limited) are both normal. Anything else throws.
  Future<AppRelease?> latest(String packageName) async {
    final res = await _dio.get<Object?>(
      '/api/v1/public/apps/${Uri.encodeComponent(packageName)}',
      options: Options(
        validateStatus: (s) => s == 200 || s == 404 || s == 429,
      ),
    );
    final body = res.data;
    if (res.statusCode != 200 || body is! Map) return null;
    return AppRelease.fromJson(body['data']);
  }

  /// Downloads [release], verifies it and returns the file to install.
  ///
  /// A partial file is resumed with `Range`. Only a file whose SHA-256 matches
  /// is renamed to `.apk`; a mismatch deletes it. An APK already verified on an
  /// earlier run is reused, and other versions' files are removed.
  Future<File> download(
    AppRelease release, {
    void Function(int received, int? total)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final dir = Directory('${(await _cacheDir()).path}/app_update');
    await dir.create(recursive: true);
    final name = '${release.packageName}-${release.versionCode}.apk';
    final apk = File('${dir.path}/$name');
    final part = File('${dir.path}/$name.part');
    await _removeOthers(dir, keep: {name, '$name.part'});

    // Left by an earlier run: some Android versions restart the app when its
    // install permission is switched on. Hashed again, not trusted.
    if (await apk.exists()) {
      if (await _verified(apk, release)) return apk;
      await apk.delete();
    }

    for (var attempt = 1; ; attempt++) {
      try {
        await _fetch(release, part, onProgress, cancelToken);
        break;
      } on AppUpdateDownloadException catch (e) {
        if (e.failure != DownloadFailure.other || attempt >= _maxAttempts) {
          rethrow;
        }
      } on DioException catch (e) {
        if (CancelToken.isCancel(e) || attempt >= _maxAttempts) rethrow;
      } on IOException {
        // A socket dropped mid-stream, or storage refused the write.
        if (attempt >= _maxAttempts) rethrow;
      }
      debugPrint('[update] download attempt $attempt failed, retrying');
      await Future<void>.delayed(retryDelay * (1 << (attempt - 1)));
    }

    final ok = await _verified(part, release);
    // Cancelled while hashing: the bytes are kept for next time, but the
    // installer must not open on someone who just said no.
    final cancelled = cancelToken?.cancelError;
    if (cancelled != null) throw cancelled;
    if (!ok) {
      await _deleteQuietly(part);
      throw const AppUpdateDownloadException(
        DownloadFailure.checksum,
        'SHA-256 mismatch.',
      );
    }
    return part.rename(apk.path);
  }

  Future<void> _fetch(
    AppRelease release,
    File part,
    void Function(int received, int? total)? onProgress,
    CancelToken? cancelToken,
  ) async {
    var offset = await part.exists() ? await part.length() : 0;
    final size = release.fileSize;
    // Complete already (cancelled during the hash); asking for bytes past the
    // end would only earn a 416.
    if (size != null && offset == size) {
      onProgress?.call(offset, size);
      return;
    }

    final res = await _dio.get<ResponseBody>(
      release.downloadUrl,
      options: Options(
        responseType: ResponseType.stream,
        receiveTimeout: const Duration(seconds: 60),
        headers: offset > 0 ? {'Range': 'bytes=$offset-'} : null,
        validateStatus: (_) => true,
      ),
      cancelToken: cancelToken,
    );
    final status = res.statusCode ?? 0;
    final body = res.data;

    if (body == null || (status != 200 && status != 206)) {
      // Not read: drop the connection rather than leave it open.
      unawaited(body?.stream.listen(null, onError: (_) {}).cancel());
      if (status == 416) await _deleteQuietly(part);
      throw AppUpdateDownloadException(switch (status) {
        404 => DownloadFailure.withdrawn,
        410 => DownloadFailure.missing,
        429 => DownloadFailure.busy,
        _ => DownloadFailure.other,
      }, 'Server answered $status.');
    }

    // The public URL always serves the newest release. If one was published
    // since the check, these bytes belong to it: never append them.
    final served = res.headers.value('x-checksum-sha256');
    if (served != null && !checksumMatches(served, release.sha256)) {
      unawaited(body.stream.listen(null, onError: (_) {}).cancel());
      throw const AppUpdateDownloadException(
        DownloadFailure.withdrawn,
        'A newer release replaced this one.',
      );
    }

    if (status == 200) offset = 0; // Range ignored: start over
    final length = int.tryParse(res.headers.value('content-length') ?? '');
    final total =
        totalFromContentRange(res.headers.value('content-range')) ??
        (length != null ? offset + length : size);

    final sink = part.openWrite(
      mode: offset > 0 ? FileMode.writeOnlyAppend : FileMode.writeOnly,
    );
    var received = offset;
    onProgress?.call(received, total);
    try {
      // addStream, not add: it waits for the disk, so a fast network cannot
      // pile the whole APK up in memory.
      await sink.addStream(
        body.stream.map((chunk) {
          received += chunk.length;
          onProgress?.call(received, total);
          return chunk;
        }),
      );
      await sink.flush();
    } finally {
      await sink.close();
    }
    if (total != null && received < total) {
      throw const AppUpdateDownloadException(
        DownloadFailure.other,
        'The download stopped early.',
      );
    }
  }

  /// Streamed, so a large APK is never held in memory.
  Future<bool> _verified(File file, AppRelease release) async {
    final digest = await crypto.sha256.bind(file.openRead()).first;
    return checksumMatches('$digest', release.sha256);
  }

  static Future<void> _removeOthers(
    Directory dir, {
    required Set<String> keep,
  }) async {
    try {
      await for (final entity in dir.list(followLinks: false)) {
        final name = entity.uri.pathSegments.last;
        if (entity is File && !keep.contains(name)) {
          await _deleteQuietly(entity);
        }
      }
    } on FileSystemException {
      // Cleanup is best effort.
    }
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // Best effort.
    }
  }
}

final appUpdateRepositoryProvider = Provider<AppUpdateRepository>((ref) {
  // Its own Dio, like the CMS one: a different host, which must never see the
  // helpdesk bearer token.
  final dio = Dio(
    BaseOptions(
      baseUrl: AppConfig.releaseServerUrl,
      connectTimeout: AppConfig.updateTimeout,
      receiveTimeout: AppConfig.updateTimeout,
    ),
  );
  ref.onDispose(dio.close);
  return AppUpdateRepository(dio);
});
