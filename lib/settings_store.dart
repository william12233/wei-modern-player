import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum AppTheme { graphite, blackGold }

enum LibraryStyle { folder, poster }

/// Which releases the in-app updater checks.
/// [stable] = formal releases only; [preview] = formal + preview (prerelease).
enum UpdateChannel { stable, preview }

enum QualityPreset { saver, balanced, high, extreme }

/// Playback engine. [libmpv] is the default and the full-featured
/// path; [native] is opt-in and uses the platform player
/// (Android: ExoPlayer/Media3, Windows: Media Foundation).
/// Switching takes effect the next time the player page is entered.
enum PlaybackEngine { libmpv, native }

/// libmpv video renderer. [standard] is the known-good path
/// (Android vo=gpu/OpenGL ES, Windows OpenGL render API via ANGLE).
/// [gpuNext] and [gpuNextVulkan] are experimental opt-ins:
/// Android sets vo=gpu-next (gpu-context android / androidvk);
/// Windows uses media_kit_hdr's native gpu-next surface
/// (gpu-api d3d11 / vulkan). Any failure falls back to standard
/// for that playback and is shown, never silently faked.
/// Switching takes effect the next time the player page is entered.
enum RendererMode { standard, gpuNext, gpuNextVulkan }

/// Display name of the native engine on each platform.
String nativeEngineLabel({required bool isAndroid, required bool isWindows}) {
  if (isAndroid) return 'ExoPlayer（系統）';
  if (isWindows) return 'Media Foundation（系統）';
  return '系統播放器';
}

/// Settings keys that only libmpv can honour. When the native engine
/// is selected these are labelled 原生引擎不支援 in the settings UI
/// and are not applied to native playback.
const Set<String> libmpvOnlySettingKeys = {
  'qualityPreset',
  'decodeMode',
  'scaleAlgo',
  'toneMapping',
  'zeroCopyHwdec',
  'deband',
  'interpolation',
  'subtitleSize',
  'preferZhTw',
  'subDelay',
  'audioDelay',
  'loudnorm',
  'passthrough',
  'rendererMode',
};

bool isSettingSupportedByEngine(String key, PlaybackEngine engine) =>
    engine == PlaybackEngine.libmpv || !libmpvOnlySettingKeys.contains(key);

class SettingsStore extends ChangeNotifier {
  SettingsStore(this._prefs);

  final SharedPreferences _prefs;

  /// Corrupt or legacy stored values must never crash startup.
  static T _enumByName<T extends Enum>(
      List<T> values, String? name, T fallback) {
    for (final v in values) {
      if (v.name == name) return v;
    }
    return fallback;
  }

  static Future<SettingsStore> load() async {
    final prefs = await SharedPreferences.getInstance();
    // One-time: earlier defaults (high preset + ewa_lanczossharp) were
    // too heavy and stuttered on Windows. Move untouched installs to
    // the balanced profile; users can re-pick high/extreme anytime.
    if (prefs.getBool('perfProfileV2') != true) {
      await prefs.setBool('perfProfileV2', true);
      if ((prefs.getString('qualityPreset') ?? 'high') == 'high') {
        await prefs.setString('qualityPreset', 'balanced');
        await prefs.setString('scaleAlgo', 'spline36');
      }
    }
    if (prefs.getBool('perfProfileV3') != true) {
      await prefs.setBool('perfProfileV3', true);
      if ((prefs.getString('qualityPreset') ?? 'balanced') == 'balanced') {
        await prefs.setBool('deband', false);
      }
    }
    return SettingsStore(prefs);
  }

  AppTheme get theme => _enumByName(
      AppTheme.values, _prefs.getString('theme'), AppTheme.graphite);
  set theme(AppTheme v) {
    _prefs.setString('theme', v.name);
    notifyListeners();
  }

  /// Media library style. Default: folder. Derived from the sort/view
  /// dialog's view-mode + layout when those are set, so the settings
  /// page and the dialog never disagree.
  LibraryStyle get libraryStyle {
    final view = _prefs.getString('libraryViewMode');
    final layout = _prefs.getString('libraryLayout');
    if (view != null || layout != null) {
      return (view == 'all' && layout == 'grid')
          ? LibraryStyle.poster
          : LibraryStyle.folder;
    }
    return _enumByName(
        LibraryStyle.values, _prefs.getString('libraryStyle'),
        LibraryStyle.folder);
  }

  set libraryStyle(LibraryStyle v) {
    _prefs.setString('libraryStyle', v.name);
    _prefs.setString(
        'libraryViewMode', v == LibraryStyle.poster ? 'all' : 'folder');
    _prefs.setString(
        'libraryLayout', v == LibraryStyle.poster ? 'grid' : 'list');
    notifyListeners();
  }

  /// Seconds before the player overlay auto-hides. >10 means never hide.
  double get autoHideSeconds => _prefs.getDouble('autoHideSeconds') ?? 4;
  set autoHideSeconds(double v) {
    _prefs.setDouble('autoHideSeconds', v);
    notifyListeners();
  }

  UpdateChannel get updateChannel => _enumByName(UpdateChannel.values,
      _prefs.getString('updateChannel'), UpdateChannel.stable);
  set updateChannel(UpdateChannel v) {
    _prefs.setString('updateChannel', v.name);
    notifyListeners();
  }

