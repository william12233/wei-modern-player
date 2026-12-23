import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wei_modern_player/main.dart';

void main() {
  group('sameFolderPath', () {
    test('matches the same folder across rescans (new Directory objects)', () {
      // Regression: deleting a file in Download/sample-folder rescanned the
      // library, Directory identity comparison missed, and the list
      // fell back to the largest folder (Downloads).
      final before = Directory('/storage/emulated/0/Download/sample-folder');
      final afterRescan =
          Directory('/storage/emulated/0/Download/sample-folder');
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

  group('library scan depth', () {
    test('recurses far below Download/a/b/c', () {
      // Regression: depth < 2 missed Download/<a>/<b>/... entirely.
      expect(libraryScanMaxDepth, greaterThanOrEqualTo(8));
    });
  });

  group('tree browsing', () {
    const roots = ['/storage/emulated/0'];
    const entries = [
      '/storage/emulated/0/Download',
      '/storage/emulated/0/Download/a/b',
      '/storage/emulated/0/Download/a/c',
      '/storage/emulated/0/DCIM/Camera',
    ];

    test('top level shows root children, never the root itself', () {
      expect(treeChildFolders(entries, roots, null),
          ['/storage/emulated/0/DCIM', '/storage/emulated/0/Download']);
    });

    test('children are immediate folders only, intermediates appear', () {
      expect(treeChildFolders(entries, roots, '/storage/emulated/0'),
          ['/storage/emulated/0/DCIM', '/storage/emulated/0/Download']);
      expect(treeChildFolders(entries, roots, '/storage/emulated/0/Download'),
          ['/storage/emulated/0/Download/a']);
      expect(
          treeChildFolders(entries, roots, '/storage/emulated/0/Download/a'), [
        '/storage/emulated/0/Download/a/b',
        '/storage/emulated/0/Download/a/c'
      ]);
    });

    test('leaf has no child folders', () {
      expect(
          treeChildFolders(entries, roots, '/storage/emulated/0/Download/a/b'),
          isEmpty);
    });

    test('parent steps up one level and stops at the root', () {
      expect(treeParentPath('/storage/emulated/0/Download/a/b', roots),
          '/storage/emulated/0/Download/a');
      expect(treeParentPath('/storage/emulated/0/Download', roots), isNull);
    });
  });

  group('aggregateFoldersByRoot', () {
    FolderEntry entry(String dir, List<String> videos) => FolderEntry(
        Directory(dir),
        [for (final v in videos) File(v)],
        videos.length * 100,
        {for (final v in videos) v: 100});

    test('root aggregates all sublevels, dedupes overlap', () {
      final out = aggregateFoldersByRoot([
        entry('/media/root', ['/media/root/a.mkv']),
        entry('/media/root/sub', ['/media/root/sub/b.mkv']),
        entry('/media/root/sub/deep', ['/media/root/sub/deep/c.mkv']),
        entry('/media/root/sub', ['/media/root/sub/b.mkv']),
        entry('/elsewhere', ['/elsewhere/d.mkv']),
      ], [
        '/media/root'
      ]);
      expect(out.length, 2);
      final root = out.firstWhere((e) => e.dir.path == '/media/root');
      expect(root.videos.map((v) => v.path), [
        '/media/root/a.mkv',
        '/media/root/sub/b.mkv',
        '/media/root/sub/deep/c.mkv',
      ]);
      expect(root.name, 'root');
    });

    test('longest matching root wins', () {
      final out = aggregateFoldersByRoot([
        entry('/media/root/inner/sub', ['/media/root/inner/sub/a.mkv']),
      ], [
        '/media/root',
        '/media/root/inner'
      ]);
      expect(out.single.dir.path, '/media/root/inner');
    });
  });

  group('batch loading', () {
    test('counts grow by batch and cap at total', () {
      expect(batchedCount(1000, libraryBatchSize), libraryBatchSize);
      expect(batchedCount(10, libraryBatchSize), 10);
      expect(nextBatchCount(1000, libraryBatchSize), libraryBatchSize * 2);
      expect(nextBatchCount(60, libraryBatchSize), 60);
    });
  });
}
