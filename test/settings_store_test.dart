import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wei_modern_player/settings_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<SettingsStore> store(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    return SettingsStore.load();
  }

  test('resume positions survive paths containing |', () async {
    final s = await store({});
    s.saveResume(r'D:\a|b\movie.mkv', const Duration(seconds: 123));
    expect(s.resumePositions[r'D:\a|b\movie.mkv'], 123);
  });

  test('corrupt resume entries do not crash', () async {
    final s = await store({
      'resumePositions': ['garbage', 'x|notanumber', 'ok|42'],
    });
    expect(s.resumePositions, {'ok': 42});
  });

  test('clearResume removes only that path', () async {
    final s = await store({});
    s.saveResume('a.mkv', const Duration(seconds: 60));
    s.saveResume('b.mkv', const Duration(seconds: 70));
    s.clearResume('a.mkv');
    expect(s.resumePositions.containsKey('a.mkv'), isFalse);
    expect(s.resumePositions['b.mkv'], 70);
  });

  test('short positions are not saved', () async {
    final s = await store({});
    s.saveResume('a.mkv', const Duration(seconds: 3));
    expect(s.resumePositions, isEmpty);
  });

  test('recordHistory off: nothing written, existing kept', () async {
    final s = await store({
      'recentFiles': ['old.mkv'],
      'resumePositions': ['old.mkv|42'],
      'resumeDurations': ['old.mkv|100'],
    });
    expect(s.recordHistory, isTrue); // default on
    s.recordHistory = false;
    s.addRecent('new.mkv');
    s.saveResume('new.mkv', const Duration(seconds: 60),
        duration: const Duration(seconds: 100));
    s.saveResume('old.mkv', const Duration(seconds: 90),
        duration: const Duration(seconds: 100));
    expect(s.recentFiles, ['old.mkv']);
    expect(s.resumePositions, {'old.mkv': 42});
    expect(s.resumeDurations, {'old.mkv': 100});
    // Turning back on resumes recording.
    s.recordHistory = true;
    s.addRecent('new.mkv');
    s.saveResume('new.mkv', const Duration(seconds: 60));
    expect(s.recentFiles.first, 'new.mkv');
    expect(s.resumePositions['new.mkv'], 60);
  });

  test('clearHistory removes durations too', () async {
    final s = await store({
      'recentFiles': ['a.mkv'],
      'resumePositions': ['a.mkv|42'],
      'resumeDurations': ['a.mkv|100'],
    });
    s.clearHistory();
    expect(s.recentFiles, isEmpty);
    expect(s.resumePositions, isEmpty);
    expect(s.resumeDurations, isEmpty);
  });

  test('removeRecent clears resume+duration; restore puts it back',
      () async {
    final s = await store({
      'recentFiles': ['a.mkv', 'b.mkv', 'c.mkv'],
      'resumePositions': ['b.mkv|42'],
      'resumeDurations': ['b.mkv|100'],
    });
    s.removeRecent('b.mkv');
    expect(s.recentFiles, ['a.mkv', 'c.mkv']);
    expect(s.resumePositions, isEmpty);
    expect(s.resumeDurations, isEmpty);
    s.restoreHistoryEntry('b.mkv',
        index: 1, resumeSeconds: 42, durationSeconds: 100);
    expect(s.recentFiles, ['a.mkv', 'b.mkv', 'c.mkv']);
    expect(s.resumePositions, {'b.mkv': 42});
    expect(s.resumeDurations, {'b.mkv': 100});
  });

  test('preset applies pipeline settings', () async {
    final s = await store({});
    s.qualityPreset = QualityPreset.saver;
    expect(s.scaleAlgo, 'bilinear');
    expect(s.deband, isFalse);
    s.qualityPreset = QualityPreset.balanced;
    expect(s.scaleAlgo, 'spline36');
    expect(s.deband, isFalse);
    s.qualityPreset = QualityPreset.extreme;
    expect(s.interpolation, isTrue);
  });

  test('corrupt enum values fall back instead of crashing', () async {
    final s = await store({
      'theme': 'blueViolet',
      'libraryStyle': 'grid',
      'qualityPreset': 'ultra',
      'updateChannel': 'beta',
    });
    expect(s.theme, AppTheme.graphite);
    expect(s.libraryStyle, LibraryStyle.folder);
    expect(s.qualityPreset, QualityPreset.balanced);
    expect(s.updateChannel, UpdateChannel.stable);
  });

  test('defaults: graphite, folder library, balanced', () async {
    final s = await store({});
    expect(s.theme, AppTheme.graphite);
    expect(s.libraryStyle, LibraryStyle.folder);
    expect(s.qualityPreset, QualityPreset.balanced);
  });
}
