import 'package:iptv_flutter/services/catalog/catalog_query.dart';
import 'package:iptv_flutter/services/settings/settings_repository.dart';

class InMemorySettingsRepository implements SettingsRepository {
  final Map<String, String> appSettings = {};
  final Map<String, ManagedPlaylist> _playlists = {};
  final Map<String, PlaylistRefreshSettings> refreshSettings = {};
  final Set<(String, CatalogGroupKind, String, String)> hiddenGroups = {};
  final List<String> calls = [];

  @override
  Future<String?> getAppSetting(String key) async {
    calls.add('get:$key');
    return appSettings[key];
  }

  @override
  Future<void> setAppSetting(String key, String value) async {
    calls.add('set:$key');
    appSettings[key] = value;
  }

  @override
  Future<List<ManagedPlaylist>> listPlaylists() async {
    calls.add('listPlaylists');
    return _playlists.values.toList(growable: false);
  }

  @override
  Future<ManagedPlaylist?> getPlaylist(String playlistId) async {
    calls.add('getPlaylist:$playlistId');
    return _playlists[playlistId];
  }

  @override
  Future<ManagedPlaylist> upsertPlaylist(
    PlaylistSourceConfig config, {
    RefreshMode? refreshMode,
    Map<(CatalogGroupKind, String), bool> groupVisibility = const {},
  }) async {
    calls.add('upsertPlaylist');
    final id = config.playlistId ?? 'playlist-${_playlists.length + 1}';
    final playlist = ManagedPlaylist(
      playlistId: id,
      name: config.name,
      enabled: config.enabled,
      sourceConfig: config,
      sourceKind: config.kind,
      verificationRecord: config.verificationRecord,
      sourceSummary: config.summary,
      resolvedUrl: config.resolvedUrl,
      sourceUrlRedacted: null,
      lastImportStatus: null,
      lastImportWarning: null,
      lastImportCompletedAt: null,
      refreshSettings: refreshSettings[id],
    );
    _playlists[id] = playlist;
    if (refreshMode != null) {
      await setPlaylistRefreshMode(id, refreshMode);
    }
    for (final entry in groupVisibility.entries) {
      await setGroupHidden(
        playlistId: id,
        kind: entry.key.$1,
        groupTitle: entry.key.$2,
        hidden: !entry.value,
      );
    }
    return _playlists[id]!;
  }

  @override
  Future<void> deletePlaylist(String playlistId) async {
    calls.add('deletePlaylist:$playlistId');
    _playlists.remove(playlistId);
  }

  @override
  Future<String?> resolvePlaylistUrl(String playlistId) async =>
      _playlists[playlistId]?.resolvedUrl;

  @override
  Future<PlaylistRefreshSettings?> getPlaylistRefreshSettings(
    String playlistId,
  ) async => refreshSettings[playlistId];

  @override
  Future<void> setPlaylistRefreshMode(
    String playlistId,
    RefreshMode mode,
  ) async {
    final playlist = _playlists[playlistId];
    if (playlist == null) throw StateError('Playlist not found.');
    final previous = refreshSettings[playlistId];
    final hours = switch (mode) {
      RefreshMode.manual || RefreshMode.onStartup => 0,
      RefreshMode.daily => 24,
      RefreshMode.every3Days => 72,
      RefreshMode.weekly => 168,
      RefreshMode.every2Weeks => 336,
    };
    final last = previous?.lastRefreshAt;
    final refresh = PlaylistRefreshSettings(
      playlistId: playlistId,
      refreshEnabled: mode != RefreshMode.manual,
      refreshMode: mode,
      refreshIntervalHours: hours,
      lastRefreshAt: last,
      nextRefreshAt:
          last == null ||
              mode == RefreshMode.manual ||
              mode == RefreshMode.onStartup
          ? null
          : last.add(Duration(hours: hours)),
      lastRefreshStatus: previous?.lastRefreshStatus,
    );
    refreshSettings[playlistId] = refresh;
    _playlists[playlistId] = ManagedPlaylist(
      playlistId: playlist.playlistId,
      name: playlist.name,
      enabled: playlist.enabled,
      sourceConfig: playlist.sourceConfig,
      sourceKind: playlist.sourceKind,
      sourceSummary: playlist.sourceSummary,
      resolvedUrl: playlist.resolvedUrl,
      sourceUrlRedacted: playlist.sourceUrlRedacted,
      lastImportStatus: playlist.lastImportStatus,
      lastImportWarning: playlist.lastImportWarning,
      lastImportCompletedAt: playlist.lastImportCompletedAt,
      refreshSettings: refresh,
      verificationRecord: playlist.verificationRecord,
      connectionRevision: playlist.connectionRevision,
    );
  }

  @override
  Future<void> upsertPlaylistRefreshSettings(
    PlaylistRefreshSettings settings,
  ) async {
    refreshSettings[settings.playlistId] = settings;
  }

  @override
  Future<void> setCategoryHidden({
    required String playlistId,
    required String categoryId,
    required bool hidden,
    String? profileId,
  }) async {}

  @override
  Future<bool> isCategoryHidden({
    required String playlistId,
    required String categoryId,
    String? profileId,
  }) async => false;

  @override
  Future<void> setGroupHidden({
    required String playlistId,
    required CatalogGroupKind kind,
    required String groupTitle,
    required bool hidden,
    String? profileId,
  }) async {
    final key = (playlistId, kind, groupTitle, profileId ?? 'default');
    if (hidden) {
      hiddenGroups.add(key);
    } else {
      hiddenGroups.remove(key);
    }
  }

  @override
  Future<bool> isGroupHidden({
    required String playlistId,
    required CatalogGroupKind kind,
    required String groupTitle,
    String? profileId,
  }) async => hiddenGroups.contains((
    playlistId,
    kind,
    groupTitle,
    profileId ?? 'default',
  ));

  @override
  Future<Set<String>> hiddenGroupTitles({
    required String playlistId,
    required CatalogGroupKind kind,
    String? profileId,
  }) async => {
    for (final entry in hiddenGroups)
      if (entry.$1 == playlistId &&
          entry.$2 == kind &&
          entry.$4 == (profileId ?? 'default'))
        entry.$3,
  };
}
