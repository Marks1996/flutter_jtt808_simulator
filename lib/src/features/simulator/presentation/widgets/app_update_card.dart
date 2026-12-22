import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../services/app_update_service.dart';
import 'sim_ui.dart';

/// Injectable provider for [AppUpdateService], overridable in tests.
final appUpdateServiceProvider = Provider<AppUpdateService>(
  (ref) => AppUpdateService(),
);

class AppUpdateCard extends ConsumerStatefulWidget {
  const AppUpdateCard({super.key});

  @override
  ConsumerState<AppUpdateCard> createState() => _AppUpdateCardState();
}

class _AppUpdateCardState extends ConsumerState<AppUpdateCard> {
  String _currentVersion = AppUpdateService.fallbackVersion;
  RequestState<AppUpdateInfo> _state = const RequestInitial();

  @override
  void initState() {
    super.initState();
    _loadVersion();
  }

  Future<void> _loadVersion() async {
    final version = await ref.read(appUpdateServiceProvider).loadCurrentVersion();
    if (mounted) {
      setState(() => _currentVersion = version);
    }
  }

  Future<void> _check() async {
    if (_state.isLoading) return;
    setState(() => _state = const RequestLoading());
    final service = ref.read(appUpdateServiceProvider);
    try {
      final info = await service.checkForUpdate();
      if (!mounted) return;
      setState(() {
        _currentVersion = info.currentVersion;
        _state = RequestSuccess(info);
      });
      if (info.hasUpdate) {
        await showAppUpdateDialog(context, service, info);
      } else {
        ShadToaster.of(context).show(
          ShadToast(
            description: Text(
              tr(
                'sim.update.up_to_date',
                namedArgs: {'version': 'v${info.currentVersion}'},
              ),
            ),
          ),
        );
      }
    } catch (error) {
      if (!mounted) return;
      final key = error is AppUpdateException ? error.key : 'network';
      setState(
        () => _state = RequestFailure(
          UnknownFailure(tr('sim.update.errors.$key'), error: error),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.read(appUpdateServiceProvider);
    return SimPanel(
      title: tr('sim.update.title'),
      subtitle: tr(
        'sim.update.current_version',
        namedArgs: {'version': 'v$_currentVersion'},
      ),
      trailing: SimButton(
        key: const ValueKey('check-update-btn'),
        label: tr(_state.isLoading ? 'sim.update.checking' : 'sim.update.check'),
        icon: Icons.system_update_alt_outlined,
        loading: _state.isLoading,
        onPressed: _state.isLoading ? null : _check,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr('sim.update.hint'),
            style: context.textTheme.bodySmall?.copyWith(
              color: context.colors.onSurfaceVariant,
            ),
          ),
          if (_state case RequestSuccess(:final data)) ...[
            SizedBox(height: SimSpace.md),
            if (data.hasUpdate)
              SimNotice(
                key: const ValueKey('update-available-notice'),
                text: tr(
                  'sim.update.available_banner',
                  namedArgs: {'version': data.tagName},
                ),
                action: SimTextButton(
                  key: const ValueKey('open-update-dialog'),
                  onPressed: () => showAppUpdateDialog(context, service, data),
                  child: Text(tr('sim.update.view')),
                ),
              )
            else
              SimNotice(
                key: const ValueKey('update-latest-notice'),
                text: tr(
                  'sim.update.up_to_date',
                  namedArgs: {'version': 'v${data.currentVersion}'},
                ),
              ),
          ],
          if (_state case RequestFailure(:final failure)) ...[
            SizedBox(height: SimSpace.md),
            SimNotice(
              key: const ValueKey('update-error-notice'),
              text: failure.message,
              error: true,
            ),
          ],
        ],
      ),
    );
  }
}

Future<void> showAppUpdateDialog(
  BuildContext context,
  AppUpdateService service,
  AppUpdateInfo info,
) {
  final recommended = info.recommendedAsset();
  return showShadDialog<void>(
    context: context,
    builder: (dialogContext) => ShadDialog(
      title: Text(
        tr('sim.update.dialog_title', namedArgs: {'version': info.tagName}),
      ),
      description: Text(
        tr(
          'sim.update.version_compare',
          namedArgs: {
            'current': 'v${info.currentVersion}',
            'latest': 'v${info.latestVersion}',
          },
        ),
      ),
      titlePinned: true,
      descriptionPinned: true,
      constraints: BoxConstraints(
        maxWidth: 520,
        maxHeight: MediaQuery.sizeOf(dialogContext).height * .85,
      ),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      actions: [
        ShadButton.outline(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(tr('sim.update.later')),
        ),
        ShadButton.outline(
          key: const ValueKey('update-open-release'),
          leading: const Icon(Icons.open_in_new, size: 15),
          onPressed: () => _open(dialogContext, service, info.releaseUrl),
          child: Text(tr('sim.update.open_release')),
        ),
        if (recommended != null)
          ShadButton(
            key: const ValueKey('update-download-recommended'),
            leading: const Icon(Icons.download_outlined, size: 15),
            onPressed: () =>
                _open(dialogContext, service, recommended.downloadUrl),
            child: Text(tr('sim.update.download')),
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (info.publishedAt case final dt?) ...[
            Text(
              tr(
                'sim.update.published_at',
                namedArgs: {
                  'date': DateFormat('yyyy-MM-dd').format(dt.toLocal()),
                },
              ),
              style: dialogContext.textTheme.bodySmall?.copyWith(
                color: dialogContext.colors.onSurfaceVariant,
              ),
            ),
            SizedBox(height: SimSpace.sm),
          ],
          if (recommended != null) ...[
            SimNotice(
              text: tr(
                'sim.update.recommended_asset',
                namedArgs: {
                  'name': recommended.name,
                  'size': recommended.formattedSize,
                },
              ),
            ),
            SizedBox(height: SimSpace.md),
          ],
          Text(
            tr('sim.update.release_notes'),
            style: dialogContext.textTheme.titleSmall,
          ),
          SizedBox(height: SimSpace.xs),
          Container(
            padding: EdgeInsets.all(SimSpace.ms),
            decoration: BoxDecoration(
              color: dialogContext.colors.surfaceContainerLow,
              borderRadius: AppBorders.input,
              border: Border.all(color: dialogContext.colors.outlineVariant),
            ),
            child: SelectableText(
              info.releaseNotes.isEmpty
                  ? tr('sim.update.no_notes')
                  : info.releaseNotes,
              style: dialogContext.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    ),
  );
}

Future<void> _open(
  BuildContext context,
  AppUpdateService service,
  String url,
) async {
  try {
    await service.openUrl(url);
  } catch (error) {
    if (!context.mounted) return;
    final key = error is AppUpdateException ? error.key : 'open_failed';
    ShadToaster.of(context).show(
      ShadToast.destructive(description: Text(tr('sim.update.errors.$key'))),
    );
  }
}
