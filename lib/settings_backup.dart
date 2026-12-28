import 'dart:convert';

/// Settings backup file format (JSON).
///
/// Only preference keys on the whitelist below are exported or
/// imported. History, resume positions, library roots and every
/// other path-bearing or diagnostic key never enter the file, so
/// a backup carries no personal data and is safe to move between
/// devices. Import validates the whole file before anything is
/// applied: a bad file changes nothing.
const int settingsBackupVersion = 1;

enum BackupValueType { boolean, string, number }

class BackupKey {
  const BackupKey(this.type, {this.allowed, this.min, this.max});
  final BackupValueType type;

  /// Allowed values for string keys whose value is an enum-like
  /// choice; null = any string.
  final Set<String>? allowed;
  final double? min;
  final double? max;
}

const Map<String, BackupKey> settingsBackupKeys = {
  // Appearance / language / library view
  'language':
      BackupKey(BackupValueType.string, allowed: {'system', 'zhTw', 'en'}),
  'theme':
      BackupKey(BackupValueType.string, allowed: {'graphite', 'blackGold'}),
  'libraryStyle':
      BackupKey(BackupValueType.string, allowed: {'folder', 'poster'}),
  'libraryViewMode':
      BackupKey(BackupValueType.string, allowed: {'folder', 'tree', 'all'}),
  'libraryLayout': BackupKey(BackupValueType.string, allowed: {'list', 'grid'}),
  'librarySort': BackupKey(BackupValueType.string,
      allowed: {'name', 'duration', 'date', 'size'}),
  'librarySortAsc': BackupKey(BackupValueType.boolean),
  'fieldThumb': BackupKey(BackupValueType.boolean),
  'fieldSubtitle': BackupKey(BackupValueType.boolean),
  'fieldFullName': BackupKey(BackupValueType.boolean),
  'fieldSize': BackupKey(BackupValueType.boolean),
  'fieldResolution': BackupKey(BackupValueType.boolean),
  'fieldFramerate': BackupKey(BackupValueType.boolean),
  'fieldDate': BackupKey(BackupValueType.boolean),
  // Remote page visibility only. Server addresses/usernames and
  // passwords never enter a backup.
  'remoteEnabled': BackupKey(BackupValueType.boolean),
  // Updates
  'updateChannel':
      BackupKey(BackupValueType.string, allowed: {'stable', 'preview'}),
  // Decode / quality / renderer
  'playbackEngine':
      BackupKey(BackupValueType.string, allowed: {'libmpv', 'native'}),
  'rendererMode': BackupKey(BackupValueType.string,
      allowed: {'standard', 'gpuNext', 'gpuNextVulkan'}),
  'qualityPreset': BackupKey(BackupValueType.string,
      allowed: {'saver', 'balanced', 'high', 'extreme'}),
  'decodeMode':
      BackupKey(BackupValueType.string, allowed: {'auto', 'force', 'software'}),
  'scaleAlgo': BackupKey(BackupValueType.string, allowed: {
    'bilinear',
    'spline36',
    'ewa_lanczossharp',
    'ewa_lanczos',
  }),
  'toneMapping': BackupKey(BackupValueType.string,
      allowed: {'bt.2390', 'mobius', 'hable'}),
  'zeroCopyHwdec': BackupKey(BackupValueType.boolean),
  'deband': BackupKey(BackupValueType.boolean),
  'interpolation': BackupKey(BackupValueType.boolean),
  // Playback behaviour
  'recordHistory': BackupKey(BackupValueType.boolean),
  'rememberPos': BackupKey(BackupValueType.boolean),
  'autoNext': BackupKey(BackupValueType.boolean),
  'systemVolume': BackupKey(BackupValueType.boolean),
  'rememberVideoBrightness': BackupKey(BackupValueType.boolean),
  'autoRotateVideo': BackupKey(BackupValueType.boolean),
  'videoBrightness': BackupKey(BackupValueType.number, min: 0.05, max: 1),
  'backgroundPlay': BackupKey(BackupValueType.boolean),
  'pip': BackupKey(BackupValueType.boolean),
  'alwaysOnTop': BackupKey(BackupValueType.boolean),
  'dragDrop': BackupKey(BackupValueType.boolean),
  'singleInstance': BackupKey(BackupValueType.boolean),
  'autoHideSeconds': BackupKey(BackupValueType.number, min: 1, max: 10.5),
  'playbackRate': BackupKey(BackupValueType.number, min: 0.25, max: 3),
  'seekStepSeconds': BackupKey(BackupValueType.number, min: 1, max: 60),
  // Subtitles / audio
  'subtitleSize': BackupKey(BackupValueType.number, min: 60, max: 160),
  'preferZhTw': BackupKey(BackupValueType.boolean),
  'autoLoadSidecarSubtitle': BackupKey(BackupValueType.boolean),
  'subDelay': BackupKey(BackupValueType.number, min: -5, max: 5),
  'audioDelay': BackupKey(BackupValueType.number, min: -5, max: 5),
  'loudnorm': BackupKey(BackupValueType.boolean),
  'passthrough': BackupKey(BackupValueType.boolean),
  // Gestures
  'gTap': BackupKey(BackupValueType.boolean),
  'gDouble': BackupKey(BackupValueType.boolean),
  'gSeek': BackupKey(BackupValueType.boolean),
  'gVolume': BackupKey(BackupValueType.boolean),
  'gLongPress': BackupKey(BackupValueType.boolean),
  // Player display items (showPlayer_<item>)
  'showPlayer_speed': BackupKey(BackupValueType.boolean),
  'showPlayer_subtitle': BackupKey(BackupValueType.boolean),
  'showPlayer_pip': BackupKey(BackupValueType.boolean),
  'showPlayer_decoder': BackupKey(BackupValueType.boolean),
  'showPlayer_resolution': BackupKey(BackupValueType.boolean),
  'showPlayer_time': BackupKey(BackupValueType.boolean),
  'showPlayer_info': BackupKey(BackupValueType.boolean),
  'showPlayer_volume': BackupKey(BackupValueType.boolean),
  'showPlayer_lock': BackupKey(BackupValueType.boolean),
  'showPlayer_screenshot': BackupKey(BackupValueType.boolean),
  'showPlayer_audio': BackupKey(BackupValueType.boolean),
  'showPlayer_abLoop': BackupKey(BackupValueType.boolean),
  'showPlayer_queue': BackupKey(BackupValueType.boolean),
  'showPlayer_frameStep': BackupKey(BackupValueType.boolean),
  'showPlayer_mediaInfo': BackupKey(BackupValueType.boolean),
};

