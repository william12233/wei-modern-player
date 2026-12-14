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
