import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'l10n.dart';
import 'settings_backup.dart';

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
/// Windows defaults to [gpuNextVulkan] since the 2026-12-23 device
/// check (4K: Vulkan near-normal, D3D11 small seek drops, standard
/// OpenGL/ANGLE copy path heaviest); any failure falls back to
/// standard for that playback and is shown, never silently faked.
/// Android stays standard: the shipped libmpv has libplacebo/
/// Vulkan compiled out. Switching takes effect the next time the
/// player page is entered.
enum RendererMode { standard, gpuNext, gpuNextVulkan }

/// Default when the user has never picked a renderer. A stored
/// choice always wins, so existing installs are never overridden.
RendererMode defaultRendererMode({required bool isWindows}) =>
    isWindows ? RendererMode.gpuNextVulkan : RendererMode.standard;

/// Display name of the native engine on each platform.
String nativeEngineLabel({required bool isAndroid, required bool isWindows}) {
  if (isAndroid) return tr('ExoPlayer（系統）');
  if (isWindows) return tr('Media Foundation（系統）');
  return tr('系統播放器');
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
  'autoLoadSidecarSubtitle',
  'subDelay',
  'audioDelay',
  'loudnorm',
  'passthrough',
  'rendererMode',
};

bool isSettingSupportedByEngine(String key, PlaybackEngine engine) =>
    engine == PlaybackEngine.libmpv || !libmpvOnlySettingKeys.contains(key);

/// Optional player-page elements the user can show/hide in
/// Settings > 播放器顯示. Fixed elements (title, seek bar,
/// play/pause, previous/next, fullscreen) are not listed here and
/// always show. Defaults follow the approved mockup
/// (player-redesign-2026-12-20-v3): the everyday four plus decoder
/// chip, time and info on; occasional tools off. Frame step is
/// on by default (2026-12-23): default-off hid it so well the
/// user could not find how to use it at all.
enum PlayerDisplayItem {
  speed('倍速', true),
  subtitle('字幕', true),
  pip('PiP 子母畫面', true),
  decoder('右上角解碼器顯示', true),
  resolution('解析度 / 幀率顯示', true),
  time('時間顯示', true),
  info('掉幀 / 速度資訊', true),
  volume('音量控制', true),
  lock('鎖定', false),
  screenshot('截圖', false),
  audio('音軌', false),
  abLoop('A-B 循環', false),
  queue('播放佇列', false),
  frameStep('逐幀', true),
  // MediaInfo-style detail page; on by default so it can be
  // found, like frame step.
  mediaInfo('詳細資訊', true);

  const PlayerDisplayItem(this.labelSource, this.defaultOn);
  final String labelSource;
  String get label => tr(labelSource);
  final bool defaultOn;
  String get prefKey => 'showPlayer_$name';
}

/// Fixed player elements, shown in settings as locked rows.
List<String> get fixedPlayerDisplayLabels => [
      tr('影片名字'),
      tr('進度條'),
      tr('播放 / 暫停'),
      tr('上一部 / 下一部'),
      tr('全螢幕'),
    ];

class SettingsStore extends ChangeNotifier {
  SettingsStore(this._prefs);

  final SharedPreferences _prefs;

  /// Re-read persisted values (records pull-to-refresh) and
  /// rebuild listeners.
  Future<void> reload() async {
    await _prefs.reload();
    notifyListeners();
  }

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

