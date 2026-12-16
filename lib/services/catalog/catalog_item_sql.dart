/// Columns read by `CatalogItemSummary.fromRow` from `items m JOIN groups g`.
const String catalogItemSummaryColumns =
    'm.id AS id, m.playlist_id AS playlist_id, m.item_key AS item_key, m.title AS title, m.sort_title AS sort_title, '
    'm.kind AS kind, g.id AS group_id, g.title AS group_title, m.logo_url AS logo_url, '
    'm.logo_url AS artwork_url, m.tvg_id AS tvg_id, m.tvg_name AS tvg_name, m.ord AS ord, '
    'm.episode_number AS episode_number';
