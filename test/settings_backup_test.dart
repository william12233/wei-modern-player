import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wei_modern_player/settings_backup.dart';
import 'package:wei_modern_player/settings_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('export contains settings only, never history or paths', () {
    final text = encodeSettingsBackup({
      'theme': 'blackGold',
      'deband': true,
      'subtitleSize': 120.0,
      'recentFiles': ['/private/movie.mkv'],
      'resumePositions': ['/private/movie.mkv|42'],
      'libraryRoots': '/private/folder',
      'assocRegisteredExe': 'C:/private/WMP.exe',
      'videoMetaCacheV3': 'cache',
      'engineDiag': 'diag',
    });
    expect(text, isNot(contains('/private')));
    expect(text, isNot(contains('recentFiles')));
    final parsed = parseSettingsBackup(text);
    expect(parsed.values, {
      'theme': 'blackGold',
      'deband': true,
      'subtitleSize': 120.0,
    });
  });

  test('round trip through SettingsStore replaces settings, keeps history',
      () async {
    SharedPreferences.setMockInitialValues({
      'perfProfileV2': true,
      'perfProfileV3': true,
      'theme': 'blackGold',
      'language': 'en',
      'deband': true,
      'seekStepSeconds': 30.0,
      'showPlayer_screenshot': true,
      'recentFiles': ['old.mkv'],
      'resumePositions': ['old.mkv|42'],
      'libraryRoots': '/somewhere',
    });
    final source = await SettingsStore.load();
    final backup = parseSettingsBackup(source.exportSettingsBackup());

    SharedPreferences.setMockInitialValues({
      'perfProfileV2': true,
      'perfProfileV3': true,
      'theme': 'graphite',
      'interpolation': true, // absent from backup: back to default
      'recentFiles': ['keep.mkv'],
      'resumePositions': ['keep.mkv|7'],
      'libraryRoots': '/keep',
    });
    final target = await SettingsStore.load();
    await target.importSettingsBackup(backup);

    expect(target.theme, AppTheme.blackGold);
    expect(target.language.name, 'en');
    expect(target.deband, isTrue);
    expect(target.interpolation, isFalse);
    expect(target.doubleOf('seekStepSeconds', 10), 30);
    expect(target.showPlayerItem(PlayerDisplayItem.screenshot), isTrue);
    expect(target.recentFiles, ['keep.mkv']);
    expect(target.resumePositions, {'keep.mkv': 7});
    expect(target.stringOf('libraryRoots', ''), '/keep');
  });

  test('rejects non-JSON and non-backup JSON', () {
    for (final text in ['not json', '{"app":"other"}', '[]', '42']) {
      expect(
        () => parseSettingsBackup(text),
        throwsA(isA<SettingsBackupException>()),
        reason: text,
      );
    }
  });

  test('rejects newer backup version', () {
    final text = jsonEncode({
      'app': 'WMP',
      'kind': 'settings-backup',
      'version': settingsBackupVersion + 1,
      'settings': <String, Object>{},
    });
    expect(
      () => parseSettingsBackup(text),
      throwsA(isA<SettingsBackupException>()
          .having((e) => e.error, 'error', BackupError.versionTooNew)),
    );
  });

  test('rejects wrong types, bad enum values and out-of-range numbers', () {
    String wrap(Map<String, Object> settings) => jsonEncode({
          'app': 'WMP',
          'kind': 'settings-backup',
          'version': settingsBackupVersion,
          'settings': settings,
        });
    for (final settings in [
      {'deband': 'yes'},
      {'theme': 'neon'},
      {'seekStepSeconds': 999},
      {'subtitleSize': 'big'},
      // One bad value rejects the whole file, no partial apply.
      {'theme': 'blackGold', 'deband': 1},
    ]) {
      expect(
        () => parseSettingsBackup(wrap(settings)),
        throwsA(isA<SettingsBackupException>()
            .having((e) => e.error, 'error', BackupError.invalidValue)),
        reason: '$settings',
      );
    }
  });

  test('unknown keys are ignored, known keys still apply', () {
    final parsed = parseSettingsBackup(jsonEncode({
      'app': 'WMP',
      'kind': 'settings-backup',
      'version': settingsBackupVersion,
      'settings': {'theme': 'blackGold', 'futureSetting': true},
    }));
    expect(parsed.values, {'theme': 'blackGold'});
    expect(parsed.ignoredKeys, 1);
  });

  test('integer numbers import as doubles', () {
    final parsed = parseSettingsBackup(jsonEncode({
      'app': 'WMP',
      'kind': 'settings-backup',
      'version': settingsBackupVersion,
      'settings': {'seekStepSeconds': 15},
    }));
    expect(parsed.values['seekStepSeconds'], 15.0);
  });
}
