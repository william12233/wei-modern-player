import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wei_modern_player/main.dart';

void main() {
  group('sameFolderPath', () {
    test('matches the same folder across rescans (new Directory objects)',
        () {
      // Regression: deleting a file in Download/sample-folder rescanned the
      // library, Directory identity comparison missed, and the list
      // fell back to the largest folder (Downloads).
      final before = Directory('/storage/emulated/0/Download/sample-folder');
      final afterRescan = Directory('/storage/emulated/0/Download/sample-folder');
      expect(before == afterRescan, isFalse); // dart:io has no ==
      expect(sameFolderPath(before.path, afterRescan.path), isTrue);
    });

    test('does not match the parent folder', () {
      expect(
        sameFolderPath('/storage/emulated/0/Download/sample-folder',
            '/storage/emulated/0/Download'),
        isFalse,
      );
    });

    test('ignores a trailing separator', () {
      expect(sameFolderPath('/a/b/', '/a/b'), isTrue);
      expect(sameFolderPath('/a/b', '/a/b/'), isTrue);
    });

    test('root stays root', () {
      expect(sameFolderPath('/', '/'), isTrue);
      expect(sameFolderPath('/', '/a'), isFalse);
    });
  });
}
