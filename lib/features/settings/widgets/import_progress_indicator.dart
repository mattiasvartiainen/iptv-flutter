import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../services/catalog/catalog_import_progress.dart';
import '../../../ui/formatting.dart';
import '../../../ui/theme/app_tokens.dart';

class ImportProgressIndicator extends StatefulWidget {
  const ImportProgressIndicator({super.key, required this.progress});

  final CatalogImportProgress progress;

  @override
  State<ImportProgressIndicator> createState() =>
      _ImportProgressIndicatorState();
}

class _ImportProgressIndicatorState extends State<ImportProgressIndicator> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final progress = widget.progress;
    final section = switch (progress.section) {
      CatalogImportSection.live => 'Live TV',
      CatalogImportSection.movies => 'movies',
      CatalogImportSection.series => 'series',
      CatalogImportSection.epg => 'EPG',
      null => null,
    };
    final sectionLabel = section == null
        ? null
        : switch (progress.phase) {
            CatalogImportPhase.downloading => 'Downloading $section…',
            CatalogImportPhase.parsing => 'Reading $section from playlist…',
            CatalogImportPhase.importing => 'Importing $section…',
            _ => null,
          };
    final label =
        sectionLabel ??
        switch (progress.phase) {
          CatalogImportPhase.starting => 'Preparing playlist…',
          CatalogImportPhase.downloading => 'Downloading playlist…',
          CatalogImportPhase.parsing => 'Parsing playlist…',
          CatalogImportPhase.importing => switch (progress.currentOperation) {
            'collecting_rows' => 'Parsing playlist…',
            'diffing_rows' || 'finalizing_diff' => 'Comparing items…',
            'staging_rows' => 'Preparing changes…',
            'bulk_writing' => 'Writing items…',
            'finalizing' => 'Finishing import…',
            _ => 'Importing items…',
          },
          CatalogImportPhase.indexing => 'Search indexing queued',
          CatalogImportPhase.completed => 'Import complete',
          CatalogImportPhase.cancelled => 'Import cancelled',
          CatalogImportPhase.failed => 'Import failed',
        };
    final detail = switch (progress.phase) {
      CatalogImportPhase.downloading when progress.total != null =>
        '${formatBytes(progress.current ?? 0)} / ${formatBytes(progress.total!)}',
      CatalogImportPhase.downloading when progress.current != null =>
        formatBytes(progress.current!),
      CatalogImportPhase.downloading => '',
      CatalogImportPhase.parsing || CatalogImportPhase.importing
          when progress.currentOperation != 'finalizing' =>
        progress.total == null
            ? '${progress.current ?? 0} items'
            : '${progress.current ?? 0} / ${progress.total} items',
      CatalogImportPhase.indexing || CatalogImportPhase.importing => '',
      _ => progress.message ?? '',
    };
    final elapsed = formatElapsed(progress.elapsed);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$label $detail · $elapsed elapsed',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(AppTokens.progressRadius),
          child: LinearProgressIndicator(
            value:
                progress.phase == CatalogImportPhase.indexing ||
                    progress.currentOperation == 'finalizing'
                ? null
                : progress.fraction,
            minHeight: 4,
          ),
        ),
      ],
    );
  }
}
