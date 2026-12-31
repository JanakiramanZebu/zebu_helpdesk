import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/assets.dart';
import '../../core/theme/app_text.dart';
import '../../core/update/app_update_controller.dart';
import '../../core/update/update_service.dart';
import '../../widgets/glass.dart';
import 'app_update_sheet.dart';

/// Covers the whole app while this version may no longer be used. There is no
/// way past it but the update; `UpdateGate` swallows Back.
///
/// Drawn above the Navigator, so nothing in it may need one (or an Overlay).
class MandatoryUpdateScreen extends ConsumerWidget {
  const MandatoryUpdateScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final release = ref.watch(
      appUpdateControllerProvider.select((s) => s.release),
    );
    final installed = ref.watch(packageInfoProvider).value?.version;

    return Glass.canvas(
      brightness: Theme.of(context).brightness,
      child: Scaffold(
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 40, 20, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SvgPicture.string(
                        Assets.appIconSvg,
                        width: 56,
                        height: 56,
                      ),
                      const SizedBox(height: 24),
                      AppText.heroText(context, 'Update required', fw: 2),
                      const SizedBox(height: 8),
                      AppText.subText(
                        context,
                        [
                          'Desk by Zebu ${release?.versionName ?? ''} is needed '
                              'to keep using the app.',
                          if (installed != null) 'This phone has $installed.',
                        ].join(' '),
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        lineHeight: 1.5,
                      ),
                      const SizedBox(height: 24),
                      ReleaseNotes(release?.releaseNotes),
                    ],
                  ),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 12, 20, 20),
                child: UpdateProgressPanel(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