  QualityPreset get qualityPreset => _enumByName(QualityPreset.values,
      _prefs.getString('qualityPreset'), QualityPreset.balanced);
  set qualityPreset(QualityPreset v) {
    _prefs.setString('qualityPreset', v.name);
    // A preset must actually change the pipeline, not just the label.
    switch (v) {
      case QualityPreset.saver:
        _prefs.setString('scaleAlgo', 'bilinear');
        _prefs.setBool('deband', false);
        _prefs.setBool('interpolation', false);
      case QualityPreset.balanced:
        _prefs.setString('scaleAlgo', 'spline36');
        _prefs.setBool('deband', false);
        _prefs.setBool('interpolation', false);
      case QualityPreset.high:
        _prefs.setString('scaleAlgo', 'ewa_lanczossharp');
        _prefs.setBool('deband', true);
        _prefs.setBool('interpolation', false);
      case QualityPreset.extreme:
        _prefs.setString('scaleAlgo', 'ewa_lanczossharp');
        _prefs.setBool('deband', true);
        _prefs.setBool('interpolation', true);
    }
    notifyListeners();
  }

  /// Default libmpv: existing installs keep the exact same behaviour
  /// until the user explicitly opts into the native engine.
  PlaybackEngine get playbackEngine => _enumByName(PlaybackEngine.values,
      _prefs.getString('playbackEngine'), PlaybackEngine.libmpv);
  set playbackEngine(PlaybackEngine v) {
    _prefs.setString('playbackEngine', v.name);
    notifyListeners();
  }

  /// Default standard: existing installs keep the exact same
  /// rendering path until the user opts into gpu-next.
  RendererMode get rendererMode => _enumByName(RendererMode.values,
      _prefs.getString('rendererMode'), RendererMode.standard);
  set rendererMode(RendererMode v) {
    _prefs.setString('rendererMode', v.name);
    notifyListeners();
  }

  String get decodeMode => _prefs.getString('decodeMode') ?? 'auto';
  set decodeMode(String v) {
    _prefs.setString('decodeMode', v);
    notifyListeners();
  }

  String get scaleAlgo => _prefs.getString('scaleAlgo') ?? 'spline36';
  set scaleAlgo(String v) {
    _prefs.setString('scaleAlgo', v);
    notifyListeners();
  }

  String get toneMapping => _prefs.getString('toneMapping') ?? 'bt.2390';
  set toneMapping(String v) {
    _prefs.setString('toneMapping', v);
    notifyListeners();
  }

  bool get deband => _prefs.getBool('deband') ?? false;
  set deband(bool v) {
    _prefs.setBool('deband', v);
    notifyListeners();
  }

  bool get interpolation => _prefs.getBool('interpolation') ?? false;
  set interpolation(bool v) {
    _prefs.setBool('interpolation', v);
    notifyListeners();
  }

  bool boolOf(String key, bool fallback) => _prefs.getBool(key) ?? fallback;
  void setBool(String key, bool v) {
    _prefs.setBool(key, v);
    notifyListeners();
  }

  double doubleOf(String key, double fallback) =>
      _prefs.getDouble(key) ?? fallback;
  void setDouble(String key, double v) {
    _prefs.setDouble(key, v);
    notifyListeners();
  }

  String stringOf(String key, String fallback) =>
      _prefs.getString(key) ?? fallback;
  void setString(String key, String v) {
    _prefs.setString(key, v);
    notifyListeners();
  }

  /// Persist without notifying (metadata cache writes must not rebuild).
  void setStringSilent(String key, String v) => _prefs.setString(key, v);

  List<String> get recentFiles => _prefs.getStringList('recentFiles') ?? [];
  void addRecent(String path, {bool notify = true}) {
    final list = [path, ...recentFiles.where((e) => e != path)];
    _prefs.setStringList('recentFiles', list.take(50).toList());
    if (notify) notifyListeners();
  }

  void refresh() => notifyListeners();

  void removeRecent(String path) {
    _prefs.setStringList(
        'recentFiles', recentFiles.where((e) => e != path).toList());
    clearResume(path);
    notifyListeners();
  }

  /// Reset preferences to defaults; keep history and resume positions.
  Future<void> resetPreferences() async {
    final recent = _prefs.getStringList('recentFiles');
    final resume = _prefs.getStringList('resumePositions');
    await _prefs.clear();
    if (recent != null) await _prefs.setStringList('recentFiles', recent);
    if (resume != null) {
      await _prefs.setStringList('resumePositions', resume);
    }
    await _prefs.setBool('perfProfileV2', true);
    await _prefs.setBool('perfProfileV3', true);
    notifyListeners();
  }

  void clearHistory() {
    _prefs.remove('recentFiles');
    _prefs.remove('resumePositions');
    notifyListeners();
  }

  Map<String, int> get resumeDurations => _parsePositions('resumeDurations');

  Map<String, int> get resumePositions => _parsePositions('resumePositions');

  Map<String, int> _parsePositions(String key) {
    final raw = _prefs.getStringList(key) ?? [];
    final map = <String, int>{};
    for (final e in raw) {
      final i = e.lastIndexOf('|');
      if (i <= 0) continue;
      final secs = int.tryParse(e.substring(i + 1));
      if (secs != null) map[e.substring(0, i)] = secs;
    }
    return map;
  }

  void saveResume(String path, Duration position, {Duration? duration}) {
    if (position.inSeconds < 5) return;
    if (duration != null && duration.inSeconds > 0) {
      final dmap = resumeDurations..[path] = duration.inSeconds;
      _prefs.setStringList('resumeDurations',
          dmap.entries.map((e) => '${e.key}|${e.value}').toList());
    }
    final map = resumePositions
      ..remove(path)
      ..[path] = position.inSeconds;
    final entries = map.entries.toList();
    final capped =
        entries.length > 100 ? entries.sublist(entries.length - 100) : entries;
    _prefs.setStringList(
        'resumePositions', capped.map((e) => '${e.key}|${e.value}').toList());
  }

  void clearResume(String path) {
    final map = resumePositions..remove(path);
    _prefs.setStringList('resumePositions',
        map.entries.map((e) => '${e.key}|${e.value}').toList());
  }
}
