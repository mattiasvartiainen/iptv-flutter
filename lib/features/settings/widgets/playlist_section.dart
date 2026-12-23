import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../services/settings/settings_repository.dart';
import '../../../services/sources/source_contracts.dart';
import '../../../state/app_preferences_controller.dart';
import '../../../state/playlists_controller.dart';
import '../../../ui/theme/app_tokens.dart';
import '../../../ui/widgets/inline_issue.dart';
import 'playlist_card.dart';
import 'playlist_error_details.dart';

class PlaylistSection extends StatelessWidget {
  const PlaylistSection({
    super.key,
    required this.controller,
    required this.preferencesController,
    required this.onEdit,
    required this.onDelete,
  });

  final PlaylistsController controller;
  final AppPreferencesController preferencesController;
  final ValueChanged<ManagedPlaylist?> onEdit;
  final ValueChanged<ManagedPlaylist> onDelete;

  @override
  Widget build(BuildContext context) {
    final playlists = controller.playlists;
    final issueHasCard = playlists.any(
      (playlist) => playlist.playlistId == controller.issuePlaylistId,
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppTokens.panelPadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Playlists',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Text('${playlists.length} saved'),
              ],
            ),
            if (!issueHasCard && controller.errorMessage != null) ...[
              const SizedBox(height: 12),
              if (controller.activeIssue case final issue?)
                InlineIssue(issue: issue)
              else
                Text(
                  controller.errorMessage!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (preferencesController.verboseRefreshInfo &&
                  controller.errorDiagnostics != null) ...[
                const SizedBox(height: 12),
                PlaylistErrorDetails(diagnostics: controller.errorDiagnostics!),
              ],
            ],
            const SizedBox(height: 16),
            if (playlists.isEmpty)
              const _EmptyPlaylistState()
            else
              ...playlists.map(
                (playlist) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: ListenableBuilder(
                    listenable: controller.guideUpdater ?? controller,
                    builder: (context, _) => PlaylistCard(
                      playlist: playlist,
                      isActive:
                          playlist.playlistId == controller.activePlaylistId,
                      isRefreshing:
                          playlist.playlistId ==
                          controller.refreshingPlaylistId,
                      issue: controller.issueForPlaylist(playlist.playlistId),
                      errorDiagnostics: controller.diagnosticsForPlaylist(
                        playlist.playlistId,
                      ),
                      progress:
                          playlist.playlistId ==
                              controller.importProgressPlaylistId
                          ? controller.importProgress
                          : null,
                      guideProgress: controller.guideUpdater?.stateFor(
                        playlist.playlistId,
                      ),
                      onUpdateGuide:
                          controller.guideUpdater != null &&
                              playlist.enabled &&
                              playlist.sourceKind ==
                                  PlaylistSourceKind.xtream &&
                              playlist.verificationRecord?.apiEnabled == true &&
                              playlist.verificationRecord?.verification ==
                                  SourceVerificationState.verified
                          ? () => unawaited(
                              controller.guideUpdater!.update(
                                playlist.playlistId,
                              ),
                            )
                          : null,
                      onSelect: () =>
                          controller.selectPlaylist(playlist.playlistId),
                      onRefresh: () =>
                          controller.refreshPlaylist(playlist.playlistId),
                      onEdit: () => onEdit(playlist),
                      onDelete: () => onDelete(playlist),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _EmptyPlaylistState extends StatelessWidget {
  const _EmptyPlaylistState();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Theme.of(
          context,
        ).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(AppTokens.panelRadius),
      ),
      child: const Text(
        'No playlists saved yet. Add a URL playlist or enter Xtream Codes details to store it here.',
      ),
    );
  }
}