  /// UI language. Default Traditional Chinese; [AppLanguage.system]
  /// follows the device locale.
  AppLanguage get language => _enumByName(
      AppLanguage.values, _prefs.getString('language'), AppLanguage.zhTw);
  set language(AppLanguage v) {
    _prefs.setString('language', v.name);
    L10n.setLanguage(v);
    notifyListeners();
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
    return _enumByName(LibraryStyle.values, _prefs.getString('libraryStyle'),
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

  /// Unset = platform default (Windows gpu-next+Vulkan, Android
  /// standard). An explicitly stored choice is never overridden;
  /// a corrupt stored value falls back to the platform default.
  RendererMode get rendererMode => _enumByName(
      RendererMode.values,
      _prefs.getString('rendererMode'),
      defaultRendererMode(isWindows: Platform.isWindows));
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

  bool showPlayerItem(PlayerDisplayItem item) =>
      _prefs.getBool(item.prefKey) ?? item.defaultOn;
  void setShowPlayerItem(PlayerDisplayItem item, bool v) {
    _prefs.setBool(item.prefKey, v);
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

  /// Persist without notifying: for player-page-local state
  /// (control-bar expanded) where a notify would rebuild the
  /// whole app (MaterialApp) mid-playback for no visual gain.
  void setBoolSilent(String key, bool v) => _prefs.setBool(key, v);

  /// Whether playback is recorded at all (recent files + resume
  /// positions). Default on. When off, nothing new is written and
  /// saved resume positions are not used; existing records are
  /// kept until the user clears them on the history page.
  /// Remember the video brightness adjusted in the player across
  /// leaving and re-entering. Default on. When off, every player
  /// entry uses system brightness and any saved value is cleared.
  bool get rememberVideoBrightness =>
      _prefs.getBool('rememberVideoBrightness') ?? true;
  set rememberVideoBrightness(bool v) {
    _prefs.setBool('rememberVideoBrightness', v);
    if (!v) _prefs.remove('videoBrightness');
    notifyListeners();
  }

  /// Saved video brightness override (0.05–1.0); null = system
  /// brightness (sliding to the bottom hands it back).
  double? get videoBrightness => _prefs.getDouble('videoBrightness');

  /// Persist without notifying: written during the brightness
  /// gesture, where a notify would rebuild the app mid-playback.
  void setVideoBrightnessSilent(double? v) {
    if (v == null) {
      _prefs.remove('videoBrightness');
    } else {
      _prefs.setDouble('videoBrightness', v);
    }
  }

  /// Remote (WebDAV) page in the bottom navigation. Default on;
  /// turning it off removes the tab completely (servers and their
  /// secure-storage passwords are kept, just unreachable).
  /// Auto-rotate: turn the screen to the video's orientation
  /// once (display size, so rotation metadata is already
  /// accounted for), then hand control back to the sensor —
  /// never a lock. Default on. Off = never rotates for you.
  bool get autoRotateVideo => _prefs.getBool('autoRotateVideo') ?? true;
  set autoRotateVideo(bool v) {
    _prefs.setBool('autoRotateVideo', v);
    notifyListeners();
  }

  bool get remoteEnabled => _prefs.getBool('remoteEnabled') ?? true;
  set remoteEnabled(bool v) {
    _prefs.setBool('remoteEnabled', v);
    notifyListeners();
  }

  bool get recordHistory => _prefs.getBool('recordHistory') ?? true;
  set recordHistory(bool v) {
    _prefs.setBool('recordHistory', v);
    notifyListeners();
  }

  List<String> get recentFiles => _prefs.getStringList('recentFiles') ?? [];
  void addRecent(String path, {bool notify = true}) {
    if (!recordHistory) return;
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
    // Server metadata survives a preference reset: wiping it
    // would orphan the passwords in secure storage with no way
    // to delete them from the UI.
    final webdavServers = _prefs.getString('webdavServers');
    await _prefs.clear();
    if (webdavServers != null) {
      await _prefs.setString('webdavServers', webdavServers);
    }
    if (recent != null) await _prefs.setStringList('recentFiles', recent);
    if (resume != null) {
      await _prefs.setStringList('resumePositions', resume);
    }
    await _prefs.setBool('perfProfileV2', true);
    await _prefs.setBool('perfProfileV3', true);
    notifyListeners();
  }

  /// Backup JSON of the current preferences. Whitelist only
  /// (see settings_backup.dart): no history, resume positions,
  /// library roots or any other path leaves the device.
  String exportSettingsBackup() => encodeSettingsBackup({
        for (final key in settingsBackupKeys.keys) key: _prefs.get(key),
      });

  /// Apply a validated backup: every whitelist key is replaced
  /// (keys absent from the file return to their default), while
  /// history, resume positions and library roots are untouched.
  /// Takes effect immediately; engine/renderer choices apply on
  /// next entering the player, as with changing them by hand.
  Future<void> importSettingsBackup(ParsedSettingsBackup backup) async {
    for (final key in settingsBackupKeys.keys) {
      final value = backup.values[key];
      if (value == null) {
        await _prefs.remove(key);
      } else if (value is bool) {
        await _prefs.setBool(key, value);
      } else if (value is double) {
        await _prefs.setDouble(key, value);
      } else if (value is String) {
        await _prefs.setString(key, value);
      }
    }
    L10n.setLanguage(language);
    notifyListeners();
  }

  void clearHistory() {
    _prefs.remove('recentFiles');
    _prefs.remove('resumePositions');
    _prefs.remove('resumeDurations');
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
    if (!recordHistory) return;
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
    final dmap = resumeDurations..remove(path);
    _prefs.setStringList('resumeDurations',
        dmap.entries.map((e) => '${e.key}|${e.value}').toList());
  }

  /// Undo of removeRecent: put the entry back at its old position
  /// with its resume point and duration.
  void restoreHistoryEntry(String path,
      {required int index, int? resumeSeconds, int? durationSeconds}) {
    final list = recentFiles.where((e) => e != path).toList();
    list.insert(index.clamp(0, list.length), path);
    _prefs.setStringList('recentFiles', list.take(50).toList());
    if (resumeSeconds != null) {
      final map = resumePositions..[path] = resumeSeconds;
      _prefs.setStringList('resumePositions',
          map.entries.map((e) => '${e.key}|${e.value}').toList());
    }
    if (durationSeconds != null) {
      final dmap = resumeDurations..[path] = durationSeconds;
      _prefs.setStringList('resumeDurations',
          dmap.entries.map((e) => '${e.key}|${e.value}').toList());
    }
    notifyListeners();
  }
}
