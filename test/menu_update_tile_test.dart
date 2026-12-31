import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:zebu_helpdesk/core/theme/app_theme.dart';
import 'package:zebu_helpdesk/core/update/app_update_controller.dart';
import 'package:zebu_helpdesk/core/update/update_service.dart';
import 'package:zebu_helpdesk/features/more/more_screen.dart';
import 'package:zebu_helpdesk/models/me.dart';
import 'package:zebu_helpdesk/providers.dart';

class _Updates extends AppUpdateController {
  _Updates(this.result);
  final ManualCheckResult result;

  @override
  Future<ManualCheckResult> checkNow() async => result;
}

/// The Menu's "About" section. Widget tests run as Android, where it shows.
Future<void> _pumpMenu(
  WidgetTester t, {
  ManualCheckResult result = ManualCheckResult.upToDate,
}) async {
  await t.binding.setSurfaceSize(const Size(411, 1200));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        meProvider.overrideWith(
          (ref) async => Me.fromJson({'id': 7, 'name': 'Agent Seven'}),
        ),
        unreadCountProvider.overrideWith((ref) async => 0),
        appUpdateControllerProvider.overrideWith(() => _Updates(result)),
        packageInfoProvider.overrideWith(
          (ref) async => PackageInfo(
            appName: 'Desk by Zebu',
            packageName: 'zebuhelpdesk.com',
            version: '1.0.1',
            buildNumber: '8',
          ),
        ),
      ],
      child: MaterialApp(theme: AppTheme.light(), home: const MoreScreen()),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  testWidgets('Sign out is spaced from the card above like the sections are', (
    t,
  ) async {
    await _pumpMenu(t);
    Rect cardOf(String label) => t.getRect(
      find.ancestor(of: find.text(label), matching: find.byType(Card)),
    );
    final sectionGap =
        t.getRect(find.text('ABOUT')).top - cardOf('System').bottom;
    final signOutGap =
        t
            .getRect(
              find.ancestor(
                of: find.text('Sign out'),
                matching: find.byWidgetPredicate((w) => w is OutlinedButton),
              ),
            )
            .top -
        cardOf('Check for updates').bottom;
    expect(find.text('v1.0.1'), findsOneWidget);
    expect(signOutGap, moreOrLessEquals(sectionGap, epsilon: 1));
  });

  for (final (result, message) in [
    (ManualCheckResult.upToDate, 'You have the latest version'),
    (
      ManualCheckResult.unavailable,
      'No update information available right now',
    ),
    (
      ManualCheckResult.failed,
      'Could not check for updates. Try again.',
    ),
  ]) {
    testWidgets('Check for updates, ${result.name}: "$message"', (t) async {
      await _pumpMenu(t, result: result);
      await t.tap(find.text('Check for updates'));
      await t.pumpAndSettle();
      expect(find.text(message), findsOneWidget);
    });
  }
}
