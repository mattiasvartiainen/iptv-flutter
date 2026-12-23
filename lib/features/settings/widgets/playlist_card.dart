import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../services/catalog/catalog_import_progress.dart';
import '../../../services/epg/guide_update.dart';
import '../../../services/errors/app_issue.dart';
import '../../../services/settings/settings_repository.dart';
import '../../../ui/formatting.dart';
import '../../../ui/theme/app_tokens.dart';
import '../../../ui/widgets/guide_update_status.dart';
import '../../../ui/widgets/inline_issue.dart';
import 'import_progress_indicator.dart';
import 'playlist_error_details.dart';

class PlaylistCard extends StatelessWidget {
  const PlaylistCard({
    super.key,
    required this.playlist,
    required this.isActive,
    required this.isRefreshing,
    this.progress,
    this.guideProgress,
    this.onUpdateGuide,
    this.issue,
    this.errorDiagnostics,
    required this.onSelect,
    required this.onRefresh,
    required this.onEdit,
    required this.onDelete,
  });

  final ManagedPlaylist playlist;
  final bool isActive;
  final bool isRefreshing;
  final CatalogImportProgress? progress;
  final GuideUpdateState? guideProgress;
  final VoidCallback? onUpdateGuide;
  final AppIssue? issue;
  final String? errorDiagnostics;
  final VoidCallback onSelect;
  final VoidCallback onRefresh;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final refresh = playlist.refreshSettings;
    final lastImport = playlist.lastImportCompletedAt;
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      color: isActive ? colorScheme.secondaryContainer : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onSelect,
            borderRadius: BorderRadius.circular(AppTokens.cardRadius),
            child: Padding(
              padding: const EdgeInsets.all(AppTokens.cardPadding),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final details = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            playlist.name,
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          if (isActive)
                            const Chip(
                              label: Text('Active'),
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                            ),
                          if (!playlist.enabled)
                            const Chip(
                              label: Text('Disabled'),
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        playlist.sourceSummary,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Source: ${playlist.sourceKind == PlaylistSourceKind.xtream ? 'Xtream Codes' : 'Playlist URL'}',
                      ),
                      if (playlist.verificationRecord case final verification?)
                        Text(
                          verification.apiEnabled
                              ? 'API: ${verification.verification.name} - account ${verification.accountState.name}'
                              : 'API: disabled',
                        ),
                      const SizedBox(height: 4),
                      Text(
                        'Import: ${playlist.lastImportStatus ?? 'never'}${lastImport == null ? '' : ' · ${formatDate(lastImport)}'}',
                      ),
                      if (playlist.lastImportWarning case final warning?) ...[
                        const SizedBox(height: 4),
                        Text(
                          warning,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: colorScheme.error),
                        ),
                      ],
                      const SizedBox(height: 4),
                      Text(
                        'Refresh: ${refresh?.refreshMode == RefreshMode.onStartup ? 'every startup' : refresh?.refreshMode.name ?? 'weekly'}${refresh?.nextRefreshAt == null ? '' : ' · next ${formatDate(refresh!.nextRefreshAt!)}'}',
                      ),
                      if (progress != null) ...[
                        const SizedBox(height: 8),
                        ImportProgressIndicator(progress: progress!),
                      ],
                      if (guideProgress != null) ...[
                        const SizedBox(height: 8),
                        GuideUpdateStatus(state: guideProgress!),
                      ],
                    ],
                  );
                  final actions = _PlaylistActions(
                    playlistName: playlist.name,
                    isRefreshing: isRefreshing,
                    showGuideUpdate:
                        playlist.sourceKind == PlaylistSourceKind.xtream,
                    onRefresh: onRefresh,
                    onUpdateGuide: onUpdateGuide,
                    isUpdatingGuide: guideProgress?.isRunning ?? false,
                    onEdit: onEdit,
                    onDelete: onDelete,
                  );
                  final textScale =
                      MediaQuery.textScalerOf(context).scale(16) / 16;
                  if (constraints.maxWidth <
                      AppTokens.compactBreakpoint * textScale) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [details, const SizedBox(height: 12), actions],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: details),
                      const SizedBox(width: 12),
                      SizedBox(width: 300, child: actions),
                    ],
                  );
                },
              ),
            ),
          ),
          if (issue case final failure?)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppTokens.cardPadding,
                0,
                AppTokens.cardPadding,
                AppTokens.cardPadding,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  InlineIssue(issue: failure),
                  if (errorDiagnostics case final diagnostics?) ...[
                    const SizedBox(height: 12),
                    PlaylistErrorDetails(diagnostics: diagnostics),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _PlaylistActions extends StatefulWidget {
  const _PlaylistActions({
    required this.playlistName,
    required this.isRefreshing,
    required this.showGuideUpdate,
    required this.onRefresh,
    required this.onUpdateGuide,
    required this.isUpdatingGuide,
    required this.onEdit,
    required this.onDelete,
  });

  final String playlistName;
  final bool isRefreshing;
  final bool showGuideUpdate;
  final VoidCallback onRefresh;
  final VoidCallback? onUpdateGuide;
  final bool isUpdatingGuide;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  State<_PlaylistActions> createState() => _PlaylistActionsState();
}

class _PlaylistActionsState extends State<_PlaylistActions> {
  final _deleteFocusNode = FocusNode(debugLabel: 'Delete playlist');
  bool _confirmingDelete = false;

  @override
  void dispose() {
    _deleteFocusNode.dispose();
    super.dispose();
  }

  void _cancelDelete() {
    setState(() => _confirmingDelete = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _deleteFocusNode.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    canPop: !_confirmingDelete,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && _confirmingDelete) _cancelDelete();
    },
    child: Focus(
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.escape ||
                event.logicalKey == LogicalKeyboardKey.goBack ||
                event.logicalKey == LogicalKeyboardKey.browserBack) &&
            _confirmingDelete) {
          _cancelDelete();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: _confirmingDelete
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Delete "${widget.playlistName}" and its catalog?'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: _cancelDelete,
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      autofocus: true,
                      onPressed: widget.onDelete,
                      child: const Text('Delete playlist'),
                    ),
                  ],
                ),
              ],
            )
          : Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: widget.isRefreshing ? null : widget.onRefresh,
                  icon: widget.isRefreshing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh),
                  label: Text(widget.isRefreshing ? 'Refreshing' : 'Refresh'),
                ),
                if (widget.showGuideUpdate)
                  OutlinedButton.icon(
                    onPressed: widget.isUpdatingGuide
                        ? null
                        : widget.onUpdateGuide,
                    icon: const Icon(Icons.tv),
                    label: Text(
                      widget.isUpdatingGuide
                          ? 'Updating TV guide'
                          : 'Update TV guide',
                    ),
                  ),
                OutlinedButton.icon(
                  onPressed: widget.onEdit,
                  icon: const Icon(Icons.edit),
                  label: const Text('Edit'),
                ),
                TextButton.icon(
                  focusNode: _deleteFocusNode,
                  onPressed: () => setState(() => _confirmingDelete = true),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Delete'),
                ),
              ],
            ),
    ),
  );
}
