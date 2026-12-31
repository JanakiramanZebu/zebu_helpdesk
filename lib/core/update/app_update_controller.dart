import 'dart:io';
import 'dart:ui' show AppLifecycleState;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_release.dart';
import 'app_update_bridge.dart';
import 'app_update_repository.dart';
import 'update_service.dart';

/// Where an update the user started has got to.
enum UpdatePhase {
  /// Offered, not started (or cancelled).
  idle,
  downloading,

  /// Android 8+ needs "Install unknown apps" for this app first.
  needsPermission,

  /// The system installer was opened; waiting for the user.
  awaitingInstaller,

  /// Back from the installer and still on the old version.
  notInstalled,
  failed,
}

/// What a "Check for updates" tap found.
enum ManualCheckResult {
  updateShown,
  upToDate,

  /// The server answered, but named no release (not published, public page
  /// off, rate limited), so "up to date" would be a guess.
  unavailable,
  failed,
  busy,
}

@immutable
class AppUpdateState {
  const AppUpdateState({
    this.release,
    this.kind = UpdateKind.none,
    this.phase = UpdatePhase.idle,
    this.received = 0,
    this.total,
    this.error,
    this.promptRequest = 0,
  });

  final AppRelease? release;
  final UpdateKind kind;
  final UpdatePhase phase;
  final int received;
  final int? total;

  /// What to tell the user when [phase] is [UpdatePhase.failed].
  final String? error;

  /// Bumped by [AppUpdateController.checkNow], so the gate shows the sheet
  /// again even for a version already offered in this run.
  final int promptRequest;

  /// 0–1, or null while the size is unknown.
  double? get progress {
    final t = total;
    return t == null || t <= 0 ? null : (received / t).clamp(0.0, 1.0);
  }

  /// [error] is not carried over: it belongs to one failure.
  AppUpdateState copyWith({
    AppRelease? release,
    UpdateKind? kind,
    UpdatePhase? phase,
    int? received,
    int? total,
    String? error,
    int? promptRequest,
  }) => AppUpdateState(
    release: release ?? this.release,
    kind: kind ?? this.kind,
    phase: phase ?? this.phase,
    received: received ?? this.received,
    total: total ?? this.total,
    error: error,
    promptRequest: promptRequest ?? this.promptRequest,
  );
}

/// Checks for, downloads and hands over new APKs (Android only).
///
/// **The check fails open**, like the CMS one: whatever goes wrong with it, the
/// app carries on as if it were up to date.
class AppUpdateController extends Notifier<AppUpdateState> {
  static const _snoozeCodeKey = 'app_update.snooze_version_code';
  static const _snoozeUntilKey = 'app_update.snooze_until_ms';

  DateTime? _lastCheck;
  bool _checking = false;
  CancelToken? _cancel;
  File? _apk;
  int _lastStep = -1;

  /// The app left the foreground after the installer was opened, so the next
  /// resume means "came back from it".
  bool _leftForInstaller = false;

  @override
  AppUpdateState build() => const AppUpdateState();

  AppUpdateRepository get _repo => ref.read(appUpdateRepositoryProvider);
  AppUpdateBridge get _bridge => ref.read(appUpdateBridgeProvider);

  /// The automatic check: at startup ([force]) and on resume, where it waits
  /// out [updateCheckInterval] unless a mandatory update is on screen.
  Future<void> check({bool force = false}) async {
    if (_checking || state.phase == UpdatePhase.downloading) return;
    final last = _lastCheck;
    if (!force &&
        state.kind != UpdateKind.mandatory &&
        last != null &&
        DateTime.now().difference(last) < updateCheckInterval) {
      return;
    }
    _checking = true;
    try {
      await _ask(snooze: await _readSnooze());
    } catch (e) {
      debugPrint('[update] check failed, treating as up to date: $e');
    } finally {
      _checking = false;
    }
  }