/// Why a backup file was rejected. The UI maps these to
/// localized messages; [detail] is for the crash log only.
enum BackupError { notJson, notBackup, versionTooNew, invalidValue }

class SettingsBackupException implements Exception {
  const SettingsBackupException(this.error, [this.detail = '']);
  final BackupError error;
  final String detail;
  @override
  String toString() => 'SettingsBackupException($error, $detail)';
}

class ParsedSettingsBackup {
  const ParsedSettingsBackup(this.values, {this.ignoredKeys = 0});

  /// Validated whitelist values, ready to apply.
  final Map<String, Object> values;

  /// Unknown keys skipped (e.g. from a newer minor version).
  final int ignoredKeys;
}

/// Encode [stored] (raw preference values) into backup JSON.
/// Only whitelist keys with the right type are written; anything
/// else in [stored] — history, paths, diagnostics — is dropped.
String encodeSettingsBackup(Map<String, Object?> stored,
    {DateTime? exportedAt}) {
  final settings = <String, Object>{};
  for (final entry in settingsBackupKeys.entries) {
    final value = stored[entry.key];
    if (value == null) continue;
    if (_isValid(entry.value, value)) settings[entry.key] = value;
  }
  return const JsonEncoder.withIndent('  ').convert({
    'app': 'WMP',
    'kind': 'settings-backup',
    'version': settingsBackupVersion,
    'exportedAt': (exportedAt ?? DateTime.now()).toIso8601String(),
    'settings': settings,
  });
}

/// Parse and fully validate backup JSON. Throws
/// [SettingsBackupException] without returning partial data, so
/// callers can apply the result atomically.
ParsedSettingsBackup parseSettingsBackup(String text) {
  Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException catch (e) {
    throw SettingsBackupException(BackupError.notJson, e.message);
  }
  if (decoded is! Map) {
    throw const SettingsBackupException(BackupError.notBackup, 'root');
  }
  if (decoded['app'] != 'WMP' || decoded['kind'] != 'settings-backup') {
    throw const SettingsBackupException(BackupError.notBackup, 'kind');
  }
  final version = decoded['version'];
  if (version is! int || version < 1) {
    throw const SettingsBackupException(BackupError.notBackup, 'version');
  }
  if (version > settingsBackupVersion) {
    throw SettingsBackupException(
        BackupError.versionTooNew, 'version $version');
  }
  final raw = decoded['settings'];
  if (raw is! Map) {
    throw const SettingsBackupException(BackupError.notBackup, 'settings');
  }
  final values = <String, Object>{};
  var ignored = 0;
  for (final entry in raw.entries) {
    final key = entry.key;
    final spec = key is String ? settingsBackupKeys[key] : null;
    if (spec == null) {
      ignored++;
      continue;
    }
    final value = entry.value;
    if (!_isValid(spec, value)) {
      throw SettingsBackupException(BackupError.invalidValue, '$key');
    }
    values[key as String] =
        spec.type == BackupValueType.number ? (value as num).toDouble() : value;
  }
  return ParsedSettingsBackup(values, ignoredKeys: ignored);
}

bool _isValid(BackupKey spec, Object? value) {
  switch (spec.type) {
    case BackupValueType.boolean:
      return value is bool;
    case BackupValueType.string:
      return value is String &&
          (spec.allowed == null || spec.allowed!.contains(value));
    case BackupValueType.number:
      return value is num &&
          value.isFinite &&
          (spec.min == null || value >= spec.min!) &&
          (spec.max == null || value <= spec.max!);
  }
}
