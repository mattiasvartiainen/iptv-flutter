import 'package:flutter/foundation.dart';

import '../services/logging/app_logger.dart';
import '../services/settings/app_preferences.dart';
import '../services/settings/settings_repository.dart';

class AppPreferencesController extends ChangeNotifier {
  AppPreferencesController({required SettingsRepository settingsRepository})
    : _preferences = AppPreferences(settingsRepository: settingsRepository);

  final AppPreferences _preferences;

  bool showHomeLiveTv = true;
  bool showHomeMovies = true;
  bool showHomeSeries = true;
  bool verboseRefreshInfo = false;
  bool useListView = false;
  bool liveUseListView = true;
  SubtitlePreferences subtitles = const SubtitlePreferences();
  bool savingSubtitles = false;
  String? subtitleSettingsError;
  AppThemePreset themePreset = AppThemePreset.midnight;
  bool savingTheme = false;
  String? themeSettingsError;

  Future<void> initialize() async {
    await refreshHomeSectionVisibility();
    await refreshVerboseRefreshInfoSetting();
    useListView = await _preferences.useListView();
    liveUseListView = await _preferences.liveUseListView();
    subtitles = await _preferences.subtitlePreferences();
    themePreset = await _preferences.themePreset();
    notifyListeners();
  }

  Future<void> setThemePreset(AppThemePreset preset) async {
    if (savingTheme) return;
    savingTheme = true;
    themeSettingsError = null;
    notifyListeners();
    try {
      await _preferences.setThemePreset(preset);
      themePreset = preset;
    } catch (error) {
      const DebugAppLogger().error(
        'theme_settings_save_failed',
        context: {'errorType': error.runtimeType.toString()},
      );
      themeSettingsError = 'Could not save theme. Please retry.';
    } finally {
      savingTheme = false;
      notifyListeners();
    }
  }

  Future<void> setAutomaticSubtitles(bool enabled) =>
      _saveSubtitles(() => _preferences.setAutomaticSubtitles(enabled));

  Future<void> setPreferredSubtitleLanguage(String? language) =>
      _saveSubtitles(() => _preferences.setPreferredSubtitleLanguage(language));

  Future<void> _saveSubtitles(Future<void> Function() save) async {
    if (savingSubtitles) return;
    savingSubtitles = true;
    subtitleSettingsError = null;
    notifyListeners();
    try {
      await save();
      subtitles = await _preferences.subtitlePreferences();
    } catch (error) {
      const DebugAppLogger().error(
        'subtitle_settings_save_failed',
        context: {'errorType': error.runtimeType.toString()},
      );
      subtitleSettingsError = 'Could not save subtitle settings. Please retry.';
    } finally {
      savingSubtitles = false;
      notifyListeners();
    }
  }

  Future<void> setUseListView(bool enabled) async {
    await _preferences.setUseListView(enabled);
    useListView = enabled;
    notifyListeners();
  }

  Future<void> setLiveUseListView(bool enabled) async {
    await _preferences.setLiveUseListView(enabled);
    liveUseListView = enabled;
    notifyListeners();
  }

  Future<void> refreshHomeSectionVisibility() async {
    final live = await _preferences.showHomeLiveTv();
    final movies = await _preferences.showHomeMovies();
    final series = await _preferences.showHomeSeries();

    showHomeLiveTv = live;
    showHomeMovies = movies;
    showHomeSeries = series;
    notifyListeners();
  }

  Future<void> setShowHomeLiveTv(bool enabled) async {
    await _preferences.setShowHomeLiveTv(enabled);
    await refreshHomeSectionVisibility();
  }

  Future<void> setShowHomeMovies(bool enabled) async {
    await _preferences.setShowHomeMovies(enabled);
    await refreshHomeSectionVisibility();
  }

  Future<void> setShowHomeSeries(bool enabled) async {
    await _preferences.setShowHomeSeries(enabled);
    await refreshHomeSectionVisibility();
  }

  Future<void> refreshVerboseRefreshInfoSetting() async {
    verboseRefreshInfo = await _preferences.verboseRefreshInfo();
    notifyListeners();
  }

  Future<void> setVerboseRefreshInfo(bool enabled) async {
    await _preferences.setVerboseRefreshInfo(enabled);
    await refreshVerboseRefreshInfoSetting();
  }
}
