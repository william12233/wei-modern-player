/// Library scanning helpers: path normalization, folder tree
/// queries, scan cache/entry types. Pure logic, unit-tested.
library;

import 'dart:io';

import '../open_request.dart';

/// Video + audio: a main player scans and opens both.
final mediaExtSet = mediaExtensions.toSet();

/// Folder identity is the path, never the Directory object: dart:io
/// Directory has no == override, so after a rescan rebuilds entries
/// an identity comparison misses and the open folder must not fall
/// back to some other folder's videos.
bool sameFolderPath(String a, String b) {
  String norm(String p) {
    var s = p.replaceAll('\\', '/');
    while (s.length > 1 && s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return Platform.isWindows ? s.toLowerCase() : s;
  }

  return norm(a) == norm(b);
}

/// How deep the library scan recurses below each root. The old
/// limit of 2 missed everything under Download/<a>/<b>/... — real
/// libraries nest deeper. 12 covers that; dot-folders and Android/
/// are still skipped, symlinks are not followed (no cycles), and
/// the per-directory mtime cache keeps repeat scans cheap.
const int libraryScanMaxDepth = 12;

/// ---- Hierarchical (tree) library browsing ----
/// Pure path helpers so the tree can be derived from the flat
/// scanned folder entries (only folders holding media directly)
/// plus the scan roots. Intermediate folders with no direct media
/// still appear because entries exist beneath them.

String normPath(String p) {
  var s = p.replaceAll('\\', '/');
  while (s.length > 1 && s.endsWith('/')) {
    s = s.substring(0, s.length - 1);
  }
  return s;
}

bool isUnderPath(String path, String parent) {
  final a = normPath(path), b = normPath(parent);
  final aa = Platform.isWindows ? a.toLowerCase() : a;
  final bb = Platform.isWindows ? b.toLowerCase() : b;
  return aa == bb || aa.startsWith('$bb/');
}

/// Immediate child folder paths of [current] that contain media
/// somewhere beneath them. [current] null = top level: the scan
/// roots' immediate children (Download, DCIM, ...), never the
/// root itself. Sorted by name.
List<String> treeChildFolders(
    List<String> entryPaths, List<String> roots, String? current) {
  final out = <String>{};
  if (current == null) {
    for (final root in roots) {
      final r = normPath(root);
      for (final e in entryPaths) {
        final path = normPath(e);
        if (!isUnderPath(path, r) || sameFolderPath(path, r)) continue;
        final first = path.substring(r.length + 1).split('/').first;
        if (first.isNotEmpty) out.add('$r/$first');
      }
    }
  } else {
    final cur = normPath(current);
    for (final e in entryPaths) {
      final path = normPath(e);
      if (!isUnderPath(path, cur) || sameFolderPath(path, cur)) continue;
      final rest = path.substring(cur.length + 1);
      final first = rest.split('/').first;
      if (first.isNotEmpty) out.add('$cur/$first');
    }
  }
  return out.toList()
    ..sort((a, b) => a
        .split('/')
        .last
        .toLowerCase()
        .compareTo(b.split('/').last.toLowerCase()));
}

/// Parent of [current] within the tree, or null at the top level.
/// A root's immediate child steps back to the top level, never
/// into (or above) the root itself.
String? treeParentPath(String current, List<String> roots) {
  final cur = normPath(current);
  final i = cur.lastIndexOf('/');
  if (i <= 0) return null;
  final parent = cur.substring(0, i);
  if (roots.any((r) => sameFolderPath(r, parent) || sameFolderPath(r, cur))) {
    return null;
  }
  return parent;
}

class DirScanCache {
  const DirScanCache(
      {required this.depth,
      required this.dirModified,
      required this.videos,
      required this.sizes,
      required this.bytes,
      required this.subdirs});
  final int depth;
  final DateTime? dirModified;
  final List<File> videos;
  final Map<String, int> sizes;
  final int bytes;
  final List<Directory> subdirs;
}

class FolderEntry {
  const FolderEntry(this.dir, this.videos, this.totalBytes, this.sizes);
  final Directory dir;
  final List<File> videos;
  final int totalBytes;
  final Map<String, int> sizes;
  String get name => dir.path.split(Platform.pathSeparator).last;
}
