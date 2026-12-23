import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wei_modern_player/player/brightness_control.dart';
import 'package:wei_modern_player/settings_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('nextBrightnessOverride', () {
    test('sliding to the bottom returns to system, not a minimum lock', () {
      final next = nextBrightnessOverride(
          currentOverride: 0.08, systemBrightness: 0.4, delta: -0.05);
      expect(next.override, isNull);
      expect(next.latchedToSystem, isTrue);
    });

    test('latched: dragging further down stays on system', () {
      final next = nextBrightnessOverride(
          currentOverride: null,
          systemBrightness: 0.4,
          delta: -0.01,
          latchedToSystem: true);
      expect(next.override, isNull);
      expect(next.latchedToSystem, isTrue);
    });

    test('latched: dragging back up releases into an override', () {
      final next = nextBrightnessOverride(
          currentOverride: null,
          systemBrightness: 0.4,
          delta: 0.02,
          latchedToSystem: true);
      expect(next.override, closeTo(0.42, 1e-9));
      expect(next.latchedToSystem, isFalse);
    });

    test('from system, dragging down overrides below system value', () {
      final next = nextBrightnessOverride(
          currentOverride: null, systemBrightness: 0.4, delta: -0.1);
      expect(next.override, closeTo(0.3, 1e-9));
    });

    test('from a very dark system value, dragging up still brightens', () {
      final next = nextBrightnessOverride(
          currentOverride: null, systemBrightness: 0.01, delta: 0.01);
      expect(next.override, closeTo(0.06, 1e-9));
    });

    test('clamps at full brightness', () {
      final next = nextBrightnessOverride(
          currentOverride: 0.98, systemBrightness: 0.4, delta: 0.1);
      expect(next.override, 1.0);
    });

    test('unknown system brightness falls back to a 0.5 drag base', () {
      final next = nextBrightnessOverride(
          currentOverride: null, systemBrightness: null, delta: 0.1);
      expect(next.override, closeTo(0.6, 1e-9));
    });
  });

  group('initialBrightnessOverride', () {
    test('remember on: saved value is restored on re-entry', () {
      expect(initialBrightnessOverride(remember: true, saved: 0.7), 0.7);
    });

    test('remember off: system brightness every entry', () {
      expect(initialBrightnessOverride(remember: false, saved: 0.7), isNull);
    });

    test('no saved value (handed back to system) stays system', () {
      expect(initialBrightnessOverride(remember: true, saved: null), isNull);
    });

    test('corrupt saved values fall back to system', () {
      expect(initialBrightnessOverride(remember: true, saved: 0.01), isNull);
      expect(initialBrightnessOverride(remember: true, saved: 1.5), isNull);
    });
  });

  group('settings', () {
    Future<SettingsStore> store(Map<String, Object> values) async {
      SharedPreferences.setMockInitialValues(values);
      return SettingsStore.load();
    }

    test('rememberVideoBrightness defaults on; turning off clears saved',
        () async {
      final s = await store({'videoBrightness': 0.7});
      expect(s.rememberVideoBrightness, isTrue);
      expect(s.videoBrightness, 0.7);
      s.rememberVideoBrightness = false;
      expect(s.videoBrightness, isNull);
    });

    test('saved brightness persists and clears back to system', () async {
      final s = await store({});
      s.setVideoBrightnessSilent(0.35);
      expect(s.videoBrightness, 0.35);
      s.setVideoBrightnessSilent(null);
      expect(s.videoBrightness, isNull);
    });

    test('brightness keys ride along in settings backup', () async {
      final s = await store(
          {'rememberVideoBrightness': false, 'videoBrightness': 0.35});
      final json = s.exportSettingsBackup();
      expect(json, contains('"rememberVideoBrightness": false'));
      expect(json, contains('"videoBrightness": 0.35'));
    });
  });
}
