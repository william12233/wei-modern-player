import 'package:flutter_test/flutter_test.dart';
import 'package:wei_modern_player/update_service.dart';

void main() {
  test('same stable version is not an update (no loop)', () {
    expect(UpdateService.isNewer('0.1.0', '0.1.0', 16), isFalse);
  });
  test('higher stable version is an update', () {
    expect(UpdateService.isNewer('0.2.0', '0.1.0', 16), isTrue);
  });
  test('newer preview build is an update', () {
    expect(UpdateService.isNewer('0.1.0-preview.17', '0.1.0', 16), isTrue);
    expect(UpdateService.isNewer('0.1.0-preview.16', '0.1.0', 16), isFalse);
  });
  test('stable over preview of same version is not forced', () {
    expect(UpdateService.isNewer('0.1.0', '0.1.0', 99), isFalse);
  });
}
