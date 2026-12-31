import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/theme/app_text.dart';
import '../../core/update/app_release.dart';
import '../../core/update/app_update_controller.dart';
import '../../core/update/update_service.dart';
import '../../widgets/app_sheet.dart';

/// Offers an optional update and sees it through: notes, download progress,
/// the install permission, the hand-off to the installer.
class AppUpdateSheet extends ConsumerWidget {
  const AppUpdateSheet({super.key, required this.release});

  final AppRelease release;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The release turned mandatory while this was up: the blocking screen
    // takes over, and this must not be waiting underneath it.
    ref.listen(appUpdateControllerProvider.select((s) => s.kind), (_, kind) {
      final route = ModalRoute.of(context);
      if (kind == UpdateKind.mandatory && route != null && route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
    });

    final phase = ref.watch(appUpdateControllerProvider.select((s) => s.phase));
    final installed = ref.watch(packageInfoProvider).value?.version;

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          ref.read(appUpdateControllerProvider.notifier).promptClosed();
        }
      },
      child: AppSheet(
        title: 'Update available',
        subtitle: [
          'Desk by Zebu ${release.versionName} is ready.',
          if (installed != null) 'You have $installed.',
        ].join(' '),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            ReleaseNotes(release.releaseNotes),
            const UpdateProgressPanel(),
            const SizedBox(height: 4),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(switch (phase) {
                UpdatePhase.idle => 'Later',
                UpdatePhase.downloading => 'Cancel',
                _ => 'Close',
              }),
            ),
          ],
        ),
      ),
    );
  }
}

/// Presents [AppUpdateSheet]. Closed only by its button or Back, so a stray tap
/// on the scrim can't cancel a download.
Future<void> showAppUpdateSheet(BuildContext context, AppRelease release) =>
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => AppUpdateSheet(release: release),
    );

/// "What's new", or nothing when the release has no notes.
class ReleaseNotes extends StatelessWidget {
  const ReleaseNotes(this.notes, {super.key});

  final String? notes;

  @override
  Widget build(BuildContext context) {
    final text = notes;
    if (text == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppText.subText(context, "What's new", fw: 1),
          const SizedBox(height: 6),
          AppText.subText(
            context,
            text,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            lineHeight: 1.5,
          ),
        ],
      ),
    );
  }
}

/// Status and next action of the update in progress. Shared by the optional
/// sheet and the mandatory screen, so it must not need a Navigator or Overlay.
class UpdateProgressPanel extends ConsumerWidget {
  const UpdateProgressPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(appUpdateControllerProvider);
    final c = ref.read(appUpdateControllerProvider.notifier);

    // Withdrawn while this was open, and the re-check found nothing.
    if (s.release == null) {
      return const _Step(message: 'This update is no longer available.');
    }
    final size = s.release!.fileSize;

    return switch (s.phase) {
      UpdatePhase.idle => _Step(
        message: size == null ? null : 'Download size ${Fmt.fileSize(size)}',
        action: 'Update now',
        onPressed: c.startUpdate,
      ),
      UpdatePhase.downloading => _Progress(state: s),
      UpdatePhase.needsPermission => _Step(
        title: 'Allow Desk by Zebu to install the update',
        message:
            'Android asks for this once. On the next screen choose '
            '"Allow from this source" or "Always allow", then come back here.',
        action: 'Open settings',
        onPressed: c.openInstallSettings,
      ),
      UpdatePhase.awaitingInstaller => _Step(
        title: 'Finish in the installer',
        message: 'Tap "Update" or "Install" in the Android window.',
        action: 'Open installer again',
        onPressed: c.install,
      ),
      UpdatePhase.notInstalled => _Step(
        title: 'The update was not installed',
        message: 'The installer was closed before it finished.',
        action: 'Install again',
        onPressed: c.install,
      ),
      UpdatePhase.failed => _Step(
        message: s.error ?? 'The update did not work. Try again.',
        isError: true,
        action: 'Try again',
        onPressed: c.startUpdate,
      ),
    };
  }
}

class _Step extends StatelessWidget {
  const _Step({
    this.title,
    this.message,
    this.isError = false,
    this.action,
    this.onPressed,
  });

  final String? title;
  final String? message;
  final bool isError;
  final String? action;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null) ...[
          AppText.subText(context, title!, fw: 1),
          const SizedBox(height: 4),
        ],
        if (message != null) ...[
          AppText.paraText(
            context,
            message!,
            height: 1.5,
            color: isError ? scheme.error : null,
          ),
          const SizedBox(height: 12),
        ],
        if (action != null)
          FilledButton(onPressed: onPressed, child: Text(action!)),
      ],
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.state});

  final AppUpdateState state;

  @override
  Widget build(BuildContext context) {
    final progress = state.progress;
    final done = progress == 1;
    final total = state.total;
    final received = Fmt.fileSize(state.received);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: AppText.subText(
                context,
                done ? 'Checking the download…' : 'Downloading…',
                fw: 1,
              ),
            ),
            if (progress != null)
              AppText.subText(context, '${(progress * 100).floor()}%', fw: 1),
          ],
        ),
        const SizedBox(height: 10),
        LinearProgressIndicator(
          value: done ? null : progress,
          minHeight: 4,
          borderRadius: BorderRadius.circular(2),
        ),
        const SizedBox(height: 8),
        AppText.paraText(
          context,
          total == null ? received : '$received of ${Fmt.fileSize(total)}',
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}
