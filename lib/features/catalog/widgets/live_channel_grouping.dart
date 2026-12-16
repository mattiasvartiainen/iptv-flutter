import '../../../services/catalog/catalog_query.dart';

typedef LiveChannelKey = (String? playlistId, int? groupId, String tvgId);

enum LiveStreamQuality { fhd, hd, sd, other }

class LiveChannelGrouping {
  const LiveChannelGrouping._();

  static LiveChannelKey? keyOf(CatalogItemSummary item) {
    final tvgId = item.tvgId?.trim().toLowerCase();
    if (tvgId == null || tvgId.isEmpty) return null;
    return (item.playlistId, item.groupId, tvgId);
  }

  static LiveStreamQuality qualityOf(CatalogItemSummary item) {
    final name =
        ' ${item.title.toLowerCase()} ${item.tvgName?.toLowerCase() ?? ''} ';
    if (name.contains(' fhd ')) return LiveStreamQuality.fhd;
    if (name.contains(' hd ')) return LiveStreamQuality.hd;
    if (name.contains(' sd ')) return LiveStreamQuality.sd;
    return LiveStreamQuality.other;
  }

  static int compareVariants(CatalogItemSummary a, CatalogItemSummary b) {
    final quality = qualityOf(a).index.compareTo(qualityOf(b).index);
    if (quality != 0) return quality;
    final sourceOrder = a.sourceIndex.compareTo(b.sourceIndex);
    return sourceOrder != 0 ? sourceOrder : a.id.compareTo(b.id);
  }

  static List<CatalogItemSummary> groupPage(
    List<CatalogItemSummary> items,
    Map<LiveChannelKey, List<CatalogItemSummary>> completeVariants,
  ) {
    final pageVariants = <LiveChannelKey, List<CatalogItemSummary>>{};
    for (final item in items) {
      final key = keyOf(item);
      if (key != null) pageVariants.putIfAbsent(key, () => []).add(item);
    }

    final seen = <LiveChannelKey>{};
    final grouped = <CatalogItemSummary>[];
    for (final item in items) {
      final key = keyOf(item);
      if (key == null) {
        grouped.add(item);
        continue;
      }
      if (!seen.add(key)) continue;
      final variants = [
        ...(completeVariants[key] ?? pageVariants[key] ?? [item]),
      ]..sort(compareVariants);
      grouped.add(variants.first.withVariantCount(variants.length));
    }
    return grouped;
  }

  static String displayName(String title) => title
      .replaceAll(RegExp(r'\b(?:FHD|HD|SD)\b', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static String qualityLabel(CatalogItemSummary item) =>
      switch (qualityOf(item)) {
        LiveStreamQuality.fhd => 'FHD',
        LiveStreamQuality.hd => 'HD',
        LiveStreamQuality.sd => 'SD',
        LiveStreamQuality.other => item.title,
      };
}
