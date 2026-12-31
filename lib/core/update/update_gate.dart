import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/update/app_update_sheet.dart';
import '../../features/update/mandatory_update_screen.dart';
import '../../features/update/update_sheet.dart';
import '../router/app_router.dart';
import '../router/routes.dart';
import 'app_release.dart';
import 'app_update_controller.dart';
import 'update_service.dart';

/// Whether this platform updates itself from the release server. iOS can't
/// install an APK: it keeps the CMS prompt that opens a download page.
bool get updatesInApp =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Watches for a newer native build, at startup and whenever the app returns
/// to the foreground, and raises the update UI over the app.
///
/// Mounted once, around the whole app, in the `MaterialApp.builder` chain. It
/// adds nothing to the layout until an update is mandatory, when
/// [MandatoryUpdateScreen] covers [child].
class UpdateGate extends ConsumerStatefulWidget {
  const UpdateGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<UpdateGate> createState() => _UpdateGateState();
}

class _UpdateGateState extends ConsumerState<UpdateGate>
    with WidgetsBindingObserver {
  /// True while a sheet is up, so a resume event can't stack a second one.
  bool _showing = false;

  /// iOS: an optional prompt closed with "Later" stays closed until the next
  /// launch. Forced updates ignore this and re-prompt every time.
  bool _dismissed = false;

  /// Android: the version last offered in this run, and the manual request
  /// that offer answered.
  int? _offered;
  int _answeredRequest = 0;

  GoRouter? _router;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (updatesInApp) {
      _router = ref.read(routerProvider);
      _router!.routerDelegate.addListener(_offerSoon);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (updatesInApp) {
        ref.read(appUpdateControllerProvider.notifier).check(force: true);
      } else {
        _checkCms();
      }
    });
  }

  @override
  void dispose() {
    _router?.routerDelegate.removeListener(_offerSoon);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (updatesInApp) {
      ref.read(appUpdateControllerProvider.notifier).onLifecycle(state);
    } else if (state == AppLifecycleState.resumed) {
      // Drop the cached result so the CMS is consulted again.
      ref.invalidate(cmsVersionProvider);
      _checkCms();
    }
  }

  /// Swallows Back while an update is mandatory. This observer registers before
  /// the router's own (it is the ancestor), so it is asked first.
  @override
  Future<bool> didPopRoute() async =>
      ref.read(appUpdateControllerProvider).kind == UpdateKind.mandatory;

  // --- Android ----------------------------------------------------------------

  void _offerSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _offer());
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _offer() async {
    if (!mounted || _showing) return;
    final s = ref.read(appUpdateControllerProvider);
    final release = s.release;
    if (s.kind != UpdateKind.optional || release == null) return;
    if (_offered == release.versionCode &&
        _answeredRequest == s.promptRequest) {
      return;
    }

    // Wait for the signed-in app. The splash and login pages are replaced as
    // the session resolves, and a sheet goes with the page it was opened on.
    final path = _router!.routerDelegate.currentConfiguration.uri.path;
    const signedOut = {
      '',
      Routes.splash,
      Routes.login,
      Routes.forgotPassword,
    };
    if (signedOut.contains(path)) return;
    final navContext = rootNavigatorKey.currentContext;
    if (navContext == null || !navContext.mounted) return;

    _showing = true;
    _offered = release.versionCode;
    _answeredRequest = s.promptRequest;
    try {
      await showAppUpdateSheet(navContext, release);
    } finally {
      _showing = false;
    }
  }

  // --- iOS --------------------------------------------------------------------

  Future<void> _checkCms() async {
    if (_showing) return;

    final info = await ref.read(updateCheckProvider.future);
    if (info == null || !mounted || _showing) return;
    if (_dismissed && !info.force) return;

    // Present on the root navigator: the sheet must outrank the current tab,
    // any pushed detail route, and the login screen.
    final navContext = rootNavigatorKey.currentContext;
    if (navContext == null || !navContext.mounted) return;

    _showing = true;
    try {
      await showUpdateSheet(navContext, info);
      // Returning here means it was dismissed, which only optional updates
      // allow — a forced sheet has no dismiss path.
      _dismissed = true;
    } finally {
      _showing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(appUpdateControllerProvider, (_, _) => _offerSoon());
    final blocked = ref.watch(
      appUpdateControllerProvider.select((s) => s.kind == UpdateKind.mandatory),
    );
    // [child] keeps its place in the tree either way, so the app underneath
    // holds its state if the mandate is lifted.
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(excluding: blocked, child: widget.child),
        if (blocked) const BlockSemantics(child: MandatoryUpdateScreen()),
      ],
    );
  }
}
