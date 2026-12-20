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
}
