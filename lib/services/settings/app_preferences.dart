import '../catalog/catalog_query.dart';
import '../playback/subtitle_language.dart';
import 'settings_repository.dart';

enum AppThemePreset { midnight, twilight, graphite }

class SubtitlePreferences {
  const SubtitlePreferences({
    this.automatic = true,
    this.preferredLanguage,
    this.lastLanguage,
  });

  final bool automatic;
  final String? preferredLanguage;
  final String? lastLanguage;
}

class AppPreferences {
  AppPreferences({required SettingsRepository settingsRepository})
    : _settingsRepository = settingsRepository;

  final SettingsRepository _settingsRepository;

  static const _showHomeLiveTvKey = 'show_home_live_tv';
  static const _showHomeMoviesKey = 'show_home_movies';
  static const _showHomeSeriesKey = 'show_home_series';
  static const _verboseRefreshInfoKey = 'verbose_refresh_info';
  static const _activePlaylistIdKey = 'active_playlist_id';
  static const _useListViewKey = 'use_list_view';
  static const _liveUseListViewKey = 'live_use_list_view';
  static const _automaticSubtitlesKey = 'automatic_subtitles';
  static const _preferredSubtitleLanguageKey = 'preferred_subtitle_language';
  static const _lastSubtitleLanguageKey = 'last_subtitle_language';
  static const _themePresetKey = 'theme_preset';

  Future<AppThemePreset> themePreset() async {
    final value = await _settingsRepository.getAppSetting(_themePresetKey);
    return switch (value) {
      null || 'midnight' => AppThemePreset.midnight,
      'twilight' => AppThemePreset.twilight,
      'graphite' => AppThemePreset.graphite,
      _ => throw const FormatException('Invalid theme preference.'),
    };
  }

  Future<void> setThemePreset(AppThemePreset preset) =>
      _settingsRepository.setAppSetting(_themePresetKey, preset.name);

  Future<SubtitlePreferences> subtitlePreferences() async =>
      SubtitlePreferences(
        automatic: await _readBool(_automaticSubtitlesKey, defaultValue: true),
        preferredLanguage: normalizeSubtitleLanguage(
          await _settingsRepository.getAppSetting(
            _preferredSubtitleLanguageKey,
          ),
        ),
        lastLanguage: normalizeSubtitleLanguage(
          await _settingsRepository.getAppSetting(_lastSubtitleLanguageKey),
        ),
      );

  Future<void> setAutomaticSubtitles(bool enabled) =>
      _writeBool(_automaticSubtitlesKey, enabled);

  Future<void> setPreferredSubtitleLanguage(String? language) =>
      _settingsRepository.setAppSetting(
        _preferredSubtitleLanguageKey,
        normalizeSubtitleLanguage(language) ?? '',
      );

  Future<void> setLastSubtitleLanguage(String? language) =>
      _settingsRepository.setAppSetting(
        _lastSubtitleLanguageKey,
        normalizeSubtitleLanguage(language) ?? '',
      );

  Future<CatalogSort> liveTvSort(String playlistId) =>
      catalogSort(playlistId, CatalogGroupKind.live);

  Future<void> setLiveTvSort(String playlistId, CatalogSort sort) =>
      setCatalogSort(playlistId, CatalogGroupKind.live, sort);

  static String _sortKey(String playlistId, CatalogGroupKind kind) =>
      '${switch (kind) {
        CatalogGroupKind.live => 'live_tv_sort',
        CatalogGroupKind.movie => 'movies_sort',
        CatalogGroupKind.series => 'series_sort',
      }}:$playlistId';

  Future<CatalogSort> catalogSort(
    String playlistId,
    CatalogGroupKind kind,
  ) async {
    final value = await _settingsRepository.getAppSetting(
      _sortKey(playlistId, kind),
    );
    return switch (value) {
      null =>
        kind == CatalogGroupKind.live
            ? CatalogSort.playlistOrder
            : CatalogSort.title,
      'playlistOrder' => CatalogSort.playlistOrder,
      'title' => CatalogSort.title,
      _ => throw const FormatException('Invalid catalog sort preference.'),
    };
  }

  Future<void> setCatalogSort(
    String playlistId,
    CatalogGroupKind kind,
    CatalogSort sort,
  ) => _settingsRepository.setAppSetting(_sortKey(playlistId, kind), sort.name);

  String _groupKey(String playlistId, CatalogGroupKind kind) =>
      'catalog_group:${kind.name}:$playlistId';

  Future<String?> catalogGroup(String playlistId, CatalogGroupKind kind) =>
      _settingsRepository.getAppSetting(_groupKey(playlistId, kind));

  Future<void> setCatalogGroup(
    String playlistId,
    CatalogGroupKind kind,
    String selection,
  ) =>
      _settingsRepository.setAppSetting(_groupKey(playlistId, kind), selection);

  Future<bool> useListView() => _readBool(_useListViewKey, defaultValue: false);

  Future<void> setUseListView(bool enabled) =>
      _writeBool(_useListViewKey, enabled);

  Future<bool> liveUseListView() =>
      _readBool(_liveUseListViewKey, defaultValue: true);

  Future<void> setLiveUseListView(bool enabled) =>
      _writeBool(_liveUseListViewKey, enabled);

  Future<String?> activePlaylistId() =>
      _settingsRepository.getAppSetting(_activePlaylistIdKey);

  Future<void> setActivePlaylistId(String? playlistId) =>
      _settingsRepository.setAppSetting(_activePlaylistIdKey, playlistId ?? '');

  Future<bool> showHomeLiveTv() =>
      _readBool(_showHomeLiveTvKey, defaultValue: true);

  Future<bool> showHomeMovies() =>
      _readBool(_showHomeMoviesKey, defaultValue: true);

  Future<bool> showHomeSeries() =>
      _readBool(_showHomeSeriesKey, defaultValue: true);

  Future<bool> verboseRefreshInfo() =>
      _readBool(_verboseRefreshInfoKey, defaultValue: false);

  Future<void> setShowHomeLiveTv(bool enabled) =>
      _writeBool(_showHomeLiveTvKey, enabled);

  Future<void> setShowHomeMovies(bool enabled) =>
      _writeBool(_showHomeMoviesKey, enabled);

  Future<void> setShowHomeSeries(bool enabled) =>
      _writeBool(_showHomeSeriesKey, enabled);

  Future<void> setVerboseRefreshInfo(bool enabled) =>
      _writeBool(_verboseRefreshInfoKey, enabled);

  Future<bool> _readBool(String key, {required bool defaultValue}) async {
    final value = await _settingsRepository.getAppSetting(key);
    if (value == null) return defaultValue;
    return switch (value.trim().toLowerCase()) {
      '1' || 'true' || 'yes' || 'on' => true,
      '0' || 'false' || 'no' || 'off' => false,
      _ => defaultValue,
    };
  }

  Future<void> _writeBool(String key, bool enabled) =>
      _settingsRepository.setAppSetting(key, enabled ? 'true' : 'false');
}
