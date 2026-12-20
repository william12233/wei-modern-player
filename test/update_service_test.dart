import 'package:flutter_test/flutter_test.dart';
import 'package:wei_modern_player/update_service.dart';

void main() {
  test('same stable version is not an update (no loop)', () {
    expect(UpdateService.isNewer('0.1.0', '0.1.0', 36), isFalse);
  });
  test('higher stable version is an update', () {
    expect(UpdateService.isNewer('0.2.0', '0.1.0', 36), isTrue);
    expect(UpdateService.isNewer('0.1.1', '0.1.0-preview.35', 35), isTrue);
  });
  test('stable of same core is an update over its preview', () {
    // Regression: preview.35 users were never offered formal 0.1.0
    // because the core versions compared equal and a stable tag has
    // no preview number to compare against the build number.
    expect(UpdateService.isNewer('0.1.0', '0.1.0-preview.35', 35), isTrue);
  });
  test('newer preview build is an update', () {
    expect(
        UpdateService.isNewer('0.1.0-preview.36', '0.1.0-preview.35', 35),
        isTrue);
    expect(
        UpdateService.isNewer('0.1.0-preview.35', '0.1.0-preview.35', 35),
        isFalse);
    expect(
        UpdateService.isNewer('0.1.0-preview.34', '0.1.0-preview.35', 35),
        isFalse);
  });
  test('preview built after stable is an update, older preview is not', () {
    // Preview N and the stable build number share the CI run-number
    // scale, so a same-core preview only wins when built later.
    expect(UpdateService.isNewer('0.1.0-preview.37', '0.1.0', 36), isTrue);
    expect(UpdateService.isNewer('0.1.0-preview.35', '0.1.0', 36), isFalse);
  });
  test('lower core version is never an update', () {
    expect(UpdateService.isNewer('0.1.0', '0.2.0-preview.50', 50), isFalse);
    expect(UpdateService.isNewer('0.1.0-preview.99', '0.2.0', 60), isFalse);
  });

  // Preview N restarts at 1 per base version; same-core ranking is by
  // publish (build) order, never by N alone.
  group('per-version preview numbering', () {
    final t0 = DateTime.utc(2026, 12, 20, 4);
    final t1 = DateTime.utc(2026, 12, 20, 6);
    test('preview.1 built after installed stable is an update', () {
      expect(
          UpdateService.isNewer('0.1.1-preview.1', '0.1.1', 40,
              remotePublished: t1, currentPublished: t0),
          isTrue);
    });
    test('preview.2 built after legacy preview.38 is an update', () {
      expect(
          UpdateService.isNewer('0.1.1-preview.2', '0.1.1-preview.38', 38,
              remotePublished: t1, currentPublished: t0),
          isTrue);
    });
    test('same-core stable published before installed preview is not', () {
      expect(
          UpdateService.isNewer('0.1.1', '0.1.1-preview.2', 45,
              remotePublished: t0, currentPublished: t1),
          isFalse);
    });
    test('same-core stable published after installed preview is', () {
      expect(
          UpdateService.isNewer('0.1.2', '0.1.2-preview.1', 50,
              remotePublished: t1, currentPublished: t0),
          isTrue);
    });
    test('own release is not an update', () {
      expect(
          UpdateService.isNewer('0.1.2-preview.1', '0.1.2-preview.1', 50,
              remotePublished: t0, currentPublished: t0),
          isFalse);
    });
    test('higher core preview.1 over lower stable, lower core never', () {
      expect(
          UpdateService.isNewer('0.1.2-preview.1', '0.1.1', 40,
              remotePublished: t1, currentPublished: t0),
          isTrue);
      expect(
          UpdateService.isNewer('0.1.1-preview.9', '0.1.2', 60,
              remotePublished: t1, currentPublished: t0),
          isFalse);
    });
  });
}