  /// "Check for updates", tapped. Skips the throttle and the "Later" snooze,
  /// and says what it found.
  Future<ManualCheckResult> checkNow() async {
    if (_checking || state.phase == UpdatePhase.downloading) {
      return ManualCheckResult.busy;
    }
    _checking = true;
    try {
      final (release, kind) = await _ask();
      if (release == null) return ManualCheckResult.unavailable;
      if (kind == UpdateKind.none) return ManualCheckResult.upToDate;
      if (kind == UpdateKind.optional) {
        // Asking for it ends an earlier "Later". Otherwise the next automatic
        // check would apply that and empty the sheet while it is open.
        await _clearSnooze();
        state = state.copyWith(
          error: state.error,
          promptRequest: state.promptRequest + 1,
        );
      }
      return ManualCheckResult.updateShown;
    } catch (e) {
      debugPrint('[update] manual check failed: $e');
      return ManualCheckResult.failed;
    } finally {
      _checking = false;
    }
  }

  Future<(AppRelease?, UpdateKind)> _ask({UpdateSnooze? snooze}) async {
    final package = await ref.read(packageInfoProvider.future);
    final installed = int.parse(package.buildNumber);
    final release = await _repo.latest(package.packageName);
    _lastCheck = DateTime.now();

    // Only worth asking the CMS when there is something to force.
    var mandate = false;
    if (release != null && release.versionCode > installed) {
      ref.invalidate(cmsVersionProvider);
      mandate = (await ref.read(cmsVersionProvider.future))?.force ?? false;
    }
    final kind = decideUpdate(
      release,
      installedVersionCode: installed,
      cmsMandate: mandate,
      snooze: snooze,
    );
    _apply(release, kind);
    return (release, kind);
  }

  void _apply(AppRelease? release, UpdateKind kind) {
    if (kind == UpdateKind.none) {
      if (state.kind != UpdateKind.none) {
        state = AppUpdateState(promptRequest: state.promptRequest);
      }
      return;
    }
    if (state.release?.versionCode == release!.versionCode) {
      state = state.copyWith(release: release, kind: kind, error: state.error);
      return;
    }
    _apk = null;
    state = AppUpdateState(
      release: release,
      kind: kind,
      promptRequest: state.promptRequest,
    );
  }

  /// The optional sheet was closed. Untouched, that is "Later": not offered
  /// again for [updateSnoozeDuration]. Mid-download it cancels; the partial
  /// file stays, so the next try resumes.
  Future<void> promptClosed() async {
    if (state.phase == UpdatePhase.downloading) {
      _cancel?.cancel();
      return;
    }
    final code = state.release?.versionCode;
    if (state.phase != UpdatePhase.idle || code == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final until = DateTime.now().add(updateSnoozeDuration);
      await prefs.setInt(_snoozeCodeKey, code);
      await prefs.setInt(_snoozeUntilKey, until.millisecondsSinceEpoch);
    } catch (e) {
      debugPrint('[update] could not save "Later": $e');
    }
  }

