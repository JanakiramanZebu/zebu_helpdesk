import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The updater's seam onto Android (`update/AppUpdateChannel.kt`).
class AppUpdateBridge {
  const AppUpdateBridge();

  static const _channel = MethodChannel('in.mynt.zebu_helpdesk/app_update');

  /// Whether Android lets this app open the installer. Always true below
  /// Android 8, where the installer asks about "Unknown sources" itself.
  Future<bool> canRequestPackageInstalls() async =>
      await _channel.invokeMethod<bool>('canRequestPackageInstalls') ?? false;

  /// Opens "Install unknown apps" for this app.
  Future<void> openInstallPermissionSettings() =>
      _channel.invokeMethod<bool>('openInstallPermissionSettings');

  /// Hands the APK at [path] to the Android installer, which asks the user to
  /// confirm. Nothing is ever installed silently.
  Future<void> installApk(String path) =>
      _channel.invokeMethod<bool>('installApk', {'path': path});
}

final appUpdateBridgeProvider = Provider<AppUpdateBridge>(
  (ref) => const AppUpdateBridge(),
);
