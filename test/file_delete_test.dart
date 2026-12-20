import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wei_modern_player/file_delete.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('desktop delete removes the real file', () async {
    final dir = await Directory.systemTemp.createTemp('wmp_del');
    final f = File('${dir.path}/a.mkv')..writeAsStringSync('x');
    final r = await deleteMediaFile(f.path, isAndroid: false);
    expect(r.deleted, isTrue);
    expect(f.existsSync(), isFalse);
    await dir.delete(recursive: true);
  });

  test('desktop delete of missing file reports failure', () async {
    final r = await deleteMediaFile('/no/such/file.mkv', isAndroid: false);
    expect(r.deleted, isFalse);
    expect(r.reason, isNotNull);
  });

  test('android path goes through the native channel', () async {
    const channel = MethodChannel('wmp/test_delete');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'deleteMediaFile');
      expect((call.arguments as Map)['path'], '/storage/x.mkv');
      return {'deleted': false, 'reason': 'cancelled'};
    });
    final r = await deleteMediaFile('/storage/x.mkv',
        channel: channel, isAndroid: true);
    expect(r.deleted, isFalse);
    expect(r.reason, 'cancelled');
  });
}