  Future<void> _clearSnooze() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_snoozeCodeKey);
      await prefs.remove(_snoozeUntilKey);
    } catch (e) {
      debugPrint('[update] could not clear "Later": $e');
    }
  }

  Future<UpdateSnooze?> _readSnooze() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final code = prefs.getInt(_snoozeCodeKey);
      final until = prefs.getInt(_snoozeUntilKey);
      if (code == null || until == null) return null;
      return UpdateSnooze(
        versionCode: code,
        until: DateTime.fromMillisecondsSinceEpoch(until),
      );
    } catch (_) {
      return null;
    }
  }

  /// Downloads (or reuses a verified download), then opens the installer.
  Future<void> startUpdate() async {
    final release = state.release;
    if (release == null || state.phase == UpdatePhase.downloading) return;

    final cancel = _cancel = CancelToken();
    _lastStep = -1;
    state = state.copyWith(
      phase: UpdatePhase.downloading,
      received: 0,
      total: release.fileSize,
    );
    try {
      _apk = await _repo.download(
        release,
        cancelToken: cancel,
        onProgress: _onProgress,
      );
      await install();
    } on AppUpdateDownloadException catch (e) {
      debugPrint('[update] $e');
      _fail(switch (e.failure) {
        DownloadFailure.withdrawn => 'This update is no longer available.',
        DownloadFailure.missing =>
          'The update file is missing on the server. Try again later or ask IT.',
        DownloadFailure.busy =>
          'Too many people are updating right now. Try again in a while.',
        DownloadFailure.checksum =>
          'The download was damaged and has been deleted. Try again.',
        DownloadFailure.other => _downloadFailed,
      });
      // There may be a different release now, or none.
      if (e.failure == DownloadFailure.withdrawn) await check(force: true);
    } catch (e) {
      if (e is DioException && CancelToken.isCancel(e)) {
        state = state.copyWith(phase: UpdatePhase.idle, received: 0);
        return;
      }
      debugPrint('[update] download failed: $e');
      _fail(_downloadFailed);
    }
  }

  static const _downloadFailed =
      'Could not download the update. Check the connection and try again.';

  void _onProgress(int received, int? total) {
    // One state change per percent (per 256 KB when the size is unknown), not
    // one per network chunk.
    final step = total != null && total > 0
        ? received * 100 ~/ total
        : received ~/ (256 * 1024);
    if (step == _lastStep) return;
    _lastStep = step;
    state = state.copyWith(received: received, total: total);
  }

  void _fail(String message) =>
      state = state.copyWith(phase: UpdatePhase.failed, error: message);

  /// Hands the verified APK to the Android installer, after the install
  /// permission if Android wants it.
  Future<void> install() async {
    final apk = _apk;
    if (apk == null || !await apk.exists()) {
      _apk = null;
      return startUpdate();
    }
    if (!await _installAllowed(orElse: true)) {
      state = state.copyWith(phase: UpdatePhase.needsPermission);
      return;
    }
    // Set before the hand-off: the lifecycle change it causes can arrive
    // before installApk returns.
    _leftForInstaller = false;
    state = state.copyWith(phase: UpdatePhase.awaitingInstaller);
    try {
      await _bridge.installApk(apk.path);
    } catch (e) {
      debugPrint('[update] could not open the installer: $e');
      _fail('Could not open the Android installer. Try again.');
    }
  }

  Future<bool> _installAllowed({required bool orElse}) async {
    try {
      return await _bridge.canRequestPackageInstalls();
    } catch (_) {
      return orElse;
    }
  }

  /// Opens "Install unknown apps"; [onLifecycle] continues on the way back.
  Future<void> openInstallSettings() async {
    try {
      await _bridge.openInstallPermissionSettings();
    } catch (e) {
      debugPrint('[update] could not open install settings: $e');
      _fail(
        'Could not open Settings. Go to Settings > Apps > Desk by Zebu > '
        'Install unknown apps, and allow it.',
      );
    }
  }

  /// Fed by the gate's lifecycle observer.
  Future<void> onLifecycle(AppLifecycleState lifecycle) async {
    if (lifecycle != AppLifecycleState.resumed) {
      if (state.phase == UpdatePhase.awaitingInstaller) {
        _leftForInstaller = true;
      }
      return;
    }
    if (state.phase == UpdatePhase.needsPermission &&
        await _installAllowed(orElse: false)) {
      return install();
    }
    if (state.phase == UpdatePhase.awaitingInstaller && _leftForInstaller) {
      // A successful install replaces this process, so still running means it
      // was cancelled or failed.
      _leftForInstaller = false;
      state = state.copyWith(phase: UpdatePhase.notInstalled);
    }
    await check();
  }
}

final appUpdateControllerProvider =
    NotifierProvider<AppUpdateController, AppUpdateState>(
      AppUpdateController.new,
    );
